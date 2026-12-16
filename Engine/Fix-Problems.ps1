#requires -Version 5.1
# Worker / administrator entry point of the Fix problems page: solve the given problems, or undo earlier fixes.
# -Key 'problem id|target',... are looked up again before anything changes (Problems.ps1). -Undo 'User|name',...
# The result goes to FixResult.json; a fix that did not work is a result there, not an error of this script.
[CmdletBinding()]param([string[]]$Key = @(), [string[]]$Undo = @(), [Parameter(Mandatory)][string]$ResultFolder)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\ProblemSet.ps1"
$admin = Test-IsAdmin
$rows = @(
    if ($Key.Count) { Invoke-ProblemFixes (Get-ProblemCatalog) $Key $admin }
    foreach ($u in $Undo) {
        $p = $u.Split([char[]]@('|'), 2); $row = [pscustomobject]@{ Key = $u; Problem = $u; Result = ''; Note = '' }
        try {
            if ($p.Count -ne 2 -or $p[0] -cnotin @('User', 'Machine')) { throw 'Not a valid entry.' }
            if (($p[0] -ceq 'Machine') -ne $admin) { throw 'Started with the wrong rights. Nothing was changed.' }
            $r = Undo-Fix $p[0] $p[1]; $row.Problem = $r.Title; $row.Result = 'Put back'; $row.Note = $r.What
        } catch { $row.Result = 'Failed'; $row.Note = ($_.Exception.Message -split "`r?`n")[0] }
        Write-Host ("{0}: {1} ({2})" -f $row.Result, $row.Problem, $row.Note)
        $row
    }
)
Save-Json ([pscustomobject]@{ Finished = (Get-Date).ToString('o'); Rows = $rows }) (Join-Path $ResultFolder 'FixResult.json')
