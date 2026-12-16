#requires -Version 5.1
# Worker entry point: the quiet update check (at start, every 3 hours while the app is open, and Check now).
# Read-only: the tools only list. Writes Logs\Checks\Updates.json, and AppVersion.json for the app itself.
[CmdletBinding()]param([ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })][string]$WingetPath)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Winget.ps1"
. "$PSScriptRoot\DevCaches.ps1"
. "$PSScriptRoot\Packages.ps1"
. "$PSScriptRoot\PackageActions.ps1"
. "$PSScriptRoot\Updates.ps1"
. "$PSScriptRoot\AppUpdate.ps1"
$a = Update-AppVersionCache
Write-Host $(if ($a.Error) { "PC Control Center itself could not be checked: $($a.Error)" } else { "PC Control Center: newest version is $($a.Latest), this is $script:PccVersion." })
$r = Get-AllUpdates -WingetPath $WingetPath -Progress { param($m) Write-Host ("{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }
Write-CheckCache 'Updates' $r.Rows @{ Problems = @($r.Problems) }
foreach ($p in $r.Problems) { Write-Host "Could not check: $p" }
Write-Host ("Done: {0} update(s) found. Nothing was changed." -f @($r.Rows | Where-Object { $_.Selectable }).Count)
