function Seg {
    param([string]$T, [string]$F = 'Gray', [string]$B = '')
    [pscustomobject]@{ T = $T; F = $F; B = $B }
}

function Get-ThemeColor {
    param([double]$P)
    $main = [int](150 + 105 * $P); $mid = [int](115 * $P); $low = [int](20 + 70 * $P)
    switch ($script:Config.Theme) {
        'blue' { return @($low, $mid, $main) }
        'green' { return @($mid, $main, $low) }
        default { return @($main, $mid, $low) }
    }
}

function Get-Gradient {
    param([string]$Text, [int]$X, [int]$Width, [bool]$Back)
    $esc = [string][char]27
    $sb = New-Object System.Text.StringBuilder
    if ($Back) { [void]$sb.Append($esc + '[97m') }
    $layer = if ($Back) { 48 } else { 38 }
    for ($i = 0; $i -lt $Text.Length; $i++) {
        $p = ($X + $i) / [Math]::Max(1, $Width - 1)
        $rgb = Get-ThemeColor $p; $r = $rgb[0]; $g = $rgb[1]; $b = $rgb[2]
        $glyph = [string]$Text[$i]
        if ([char]::IsHighSurrogate($Text[$i]) -and $i + 1 -lt $Text.Length) { $glyph += $Text[$i + 1]; $i++ }
        [void]$sb.Append("$esc[$layer;2;$r;$g;${b}m" + $glyph)
    }
    [void]$sb.Append($esc + '[0m')
    return $sb.ToString()
}

function Write-Banner {
    Write-Host ''
    foreach ($line in $script:Banner) { [Console]::WriteLine((Get-Gradient -Text $line -X 0 -Width $line.Length -Back $false)) }
    Write-Host '  Press Enter on an empty line to cancel.' -ForegroundColor DarkGray
    Write-Host ''
}

function Write-Row {
    param([int]$Y, [object[]]$Segs, [int]$Width)
    $sig = ($Segs | ForEach-Object { $_.T + '|' + $_.F + '|' + $_.B }) -join '~'
    $py = $Y + $script:Off
    if ($script:RowCache[$py] -eq $sig) { return }
    $script:RowCache[$py] = $sig
    try {
        [Console]::SetCursorPosition(0, $py)
        $left = $Width
        foreach ($s in $Segs) {
            if ($left -le 0) { break }
            $t = $s.T
            if ($t.Length -gt $left) { $t = $t.Substring(0, $left) }
            [Console]::ResetColor()
            if ($s.F -eq 'Bar') {
                $esc = [string][char]27; $info = ([string]$s.B).Split(':'); $span = [Math]::Max(1, [int]$info[0] - 1)
                $glow = [int]$info[1] % ([int]$info[0] + 8)
                for ($c = 0; $c -lt $t.Length; $c++) {
                    $q = $c / $span
                    $rgb = Get-ThemeColor (0.3 + 0.7 * $q)
                    if ([Math]::Abs($c - $glow) -le 1) { $rgb = @(255, 225, 225) }
                    [Console]::Write("$esc[1;38;2;$($rgb[0]);$($rgb[1]);$($rgb[2])m" + $t[$c])
                }
                [Console]::Write("$esc[0m")
                $left -= $t.Length
                continue
            }
            if ($s.F -in 'Red','DarkRed' -or $s.B -eq 'DarkRed') {
                [Console]::Write((Get-Gradient -Text $t -X ($Width - $left) -Width $Width -Back ($s.B -eq 'DarkRed')))
                $left -= $t.Length
                continue
            }
            [Console]::ForegroundColor = [ConsoleColor]$s.F
            if ($s.B) { [Console]::BackgroundColor = [ConsoleColor]$s.B }
            [Console]::Write($t)
            $left -= $t.Length
        }
        [Console]::ResetColor()
        if ($left -gt 0) { [Console]::Write(' ' * $left) }
    } catch { $script:NeedClear = $true }
}

function Fit {
    param([string]$T, [int]$N)
    if ($N -lt 1) { return '' }
    if ($T.Length -gt $N) { return $T.Substring(0, [Math]::Max(0, $N - 1)) + [string][char]0x2026 }
    return $T.PadRight($N)
}

