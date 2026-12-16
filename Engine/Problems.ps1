#requires -Version 5.1
# Fix problems page (1.17.0): the machinery. The list of problems itself is in ProblemCatalog.ps1.
# A problem = a check that only reads (Find) + one way to solve it:
#   auto   the fix runs as you             admin  the fix runs after one administrator prompt
#   open   Windows or this app has the right page for it, so the button opens that page (nothing is changed)
# Rules: the window passes only keys (problem id | target), never text that becomes a command. The worker looks again
# before it changes anything and refuses a key that is not in its own fresh result. After a fix the same check runs
# again: "Fixed" means the problem is gone, not that a command ended without an error.
# Registry values, PATH, variables and service start types are recorded first, so they can be put back (Undo a fix).
# Administrator fixes keep that record in HKLM, which only administrators can write; a record in a file of the user
# could otherwise be edited to make the administrator process write something else.
# Needs Common.ps1. ASCII-only on purpose.

$script:FixRoot = @{ User = 'HKCU:\Software\PC Control Center\Fixes'; Machine = 'HKLM:\SOFTWARE\PC Control Center\Fixes' }
$script:EnvKey = @{ User = 'HKCU:\Environment'; Machine = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' }

# --- Facts: each Windows source is read once per check, and only when something needs it -----------------------
$script:Facts = @{}; $script:FactErrors = @{}; $script:FactReaders = @{}
function Clear-Facts { $script:Facts = @{}; $script:FactErrors = @{} }
function Get-Fact([string]$Name) {
    if ($script:FactErrors.ContainsKey($Name)) { throw $script:FactErrors[$Name] }
    if (-not $script:Facts.ContainsKey($Name)) {
        if (-not $script:FactReaders.ContainsKey($Name)) { throw "Unknown fact: $Name" }
        try { $script:Facts[$Name] = @(& $script:FactReaders[$Name] | Where-Object { $null -ne $_ }) }
        catch { $script:FactErrors[$Name] = $_.Exception.Message; throw }
    }
    foreach ($o in $script:Facts[$Name]) { $o }
}

# --- Small readers and writers -------------------------------------------------------------------------------------
# A registry value exactly as stored (no expansion). $null when the key or the value does not exist.
function Get-RegRaw([string]$Path, [string]$Name) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $k = Get-Item -LiteralPath $Path -ErrorAction Stop
    , $k.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
}
function ConvertTo-RegText($Value) { if ($null -eq $Value) { '<none>' } elseif ($Value -is [array]) { $Value -join ',' } else { [string]$Value } }

# A check that does not apply to this PC (no Wi-Fi, no Git ...) says so; it is never counted as "fine".
function Skip-Check([string]$Reason) { throw ('NA:' + $Reason) }
function New-Finding([string]$Target, [string]$Detail, [string]$Name = '') { [pscustomobject]@{ Target = $Target; Detail = $Detail; Name = $Name } }

