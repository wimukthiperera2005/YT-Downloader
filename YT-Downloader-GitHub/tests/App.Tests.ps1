# Run in the app folder with:  Invoke-Pester .\tests   (Pester 3.4, included with Windows)
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'modules\Downloads.ps1')
function Write-LogLine { param($Line) }

Describe 'Get-PlainError' {
    It 'explains a private video' { Get-PlainError 'ERROR: Private video' | Should Be 'This video is private.' }
    It 'keeps an unknown message' { Get-PlainError 'ERROR: odd thing' | Should Be 'odd thing' }
}
Describe 'Quote-ProcessArgument' {
    It 'leaves simple text alone' { Quote-ProcessArgument 'abc' | Should Be 'abc' }
    It 'quotes spaces' { Quote-ProcessArgument 'a b' | Should Be '"a b"' }
}
Describe 'Parse-DownloadLine' {
    It 'reads percent, size and ETA' {
        $t = [pscustomobject]@{ Id = 1; Progress = 0; Size = '-'; Speed = '-'; ETA = '-'; Title = '' }
        Parse-DownloadLine -Line '[download]  48.4% of 3.21MiB at 318.14KiB/s ETA 00:06' -Task $t
        $t.Progress | Should Be 48.4
        $t.Size | Should Be '3.21MiB'
        $t.ETA | Should Be '00:06'
    }
}
