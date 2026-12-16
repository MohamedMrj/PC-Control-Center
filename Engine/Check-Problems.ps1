#requires -Version 5.1
# Worker entry point: the check of the Fix problems page. Read-only; writes only its own result (Logs\Checks).
[CmdletBinding()]param()
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ProblemSet.ps1"
Write-Host 'Looking for problems. Nothing is changed.'
$r = Invoke-ProblemScan (Get-ProblemCatalog) { param($area) Write-Host "Checking: $area" }
Write-CheckCache 'Problems' $r.Rows @{ Checks = $r.Checks }
$bad = @($r.Checks | Where-Object { $_.State -eq 'Could not check' }).Count
Write-Host ("Result: {0} problem(s) found with {1} checks; {2} could not be checked." -f @($r.Rows).Count, @($r.Checks).Count, $bad)