# --- Undo record ----------------------------------------------------------------------------------------------------
$script:FixRecordKey = ''; $script:FixRecordCount = 0; $script:FixTitle = ''; $script:FixProblem = ''; $script:FixScope = 'User'
function Start-FixRecord([string]$ProblemId, [string]$Title, [string]$Scope) {
    $script:FixRecordKey = ''; $script:FixRecordCount = 0; $script:FixProblem = $ProblemId; $script:FixTitle = $Title; $script:FixScope = $Scope
}
function Add-FixChange([string]$Kind, [string]$Path, [string]$Name, $Old, [string]$OldKind, $New, [string]$NewKind) {
    if (-not $script:FixRecordKey) {
        $script:FixRecordKey = Join-Path $script:FixRoot[$script:FixScope] ((Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '-' + $script:FixProblem)
        [void](New-Item -Path $script:FixRecordKey -Force)
        $k = Get-Item -LiteralPath $script:FixRecordKey
        Set-ItemProperty -LiteralPath $script:FixRecordKey -Name 'Title' -Value $script:FixTitle
        Set-ItemProperty -LiteralPath $script:FixRecordKey -Name 'When' -Value (Get-Date).ToString('o')
    }
    $c = Join-Path $script:FixRecordKey ('{0:d3}' -f $script:FixRecordCount); $script:FixRecordCount++
    [void](New-Item -Path $c -Force)
    foreach ($p in @(@('Kind', $Kind), @('Path', $Path), @('Name', $Name))) { Set-ItemProperty -LiteralPath $c -Name $p[0] -Value $p[1] }
    if ($null -ne $Old) { New-ItemProperty -LiteralPath $c -Name 'Old' -Value $Old -PropertyType $OldKind -Force | Out-Null }
    if ($null -ne $New) { New-ItemProperty -LiteralPath $c -Name 'New' -Value $New -PropertyType $NewKind -Force | Out-Null }
}

# Writes (or removes, with $null) one registry value. The old value is recorded before anything changes.
function Set-FixReg([string]$Path, [string]$Name, $Value, [string]$Kind = 'DWord') {
    $old = $null; $oldKind = ''
    if (Test-Path -LiteralPath $Path) {
        $k = Get-Item -LiteralPath $Path
        if ($k.GetValueNames() -contains $Name) { $old = $k.GetValue($Name, $null, 'DoNotExpandEnvironmentNames'); $oldKind = [string]$k.GetValueKind($Name) }
    }
    Add-FixChange 'Reg' $Path $Name $old $oldKind $Value $Kind
    Write-RegValue $Path $Name $Value $Kind
}
function Write-RegValue([string]$Path, [string]$Name, $Value, [string]$Kind) {
    if ($null -eq $Value) {
        if (Test-Path -LiteralPath $Path) { Remove-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop }
        return
    }
    if (-not (Test-Path -LiteralPath $Path)) { [void](New-Item -Path $Path -Force -ErrorAction Stop) }
    New-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -PropertyType $Kind -Force -ErrorAction Stop | Out-Null
}

# Tells running programs (Explorer, new terminals) that variables changed. Deletes a value that never exists.
function Send-EnvironmentChange { [Environment]::SetEnvironmentVariable('PCC_REFRESH', $null, 'User') }

# Service start type: Automatic, Delayed or Manual, never Disabled (only Undo a fix can put that back).
function Set-FixService([string]$Name, [string]$Start) {
    if ($Name -notmatch '^[A-Za-z0-9_.\-]+$') { throw 'This service name cannot be changed safely.' }
    $s = Get-ServiceFact $Name; if (-not $s) { throw "Service '$Name' does not exist on this PC." }
    $word = @{ Auto = 'auto'; Delayed = 'delayed-auto'; Manual = 'demand' }[$Start]; if (-not $word) { throw "Unknown start type: $Start" }
    Add-FixChange 'Service' 'service' $Name ([string]$s.StartMode) 'String' $Start 'String'
    Invoke-ScConfig $Name $word
}
function Invoke-ScConfig([string]$Name, [string]$Word) {
    $o = & (Join-Path $env:SystemRoot 'System32\sc.exe') config $Name 'start=' $Word
    if ($LASTEXITCODE -ne 0) { throw "Windows refused the change (code $LASTEXITCODE): $((@($o) -join ' ').Trim())" }
}
function Get-ServiceFact([string]$Name) { @(Get-Fact 'Services' | Where-Object { $_.Name -eq $Name }) | Select-Object -First 1 }

# --- PATH ------------------------------------------------------------------------------------------------------------
function Get-PathText([string]$Scope) { [string](Get-RegRaw $script:EnvKey[$Scope] 'Path') }
function Expand-PathEntry([string]$Entry) { [Environment]::ExpandEnvironmentVariables($Entry.Trim().Trim('"').Trim()).TrimEnd('\') }
# A folder on a drive that is not connected, on the network or with an unknown variable is never called dead.
function Test-PathEntryDead([string]$Entry) {
    $x = Expand-PathEntry $Entry
    if (-not $x -or $x -match '%' -or $x -notmatch '^[A-Za-z]:\\') { return $false }
    if (-not (Test-Path -LiteralPath ($x.Substring(0, 3)))) { return $false }
    -not (Test-Path -LiteralPath $x -PathType Container)
}
# What a tidy PATH looks like. Never invents an entry: the result only leaves entries out.
function Get-PathPlan([string]$Text, [string[]]$KeepDead = @()) {
    $keep = New-Object 'System.Collections.Generic.List[string]'; $dead = New-Object 'System.Collections.Generic.List[string]'; $dup = New-Object 'System.Collections.Generic.List[string]'
    $seen = @{}; $empty = 0
    foreach ($e in ($Text -split ';')) {
        $x = Expand-PathEntry $e
        if (-not $x) { $empty++; continue }
        $k = $x.ToLowerInvariant()
        if ($seen.ContainsKey($k)) { $dup.Add($x); continue }
        $seen[$k] = $true
        if ((Test-PathEntryDead $e) -and $KeepDead -notcontains $x) { $dead.Add($x); continue }
        $keep.Add($e)
    }
    if ($Text.EndsWith(';') -and $empty) { $empty-- }   # one ; at the end is normal
    [pscustomobject]@{ Keep = $keep.ToArray(); Dead = $dead.ToArray(); Duplicate = $dup.ToArray(); Empty = $empty }
}
function Set-PathText([string]$Scope, [string]$Text) {
    if (-not $Text.Trim(';', ' ')) { throw 'Refused: PATH would become empty.' }
    $k = Get-Item -LiteralPath $script:EnvKey[$Scope]; $kind = 'ExpandString'
    if ($k.GetValueNames() -contains 'Path') { $kind = [string]$k.GetValueKind('Path') }
    if ($Text -match '%') { $kind = 'ExpandString' }
    Set-FixReg $script:EnvKey[$Scope] 'Path' $Text $kind
    Send-EnvironmentChange
}
# Removes one sort of clutter (Dead, Duplicate or Empty) and leaves the rest exactly as it was.
function Repair-Path([string]$Scope, [string]$What, [string[]]$KeepDead = @()) {
    $out = New-Object 'System.Collections.Generic.List[string]'; $seen = @{}
    foreach ($e in ((Get-PathText $Scope) -split ';')) {
        $x = Expand-PathEntry $e; $k = $x.ToLowerInvariant()
        if (-not $x) { if ($What -ne 'Empty') { $out.Add($e) }; continue }
        if ($What -eq 'Duplicate' -and $seen.ContainsKey($k)) { continue }
        $seen[$k] = $true
        if ($What -eq 'Dead' -and (Test-PathEntryDead $e) -and $KeepDead -notcontains $x) { continue }
        $out.Add($(if ($What -eq 'Empty') { $e.Trim().Trim('"').Trim() } else { $e }))
    }
    Set-PathText $Scope ($out -join ';')
}
function Add-PathEntry([string]$Scope, [string]$Folder, [bool]$First = $false) {
    if (-not (Test-Path -LiteralPath ([Environment]::ExpandEnvironmentVariables($Folder)) -PathType Container)) { throw "Folder not found: $Folder" }
    $t = (Get-PathText $Scope).Trim(';')
    Set-PathText $Scope $(if (-not $t) { $Folder } elseif ($First) { "$Folder;$t" } else { "$t;$Folder" })
}
# PATH as a newly started program gets it. The one of this process can be older than the last change.
function Get-FreshPath { @((Get-PathText 'Machine'), (Get-PathText 'User') | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_).Trim(';') } | Where-Object { $_ }) -join ';' }
function Find-OnPath([string]$Name) {
    foreach ($d in ((Get-Fact 'FreshPath') -split ';')) {
        $x = $d.Trim().Trim('"'); if ($x -notmatch '^[A-Za-z]:\\') { continue }
        try { $f = [IO.Path]::Combine($x, $Name); if ([IO.File]::Exists($f)) { $f } } catch { }
    }
}
function Test-OnPath([string]$Folder) {
    $w = (Expand-PathEntry $Folder).ToLowerInvariant()
    @((Get-Fact 'FreshPath') -split ';' | Where-Object { (Expand-PathEntry $_).ToLowerInvariant() -eq $w }).Count -gt 0
}

# --- Files ------------------------------------------------------------------------------------------------------------
function Format-ProblemSize([double]$Bytes) { if ($Bytes -ge 1GB) { '{0:N1} GB' -f ($Bytes / 1GB) } else { '{0:N0} MB' -f ($Bytes / 1MB) } }
# Old files in one folder tree, links never followed.
function Get-OldFiles([string]$Root, [string]$Pattern, [int]$Days) {
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return }
    $cut = (Get-Date).AddDays(-$Days); $todo = New-Object 'System.Collections.Generic.Stack[object]'
    $top = New-Object IO.DirectoryInfo $Root; if (Test-Link $top) { return }
    $todo.Push($top)
    while ($todo.Count) {
        try { $items = $todo.Pop().GetFileSystemInfos() } catch { continue }
        foreach ($i in $items) {
            if (Test-Link $i) { continue }
            if ($i -is [IO.DirectoryInfo]) { $todo.Push($i) } elseif ($i.Name -match $Pattern -and $i.LastWriteTime -lt $cut) { $i }
        }
    }
}
# The only folders whose files a fix here may delete. All of them are caches or reports that Windows makes again.
function Get-CacheFolders {
    $l = $env:LOCALAPPDATA
    @{
        CrashDumps = @{ Path = "$l\CrashDumps"; Pattern = '\.dmp$'; Days = 7 }
        ErrorReports = @{ Path = "$l\Microsoft\Windows\WER\ReportArchive"; Pattern = '.'; Days = 7 }
        ShaderD3D = @{ Path = "$l\D3DSCache"; Pattern = '.'; Days = 30 }
        ShaderNvidia = @{ Path = "$l\NVIDIA\DXCache"; Pattern = '.'; Days = 30 }
        ShaderAmd = @{ Path = "$l\AMD\DxCache"; Pattern = '.'; Days = 30 }
    }
}
function Remove-CacheFiles([string[]]$Names) {
    $all = Get-CacheFolders; $n = 0; $bytes = [long]0; $skip = 0
    foreach ($x in $Names) {
        $c = $all[$x]; if (-not $c) { throw "Not an allowed cache folder: $x" }
        foreach ($f in @(Get-OldFiles $c.Path $c.Pattern $c.Days)) { $len = [long]$f.Length; try { [IO.File]::Delete($f.FullName); $n++; $bytes += $len } catch { $skip++ } }
    }
    Write-Host ("Removed {0} old file(s), {1}. Skipped {2} in use." -f $n, (Format-ProblemSize $bytes), $skip)
}
# Shortcuts whose program or file is gone. Network and unplugged drives, Store apps and special links are left alone.
function Get-DeadShortcuts([string[]]$Folders, [bool]$Recurse) {
    $sh = New-Object -ComObject WScript.Shell
    foreach ($d in $Folders) {
        if (-not $d -or -not (Test-Path -LiteralPath $d -PathType Container)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $d -Filter '*.lnk' -File -Recurse:$Recurse -ErrorAction SilentlyContinue)) {
            try { $t = [string]$sh.CreateShortcut($f.FullName).TargetPath } catch { continue }
            if (Test-FileGone $t) { [pscustomobject]@{ File = $f.FullName; Target = $t } }
        }
    }
}
# Only a full path on a fixed disk of this PC can be "gone".
function Test-FileGone([string]$Path) {
    if ($Path -notmatch '^[A-Za-z]:\\.') { return $false }
    if ($Path -match '\\(WindowsApps|Installer)\\') { return $false }
    try { $r = New-Object IO.DriveInfo $Path.Substring(0, 1); if ($r.DriveType -ne 'Fixed' -or -not $r.IsReady) { return $false } } catch { return $false }
    if (Test-Path -LiteralPath $Path) { return $false }
    # A 32-bit view or a folder this user may not read also looks missing.
    $up = Split-Path -Parent $Path
    if (Test-Path -LiteralPath $up) { try { [void][IO.Directory]::GetFileSystemEntries($up) } catch { return $false } }
    $true
}
function Send-ToRecycleBin([string]$Path) {
    Add-Type -AssemblyName Microsoft.VisualBasic
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($Path, 'OnlyErrorDialogs', 'SendToRecycleBin')
}

