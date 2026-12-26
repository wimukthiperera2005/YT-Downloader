#requires -Version 5.1
<#
YT-DLP TUI for Windows 11
A native PowerShell full-screen terminal interface inspired by the multi-view layout
of tdl-next's `tdln tui`. It uses the installed yt-dlp/FFmpeg executables.
No third-party PowerShell modules are required.
#>

$ErrorActionPreference = 'Stop'
$script:AppDataDir = Join-Path $env:APPDATA 'YT-DLP-Downloader'
$script:LogDir = Join-Path $script:AppDataDir 'Logs'
$script:ArchiveDir = Join-Path $script:AppDataDir 'Archives'
$script:SettingsFile = Join-Path $script:AppDataDir 'settings.json'
$script:HistoryFile = Join-Path $script:AppDataDir 'tui-history.json'
$script:SaveDir = Join-Path $env:USERPROFILE 'Pictures\YTdownload'
$script:CookieBrowser = 'none'
$script:SkipArchive = $false
$script:Queue = New-Object System.Collections.ArrayList
$script:History = New-Object System.Collections.ArrayList
$script:SelectedQueueIndex = 0
$script:SelectedHistoryIndex = 0
$script:CurrentView = 'Transfers'
$script:Views = @('Transfers','Queue','History','Logs','Network','Settings')
$script:RowCache = @{}
$script:NeedClear = $true
$script:LastSize = ''
$script:Sel = 0
$script:Filter = ''
$script:Jobs = New-Object System.Collections.ArrayList
$script:QueueFile = Join-Path $script:AppDataDir 'queue.json'
$script:OpenFolder = $false
$script:QuitArmed = $false
$script:Speeds = New-Object System.Collections.ArrayList
$script:YtDlpPath = $null
$script:FFmpegPath = $null
$script:DenoPath = $null
$script:CurrentLog = Join-Path $script:LogDir ('tui-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
$script:LiveLines = New-Object System.Collections.ArrayList
$script:StatusMessage = 'Ready. Press A to add a download.'
$script:StatusColor = 'Green'
$script:Running = $false
$script:LastProgress = 0
$script:LastSpeed = '-'
$script:LastEta = '-'
$script:CurrentTitle = '-'
$script:ExitRequested = $false
$script:TransferUiInitialized = $false
$script:RenderedJobLine = $null
$script:RenderedTitleLine = $null
$script:RenderedProgressLine = $null
$script:RenderedMetricsLine = $null
$script:RenderedOutputKey = $null

foreach ($folder in @($script:AppDataDir, $script:LogDir, $script:ArchiveDir, $script:SaveDir)) {
    if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
}

foreach ($module in 'System','Screens','Input','Downloads','Features') { . (Join-Path $PSScriptRoot "modules\$module.ps1") }

$script:Mouse = $false
$script:Hits = @()
try {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class ConInput {
    [StructLayout(LayoutKind.Explicit, Size=20)]
    struct Rec {
        [FieldOffset(0)] public ushort Type;
        [FieldOffset(4)] public int Down;
        [FieldOffset(4)] public short X;
        [FieldOffset(6)] public short Y;
        [FieldOffset(8)] public uint Buttons;
        [FieldOffset(10)] public ushort Vk;
        [FieldOffset(14)] public ushort Ch;
        [FieldOffset(16)] public uint Extra;
    }
    [DllImport("kernel32.dll")] static extern IntPtr GetStdHandle(int n);
    [DllImport("kernel32.dll")] static extern bool GetConsoleMode(IntPtr h, out uint m);
    [DllImport("kernel32.dll")] static extern bool SetConsoleMode(IntPtr h, uint m);
    [DllImport("kernel32.dll")] static extern bool GetNumberOfConsoleInputEvents(IntPtr h, out uint n);
    [DllImport("kernel32.dll", EntryPoint="ReadConsoleInputW")] static extern bool ReadConsoleInput(IntPtr h, out Rec r, uint len, out uint read);
    public static uint GetMode() { uint m; GetConsoleMode(GetStdHandle(-10), out m); return m; }
    public static bool SetMode(uint m) { return SetConsoleMode(GetStdHandle(-10), m); }
    // null = nothing waiting; {1,vk,char,modifiers} = key; {2,x,y,type} = mouse (0 click, 1 wheel up, 2 wheel down)
    public static int[] Next() {
        IntPtr h = GetStdHandle(-10);
        uint n, read; Rec r;
        while (GetNumberOfConsoleInputEvents(h, out n) && n > 0) {
            if (!ReadConsoleInput(h, out r, 1, out read)) return null;
            if (r.Type == 1 && r.Down != 0) {
                int vk = r.Vk;
                if ((vk >= 16 && vk <= 18) || vk == 20 || vk == 91 || vk == 92) continue;
                return new int[] { 1, vk, r.Ch, 0 };
            }
            if (r.Type == 2) {
                uint flags = r.Extra;
                if (flags == 4) return new int[] { 2, r.X, r.Y, ((int)r.Buttons) > 0 ? 1 : 2 };
                if ((flags == 0 || flags == 2) && (r.Buttons & 1) != 0) return new int[] { 2, r.X, r.Y, 0 };
            }
        }
        return null;
    }
}
"@
    $script:OldMode = [ConInput]::GetMode()
    $script:Mouse = $true
} catch { }

# Mouse input on, Quick Edit off (it would swallow clicks).
# Returns a key (from keyboard or a click) or $null when there is nothing to do.
# Dark crimson on the left fading to bright coral on the right.
$script:Off = 0
$script:Banner = @(
    '  ██╗   ██╗████████╗      ██████╗ ██╗     ██████╗ ',
    '  ╚██╗ ██╔╝╚══██╔══╝      ██╔══██╗██║     ██╔══██╗',
    '   ╚████╔╝    ██║   █████╗██║  ██║██║     ██████╔╝',
    '    ╚██╔╝     ██║   ╚════╝██║  ██║██║     ██╔═══╝ ',
    '     ██║      ██║         ██████╔╝███████╗██║     ',
    '     ╚═╝      ╚═╝         ╚═════╝ ╚══════╝╚═╝     '
)

# Logo for the text-input screens.
# Writes one screen row, skipping rows that have not changed (no flicker).
# Faded dot clusters behind empty views.
# Returns the video qualities the link really offers, with approximate sizes.
$script:Config = @{ ParallelDownloads = 3; Fragments = 8; SpeedLimit = ''; AutoRetry = $true; Sound = $true; PlaylistQuality = ''; Theme = 'red'; Icons = 'simple'; ClipWatch = $true; SmartFolders = $true; ListMax = 1080; DailyLimitMB = 0; FolderChosen = $false }
$script:ConfigFile = Join-Path $script:AppDataDir 'config.json'

$script:Preset = ''
$script:Version = '2.1'
$script:DoneCount = 0
$script:LastClip = $null
$script:ClipTime = [DateTime]::MinValue
$script:UsageFile = Join-Path $script:AppDataDir 'usage.json'
$script:WatchFile = Join-Path $script:AppDataDir 'watch.json'

# Quick health check shown on the status line at startup.
# Starts (or resumes) one download without blocking the interface.
# Pause or stop: the item moves to Queue and stays there until you resume it.
# Reads new output from every running download and finishes the ones that ended.
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    [Console]::InputEncoding = [System.Text.Encoding]::UTF8
    [Console]::CursorVisible = $false
} catch { }

