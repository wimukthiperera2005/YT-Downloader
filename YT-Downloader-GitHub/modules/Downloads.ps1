function Quote-ProcessArgument {
    param([AllowEmptyString()][string]$Argument)
    if ($null -eq $Argument) { return '""' }
    if ($Argument.Length -eq 0) { return '""' }
    if ($Argument -notmatch '[\s"]') { return $Argument }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $slashes = 0
    foreach ($ch in $Argument.ToCharArray()) {
        if ($ch -eq '\') { $slashes++; continue }
        if ($ch -eq '"') {
            [void]$sb.Append(('\' * (2 * $slashes + 1)))
            [void]$sb.Append('"')
            $slashes = 0
            continue
        }
        if ($slashes -gt 0) { [void]$sb.Append(('\' * $slashes)); $slashes = 0 }
        [void]$sb.Append($ch)
    }
    if ($slashes -gt 0) { [void]$sb.Append(('\' * (2 * $slashes))) }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Get-PlaylistEntries {
    param([string]$Url)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:YtDlpPath
    $psi.Arguments = '--ignore-config --no-warnings --flat-playlist --print ' + (Quote-ProcessArgument '%(playlist_index)s|%(title)s|%(duration_string)s') + ' ' + (Quote-ProcessArgument $Url)
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = New-Object System.Diagnostics.Process; $p.StartInfo = $psi
    [void]$p.Start()
    $stdoutTask = $p.StandardOutput.ReadToEndAsync(); $stderrTask = $p.StandardError.ReadToEndAsync(); $p.WaitForExit()
    $stdout = $stdoutTask.Result; $stderr = $stderrTask.Result
    if ($p.ExitCode -ne 0) { if ($stderr) { Write-Host $stderr -ForegroundColor Red }; return @() }
    return @($stdout -split "`r?`n" | Where-Object { $_ -match '^\d+\|' })
}

function Get-Qualities {
    param([string]$Url, [string[]]$PickArgs)
    $a = @('--ignore-config','--no-warnings','--ignore-no-formats-error') + $PickArgs
    if ($script:CookieBrowser -ne 'none') { $a += @('--cookies-from-browser', $script:CookieBrowser) }
    $a += @('--print', '%(formats.:.{height,filesize,filesize_approx,vcodec})j', $Url)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:YtDlpPath
    $psi.Arguments = (($a | ForEach-Object { Quote-ProcessArgument ([string]$_) }) -join ' ')
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $out = $p.StandardOutput.ReadToEndAsync(); $err = $p.StandardError.ReadToEndAsync(); $p.WaitForExit()
    $found = @{}
    foreach ($line in ($out.Result -split "`r?`n")) {
        if (-not $line.StartsWith('[')) { continue }
        $formats = $line | ConvertFrom-Json
        $audio = 0.0
        foreach ($f in $formats) { if ($f.vcodec -eq 'none') { $audio = [Math]::Max($audio, [double]$(if ($f.filesize) { $f.filesize } else { $f.filesize_approx })) } }
        $best = @{}
        foreach ($f in $formats) {
            if (-not $f.height -or $f.vcodec -eq 'none') { continue }
            $size = [double]$(if ($f.filesize) { $f.filesize } else { $f.filesize_approx })
            $h = [int]$f.height
            if (-not $best.ContainsKey($h) -or $size -gt $best[$h]) { $best[$h] = $size }
        }
        foreach ($h in $best.Keys) {
            $total = if ($best[$h]) { $best[$h] + $audio } else { 0 }
            if (-not $found.ContainsKey($h) -or $total -gt $found[$h]) { $found[$h] = $total }
        }
    }
    if ($found.Count -eq 0 -and $err.Result) { Write-LogLine ('Quality check: ' + $err.Result.Trim()) }
    foreach ($h in ($found.Keys | Sort-Object -Descending)) { [pscustomobject]@{ Height = $h; Size = $found[$h] } }
}

function Add-DownloadToQueue {
    if (-not $script:YtDlpPath) { Set-Status 'yt-dlp is not installed. Use Settings > Install / repair.' 'Red'; return }
    $url = $script:Preset; $script:Preset = ''
    if (-not $url) {
    $clip = ''
    try { $clip = ([string](Get-Clipboard -Raw)).Trim() } catch { }
    if ($clip -notmatch '^https?://\S+$') { $clip = '' }
    $url = Clean-Value (Read-Value 'Link (Enter = copied)' $clip)
    }
    if (-not $url) { return }
    if ($url -notmatch '^https?://') { Set-Status 'Enter a complete http:// or https:// URL.' 'Yellow'; return }

    $playlistArgs = @()
    $isPlaylist = $false
    $range = ''
    if ($url -match '(?i)(?:\?|&)list=') {
        Write-Host ''
        Write-Host '  ◆ PLAYLIST LINK DETECTED' -ForegroundColor Red
        Write-Host '  [1] Download only the linked video (ignore playlist)'
        Write-Host '  [2] Download entire playlist'
        Write-Host '  [3] Select specific videos'
        $pChoice = Read-Value 'Choose [1/2/3]' '1'
        switch ($pChoice) {
            '1' {
                if ($url -notmatch '(?i)(?:youtube\.com/watch\?[^#]*v=|youtu\.be/|youtube\.com/shorts/|music\.youtube\.com/watch\?[^#]*v=)') { Set-Status 'This playlist URL does not include a recognizable video ID.' 'Yellow'; return }
                $playlistArgs += '--no-playlist'
            }
            '2' { $isPlaylist = $true; $playlistArgs += '--yes-playlist' }
            '3' {
                $isPlaylist = $true
                Write-Host 'Fetching playlist entries...' -ForegroundColor Red
                $entries = @(Get-PlaylistEntries -Url $url)
                if ($entries.Count -eq 0) { Set-Status 'Could not read playlist entries. Check the URL or yt-dlp version.' 'Red'; return }
                Write-Host ''
                foreach ($entry in $entries) {
                    $parts = $entry -split '\|', 3
                    $dur = if ($parts.Count -gt 2) { $parts[2] } else { '-' }
                    Write-Host ('  [{0}] {1}  ({2})' -f $parts[0], $parts[1], $dur) -ForegroundColor Gray
                }
                $range = Clean-Value (Read-Value 'Video numbers (example 1,3,5 or 2-8)')
                if ($range -notmatch '^[0-9,\-:\s]+$') { Set-Status 'Invalid playlist selection.' 'Yellow'; return }
                $playlistArgs += @('--yes-playlist', '--playlist-items', $range)
            }
            default { return }
        }
    }

    Write-Host ''
    $choice = (Clean-Value (Read-Value 'Enter = best video, A = MP3, C = cancel')).ToUpperInvariant()
    $format = ''; $postArgs = @(); $kind = 'video'; $formatName = ''
    if ($choice -eq 'C') { return }
    elseif ($choice -eq 'A') {
        if (-not $script:FFmpegPath) { Set-Status 'MP3 needs FFmpeg. Install it in Settings.' 'Red'; return }
        $formatName = 'MP3 320k'; $kind = 'audio'
        $postArgs += @('-x','--audio-format','mp3','--audio-quality','320K','--embed-thumbnail','--embed-metadata')
    }
    elseif (-not $choice) {
        $formatName = 'Best MP4'
        if ($script:FFmpegPath) { $format = 'bv*+ba/b'; $postArgs += @('--merge-output-format','mp4') }
        else { $format = 'best[ext=mp4]/best' }
    }
    else { Set-Status 'Invalid choice.' 'Yellow'; return }

    if (-not $isPlaylist -and $script:FFmpegPath -and $choice -ne 'S') {
        $cut = (Read-Value 'Trim a section, e.g. 10:00-25:00 (Enter = whole video)').Trim()
        if ($cut -match '^[\d:]+-[\d:]+$') { $postArgs += @('--download-sections', "*$cut") }
        elseif ($cut) { Set-Status 'Trim format is 10:00-25:00.' 'Yellow'; return }
    }

    # One queue item per video, so a list downloads a few at a time.
    $entries = @([pscustomobject]@{ Args = @($playlistArgs); Title = $url })
    if ($isPlaylist) {
        Write-Host 'Reading the list...' -ForegroundColor Red
        $flat = @('--flat-playlist','--yes-playlist')
        if ($range) { $flat += @('--playlist-items', $range) }
        $flat += @('--print','%(playlist_index)s|%(id)s|%(title)s', $url)
        # Finished files already on disk (partial and separate-stream files do not count).
        $types = if ($kind -eq 'audio') { '.mp3', '.m4a' } else { '.mp4', '.mkv', '.webm' }
        $have = @(Get-ChildItem -LiteralPath $script:SaveDir -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $types -contains $_.Extension -and $_.Name -notmatch '\.(f\d+[\w-]*|temp)\.\w+$' } | ForEach-Object { $_.Name })
        $script:Skipped = 0
        $entries = @(foreach ($line in (Get-YtLines $flat)) {
            $part = $line -split '\|', 3
            $id = $part[1]
            if (@($have | Where-Object { $_.Contains("[$id]") -or $_.Contains("[$id ") }).Count) { $script:Skipped++; continue }
            if ($part[0] -match '^\d+$') { [pscustomobject]@{ Args = @('--yes-playlist','--playlist-items', $part[0]); Title = $part[0] + ' - ' + $part[2] } }
        })
        if (-not $entries.Count) {
            if ($script:Skipped) { Set-Status ('You already have all ' + $script:Skipped + ' videos.') } else { Set-Status 'Could not read that list. Open Logs.' 'Yellow' }
            return
        }
        if ($script:Skipped) { Set-Status ('Skipped ' + $script:Skipped + ' you already have.') }
    }
    if ($script:Queue.Count -eq 0) { $script:DoneCount = 0 }
    $id = 1
    if ($script:Queue.Count -gt 0) { $id = [int](($script:Queue | Measure-Object -Property Id -Maximum).Maximum) + 1 }
    foreach ($entry in $entries) {
        $task = [pscustomobject]@{
            Id = $id; Url = $url; FormatName = $formatName; Format = $format; Kind = $kind
            PlaylistArgs = @($entry.Args); PostArgs = @($postArgs); IsPlaylist = $isPlaylist
            Status = 'Pending'; Progress = 0; Speed = '-'; ETA = '-'; Title = $entry.Title
            Added = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Finished = ''; ExitCode = $null
        }
        [void]$script:Queue.Add($task)
        if ($script:Jobs.Count -lt $script:Config.ParallelDownloads) { Start-Transfer $task }
        Write-LogLine ('Queued #' + $id + ' ' + $formatName + ' ' + $url)
        $id++
    }
    Save-Queue
    $script:CurrentView = 'Transfers'; $script:Filter = ''
    $script:Sel = [Math]::Max(0, $script:Jobs.Count - 1)
}

function Build-DownloadArguments {
    param($Task)
    $argsList = @('--ignore-config','--encoding','utf-8','--no-simulate','--no-quiet','--progress','--print','after_move:SAVEDFILE:%(filepath)s','--newline','--continue','--no-overwrites','--windows-filenames','--retries','10','--fragment-retries','10','--file-access-retries','3','--extractor-retries','5','--concurrent-fragments',[string]$script:Config.Fragments,'--http-chunk-size','10M')
    if ($script:FFmpegPath) { $argsList += @('--ffmpeg-location',$script:FFmpegPath) }
    $argsList += @($Task.PlaylistArgs)
    $argsList += @($Task.PostArgs)
    # At the chosen resolution, take the highest-bitrate stream.
    if ($Task.Kind -eq 'video') { $argsList += @('-S', 'res,fps,br') }
    if ($script:Config.SpeedLimit) { $argsList += @('--limit-rate', $script:Config.SpeedLimit) }
    if ($script:CookieBrowser -ne 'none') { $argsList += @('--cookies-from-browser',$script:CookieBrowser) }
    if ($script:SkipArchive) {
        $archive = Join-Path $script:ArchiveDir ($Task.Kind + '-downloads.txt')
        $argsList += @('--download-archive',$archive)
    }
    if ($Task.Kind -eq 'video' -and $script:FFmpegPath -and $Task.FormatName -ne 'Subtitles only') { $argsList += @('--embed-metadata','--embed-thumbnail') }
    if ($Task.Format) { $argsList += @('-f',$Task.Format) }
    if ($Task.IsPlaylist) { $output = '%(playlist_title)s\%(playlist_index)03d - %(title)s [%(id)s].%(ext)s' }
    else { $output = '%(title)s [%(id)s].%(ext)s' }
    if ($Task.Kind -eq 'video') { $output = $output.Replace('[%(id)s]', '[%(id)s %(height)sp]') }
    if ($Task.PostArgs -contains '--download-sections') { $output = $output.Replace('.%(ext)s', ' (clip %(section_start)s-%(section_end)s).%(ext)s') }
    $dest = $script:SaveDir
    if ($script:Config.SmartFolders) {
        $dest = Join-Path $dest $(if ($Task.Kind -eq 'audio') { 'Music' } elseif ($Task.IsPlaylist) { 'Lectures' } else { 'Videos' })
    }
    $max = [int]$script:Config.ListMax
    if ($max -gt 0 -and $Task.IsPlaylist -and $Task.Kind -eq 'video' -and $script:FFmpegPath) {
        $at = [Array]::IndexOf($argsList, '-f')
        if ($at -ge 0) { $argsList[$at + 1] = "bv*[height<=$max]+ba/b[height<=$max]/bv*+ba/b" }
    }
    $argsList += @('-P',$dest,'-o',$output,$Task.Url)
    return $argsList
}

function Get-PlainError {
    param([string]$Line)
    if ($Line -match 'Private video') { return 'This video is private.' }
    if ($Line -match 'Sign in|confirm your age|members-only') { return 'Sign-in needed. Choose browser cookies in Settings.' }
    if ($Line -match 'Video unavailable|has been removed') { return 'This video is unavailable.' }
    if ($Line -match 'getaddrinfo|timed out|Connection|Unable to download|Network') { return 'Network problem. Check your internet.' }
    if ($Line -match 'No space left') { return 'The disk is full.' }
    if ($Line -match 'HTTP Error 429') { return 'YouTube is limiting requests. Wait a while.' }
    return ($Line -replace '^ERROR:\s*', '')
}

function New-Task {
    param([string]$Url, [int]$Height)
    $id = 1
    if ($script:Queue.Count) { $id = [int](($script:Queue | Measure-Object Id -Maximum).Maximum) + 1 }
    $format = 'best[ext=mp4]/best'; $post = @()
    if ($script:FFmpegPath) { $format = 'bv*+ba/b'; $post = @('--merge-output-format','mp4') }
    $task = [pscustomobject]@{ Id = $id; Url = $Url; FormatName = 'Best MP4'; Format = $format; Kind = 'video'
        PlaylistArgs = @('--no-playlist'); PostArgs = $post; IsPlaylist = $false; Status = 'Pending'; Progress = 0; Speed = '-'; ETA = '-'
        Title = $Url; Added = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Finished = ''; ExitCode = $null }
    [void]$script:Queue.Add($task)
    Start-Transfer $task
}

function Parse-DownloadLine {
    param([string]$Line, $Task)
    Write-LogLine ('#' + $Task.Id + ' ' + $Line)
    # Separate streams are named .fNNN: the first is the video, the second the audio.
    if ($Line -match '^\[download\]\s+(Destination:\s+.+\.f\d+[\w-]*\.\w+$|.+\.f\d+[\w-]*\.\w+ has already been downloaded)') {
        $Task.Parts++
        $Task.Stage = if ($Task.Parts -eq 1) { 'Video' } else { 'Audio' }
    }
    elseif ($Line -match '^\[Merger\]') { $Task.Stage = 'Merging' }
    elseif ($Line -match '^\[ExtractAudio\]') { $Task.Stage = 'Converting' }
    if ($Line.StartsWith('ERROR:')) { $Task | Add-Member -NotePropertyName Error -NotePropertyValue (Get-PlainError $Line) -Force }
    if ($Line.StartsWith('SAVEDFILE:')) { $Task | Add-Member -NotePropertyName File -NotePropertyValue $Line.Substring(10) -Force; return }
    if ($Line -match '^\[download\]\s+(\d+(?:\.\d+)?)%') {
        $Task.Progress = [Math]::Min(100, [double]$Matches[1])
        if ($Line -match '\bof\s+~?\s*([\d.]+[KMG]?i?B)') { $Task.Size = $Matches[1] }
        if ($Line -match '\bat\s+(.+?)(?:\s+ETA\s+(.+))?$') {
            $Task.Speed = $Matches[1].Trim()
            if ($Matches[2]) { $Task.ETA = ($Matches[2] -replace '\s*\(frag[^)]*\)', '').Trim() }
        }
    }
    elseif ($Line -match '^\[download\]\s+Destination:\s+(.+)$') { $Task.Title = [IO.Path]::GetFileName($Matches[1]) -replace '\.f\d+[\w-]*(?=\.\w+$)', '' }
    elseif ($Line -match '^\[(Merger|ExtractAudio)\]') { $Task.Speed = 'processing'; $Task.ETA = '-' }
}

function Test-Online {
    $client = New-Object System.Net.Sockets.TcpClient
    try { return ($client.ConnectAsync('www.youtube.com', 443).Wait(1500) -and $client.Connected) }
    catch { return $false }
    finally { $client.Close() }
}

function Suspend-All {
    foreach ($t in @($script:Queue)) { if ($t.Status -in 'Pending','Waiting') { $t.Status = 'Paused' } }
    foreach ($job in @($script:Jobs)) { Stop-Transfer -Job $job -Status 'Paused' }
    Save-Queue
    Set-Status 'Everything paused. Press s in Queue to resume.' 'Yellow'
}

function Restart-Failed {
    $failed = @($script:Queue | Where-Object { $_.Status -eq 'Failed' })
    foreach ($t in $failed) {
        $t | Add-Member -NotePropertyName Retried -NotePropertyValue $false -Force
        Start-Transfer $t
    }
    Set-Status ('Retrying ' + $failed.Count + ' failed.')
}

function Start-Transfer {
    param($Task)
    if (-not $script:YtDlpPath) { Set-Status 'yt-dlp is missing. Install it in Settings.' 'Red'; return }
    if (@($script:Jobs | Where-Object { $_.Task.Url -eq $Task.Url -and $_.Task.Kind -eq $Task.Kind -and ($_.Task.PlaylistArgs -join ' ') -eq ($Task.PlaylistArgs -join ' ') }).Count) { Set-Status 'That URL is already downloading.' 'Yellow'; return }
    if ($script:Jobs.Count -ge $script:Config.ParallelDownloads) {
        $Task.Status = 'Pending'; Save-Queue
        Set-Status ('#' + $Task.Id + ' will start when a slot is free.') 'Yellow'
        return
    }
    $Task | Add-Member -NotePropertyName Error -NotePropertyValue '' -Force
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:YtDlpPath
    $psi.Arguments = ((@(Build-DownloadArguments -Task $Task) | ForEach-Object { Quote-ProcessArgument ([string]$_) }) -join ' ')
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $Task | Add-Member -NotePropertyName File -NotePropertyValue '' -Force
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    try { [void]$p.Start() } catch { $Task.Status = 'Failed'; Set-Status ('Could not start: ' + $_.Exception.Message) 'Red'; return }
    $Task.Status = 'Downloading'; $Task.Speed = '-'; $Task.ETA = '-'
    $Task | Add-Member -NotePropertyName Size -NotePropertyValue '-' -Force
    $Task | Add-Member -NotePropertyName Stage -NotePropertyValue '' -Force
    $Task | Add-Member -NotePropertyName Started -NotePropertyValue ([DateTime]::Now) -Force
    $Task | Add-Member -NotePropertyName Parts -NotePropertyValue 0 -Force
    [void]$script:Jobs.Add([pscustomobject]@{ Task = $Task; Proc = $p; Out = $p.StandardOutput.ReadLineAsync(); Err = $p.StandardError.ReadLineAsync() })
    Set-Status ('Downloading #' + $Task.Id + '.')
    Save-Queue
}

function Stop-Transfer {
    param($Job, [string]$Status)
    try { & taskkill.exe /PID $Job.Proc.Id /T /F 2>$null | Out-Null } catch { try { $Job.Proc.Kill() } catch { } }
    $Job.Task.Status = $Status
    $Job.Proc.Dispose()
    $script:Jobs.Remove($Job)
    Set-Status ('#' + $Job.Task.Id + ' ' + $Status.ToLower() + '. Resume it from Queue.') 'Yellow'
    Save-Queue
}

function Update-Transfers {
    foreach ($job in @($script:Jobs)) {
        foreach ($stream in 'Out','Err') {
            $n = 0
            while ($job.$stream -and $job.$stream.IsCompleted -and $n -lt 50) {
                $line = $job.$stream.Result
                if ($null -eq $line) { $job.$stream = $null; break }
                Parse-DownloadLine -Line $line -Task $job.Task
                $reader = if ($stream -eq 'Out') { $job.Proc.StandardOutput } else { $job.Proc.StandardError }
                $job.$stream = $reader.ReadLineAsync()
                $n++
            }
        }
        if ($job.Out -or $job.Err -or -not $job.Proc.HasExited) { continue }
        $task = $job.Task
        $task.ExitCode = $job.Proc.ExitCode
        $job.Proc.Dispose()
        $script:Jobs.Remove($job)
        $saved = $task.FormatName -eq 'Subtitles only' -or ($task.File -and (Test-Path -LiteralPath $task.File))
        if ($task.ExitCode -eq 0 -and $saved) {
            $task.Status = 'Completed'; $task.Progress = 100
            $script:Queue.Remove($task)
            $script:OpenFolder = $true
            $script:DoneCount++
            Set-Status ('#' + $task.Id + ' saved: ' + $(if ($task.File) { $task.File } else { $script:SaveDir }))
            Add-Usage $task.File
        } else {
            $task.Status = 'Failed'
            $why = if ($task.Error) { $task.Error } else { 'No file was saved. Open Logs.' }
            if ($script:Config.AutoRetry -and $why -like 'Network*') {
                $task.Status = 'Waiting'
                $task | Add-Member -NotePropertyName Retried -NotePropertyValue $true -Force
                $task | Add-Member -NotePropertyName RetryAt -NotePropertyValue ([DateTime]::Now.AddSeconds(20)) -Force
                $why += ' Will resume when the internet is back.'
                $task | Add-Member -NotePropertyName Offline -NotePropertyValue $true -Force
            }
            Set-Status ('#' + $task.Id + ' ' + $why) 'Yellow'
        }
        Add-HistoryItem -Task $task -Status $task.Status -ExitCode $task.ExitCode
        Save-Queue
    }
    foreach ($t in @($script:Queue)) {
        if ($script:Jobs.Count -ge $script:Config.ParallelDownloads) { break }
        if ($t.Status -eq 'Waiting' -and $t.Offline -and [DateTime]::Now -ge $t.RetryAt) {
            if (-not (Test-Online)) { $t.RetryAt = [DateTime]::Now.AddSeconds(20); continue }
            $t.Offline = $false
        }
        if ($t.Status -eq 'Pending' -or ($t.Status -eq 'Waiting' -and [DateTime]::Now -ge $t.RetryAt)) { Start-Transfer $t }
    }
    if ($script:OpenFolder -and $script:Jobs.Count -eq 0) {
        $script:OpenFolder = $false
        if ($script:Config.Sound) { [System.Media.SystemSounds]::Asterisk.Play() }
        Open-DownloadFolder
    }
}

function Add-HistoryItem {
    param($Task, [string]$Status, [int]$ExitCode)
    $entry = [pscustomobject]@{
        Id = $Task.Id; Url = $Task.Url; Title = $Task.Title; Format = $Task.FormatName
        Status = $Status; File = [string]$Task.File; Finished = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); ExitCode = $ExitCode
    }
    $Task.Finished = $entry.Finished
    $script:History.Insert(0,$entry)
    while ($script:History.Count -gt 100) { $script:History.RemoveAt($script:History.Count - 1) }
    Save-History
}