# --- Catalog entries and the check -----------------------------------------------------------------------------------
function New-Problem([string]$Id, [string]$Area, [string]$Level, [string]$Title, [string]$Why, [string]$Mode, [string]$Action, [scriptblock]$Find, [scriptblock]$Fix = $null, [hashtable]$More = @{}) {
    $p = [pscustomobject]@{ Id = $Id; Area = $Area; Level = $Level; Title = $Title; Why = $Why; Mode = $Mode; Action = $Action; Find = $Find; Fix = $Fix
        Open = ''; Tick = ($Mode -ne 'open' -and $Level -ne 'info'); Recheck = $true; Restart = $false; Undo = $false }
    foreach ($k in $More.Keys) { $p.$k = $More[$k] }
    $p
}
function Get-ProblemKey([string]$Id, [string]$Target) { "$Id|$Target" }

# Runs one check. State: Problem, OK, Not on this PC, Could not check.
function Test-Problem($Problem) {
    $r = [pscustomobject]@{ State = 'OK'; Note = ''; Findings = @() }
    try { $r.Findings = @(& $Problem.Find | Where-Object { $null -ne $_ }); if ($r.Findings.Count) { $r.State = 'Problem' } }
    catch {
        $m = $_.Exception.Message
        if ($m.StartsWith('NA:')) { $r.State = 'Not on this PC'; $r.Note = $m.Substring(3) } else { $r.State = 'Could not check'; $r.Note = ($m -split "`r?`n")[0] }
    }
    $r
}
function Invoke-ProblemScan($Catalog, [scriptblock]$Progress = $null) {
    Clear-Facts
    $rows = New-Object 'System.Collections.Generic.List[object]'; $checks = New-Object 'System.Collections.Generic.List[object]'; $area = ''
    foreach ($p in @($Catalog)) {
        if ($Progress -and $p.Area -ne $area) { $area = $p.Area; & $Progress $area }
        $t = Test-Problem $p
        $checks.Add([pscustomobject]@{ Id = $p.Id; Area = $p.Area; Title = $p.Title; Mode = $p.Mode; Action = $p.Action; State = $t.State; Note = $t.Note })
        foreach ($f in $t.Findings) {
            $rows.Add([pscustomobject]@{ Key = (Get-ProblemKey $p.Id $f.Target); Id = $p.Id; Area = $p.Area; Level = $p.Level; Title = $(if ($f.Name) { $f.Name } else { $p.Title })
                Detail = $f.Detail; Why = $p.Why; Mode = $p.Mode; Action = $p.Action; Open = $p.Open; Tick = [bool]$p.Tick; Undo = [bool]$p.Undo })
        }
    }
    $order = @{ bad = 0; warn = 1; info = 2 }
    [pscustomobject]@{ Rows = @($rows | Sort-Object { $order[$_.Level] }, { if ($_.Mode -eq 'open') { 1 } else { 0 } }, Area, Title); Checks = $checks.ToArray() }
}

