function Write-LogLine {
    param([string]$Line)
    if ($null -eq $Line) { return }
    $stamp = '[' + (Get-Date -Format 'HH:mm:ss') + '] ' + $Line
    [void]$script:LiveLines.Add($stamp)
    while ($script:LiveLines.Count -gt 120) { $script:LiveLines.RemoveAt(0) }
    try { Add-Content -LiteralPath $script:CurrentLog -Value $stamp -Encoding UTF8 } catch { }
}

function Resolve-Tools {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $extraPath = @(
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links'),
        (Join-Path $env:USERPROFILE 'scoop\shims'),
        (Join-Path $env:ProgramData 'chocolatey\bin'),
        (Join-Path $env:USERPROFILE '.deno\bin'),
        (Join-Path $script:AppDataDir 'bin')
    )
    $env:Path = ((@($machinePath, $userPath) + $extraPath | Where-Object { $_ -and $_.Trim() } | Select-Object -Unique) -join ';')

    $script:YtDlpPath = $null
    $script:FFmpegPath = $null
    $script:DenoPath = $null
    foreach ($name in @('yt-dlp.exe', 'yt-dlp')) {
        $cmd = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { $script:YtDlpPath = $cmd.Source; break }
    }
    foreach ($name in @('ffmpeg.exe', 'ffmpeg')) {
        $cmd = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { $script:FFmpegPath = $cmd.Source; break }
    }
    foreach ($name in @('deno.exe', 'deno')) {
        $cmd = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { $script:DenoPath = $cmd.Source; break }
    }

    $linkDir = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links'
    if (-not $script:YtDlpPath -and (Test-Path (Join-Path $linkDir 'yt-dlp.exe'))) { $script:YtDlpPath = Join-Path $linkDir 'yt-dlp.exe' }
    if (-not $script:FFmpegPath -and (Test-Path (Join-Path $linkDir 'ffmpeg.exe'))) { $script:FFmpegPath = Join-Path $linkDir 'ffmpeg.exe' }
    if (-not $script:DenoPath -and (Test-Path (Join-Path $linkDir 'deno.exe'))) { $script:DenoPath = Join-Path $linkDir 'deno.exe' }

    $wingetRoot = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    if (Test-Path $wingetRoot) {
        if (-not $script:YtDlpPath) {
            $f = Get-ChildItem -LiteralPath $wingetRoot -Filter 'yt-dlp.exe' -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($f) { $script:YtDlpPath = $f.FullName }
        }
        if (-not $script:FFmpegPath) {
            $f = Get-ChildItem -LiteralPath $wingetRoot -Filter 'ffmpeg.exe' -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($f) { $script:FFmpegPath = $f.FullName }
        }
    }
}

function Load-Settings {
    if (Test-Path -LiteralPath $script:SettingsFile) {
        try {
            $s = Get-Content -LiteralPath $script:SettingsFile -Raw | ConvertFrom-Json
            if ($s.SaveDir) { $candidate = [Environment]::ExpandEnvironmentVariables([string]$s.SaveDir); if (Test-Path -LiteralPath $candidate -PathType Container) { $script:SaveDir = $candidate } }
            if ($s.CookieBrowser -in @('none','chrome','edge','firefox','brave','vivaldi','opera')) { $script:CookieBrowser = [string]$s.CookieBrowser }
            if ($null -ne $s.SkipDownloaded) { $script:SkipArchive = [bool]$s.SkipDownloaded }
        } catch { Write-LogLine ('Settings load warning: ' + $_.Exception.Message) }
    }
    if (-not (Test-Path -LiteralPath $script:SaveDir)) { New-Item -ItemType Directory -Path $script:SaveDir -Force | Out-Null }
}

function Save-Settings {
    $settings = [ordered]@{ SaveDir = $script:SaveDir; CookieBrowser = $script:CookieBrowser; SkipDownloaded = $script:SkipArchive }
    $settings | ConvertTo-Json | Set-Content -LiteralPath $script:SettingsFile -Encoding UTF8
}

function Load-History {
    if (Test-Path -LiteralPath $script:HistoryFile) {
        try {
            $items = Get-Content -LiteralPath $script:HistoryFile -Raw | ConvertFrom-Json
            foreach ($item in @($items)) { if ($null -ne $item) { [void]$script:History.Add($item) } }
        } catch { Write-LogLine ('History load warning: ' + $_.Exception.Message) }
    }
}

function Save-History {
    try {
        $items = @($script:History | Select-Object -First 100)
        ConvertTo-Json -InputObject $items -Depth 5 | Set-Content -LiteralPath $script:HistoryFile -Encoding UTF8
    } catch { Write-LogLine ('History save warning: ' + $_.Exception.Message) }
}

