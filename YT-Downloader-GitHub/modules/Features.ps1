function Get-YtLines {
    param([string[]]$YtArgs)
    $all = @('--ignore-config','--no-warnings','--encoding','utf-8') + $YtArgs
    if ($script:CookieBrowser -ne 'none') { $all = @('--cookies-from-browser', $script:CookieBrowser) + $all }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:YtDlpPath
    $psi.Arguments = (($all | ForEach-Object { Quote-ProcessArgument $_ }) -join ' ')
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($psi)
    $out = $p.StandardOutput.ReadToEndAsync(); $err = $p.StandardError.ReadToEndAsync(); Wait-WithSpinner $p
    if ($err.Result) { Write-LogLine $err.Result.Trim() }
    return @($out.Result -split "`r?`n" | Where-Object { $_ })
}

# Quality is always the best available; kept so saved watch lists still load.
function Read-Height { return 0 }

function Search-YouTube {
    $q = Clean-Value (Read-Value 'Search YouTube for')
    if (-not $q) { return }
    $found = @(Get-YtLines @('--flat-playlist','--print','%(id)s|%(duration_string)s|%(channel)s|%(title)s', "ytsearch8:$q"))
    for ($i = 0; $i -lt $found.Count; $i++) {
        $f = $found[$i] -split '\|', 4
        Write-Host ('  [{0}] {1}  ({2}, {3})' -f ($i + 1), $f[3], $f[1], $f[2])
    }
    $n = 0
    if ([int]::TryParse((Read-Value 'Number to download (Enter cancels)'), [ref]$n) -and $n -ge 1 -and $n -le $found.Count) {
        $script:Preset = 'https://www.youtube.com/watch?v=' + ($found[$n - 1] -split '\|')[0]
        Add-DownloadToQueue
    }
}

function Add-Batch {
    $file = Clean-Value (Read-Value 'Text file with one link per line (you can drag it here)')
    if (-not $file -or -not (Test-Path -LiteralPath $file -PathType Leaf)) { Set-Status 'File not found.' 'Yellow'; return }
    $links = @(Get-Content -LiteralPath $file | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^https?://' })
    $h = Read-Height
    foreach ($link in $links) { New-Task -Url $link -Height $h }
    Set-Status ('Added ' + $links.Count + ' links.')
}

function Get-VideoIds {
    param([string]$Url)
    return @(Get-YtLines @('--flat-playlist','--print','%(id)s', $Url))
}

function Watch-Playlists {
    $list = @()
    if (Test-Path -LiteralPath $script:WatchFile) { $saved = Get-Content -LiteralPath $script:WatchFile -Raw | ConvertFrom-Json; $list = @($saved | Where-Object { $_.Url }) }
    Write-Host ('  Watching ' + $list.Count + ' playlist(s). [A] add  [C] check for new videos  [R] remove all')
    $c = Read-Value 'Choice'
    if ($c -eq 'a') {
        $url = Clean-Value (Read-Value 'Playlist link (or channel /videos link)')
        if ($url -notmatch '^https?://') { return }
        $ids = @(Get-VideoIds $url)
        if (-not $ids.Count) { Set-Status 'Could not read that playlist.' 'Yellow'; return }
        $list += [pscustomobject]@{ Url = $url; Height = (Read-Height); Seen = $ids }
        Set-Status ('Watching. ' + $ids.Count + ' existing videos marked as seen.')
    } elseif ($c -eq 'c') {
        $count = 0
        foreach ($w in $list) {
            $new = @(Get-VideoIds $w.Url | Where-Object { $w.Seen -notcontains $_ })
            foreach ($id in $new) { New-Task -Url ('https://www.youtube.com/watch?v=' + $id) -Height $w.Height; $count++ }
            $w.Seen = @($w.Seen) + $new
        }
        Set-Status ('New videos added: ' + $count)
    } elseif ($c -eq 'r') { $list = @() } else { return }
    ConvertTo-Json -InputObject @($list) -Depth 4 | Set-Content -LiteralPath $script:WatchFile -Encoding UTF8
}

function Set-Schedule {
    $text = Read-Value 'Start paused downloads at (24-hour HH:mm)'
    $when = [DateTime]::MinValue
    if (-not [DateTime]::TryParseExact($text, 'HH:mm', $null, 'None', [ref]$when)) { Set-Status 'Use a time like 23:30.' 'Yellow'; return }
    if ($when -le [DateTime]::Now) { $when = $when.AddDays(1) }
    foreach ($t in @($script:Queue | Where-Object { $_.Status -in 'Paused','Stopped','Pending','Waiting' })) {
        $t.Status = 'Waiting'
        $t | Add-Member -NotePropertyName RetryAt -NotePropertyValue $when -Force
    }
    Save-Queue
    Set-Status ('Scheduled for ' + $when.ToString('ddd HH:mm') + '. Keep the app open and the PC awake.')
}

function Resume-Interrupted {
    $cut = @($script:Queue | Where-Object { $_.Interrupted -and $_.Status -eq 'Paused' })
    if (-not $cut.Count) { return }
    Clear-Host
    Write-Banner
    $yes = (Read-Value ('Continue ' + $cut.Count + ' unfinished download(s)? (y/N)')) -match '^y'
    foreach ($t in $cut) { $t.Interrupted = $false; if ($yes) { Start-Transfer $t } }
    Save-Queue
    $script:NeedClear = $true
}

# Offers a newly copied YouTube link; A then picks it up.
function Watch-Clipboard {
    if (-not $script:Config.ClipWatch) { return }
    try { $clip = ([string](Get-Clipboard -Raw)).Trim() } catch { return }
    if ($clip -eq $script:LastClip) { return }
    $first = $null -eq $script:LastClip
    $script:LastClip = $clip
    if (-not $first -and $clip -match '^https?://(www\.|m\.|music\.)?(youtube\.com|youtu\.be)/\S+$') {
        Set-Status 'YouTube link copied. Press A, then Enter, to download it.' 'Yellow'
        Draw-CurrentView
    }
}

function Get-Usage {
    $u = @{}
    if (Test-Path -LiteralPath $script:UsageFile) {
        try { (Get-Content -LiteralPath $script:UsageFile -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $u[$_.Name] = [long]$_.Value } } catch { }
    }
    return $u
}
function Add-Usage {
    param([string]$File)
    if (-not $File -or -not (Test-Path -LiteralPath $File)) { return }
    $u = Get-Usage; $day = Get-Date -Format 'yyyy-MM-dd'
    $u[$day] = [long]$u[$day] + (Get-Item -LiteralPath $File).Length
    $limit = [long]$script:Config.DailyLimitMB * 1MB
    if ($limit -gt 0 -and $u[$day] -ge $limit) { Set-Status ('Data warning: {0:N0} MB downloaded today.' -f ($u[$day] / 1MB)) 'Yellow' }
    $u | ConvertTo-Json | Set-Content -LiteralPath $script:UsageFile -Encoding UTF8
}