# --- Fix ------------------------------------------------------------------------------------------------------------------
# One failure never stops the others. Result: Fixed | Done | Restart needed | Already solved | Still there | Failed | Refused.
function Invoke-ProblemFixes($Catalog, [string[]]$Keys, [bool]$Elevated) {
    foreach ($key in @($Keys | Select-Object -Unique)) {
        $row = [pscustomobject]@{ Key = $key; Problem = $key; Result = ''; Note = '' }
        try {
            $s = $key.Split([char[]]@('|'), 2); $target = $(if ($s.Count -gt 1) { $s[1] } else { '' })
            $p = @($Catalog | Where-Object { $_.Id -ceq $s[0] }) | Select-Object -First 1
            if (-not $p) { $row.Result = 'Refused'; $row.Note = 'Not a problem this app knows.'; continue }
            $row.Problem = $p.Title
            if ($p.Mode -eq 'open') { $row.Result = 'Refused'; $row.Note = 'This one is solved on a Windows page, not by a fix.'; continue }
            # Your own settings must be changed as you: the administrator process can be another account.
            if (($p.Mode -eq 'admin') -ne $Elevated) { $row.Result = 'Refused'; $row.Note = $(if ($Elevated) { 'This fix runs without administrator rights.' } else { 'This fix needs administrator rights.' }); continue }
            Clear-Facts
            $t = Test-Problem $p
            if ($t.State -eq 'Could not check') { $row.Result = 'Failed'; $row.Note = "Could not check it again, so nothing was changed: $($t.Note)"; continue }
            $f = @($t.Findings | Where-Object { $_.Target -ceq $target }) | Select-Object -First 1
            if (-not $f) { $row.Result = 'Already solved'; $row.Note = 'The problem is no longer there. Nothing was changed.'; continue }
            if ($f.Name) { $row.Problem = $f.Name }
            Write-Host ''; Write-Host ("== {0}" -f $row.Problem); Write-Host ("   Found: {0}" -f $f.Detail); Write-Host ("   Fix:   {0}" -f $p.Action)
            Start-FixRecord $p.Id $row.Problem $(if ($Elevated) { 'Machine' } else { 'User' })
            & $p.Fix $f 6>&1 | ForEach-Object { Write-Host ('   ' + [string]$_) }
            if (-not $p.Recheck) { $row.Result = 'Done'; $row.Note = $(if ($p.Restart) { 'Restart the PC to finish.' } else { 'The repair ran. See the output for what it found.' }) }
            elseif ($p.Restart) { $row.Result = 'Restart needed'; $row.Note = 'Changed. Restart the PC to finish.' }
            else {
                $a = $null
                foreach ($wait in 0, 1, 2) { if ($wait) { Start-Sleep -Seconds $wait }; Clear-Facts; $a = Test-Problem $p; if ($a.State -ne 'Could not check' -and -not @($a.Findings | Where-Object { $_.Target -ceq $target }).Count) { break } }
                if ($a.State -eq 'Could not check') { $row.Result = 'Done'; $row.Note = "Changed, but it could not be checked again: $($a.Note)" }
                elseif (@($a.Findings | Where-Object { $_.Target -ceq $target }).Count) { $row.Result = 'Still there'; $row.Note = 'The fix ran, but the problem is still there.' }
                else { $row.Result = 'Fixed'; $row.Note = 'Checked again: the problem is gone.' }
            }
            if ($script:FixRecordCount) { $row.Note += ' Undo a fix can put it back.' }
        } catch { $row.Result = 'Failed'; $row.Note = ($_.Exception.Message -split "`r?`n")[0] }
        finally { Write-Host ("   {0}: {1}" -f $row.Result, $row.Note); $row }
    }
}