function Set-Status {
    param([string]$Message, [string]$Color = 'Green')
    $script:StatusMessage = $Message
    $script:StatusColor = $Color
}

function Load-Config {
    if (-not (Test-Path -LiteralPath $script:ConfigFile)) { return }
    try {
        $c = Get-Content -LiteralPath $script:ConfigFile -Raw | ConvertFrom-Json
        foreach ($k in @($script:Config.Keys)) { if ($null -ne $c.$k) { $script:Config[$k] = $c.$k } }
    } catch { Write-LogLine ('Config load warning: ' + $_.Exception.Message) }
}
function Save-Config { $script:Config | ConvertTo-Json | Set-Content -LiteralPath $script:ConfigFile -Encoding UTF8 }

function Edit-Config {
    param([string]$Key)
    switch ($Key) {
        'm' { $v = 0; if ([int]::TryParse((Read-Value 'Downloads at the same time (1-5)'), [ref]$v) -and $v -ge 1 -and $v -le 5) { $script:Config.ParallelDownloads = $v } }
        'f' { $v = 0; if ([int]::TryParse((Read-Value 'Connections per download (1-16)'), [ref]$v) -and $v -ge 1 -and $v -le 16) { $script:Config.Fragments = $v } }
        'l' { $v = (Read-Value 'Speed limit such as 500K or 2M (blank = no limit)').Trim(); if ($v -match '^(\d+(\.\d+)?[KM])?$') { $script:Config.SpeedLimit = $v } }
        't' { $script:Config.AutoRetry = -not $script:Config.AutoRetry }
        'n' { $script:Config.Sound = -not $script:Config.Sound }
        'z' { $script:Config.PlaylistQuality = '' }
        'r' { Reset-Settings }
        'v' { $script:Config.ClipWatch = -not $script:Config.ClipWatch }
        'e' { $script:Config.SmartFolders = -not $script:Config.SmartFolders }
        'x' { $script:Config.ListMax = @{ 1080 = 720; 720 = 0; 0 = 1080 }[[int]$script:Config.ListMax] }
        'y' { $v = 0; if ([int]::TryParse((Read-Value 'Warn after how many MB per day (0 = off)'), [ref]$v) -and $v -ge 0) { $script:Config.DailyLimitMB = $v } }
        'c' { $script:Config.Theme = @{ red = 'blue'; blue = 'green'; green = 'red' }[[string]$script:Config.Theme] }
    }
    Save-Config
    $script:NeedClear = $true
}

function Reset-Settings {
    if ((Read-Value 'Restore default settings? Queue, history and download folder are kept. (y/N)') -ne 'y') { return }
    Remove-Item -LiteralPath $script:SettingsFile, $script:ConfigFile -ErrorAction SilentlyContinue
    $script:CookieBrowser = 'none'; $script:SkipArchive = $false
    $script:Config = @{ ParallelDownloads = 3; Fragments = 8; SpeedLimit = ''; AutoRetry = $true; Sound = $true; PlaylistQuality = ''; Theme = 'red'; Icons = 'simple'; ClipWatch = $true; SmartFolders = $true; ListMax = 1080; DailyLimitMB = 0; FolderChosen = $true }
    Save-Settings
    Set-Status 'Default settings restored.'
}

function Test-Setup {
    $problems = @()
    if (-not $script:YtDlpPath) { $problems += 'yt-dlp missing' }
    if (-not $script:FFmpegPath) { $problems += 'FFmpeg missing' }
    if (-not $script:DenoPath) { $problems += 'Deno missing' }
    if ($problems.Count) { Set-Status (($problems -join ', ') + '. Press i in Settings to install.') 'Yellow'; return }
    # Asking yt-dlp for its version is slow, so do it once a day.
    $stamp = Join-Path $script:AppDataDir 'checked.txt'
    if ((Test-Path -LiteralPath $stamp) -and (Get-Item -LiteralPath $stamp).LastWriteTime.Date -eq [DateTime]::Today) { Set-Status 'Ready.'; return }
    Set-Content -LiteralPath $stamp -Value 'ok'
    try {
        $version = [string](@(Get-YtLines @('--version'))[0])
        $date = [DateTime]::ParseExact($version.Substring(0, 10), 'yyyy.MM.dd', $null)
        if (([DateTime]::Now - $date).TotalDays -gt 90) { Set-Status ('yt-dlp ' + $version + ' is old. Press u in Settings.') 'Yellow'; return }
        Set-Status 'All tools ready.'
    } catch { Write-LogLine ('Setup check: ' + $_.Exception.Message) }
}

