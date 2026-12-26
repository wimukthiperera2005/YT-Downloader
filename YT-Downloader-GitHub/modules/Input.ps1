function Enable-Mouse {
    if ($script:Mouse) { [void][ConInput]::SetMode([uint32](($script:OldMode -bor 0x90) -band (-bnot 0x40))) }
}
function Disable-Mouse {
    if ($script:Mouse) { [void][ConInput]::SetMode([uint32]$script:OldMode) }
}

function New-Key {
    param([int]$Char, [int]$Vk = 0)
    return New-Object System.ConsoleKeyInfo ([char]$Char), ([Enum]::ToObject([ConsoleKey], $Vk)), $false, $false, $false
}

function Get-InputKey {
    if (-not $script:Mouse) {
        if ([Console]::KeyAvailable) { return [Console]::ReadKey($true) }
        return $null
    }
    $e = [ConInput]::Next()
    if ($null -eq $e) { return $null }
    if ($e[0] -eq 1) { return New-Key -Char $e[2] -Vk $e[1] }
    if ($e[3] -eq 1) { return New-Key -Char 0 -Vk 38 }
    if ($e[3] -eq 2) { return New-Key -Char 0 -Vk 40 }
    $x = $e[1]
    $y = $e[2] - [Console]::WindowTop - $script:Off
    foreach ($hit in $script:Hits) {
        if ($y -eq $hit.Y -and $x -ge $hit.X1 -and $x -lt $hit.X2) { return New-Key -Char ([int]$hit.Char) -Vk $hit.Vk }
    }
    if ($x -gt 16 -and $script:CurrentView -in 'Transfers','Queue','History') {
        if ($script:CurrentView -eq 'Transfers') { $i = $script:ListFirst + [int][Math]::Floor(($y - 2) / 4); $top = 2 } else { $i = $script:ListFirst + $y - 3; $top = 3 }
        if ($y -ge $top -and $i -lt $script:ListEnd) {
            if ($i -eq $script:Sel -and $script:CurrentView -eq 'Queue') { return New-Key -Char ([int][char]'r') }
            if ($i -eq $script:Sel -and $script:CurrentView -eq 'History') { return New-Key -Char 13 -Vk 13 }
            $script:Sel = $i
            Draw-CurrentView
        }
    }
    return $null
}

function Add-Hit {
    param([int]$Y, [int]$X1, [int]$Len, [string]$Name)
    $char = 0; $vk = 0
    if ($Name -eq 'Tab') { $char = 9; $vk = 9 } else { $char = [int][char]$Name }
    $script:Hits += [pscustomobject]@{ Y = $Y; X1 = $X1; X2 = $X1 + $Len; Char = $char; Vk = $vk }
}

function Read-Value {
    param([string]$Prompt, [string]$Default = '')
    [Console]::CursorVisible = $true
    $script:NeedClear = $true
    Disable-Mouse
    try {
        # Long links are shown in short form; the full value is still used.
        $short = [string]$Default
        if ($short -match '(?:youtube\.com/.*[?&]v=|youtu\.be/|shorts/)([\w-]{11})') { $short = 'youtu.be/' + $Matches[1] + $(if ($short -match '[?&]list=') { ' + list' }) }
        elseif ($short.Length -gt 40) { $short = $short.Substring(0, 37) + '...' }
        $hint = if ($Default) { ' [' + $short + ']' } else { '' }
        Write-Host ('  ' + $Prompt + $hint) -ForegroundColor White
        Write-Host '  ❯ ' -ForegroundColor Red -NoNewline
        $v = $Host.UI.ReadLine()
        if (-not $v) { return $Default }
        return $v
    } finally { [Console]::CursorVisible = $false; Enable-Mouse }
}

function Clean-Value {
    param([AllowEmptyString()][string]$Value)
    if ($null -eq $Value) { return '' }
    return $Value.Trim().Trim('"').Trim("'").Trim()
}

function Handle-SettingsKey {
    param([string]$Key)
    switch ($Key.ToUpperInvariant()) {
        '1' {
            $new = Clean-Value (Read-Value 'New download folder' $script:SaveDir)
            if ($new) {
                $new = [Environment]::ExpandEnvironmentVariables($new)
                try { if (-not (Test-Path -LiteralPath $new)) { New-Item -ItemType Directory -Path $new -Force | Out-Null }; $script:SaveDir = (Resolve-Path -LiteralPath $new).Path; Save-Settings; Set-Status 'Download folder updated.' 'Green' }
                catch { Set-Status ('Invalid folder: ' + $_.Exception.Message) 'Red' }
            }
        }
        '2' {
            Write-Host ''
            Write-Host '  [0] None (recommended)  [1] Chrome  [2] Edge  [3] Firefox  [4] Brave  [5] Vivaldi  [6] Opera' -ForegroundColor Gray
            $c = Read-Value 'Browser cookies' '0'
            $map = @{ '0'='none'; '1'='chrome'; '2'='edge'; '3'='firefox'; '4'='brave'; '5'='vivaldi'; '6'='opera' }
            if ($map.ContainsKey($c)) { $script:CookieBrowser = $map[$c]; Save-Settings; Set-Status 'Browser cookie preference saved.' 'Green' }
        }
        '3' { $script:SkipArchive = -not $script:SkipArchive; Save-Settings; Set-Status ('Skip already downloaded items: ' + $script:SkipArchive) 'Green' }
        '4' { Update-YtDlp; [void](Read-Value 'Press ENTER to return') }
        '5' { Install-Or-RepairTools; [void](Read-Value 'Press ENTER to return') }
        '6' { Show-Diagnostics }
        'B' { $script:CurrentView = 'Dashboard' }
    }
}