# --- Undo -------------------------------------------------------------------------------------------------------------------
function Get-FixRecords([string]$Scope) {
    $r = $script:FixRoot[$Scope]; if (-not (Test-Path -LiteralPath $r)) { return }
    foreach ($k in @(Get-ChildItem -LiteralPath $r)) {
        $n = $k.PSChildName; $items = @(Get-ChildItem -LiteralPath $k.PSPath)
        $when = [datetime]::MinValue; [void][datetime]::TryParse([string]$k.GetValue('When'), [ref]$when)
        $what = @($items | ForEach-Object { if ($_.GetValue('Kind') -eq 'Service') { 'Service ' + $_.GetValue('Name') } else { [string]$_.GetValue('Name') } } | Select-Object -Unique)
        [pscustomobject]@{ Id = "$Scope|$n"; Scope = $Scope; Name = $n; Title = [string]$k.GetValue('Title'); When = $when; What = ($what -join ', ') }
    }
}
# Puts back what one fix changed. A value that was changed again since then is left alone.
function Undo-Fix([string]$Scope, [string]$Name) {
    $rec = @(Get-FixRecords $Scope | Where-Object { $_.Name -ceq $Name }) | Select-Object -First 1
    if (-not $rec) { throw 'This fix is no longer in the undo list.' }
    $base = Join-Path $script:FixRoot[$Scope] $Name; $env2 = $false
    $items = @(Get-ChildItem -LiteralPath $base | Sort-Object PSChildName -Descending)
    # Check everything first, then change: undo is all or nothing. Several changes to one value: the last one counts.
    $seen = @{}
    foreach ($i in $items) {
        $path = [string]$i.GetValue('Path'); $n = [string]$i.GetValue('Name'); $new = $i.GetValue('New', $null, 'DoNotExpandEnvironmentNames')
        if ($seen.ContainsKey("$path|$n")) { continue }; $seen["$path|$n"] = $true
        if ($i.GetValue('Kind') -eq 'Service') { Clear-Facts; if (-not (Get-ServiceFact $n)) { throw "Service '$n' no longer exists." }; continue }
        if ((ConvertTo-RegText (Get-RegRaw $path $n)) -cne (ConvertTo-RegText $new)) { throw "'$n' was changed again after this fix, so it is left as it is." }
    }
    foreach ($i in $items) {
        $path = [string]$i.GetValue('Path'); $n = [string]$i.GetValue('Name')
        $has = $i.GetValueNames() -contains 'Old'; $old = $i.GetValue('Old', $null, 'DoNotExpandEnvironmentNames')
        if ($i.GetValue('Kind') -eq 'Service') {
            $word = @{ Auto = 'auto'; Manual = 'demand'; Disabled = 'disabled' }[[string]$old]; if (-not $word) { throw "Unknown start type in the record: $old" }
            Invoke-ScConfig $n $word; continue
        }
        if ($path -match '\\Environment$') { $env2 = $true }
        if ($has) { Write-RegValue $path $n $old ([string]$i.GetValueKind('Old')) } else { Write-RegValue $path $n $null '' }
    }
    if ($env2) { Send-EnvironmentChange }
    Remove-Item -LiteralPath $base -Recurse -Force
    $rec
}