function Save-Queue {
    try {
        ConvertTo-Json -InputObject @($script:Queue) -Depth 5 | Set-Content -LiteralPath $script:QueueFile -Encoding UTF8
    } catch { Write-LogLine ('Queue save warning: ' + $_.Exception.Message) }
}

function Load-Queue {
    if (-not (Test-Path -LiteralPath $script:QueueFile)) { return }
    try {
        $items = Get-Content -LiteralPath $script:QueueFile -Raw | ConvertFrom-Json
        foreach ($t in @($items)) {
            if ($null -eq $t -or -not $t.Url) { continue }
            if ($t.Status -in 'Downloading','Pending','Waiting') { $t.Status = 'Paused'; $t | Add-Member -NotePropertyName Interrupted -NotePropertyValue $true -Force }
            [void]$script:Queue.Add($t)
        }
    } catch { Write-LogLine ('Queue load warning: ' + $_.Exception.Message) }
}

function Get-SelectedItem {
    $items = @(Get-ViewItems)
    if ($items.Count) { return $items[[Math]::Max(0, [Math]::Min($script:Sel, $items.Count - 1))] }
}

function Open-DownloadFolder {
    if (-not (Test-Path -LiteralPath $script:SaveDir)) { New-Item -ItemType Directory -Path $script:SaveDir -Force | Out-Null }
    Start-Process explorer.exe -ArgumentList (Quote-ProcessArgument $script:SaveDir)
}

function Invoke-WinGet {
    param([string]$PackageId, [string]$Action = 'install')
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $winget) { $winget = Get-Command winget -ErrorAction SilentlyContinue }
    if (-not $winget) { Set-Status 'WinGet not found. Install/update App Installer from Microsoft Store.' 'Red'; return $false }
    Write-Host ''
    Write-Host ($Action.ToUpperInvariant() + ' ' + $PackageId + ' ...') -ForegroundColor Red
    & $winget.Source $Action --id $PackageId --exact --accept-source-agreements --accept-package-agreements
    return ($LASTEXITCODE -eq 0)
}

# Fallback when WinGet is missing or fails: official downloads into the app's own bin folder.
function Install-Direct {
    param([string]$Name)
    $bin = Join-Path $script:AppDataDir 'bin'
    $tmp = Join-Path $env:TEMP ('ytsetup-' + $Name)
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'
        New-Item -ItemType Directory -Path $bin, $tmp -Force | Out-Null
        Write-Host ('Downloading ' + $Name + ' directly. Please wait...') -ForegroundColor Red
        if ($Name -eq 'yt-dlp') {
            $file = Join-Path $tmp 'yt-dlp.exe'
            Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe' -OutFile $file
            Move-Item -LiteralPath $file -Destination $bin -Force
        } else {
            $url = if ($Name -eq 'FFmpeg') { 'https://github.com/yt-dlp/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-gpl.zip' }
                   else { 'https://github.com/denoland/deno/releases/latest/download/deno-x86_64-pc-windows-msvc.zip' }
            $zip = Join-Path $tmp 'tool.zip'
            Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $zip
            Expand-Archive -LiteralPath $zip -DestinationPath $tmp -Force
            Get-ChildItem -LiteralPath $tmp -Recurse -Filter '*.exe' | Move-Item -Destination $bin -Force
        }
    } catch {
        Write-Host ('Could not download ' + $Name + ': ' + $_.Exception.Message) -ForegroundColor Yellow
        Write-LogLine ('Setup: ' + $Name + ' ' + $_.Exception.Message)
    } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

function Get-MissingTools {
    if (-not $script:YtDlpPath) { 'yt-dlp' }
    if (-not $script:FFmpegPath) { 'FFmpeg' }
    if (-not $script:DenoPath) { 'Deno' }
}

function Install-Or-RepairTools {
    Resolve-Tools
    $ids = @{ 'yt-dlp' = 'yt-dlp.yt-dlp'; 'FFmpeg' = 'Gyan.FFmpeg'; 'Deno' = 'DenoLand.Deno' }
    foreach ($name in @(Get-MissingTools)) {
        if (Get-Command winget.exe -ErrorAction SilentlyContinue) {
            try { [void](Invoke-WinGet -PackageId $ids[$name]) } catch { Write-LogLine ('WinGet: ' + $_.Exception.Message) }
            Resolve-Tools
        }
        if (@(Get-MissingTools) -contains $name) { Install-Direct $name; Resolve-Tools }
    }
    $left = @(Get-MissingTools)
    if ($left.Count) { Set-Status ('Still missing: ' + ($left -join ', ') + '. Press i in Settings to retry.') 'Yellow' }
    else { Set-Status 'All tools are installed.' }
}