function Get-EmptyRow {
    param([int]$Y, [int]$W, [int]$Mid, [string[]]$Text)
    $art = @('  ||  ', '  ||  ', '\ || /', ' \  / ', '  \/  ', '[____]')
    $bob = [int]([Math]::Floor([Environment]::TickCount / 400) % 2)
    $i = $Y - ($Mid - 4) - $(if ($Y -lt $Mid + 2) { $bob } else { 0 })
    $t = ''; $color = 'DarkGray'
    if ($i -ge 0 -and $i -lt $art.Count) { $t = $art[$i]; $color = 'Red' }
    elseif ($i -ge 7 -and $i - 7 -lt $Text.Count) { $t = $Text[$i - 7]; $color = if ($i -eq 7) { 'White' } else { 'Gray' } }
    $pad = ' ' * [Math]::Max(0, [int](($W - $t.Length) / 2))
    return @(Seg ($pad + $t) $color)
}

function Get-ViewItems {
    $all = switch ($script:CurrentView) {
        'Transfers' { @($script:Jobs | ForEach-Object { $_.Task }) }
        'Queue' { @($script:Queue | Where-Object { $_.Status -ne 'Downloading' }) }
        'History' { @($script:History) }
        'Logs' { @($script:LiveLines) }
        default { @() }
    }
    if ($script:Filter) { $all = @($all | Where-Object { (([string]$_.Title) + ' ' + ([string]$_.Url) + ' ' + ([string]$_)).IndexOf($script:Filter, [StringComparison]::OrdinalIgnoreCase) -ge 0 }) }
    return @($all)
}