function Switch-View {
    param([ConsoleKeyInfo]$KeyInfo)
    $n = [int]$KeyInfo.KeyChar - 49
    if ($n -ge 0 -and $n -lt $script:Views.Count) { $script:CurrentView = $script:Views[$n] }
    elseif ($KeyInfo.Key -eq [ConsoleKey]::Tab) { $script:CurrentView = $script:Views[($script:Views.IndexOf($script:CurrentView) + 1) % $script:Views.Count] }
    else { return $false }
    $script:Sel = 0; $script:Filter = ''; $script:Wipe = $true
    return $true
}

function Handle-Key {
    param([ConsoleKeyInfo]$KeyInfo)
    if (Switch-View $KeyInfo) { return }
    $ch = ([string]$KeyInfo.KeyChar).ToLowerInvariant()
    if ($KeyInfo.Key -eq [ConsoleKey]::UpArrow) { $script:Sel--; return }
    if ($KeyInfo.Key -eq [ConsoleKey]::DownArrow) { $script:Sel++; return }
    if ($KeyInfo.Key -eq [ConsoleKey]::Escape) { $script:Filter = ''; return }
    if ($ch -eq 'q') {
        if ($script:Jobs.Count -and -not $script:QuitArmed) { $script:QuitArmed = $true; Set-Status 'Downloads are running. Press q again to pause them and quit.' 'Yellow' }
        else { $script:ExitRequested = $true }
        return
    }
    $script:QuitArmed = $false
    if ($ch -eq '/') { Clear-Host; $script:Filter = Read-Value 'Filter (blank to clear)'; $script:Sel = 0; return }
    if ($ch -eq '?') { Set-Status 'Keys: 1-6 or Tab switch views, arrows select, Esc clears filter. p pause, x stop, r resume.' 'Red'; return }
    $view = $script:CurrentView
    if ($view -eq 'Settings') {
        if ($ch -in 'm','f','l','t','n','z','c','r','v','e','x','y') { Clear-Host; Edit-Config $ch; return }
        $map = @{ d='1'; b='2'; k='3'; u='4'; i='5'; g='6' }
        if ($map.ContainsKey($ch)) { Clear-Host; Handle-SettingsKey -Key $map[$ch]; $script:NeedClear = $true }
        elseif ($ch -eq 'o') { Open-DownloadFolder }
    }
    elseif ($view -eq 'History') {
        $item = Get-SelectedItem
        if ($ch -eq 'm' -and $item) { $item | Add-Member -NotePropertyName Watched -NotePropertyValue (-not $item.Watched) -Force; Save-History }
        if ($KeyInfo.Key -eq [ConsoleKey]::Enter -and $item) {
            if ($item.File -and (Test-Path -LiteralPath $item.File)) {
                $item | Add-Member -NotePropertyName Watched -NotePropertyValue $true -Force; Save-History
                Start-Process explorer.exe -ArgumentList ('/select,"' + $item.File + '"') }
            else { Set-Status 'That file is no longer there.' 'Yellow' }
        }
        if ($ch -eq 'o') { Open-DownloadFolder }
        elseif ($ch -eq 'c') { $script:History.Clear(); Save-History; Set-Status 'History cleared.' }
    }
    elseif ($view -eq 'Logs') {
        if ($ch -eq 'o' -and (Test-Path -LiteralPath $script:CurrentLog)) { Start-Process notepad.exe -ArgumentList (Quote-ProcessArgument $script:CurrentLog) }
    }
    elseif ($view -ne 'Network') {
        if ($ch -eq 'a') { Clear-Host; Write-Banner; Add-DownloadToQueue; $script:NeedClear = $true; return }
        if ($ch -in 'f','b','w') {
            Clear-Host; Write-Banner
            if ($ch -eq 'f') { Search-YouTube } elseif ($ch -eq 'b') { Add-Batch } else { Watch-Playlists }
            $script:NeedClear = $true; return
        }
        if ($view -eq 'Queue' -and $ch -eq 't') { Clear-Host; Set-Schedule; $script:NeedClear = $true; return }
        if ($ch -eq 'h') { Suspend-All; return }
        if ($view -eq 'Queue' -and $ch -eq 'e') { Restart-Failed; return }
        $task = Get-SelectedItem
        if ($view -eq 'Transfers') {
            if ($task -and $ch -in 'p','x') {
                $job = $script:Jobs | Where-Object { $_.Task -eq $task } | Select-Object -First 1
                Stop-Transfer -Job $job -Status $(if ($ch -eq 'p') { 'Paused' } else { 'Stopped' })
            }
        }
        elseif ($view -eq 'Queue') {
            if ($task -and ($ch -eq 'r' -or $KeyInfo.Key -eq [ConsoleKey]::Enter)) { Start-Transfer $task }
            elseif ($ch -eq 's') { foreach ($t in @(Get-ViewItems)) { Start-Transfer $t } }
            elseif ($ch -eq 'x' -and $task) { $script:Queue.Remove($task); Save-Queue; Set-Status 'Removed from queue.' }
        }
    }
}

