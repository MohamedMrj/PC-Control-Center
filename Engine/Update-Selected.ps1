#requires -Version 5.1
# Worker entry point: Update selected / Update all on the Updates page (programs and packages together).
# The dashboard confirmed the list and passes only ids, in a JSON file (many ids do not fit on a command line).
# Nothing from the earlier check is trusted:
#   packages: the folders are read again and the owning tool is asked again; an id that is no longer outdated is
#             refused. Packages in one place run as one command and each one is verified by reading its folder.
#   programs: Update-Programs.ps1 (re-reads winget's list, one program at a time, verified by reading the version).
# Writes UpdateResult.json (one row per id) to -ResultFolder.
[CmdletBinding()]param(
    [Parameter(Mandatory)][ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })][string]$IdsFile,
    [Parameter(Mandatory)][string]$ResultFolder,
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })][string]$WingetPath,
    [hashtable]$ExeMap = @{}
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Winget.ps1"
. "$PSScriptRoot\DevCaches.ps1"
. "$PSScriptRoot\Packages.ps1"
. "$PSScriptRoot\PackageActions.ps1"
. "$PSScriptRoot\Updates.ps1"
$say = { param($m) Write-Host ("{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }
$ids = @(ConvertFrom-JsonArray (Get-Content -LiteralPath $IdsFile -Raw) | ForEach-Object { [string]$_ } | Where-Object { $_ } | Select-Object -Unique)
if (-not $ids.Count) { throw 'Nothing was chosen.' }
$apps = @($ids | Where-Object { $_.StartsWith('app|') } | ForEach-Object { $_.Substring(4) })
$pkgs = @($ids | Where-Object { $_.StartsWith('pkg|') })
$all = New-Object 'System.Collections.Generic.List[object]'
function Add-Result([string]$Id, [string]$Program, [string]$Where, [string]$Before, [string]$After, [string]$Result, [string]$Note, [bool]$Look) {
    $all.Add([pscustomobject]@{ Id = $Id; Program = $Program; Where = $Where; Before = $Before; After = $After; Result = $Result; Note = $Note; Look = $Look })
}
foreach ($x in @($ids | Where-Object { -not $_.StartsWith('app|') -and -not $_.StartsWith('pkg|') })) { Add-Result $x $x '' '' '' 'Refused' 'Not a valid update id.' $true }

# Packages first: quick, and they need no permission prompts.
if ($pkgs.Count) {
    & $say "Checking $($pkgs.Count) package(s) again before changing anything"
    $s = Get-PccSettings
    $inv = @(Get-PackageInventory -ProjectRoots @($s.ActiveProjectRoots) -DevRoot $s.DevRoot)
    $places = @{}; foreach ($r in $inv) { if ($pkgs -ccontains (Get-PackageUpdateId $r)) { $places[(Get-PackagePlaceKey $r)] = $true } }
    $problems = New-Object 'System.Collections.Generic.List[string]'
    $fresh = @(Get-PackageUpdates -Inventory @($inv | Where-Object { $places.ContainsKey((Get-PackagePlaceKey $_)) }) -ExeMap $ExeMap -Problems $problems)
    $todo = [ordered]@{}
    foreach ($id in $pkgs) {
        $f = @($fresh | Where-Object { $_.Id -ceq $id }) | Select-Object -First 1
        if (-not $f) { Add-Result $id (($id -split '\|')[-1]) '' '' '' 'Refused' $(if ($problems.Count) { 'Could not be checked again: ' + ($problems.ToArray() -join '; ') } else { 'No longer in the update list (already updated, or removed). Nothing was run.' }) $true; continue }
        if (-not $f.Selectable) { Add-Result $id $f.Name $f.Where $f.Version '' 'Refused' $f.Note $true; continue }
        $k = Get-PackagePlaceKey $f
        if (-not $todo.Contains($k)) { $todo[$k] = New-Object 'System.Collections.Generic.List[object]' }
        $todo[$k].Add($f)
    }
    foreach ($k in @($todo.Keys)) {
        $group = $todo[$k].ToArray()
        & $say "Updating $($group.Count) package(s) in $($group[0].Where)"
        try { foreach ($o in @(Invoke-PackageBatchUpdate -Rows $group -ExeMap $ExeMap -Progress $say)) { Add-Result $o.Row.Id $o.Row.Name $o.Row.Where $o.Before $o.After $o.Result $o.Note $o.Look } }
        catch { foreach ($g in $group) { Add-Result $g.Id $g.Name $g.Where $g.Version '' 'Failed' $_.Exception.Message $true } }
    }
}
if ($apps.Count) {
    $f = Join-Path $ResultFolder 'UpdateResult.json'; $why = ''
    $a = @{ Ids = $apps; ResultFolder = $ResultFolder }; if ($WingetPath) { $a.WingetPath = $WingetPath }
    # It throws when none of the programs was updated; its result file still has one row per program.
    try { & "$PSScriptRoot\Update-Programs.ps1" @a } catch { $why = $_.Exception.Message }
    $done = @(if (Test-Path -LiteralPath $f) { foreach ($r in (ConvertFrom-Json -InputObject (Get-Content -LiteralPath $f -Raw)).Rows) { $r } })
    foreach ($id in $apps) {
        $r = @($done | Where-Object { $_.Id -eq $id }) | Select-Object -First 1
        if ($r) { Add-Result ('app|' + $id) $r.Program 'This PC' $r.Before $r.After $r.Result $r.Note ($r.Result -ne 'Succeeded') }
        else { Add-Result ('app|' + $id) $id 'This PC' '' '' 'Failed' $why $true }
    }
}
$rows = $all.ToArray()
Save-Json ([pscustomobject]@{ Finished = (Get-Date).ToString('o'); Rows = $rows }) (Join-Path $ResultFolder 'UpdateResult.json')
$ok = @($rows | Where-Object { $_.Result -eq 'Succeeded' }).Count
Write-Host ''
Write-Host 'Result of everything you chose:'
($rows | ForEach-Object { [pscustomobject]@{ Name = $_.Program; Where = $_.Where; Before = $_.Before; After = $(if ($_.After) { $_.After } else { '-' }); Result = $_.Result; Note = $_.Note } } | Format-Table -AutoSize -Wrap | Out-String -Width 400).TrimEnd() | Write-Host
Write-Host ''
Write-Host ("Updated {0} of {1}. Each result was checked by reading the installed version back." -f $ok, $rows.Count)
if ($ok -eq 0 -and @($rows | Where-Object { $_.Result -eq 'Failed' }).Count) { throw 'None of the chosen updates was installed.' }