# --- The last result (Logs\Checks\Problems.json) ----------------------------------------------------------------------------
# $null when there is none. Checks lists every check with its state, also those that found nothing.
function Read-ProblemCache {
    $p = Get-CheckCachePath 'Problems'; if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $null }
    try {
        $o = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $p -Raw)
        $t = [datetime]::Parse([string]$o.Time, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
        [pscustomobject]@{ Time = $t; Rows = @($o.Rows | Where-Object { $null -ne $_ }); Checks = @($o.Checks | Where-Object { $null -ne $_ }) }
    } catch { $null }
}

# --- Hidden problems: things the owner decided are fine as they are ------------------------------------------------------
function Get-HiddenPath { Join-Path (Get-ManagementRoot) 'Configuration\HiddenProblems.json' }
function Read-HiddenProblems {
    $p = Get-HiddenPath; if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return }
    try { ConvertFrom-JsonArray (Get-Content -LiteralPath $p -Raw) | ForEach-Object { [string]$_ } } catch { }
}
function Save-HiddenProblems([string[]]$Keys) {
    $p = Get-HiddenPath; New-Item -ItemType Directory -Path (Split-Path -Parent $p) -Force | Out-Null
    Save-Json @($Keys | Where-Object { $_ } | Select-Object -Unique) $p
}