# Windows folder picker, with typing as a fallback.
function Select-DownloadFolder {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        $dialog.Description = 'Choose where to save your downloads'
        $dialog.SelectedPath = $script:SaveDir
        $owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true }
        $result = $dialog.ShowDialog($owner)
        $owner.Dispose()
        if ($result -eq 'OK') { return $dialog.SelectedPath }
        return $script:SaveDir
    } catch {
        $typed = Clean-Value (Read-Value 'Folder for downloads' $script:SaveDir)
        return $typed
    }
}

# Asked once, on the first start.
function Start-FirstRun {
    if ($script:Config.FolderChosen) { return }
    Clear-Host
    Write-Banner
    Write-Host '  ◆ WHERE SHOULD DOWNLOADS GO?' -ForegroundColor Red
    Write-Host ('  A folder window will open. Cancel to use: ' + $script:SaveDir) -ForegroundColor Gray
    [void](Read-Value 'Press Enter to choose a folder')
    $folder = Select-DownloadFolder
    try {
        New-Item -ItemType Directory -Path $folder -Force -ErrorAction Stop | Out-Null
        $script:SaveDir = $folder
    } catch { Write-Host '  Could not use that folder. Keeping the default.' -ForegroundColor Yellow }
    Save-Settings
    $script:Config.FolderChosen = $true
    Save-Config
    $script:NeedClear = $true
}

# Runs at startup: ask once, install on yes, otherwise carry on.
function Start-SetupCheck {
    $missing = @(Get-MissingTools)
    if (-not $missing.Count) { return }
    Clear-Host
    Write-Banner
    Write-Host '  ◆ SETUP' -ForegroundColor Red
    foreach ($name in 'yt-dlp','FFmpeg','Deno') {
        if ($missing -contains $name) { Write-Host ('  [missing]   ' + $name) -ForegroundColor Yellow }
        else { Write-Host ('  [installed] ' + $name) -ForegroundColor Green }
    }
    Write-Host ''
    do { $answer = ([string](Read-Value 'Download and install the missing tools now? (Y/N)')).Trim() } until ($answer -match '^(y|yes|n|no)$')
    if ($answer -match '^y') { Install-Or-RepairTools; [void](Read-Value 'Press Enter to continue') }
    $script:NeedClear = $true
}

function Update-YtDlp {
    Resolve-Tools
    if (-not $script:YtDlpPath) { Set-Status 'yt-dlp not found. Use Settings > Install / repair.' 'Red'; return }
    if ($script:YtDlpPath -match '(?i)\\Microsoft\\WinGet\\|\\WinGet\\Links\\') {
        [void](Invoke-WinGet -PackageId 'yt-dlp.yt-dlp' -Action 'upgrade')
    } else {
        Write-Host ''
        Write-Host 'Updating yt-dlp...' -ForegroundColor Red
        & $script:YtDlpPath -U
    }
    Resolve-Tools
    Set-Status 'yt-dlp update check finished.' 'Green'
}

function Show-Diagnostics {
    Resolve-Tools
    Clear-Host
    Write-Host 'SYSTEM DIAGNOSTICS' -ForegroundColor Red
    Write-Host ('PowerShell: ' + $PSVersionTable.PSVersion)
    if ($script:YtDlpPath) { Write-Host ('yt-dlp: ' + $script:YtDlpPath) -ForegroundColor Green } else { Write-Host 'yt-dlp: NOT FOUND' -ForegroundColor Red }
    if ($script:FFmpegPath) { Write-Host ('FFmpeg: ' + $script:FFmpegPath) -ForegroundColor Green } else { Write-Host 'FFmpeg: NOT FOUND' -ForegroundColor Yellow }
    if ($script:DenoPath) { Write-Host ('Deno: ' + $script:DenoPath) -ForegroundColor Green } else { Write-Host 'Deno: not installed (optional, recommended for YouTube)' -ForegroundColor Yellow }
    Write-Host ('Save folder: ' + $script:SaveDir)
    Write-Host ('Cookie browser: ' + $script:CookieBrowser)
    Write-Host ('Skip archive: ' + $script:SkipArchive)
    if ($script:YtDlpPath) { Write-Host ''; & $script:YtDlpPath --version }
    if ($script:FFmpegPath) { & $script:FFmpegPath -version 2>$null | Select-Object -First 1 }
    if ($script:DenoPath) { & $script:DenoPath --version }
    [void](Read-Value 'Press ENTER to return')
}