function Get-Body {
    param([int]$W, [int]$H)
    $rows = New-Object System.Collections.ArrayList
    $mid = [int]($H / 2) - 2
    $empty = $null
    $script:ListFirst = 0; $script:ListEnd = 0
    $items = @(Get-ViewItems)
    $script:Sel = [Math]::Max(0, [Math]::Min($script:Sel, $items.Count - 1))
    switch ($script:CurrentView) {
        'Transfers' {
            if ($items.Count -eq 0) { $empty = @('Let''s download something!', ' ', '1.  Copy a YouTube link      ', '2.  Press A                  ', '3.  Press Enter for video    ', ' ', 'No link? Press F to search.') }
            else {
                $barW = [Math]::Max(10, $W - 12)
                $page = [Math]::Max(1, [int][Math]::Floor($H / 4))
                $first = [Math]::Max(0, $script:Sel - $page + 1)
                $script:ListFirst = $first; $script:ListEnd = [Math]::Min($items.Count, $first + $page)
                for ($i = $first; $i -lt $script:ListEnd; $i++) {
                    $t = $items[$i]
                    $fill = [int][Math]::Floor($t.Progress / 100 * $barW)
                    $on = $i -eq $script:Sel
                    $edge = if ($on) { [string][char]0x258C } else { [string][char]0x2502 }
                    $color = if ($on) { 'Red' } else { 'DarkGray' }
                    $frame = [int]([Math]::Floor([Math]::Abs([Environment]::TickCount) / 150))
                    $stage = [string]'|/-\'[$frame % 4] + ' ' + $(if ($t.Stage) { $t.Stage } else { 'Downloading' })
                    [void]$rows.Add(@((Seg (' ' + $edge + ' ') $color), (Seg (Fit ([string]$t.Title) ($W - 4)) 'White')))
                    [void]$rows.Add(@((Seg (' ' + $edge + ' ') $color), (Seg ([string][char]0x2588 * $fill) 'Bar' ([string]$barW + ':' + $frame)), (Seg ([string][char]0x2591 * ($barW - $fill)) 'DarkGray'), (Seg (' {0,3:N0}%' -f [Math]::Floor($t.Progress)) 'White')))
                    $done = '-'
                    if ([string]$t.Size -match '^([\d.]+)([KMG]?i?B)$') { $done = '{0:N2}{1}' -f ([double]$Matches[1] * $t.Progress / 100), $Matches[2] }
                    $taken = if ($t.Started) { [DateTime]::Now - [DateTime]$t.Started } else { [TimeSpan]::Zero }
                    $clock = '{0:00}:{1:00}:{2:00}' -f [Math]::Floor($taken.TotalHours), $taken.Minutes, $taken.Seconds
                    [void]$rows.Add(@((Seg (' ' + $edge + ' ') $color), (Seg ($stage + '  ') 'Red'), (Seg ($done + ' / ' + $t.Size) 'White'), (Seg ('  ' + $t.Speed) 'White'), (Seg '  taken ' 'DarkGray'), (Seg $clock 'White'), (Seg '  left ' 'DarkGray'), (Seg ([string]$t.ETA) 'White')))
                    [void]$rows.Add(@((Seg '')))
                }
            }
        }
        { $_ -in 'Queue','History' } {
            if ($items.Count -eq 0) { $empty = if ($_ -eq 'Queue') { @('No unfinished tasks.', 'a add url to download') } else { @('No history yet.', '1 go to transfers') } }
            else {
                $nameW = [Math]::Max(10, $W - 30)
                [void]$rows.Add(@((Seg (Fit ('    ' + (Fit 'Name' $nameW) + ' ' + (Fit 'Format' 14) + ' Status') $W) 'DarkGray')))
                $page = [Math]::Max(1, $H - 7)
                $first = [Math]::Max(0, $script:Sel - $page + 1)
                $script:ListFirst = $first; $script:ListEnd = [Math]::Min($items.Count, $first + $page)
                for ($i = $first; $i -lt [Math]::Min($items.Count, $first + $page); $i++) {
                    $x = $items[$i]
                    $seen = if ($x.Watched) { ' (watched)' } else { '' }
                    $fmt = if ($x.FormatName) { $x.FormatName } else { $x.Format }
                    if ($_ -eq 'History') { $fmt = $x.Format }
                    $mark = switch ($x.Status) { 'Completed' { [string][char]0x2713 } 'Failed' { 'x' } 'Paused' { '=' } 'Pending' { [string][char]0x00B7 } default { '-' } }
                    $line = Fit (' ' + $mark + '  ' + (Fit ([string]$x.Title) $nameW) + ' ' + (Fit ([string]$fmt) 14) + ' ' + $x.Status + $seen) $W
                    if ($i -eq $script:Sel) { [void]$rows.Add(@((Seg $line 'Black' 'White'))) } else { [void]$rows.Add(@((Seg $line 'Gray'))) }
                }
                while ($rows.Count -lt $H - 5) { [void]$rows.Add(@((Seg ''))) }
                $x = $items[$script:Sel]
                [void]$rows.Add(@((Seg ('-- Details ' + ('-' * [Math]::Max(0, $W - 11))) 'Red')))
                [void]$rows.Add(@((Seg (Fit (' ' + $x.Title) $W) 'White')))
                [void]$rows.Add(@((Seg (Fit (' ' + $x.Url) $W) 'DarkGray')))
                $c = if ($x.Status -eq 'Failed') { 'Red' } elseif ($x.Status -eq 'Completed') { 'Green' } else { 'Yellow' }
                [void]$rows.Add(@((Seg ' Result ' 'DarkGray'), (Seg ([string]$x.Status) $c), (Seg '   Finished ' 'DarkGray'), (Seg ([string]$x.Finished))))
            }
        }
        'Logs' {
            if ($items.Count -eq 0) { $empty = @('No log output yet.', 'o open log file') }
            else { foreach ($l in @($items | Select-Object -Last $H)) { [void]$rows.Add(@((Seg (Fit (' ' + $l) $W)))) } }
        }
        'Network' {
            [void]$rows.Add(@((Seg ' Throughput' 'White')))
            $peak = 1.0; foreach ($v in $script:Speeds) { if ($v -gt $peak) { $peak = $v } }
            $levels = @($script:Speeds | Select-Object -Last ($W - 2))
            for ($r = 3; $r -ge 0; $r--) {
                $g = ''; foreach ($v in $levels) { $g += if ($v / $peak * 4 -gt $r) { [string][char]0x2588 } else { ' ' } }
                [void]$rows.Add(@((Seg (' ' + $g) 'Red')))
            }
            [void]$rows.Add(@((Seg (' peak {0:N2} MiB/s' -f $(if ($script:Speeds.Count) { $peak } else { 0 })) 'DarkRed')))
            $u = Get-Usage
            $today = [long]$u[(Get-Date -Format 'yyyy-MM-dd')]
            $month = 0L; foreach ($k in $u.Keys) { if ($k.StartsWith((Get-Date -Format 'yyyy-MM'))) { $month += $u[$k] } }
            [void]$rows.Add(@((Seg (' Downloaded today {0:N0} MB    this month {1:N0} MB' -f ($today / 1MB), ($month / 1MB)) 'White')))
            [void]$rows.Add(@((Seg ('-- Tools ' + ('-' * [Math]::Max(0, $W - 9))) 'Red')))
            foreach ($pair in @(@('yt-dlp', $script:YtDlpPath), @('FFmpeg', $script:FFmpegPath), @('Deno', $script:DenoPath))) {
                $val = if ($pair[1]) { $pair[1] } else { 'not found' }
                [void]$rows.Add(@((Seg (' ' + $pair[0].PadRight(9)) 'DarkGray'), (Seg (Fit $val ($W - 10)))))
            }
        }
        'Settings' {
            $lines = @(('d  Download folder   ' + $script:SaveDir), ('b  Browser cookies   ' + $script:CookieBrowser), ('k  Skip downloaded   ' + $(if ($script:SkipArchive) { 'on' } else { 'off' })), 'u  Update yt-dlp', 'i  Install / repair tools', 'g  Diagnostics', 'o  Open download folder', ('m  Downloads at once   ' + $script:Config.ParallelDownloads), ('f  Connections each    ' + $script:Config.Fragments), ('l  Speed limit         ' + $(if ($script:Config.SpeedLimit) { $script:Config.SpeedLimit } else { 'none' })), ('t  Auto-retry          ' + $script:Config.AutoRetry), ('n  Finish sound        ' + $script:Config.Sound), ('c  Theme               ' + $script:Config.Theme), 'r  Reset to default settings', ('v  Watch clipboard     ' + $script:Config.ClipWatch), ('e  Smart folders       ' + $script:Config.SmartFolders), ('x  Lecture quality cap ' + $(if ($script:Config.ListMax) { [string]$script:Config.ListMax + 'p' } else { 'none' })), ('y  Daily data warning  ' + $(if ($script:Config.DailyLimitMB) { [string]$script:Config.DailyLimitMB + ' MB' } else { 'off' })))
            foreach ($l in $lines) { [void]$rows.Add(@((Seg (Fit (' ' + $l) $W)))) }
        }
    }
    if ($empty) {
        for ($y = 0; $y -lt $H; $y++) { [void]$rows.Add(@(Get-EmptyRow -Y $y -W $W -Mid $mid -Text $empty)) }
    }
    return ,$rows
}

