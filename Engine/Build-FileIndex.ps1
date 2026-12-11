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
# No "word: text" lines in the output: the result page would show them as a two-column table.
$drives = ($Roots | ForEach-Object { $_.TrimEnd('\').TrimEnd(':').ToUpperInvariant() }) -join ' and '
Write-Host ("Reading every file and folder name on drive {0} {1}." -f $drives, $(if ($admin) { 'with administrator rights' } else { 'without administrator rights' }))
$sw = [Diagnostics.Stopwatch]::StartNew()
$ix = [PCC.FileSearchIndex]::Build([string[]]$Roots, $null, $null, $null)
$ix.Elevated = $admin
$ix.Save($OutFile)
Write-Host ("Finished in {0:N1} seconds. {1:N0} files and folders are now searchable in Find files. {2} {3} could not be read even so." -f $sw.Elapsed.TotalSeconds, $ix.Count, $ix.Unreadable, $(if ($ix.Unreadable -eq 1) { 'folder' } else { 'folders' }))
if ($ix.Unreadable) { Write-Host 'Some folders are closed even to administrators (for example System Volume Information). That is normal.' }
Write-Host 'Nothing was changed: only names, sizes and dates were read.'
