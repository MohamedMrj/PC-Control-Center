#requires -Version 5.1
# Worker entry point: Apps -> Search. Read-only: runs "winget search" in the winget source, prints its text
# and saves the rows (exact ids) as SearchResults.json, so the result's Install button acts on an id,
# never on display text. ASCII-only on purpose.
[CmdletBinding()]param([Parameter(Mandatory)][string]$Query, [string]$ResultFolder, [string]$WingetPath)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Winget.ps1"
$r = Search-WingetPackages $Query $WingetPath
foreach ($l in @(Get-WingetCleanLines $r.Text)) { if ($l.Trim()) { Write-Host $l } }
$rows = @($r.Rows)
if ($r.Code -ne 0 -and -not $rows.Count) { throw (Get-WingetFailText $r.Code 'Search') }
if ($ResultFolder -and (Test-Path -LiteralPath $ResultFolder -PathType Container)) {
    Save-Json ([pscustomobject]@{ Query = $Query; Finished = (Get-Date).ToString('o'); Rows = $rows }) (Join-Path $ResultFolder 'SearchResults.json')
}
