#requires -Version 5.1
# Installs one missing requirement, after the user clicked Install in the start-up window (Dashboard.ps1).
# Progress goes to a text file that the window reads: STEP lines, then DONE or FAILED.
param([Parameter(Mandatory = $true)][ValidateSet('winget')][string]$Id, [Parameter(Mandatory = $true)][string]$LogFile)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Requirements.ps1"
$say = { param($t) [IO.File]::AppendAllText($LogFile, [string]$t + "`r`n", [Text.Encoding]::UTF8) }
try {
    Install-Winget | ForEach-Object { & $say $_ }
    & $say 'DONE'
} catch {
    & $say ('FAILED ' + ($_.Exception.Message -replace '\s+', ' '))
    exit 1
}
