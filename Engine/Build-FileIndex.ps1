#requires -Version 5.1
# Find files: builds the file name index in a separate process. The dashboard uses it for
# "Index protected folders too" (run elevated: one UAC prompt, so folders a normal scan cannot read are
# included). Read-only: it only lists names, sizes and dates and writes the one index file it is given.
# ASCII-only on purpose.
[CmdletBinding()]param([Parameter(Mandatory)][string]$OutFile, [Parameter(Mandatory)][string[]]$Roots)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\FileIndex.ps1"
if ($OutFile -notmatch '\\Logs\\Index\\FileIndex\.bin$') { throw 'The index can only be written to Logs\Index\FileIndex.bin.' }
foreach ($r in $Roots) { if ($r -notmatch '^[A-Za-z]:\\?$') { throw "Not a drive root: $r" } }
$admin = (New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Write-Host ("Indexing {0} {1}..." -f ($Roots -join ', '), $(if ($admin) { 'with administrator rights' } else { 'without administrator rights' }))
$sw = [Diagnostics.Stopwatch]::StartNew()
$ix = [PCC.FileSearchIndex]::Build([string[]]$Roots, $null, $null, $null)
$ix.Elevated = $admin
$ix.Save($OutFile)
Write-Host ("Done in {0:N1} s: {1:N0} files and folders. Folders that could not be read even so: {2}." -f $sw.Elapsed.TotalSeconds, $ix.Count, $ix.Unreadable)
if ($ix.Unreadable) { Write-Host 'Some folders are closed even to administrators (for example System Volume Information). That is normal.' }
Write-Host 'Nothing was changed: only names, sizes and dates were read.'