Load-Settings
Load-History
Load-Config
Load-Queue
$checkAfterSetup = $true
Resolve-Tools
Show-Intro
Start-SetupCheck
Start-FirstRun
Resume-Interrupted
if ($checkAfterSetup) { Test-Setup }
Enable-Mouse
while (-not $script:ExitRequested) {
    Draw-CurrentView
    $keyInfo = $null
    $last = [DateTime]::UtcNow
    while (-not $keyInfo) {
        if (([DateTime]::UtcNow - $script:ClipTime).TotalMilliseconds -ge 1500) { $script:ClipTime = [DateTime]::UtcNow; Watch-Clipboard }
        $running = $script:Jobs.Count
        Update-Transfers
        $keyInfo = Get-InputKey
        if ($keyInfo) { break }
        Start-Sleep -Milliseconds 25
        $resized = "$([Math]::Max(72, [Console]::WindowWidth - 1)) x $([Math]::Max(20, [Console]::WindowHeight))" -ne $script:LastSize
        $age = ([DateTime]::UtcNow - $last).TotalMilliseconds
        $tick = $script:Jobs.Count -and $age -ge 150
        if (-not $script:Jobs.Count -and $script:CurrentView -eq 'Transfers' -and $age -ge 400) { Draw-CurrentView; $last = [DateTime]::UtcNow }
        if ($tick) {
            $sum = 0.0
            foreach ($job in $script:Jobs) { if ($job.Task.Speed -match '([\d.]+)\s*([KMG])iB/s') { $sum += [double]$Matches[1] * @{ K = 1/1024; M = 1; G = 1024 }[$Matches[2]] } }
            [void]$script:Speeds.Add($sum)
            while ($script:Speeds.Count -gt 300) { $script:Speeds.RemoveAt(0) }
        }
        if ($resized -or $tick -or $running -ne $script:Jobs.Count) { Draw-CurrentView; $last = [DateTime]::UtcNow }
    }
    Handle-Key -KeyInfo $keyInfo
}

foreach ($job in @($script:Jobs)) {
    $job.Task | Add-Member -NotePropertyName Interrupted -NotePropertyValue $true -Force
    Stop-Transfer -Job $job -Status 'Paused'
}
Disable-Mouse
try { [Console]::CursorVisible = $true } catch { }
Clear-Host
Write-Host 'YT-DLP TUI closed. Your queue settings and download history are saved.' -ForegroundColor Red