function Draw-CurrentView {
    $w = [Math]::Max(72, [Console]::WindowWidth - 1)
    $hgt = [Math]::Max(20, [Console]::WindowHeight)
    $size = "$w x $hgt"
    if ($script:NeedClear -or $size -ne $script:LastSize) { Clear-Host; $script:RowCache = @{}; $script:NeedClear = $false; $script:LastSize = $size }
    try { [Console]::CursorVisible = $false } catch { }

    $script:Off = 0
    if ($hgt -ge 32) {
        for ($i = 0; $i -lt $script:Banner.Count; $i++) {
            $note = switch ($i) { 2 { ('   Video and playlist downloader  v' + $script:Version) } 3 { '   ' + $script:SaveDir } default { '' } }
            Write-Row $i @((Seg $script:Banner[$i] 'Red'), (Seg $note 'DarkGray')) $w
        }
        $script:Off = 7
        $hgt -= 7
    }

    $labels = @('Downloads','Waiting','Finished','Activity','Speed','Settings')
    # Flat app-style icons (needs a Nerd Font). Each is 2 cells wide.
    $icons = @(0xF019, 0xF017, 0xF00C, 0xF15C, 0xF0E4, 0xF013 | ForEach-Object { [string][char]$_ + ' ' })
    $sideW = 16
    $inner = $w - $sideW - 1
    $script:Hits = @()
    Write-Row 0 @((Seg ((' ' + [char]0x25BA + ' YT DOWNLOADER    Videos saved to: ' + $script:SaveDir).PadRight($w)) 'White' 'DarkRed')) $w

    $count = @(Get-ViewItems).Count
    $title = '  ' + $labels[$script:Views.IndexOf($script:CurrentView)].ToUpper()
    if ($script:CurrentView -in 'Transfers','Queue','History') { $title += '  (' + $count + ')' }
    if ($script:DoneCount -and $script:CurrentView -in 'Transfers','Queue') { $title += '   ' + $script:DoneCount + ' of ' + ($script:DoneCount + $script:Queue.Count) + ' done' }
    if ($script:Filter) { $title += '   filter: ' + $script:Filter }
    Write-Row 1 @((Seg (([string][char]0x2500 * $sideW) + [char]0x252C) 'DarkRed'), (Seg $title 'White')) $w

    $bodyH = $hgt - 4
    if ($script:Wipe) { for ($y = 0; $y -lt $bodyH; $y++) { Write-Row ($y + 2) @((Seg '')) $w } }
    $body = Get-Body -W $inner -H $bodyH
    if ($script:CurrentView -eq 'Settings') {
        $n = 0; foreach ($key in 'd','b','k','u','i','g','o','m','f','l','t','n','c','r','v','e','x','y') { Add-Hit -Y (2 + $n) -X1 ($sideW + 1) -Len $inner -Name $key; $n++ }
    }
    for ($y = 0; $y -lt $bodyH; $y++) {
        $name = ''; if ($y % 2 -eq 1 -and $y -le 11) { $v = [int](($y - 1) / 2); $name = (' ' + ($v + 1) + ' ' + $icons[$v] + ' ' + $labels[$v]).PadRight($sideW - 1) }
        if ($name) {
            Add-Hit -Y ($y + 2) -X1 0 -Len $sideW -Name ([string]($v + 1))
            $segs = if ($script:Views[$v] -eq $script:CurrentView) { @((Seg ([string][char]0x258C) 'Red'), (Seg $name 'White' 'DarkRed')) } else { @((Seg ' '), (Seg $name 'Gray')) }
        } else { $segs = @((Seg (' ' * $sideW))) }
        $segs += Seg ([string][char]0x2502) 'DarkRed'
        $len = 0
        if ($y -lt $body.Count) { foreach ($s in $body[$y]) { if ($len -lt $inner) { $t = $s.T; if ($len + $t.Length -gt $inner) { $t = $t.Substring(0, $inner - $len) }; $segs += Seg $t $s.F $s.B; $len += $t.Length } } }
        Write-Row ($y + 2) $segs $w
        if ($script:Wipe -and $y % 4 -eq 3) { Start-Sleep -Milliseconds 8 }
    }
    Write-Row ($hgt - 2) @((Seg (' ' + [char]0x25CF + ' ' + $script:StatusMessage) $script:StatusColor)) $w

    $keys = switch ($script:CurrentView) {
        'Transfers' { 'A Add link,F Search,B Many links,W Follow list,P Pause,H Pause all,X Stop' }
        'Queue' { 'R Resume,S Resume all,E Try again,T Start later,X Remove,A Add link' }
        'History' { 'M Mark watched,O Open folder,C Clear list,/ Find' }
        'Logs' { 'O Open log,/ Find' }
        'Settings' { 'd b k u i g o,Tab Next screen' }
        default { 'A Add link,Tab Next screen' }
    }
    $foot = @()
    $x = 0
    foreach ($k in ($keys + ',? Help,Q Quit').Split(',')) {
        if ($k -like 'd b k*') { $t = ' click a setting  '; $foot += Seg $t 'DarkGray'; $x += $t.Length; continue }
        $p = $k.Split(' ', 2)
        $a = ' ' + $p[0] + ' '; $b = $p[1] + '  '
        Add-Hit -Y ($hgt - 1) -X1 $x -Len ($a.Length + $b.Length + 1) -Name $p[0]
        $foot += Seg $a 'White' 'DarkRed'; $foot += Seg (' ' + $b) 'DarkGray'
        $x += $a.Length + $b.Length + 1
    }
    Write-Row ($hgt - 1) $foot $w
    $script:Wipe = $false
}

