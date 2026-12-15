#requires -Version 5.1
# Worker / elevated entry point for the Startup page and the Startup programs result: turn startup entries
# on or off. Reversible. One entry: -Scope -Kind -Name. Several: -Entry 'Scope|Kind|Name',... (the name is
# everything after the second '|', so names may contain '|'). Every entry must exist exactly as listed; each
# change is verified by reading it back, and one failure does not stop the others.
# Kind Service (1.16.0): the service's start type, Automatic <-> Manual. Other kinds in the list are view only.
[CmdletBinding()]param(
    [Parameter(Mandatory)][ValidateSet('Disable', 'Enable')][string]$Action,
    [ValidateSet('User', 'Machine')][string]$Scope,
    [ValidateSet('Run', 'Run32', 'Folder', 'Service')][string]$Kind,
    [string]$Name,
    [string[]]$Entry = @(),
    [string]$ResultFolder
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\StartupManager.ps1"
. "$PSScriptRoot\StartupSystem.ps1"
function Find-Entry([string]$S, [string]$K, [string]$N) {
    $list = $(if ($K -ceq 'Service') { Get-ServiceStartupEntries } else { Get-StartupEntries })
    @($list | Where-Object { $_.Scope -ceq $S -and $_.Kind -ceq $K -and $_.Name -ceq $N }) | Select-Object -First 1
}
function Set-Entry([string]$S, [string]$K, [string]$N, [bool]$On) {
    if ($K -ceq 'Service') { Set-ServiceStartupState $N $On } else { Set-StartupEntryState $S $K $N $On }
}
$enable = ($Action -eq 'Enable')
$undo = $(if ($enable) { 'Turn off' } else { 'Turn on' })
if (-not $Entry.Count) {
    if (-not $Scope -or -not $Kind -or -not $Name) { throw 'Name a startup entry (-Scope, -Kind and -Name, or -Entry).' }
    $r = Set-Entry $Scope $Kind $Name $enable
    Write-Host ("{0}: '{1}' is now {2}. Verified by reading it back. Nothing was deleted; use {3} to undo." -f $Action, $r.Name, $r.Status, $undo)
    return
}
$rows = New-Object 'System.Collections.Generic.List[object]'
foreach ($e in $Entry) {
    # [char[]] matters: with a single [char], PowerShell would read 3 as a second separator, not a limit.
    $p = ([string]$e).Split([char[]]@('|'), 3)
    $row = [pscustomobject]@{ Name = $(if ($p.Count -eq 3) { $p[2] } else { [string]$e }); Where = ''; Result = ''; Note = '' }
    try {
        if ($p.Count -ne 3 -or $p[0] -cnotin @('User', 'Machine') -or $p[1] -cnotin @('Run', 'Run32', 'Folder', 'Service') -or -not $p[2]) { throw 'Not a valid startup entry.' }
        $now = Find-Entry $p[0] $p[1] $p[2]
        if (-not $now) { throw 'No longer in the startup list. Nothing was changed.' }
        $row.Where = $now.Where
        if ($now.Enabled -eq $enable) { $row.Result = 'Unchanged'; $row.Note = "Already $(if ($enable) { 'on' } else { 'off' })." }
        else {
            $r = Set-Entry $p[0] $p[1] $p[2] $enable
            $row.Result = 'Succeeded'; $row.Note = "Now $($r.Status). Verified by reading it back."
        }
    } catch { $row.Result = 'Failed'; $row.Note = $_.Exception.Message }
    $rows.Add($row)
    Write-Host ("{0,-10} {1}  ({2})  {3}" -f $row.Result, $row.Name, $row.Where, $row.Note)
}
if ($ResultFolder -and (Test-Path -LiteralPath $ResultFolder -PathType Container)) {
    ConvertTo-Json -InputObject ([pscustomobject]@{ Action = $Action; Rows = $rows.ToArray() }) -Depth 4 | Set-Content -LiteralPath (Join-Path $ResultFolder 'StartupResult.json') -Encoding UTF8
}
$failed = @($rows | Where-Object { $_.Result -eq 'Failed' }).Count
Write-Host ''
$total = $rows.Count
Write-Host ("{0} of {1} {2} changed, {3} already as asked, {4} failed. Nothing was deleted; use {5} to undo." -f @($rows | Where-Object { $_.Result -eq 'Succeeded' }).Count, $total, $(if ($total -eq 1) { 'entry' } else { 'entries' }), @($rows | Where-Object { $_.Result -eq 'Unchanged' }).Count, $failed, $undo)
if ($failed) { throw ("{0} of {1} startup {2} failed. See the list above." -f $failed, $total, $(if ($total -eq 1) { 'change' } else { 'changes' })) }
