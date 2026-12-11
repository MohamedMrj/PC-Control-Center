#requires -Version 5.1
# Worker entry point (1.13.1): before an install, ask winget whether the package is already on this PC.
# Read-only: runs "winget list --id <Id> --exact" and writes Installed.json (Installed, Name, Version, Available).
# ASCII-only on purpose.
[CmdletBinding()]param([Parameter(Mandatory)][string]$Id, [string]$ResultFolder, [string]$WingetPath)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Winget.ps1"
if (-not (Test-WingetId $Id)) { throw "Not a valid package ID: $Id" }
$info = Get-WingetInstalledInfo $Id $WingetPath
$o = if ($info) { [pscustomobject]@{ Id = $Id; Installed = $true; Name = $info.Name; Version = $info.Version; Available = $info.Available; Unknown = $info.Unknown } }
     else { [pscustomobject]@{ Id = $Id; Installed = $false; Name = ''; Version = ''; Available = ''; Unknown = $false } }
if ($info) { Write-Host ("{0} is already installed: {1} {2}{3}" -f $Id, $info.Name, $info.Version, $(if ($info.Available) { " (newer version available: $($info.Available))" } else { '' })) }
else { Write-Host "$Id is not installed according to winget." }
if ($ResultFolder -and (Test-Path -LiteralPath $ResultFolder -PathType Container)) { Save-Json $o (Join-Path $ResultFolder 'Installed.json') }