# Spinner while yt-dlp is busy.
function Wait-WithSpinner {
    param($Process)
    $i = 0
    while (-not $Process.HasExited) {
        Write-Host ("`r  " + '|/-\'[$i++ % 4] + ' Working... ') -NoNewline -ForegroundColor Red
        Start-Sleep -Milliseconds 90
    }
    Write-Host ("`r" + (' ' * 20) + "`r") -NoNewline
    $Process.WaitForExit()
}

# Startup animation, about 2 seconds. Press any key to skip.
function Show-Intro {
    try {
        Clear-Host
        [Console]::CursorVisible = $false
        $width = $script:Banner[0].Length
        $left = ' ' * [Math]::Max(0, [int](([Console]::WindowWidth - $width) / 2))
        $top = [Math]::Max(1, [int](([Console]::WindowHeight - 10) / 2))
        # The logo sweeps in from the left.
        for ($n = 3; $n -le $width + 2; $n += 3) {
            if ([Console]::KeyAvailable) { break }
            $take = [Math]::Min($n, $width)
            for ($i = 0; $i -lt $script:Banner.Count; $i++) {
                [Console]::SetCursorPosition(0, $top + $i)
                [Console]::Write($left + (Get-Gradient -Text $script:Banner[$i].Substring(0, $take) -X 0 -Width $width -Back $false))
            }
            Start-Sleep -Milliseconds 8
        }
        # Then a loading bar fills underneath.
        for ($n = 0; $n -le $width - 4; $n += 2) {
            if ([Console]::KeyAvailable) { break }
            [Console]::SetCursorPosition(0, $top + 7)
            $bar = [string][char]0x2501 * $n
            [Console]::Write($left + '  ' + (Get-Gradient -Text $bar -X 0 -Width ($width - 4) -Back $false) + ([string][char]0x2500 * ($width - 4 - $n)))
            Start-Sleep -Milliseconds 10
        }
        while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) }
    } catch { Write-LogLine ('Intro skipped: ' + $_.Exception.Message) }
    $script:NeedClear = $true
}
