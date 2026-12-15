#requires -Version 5.1
# Updates page (1.15.0): one list of everything that has a newer version - programs (winget), command-line
# tools (uv, pipx), global npm packages and the packages of your projects.
# Checking is READ ONLY: winget upgrade, uv pip list --outdated, npm outdated and pnpm outdated only list.
# It does use the internet, through those tools, so each project's own registry settings apply. Packages you
# are developing yourself (editable installs) are left out, so their names are not looked up.
# Needs Common.ps1, Winget.ps1, DevCaches.ps1, Packages.ps1 and PackageActions.ps1. ASCII-only on purpose.

function Get-UpdateProp($Object, [string]$Name) { if ($null -ne $Object -and $Object.PSObject.Properties[$Name]) { [string]$Object.$Name } else { '' } }

# Stable id of one update. Programs: app|<winget id>. Packages: pkg|<type>|<place kind>|<folder>|<name>.
function Get-PackageUpdateId($Row) { 'pkg|' + (Get-PackagePlaceKey $Row) + '|' + ([string](Get-PackageKey $Row) -split '\|', 2)[1] }

# Pure parsers -> @{ name key = @{ Latest; Wanted } }. Wanted = newest version the project's own rules allow.
# A tool's JSON must start with [ or {; anything else (an error text) throws, so a failure is never "no updates".
function ConvertFrom-UvOutdatedJson([string]$Text) {
    if ($Text.Trim() -notmatch '^\[') { throw 'uv gave no list.' }
    $h = @{}
    foreach ($x in (ConvertFrom-Json -InputObject $Text)) {
        if ($null -eq $x) { continue }
        $k = ([string](Get-PackageKey ([pscustomobject]@{ Ecosystem = 'Python'; Name = (Get-UpdateProp $x 'name') })) -split '\|', 2)[1]
        $v = Get-UpdateProp $x 'latest_version'
        if ($k -and $v) { $h[$k] = @{ Latest = $v; Wanted = $v } }
    }
    $h
}
function ConvertFrom-NodeOutdatedJson([string]$Text, [switch]$Pnpm) {
    $t = $Text.Trim()
    if (-not $t) { return @{} }      # npm and pnpm may print nothing when everything is up to date
    if ($t -notmatch '^\{') { throw 'The package manager gave no list.' }
    $h = @{}
    foreach ($p in (ConvertFrom-Json -InputObject $t).PSObject.Properties) {
        $e = @($p.Value)[0]          # npm gives an array when several projects in a workspace use it
        if ($p.Name -eq 'error' -and $null -ne $e -and $e.PSObject.Properties['code']) { throw ('npm: ' + (Get-UpdateProp $e 'summary')) }
        if (-not (Get-UpdateProp $e 'current')) { continue }
        $latest = Get-UpdateProp $e 'latest'
        # pnpm is asked with --compatible: its "latest" is then the newest version the range allows,
        # and its "wanted" is only what the lockfile says.
        $h[$p.Name.ToLowerInvariant()] = @{ Latest = $latest; Wanted = $(if ($Pnpm) { $latest } else { Get-UpdateProp $e 'wanted' }) }
    }
    $h
}

# Asks the owning tool what is outdated in one place. Returns the hashtable above; throws a plain sentence on failure.
function Get-PlaceOutdated($Row, [hashtable]$ExeMap = @{}) {
    $loc = [string]$Row.Location
    if ([string]$Row.Ecosystem -eq 'Python') {
        $exe = Find-PackageTool 'uv.exe' $ExeMap; if (-not $exe) { throw 'uv is not installed.' }
        $py = [IO.Path]::Combine([IO.Path]::GetDirectoryName([IO.Path]::GetDirectoryName($loc)), 'Scripts', 'python.exe')
        $r = Invoke-DevTool $exe @('pip', 'list', '--outdated', '--exclude-editable', '--format', 'json', '--python', (ConvertTo-ToolArg $py)) 120
        if ($r.TimedOut) { throw 'uv did not answer in time.' }
        if ($r.Code -ne 0) { throw (Get-ShortToolError $r.Text) }
        return (ConvertFrom-UvOutdatedJson $r.Out)
    }
    $pnpm = $false; $toolArgs = @('outdated', '--json'); $wd = [IO.Path]::GetDirectoryName($loc)
    if ([string]$Row.Scope -eq 'Global') { $toolArgs = @('outdated', '-g', '--json'); $wd = '' }
    elseif ([IO.File]::Exists([IO.Path]::Combine($wd, 'pnpm-lock.yaml'))) { $pnpm = $true; $toolArgs = @('outdated', '--compatible', '--format', 'json') }
    $tool = $(if ($pnpm) { 'pnpm.cmd' } else { 'npm.cmd' })
    $exe = Find-PackageTool $tool $ExeMap; if (-not $exe) { throw "$($tool -replace '\.cmd$','') is not installed." }
    $r = Invoke-DevTool $exe $toolArgs 120 $wd
    if ($r.TimedOut) { throw "$($tool -replace '\.cmd$','') did not answer in time." }
    # Exit code 1 is normal here: it means "there are outdated packages". No list at all is an error.
    if ($r.Code -ne 0 -and $r.Out -notmatch '^\{') { throw (Get-ShortToolError $r.Text) }
    ConvertFrom-NodeOutdatedJson $r.Out -Pnpm:$pnpm
}
function Get-ShortToolError([string]$Text) {
    $l = @($Text -split "`r?`n" | Where-Object { $_ -match '\S' -and $_ -notmatch '^\s*Using Python' } | Select-Object -First 2)
    $s = ($l -join ' ').Trim(); if ($s.Length -gt 200) { $s = $s.Substring(0, 200) + '...' }
    if ($s) { $s } else { 'The tool gave no explanation.' }
}

# Places this app can update: a project .venv, a uv or pipx tool, a project with a lockfile, global npm.
function Test-UpdatePlace($Row) {
    $eco = [string]$Row.Ecosystem; $scope = [string]$Row.Scope
    if ($eco -eq 'Python') { return ($scope -eq 'Project' -or $scope -eq 'Tool') }
    if ($eco -ne 'Node') { return $false }
    if ($scope -eq 'Global') { return $true }
    if ($scope -ne 'Project') { return $false }
    $d = [IO.Path]::GetDirectoryName([string]$Row.Location)
    [IO.File]::Exists([IO.Path]::Combine($d, 'pnpm-lock.yaml')) -or [IO.File]::Exists([IO.Path]::Combine($d, 'package-lock.json'))
}

# Update rows for an inventory (Get-PackageInventory). Failed places are added to $Problems, never hidden.
function Get-PackageUpdates {
    param($Inventory, [hashtable]$ExeMap = @{}, [Collections.Generic.List[string]]$Problems, [scriptblock]$Progress)
    $places = [ordered]@{}
    foreach ($r in @($Inventory)) {
        if ($null -eq $r -or -not (Test-UpdatePlace $r)) { continue }
        $k = Get-PackagePlaceKey $r
        if (-not $places.Contains($k)) { $places[$k] = New-Object Collections.Generic.List[object] }
        $places[$k].Add($r)
    }
    foreach ($k in @($places.Keys)) {
        $rows = $places[$k].ToArray(); $f = $rows[0]
        if ($Progress) { & $Progress "Checking $($f.Owner)" }
        try { $out = Get-PlaceOutdated $f $ExeMap } catch { if ($null -ne $Problems) { $Problems.Add("$($f.Owner): $($_.Exception.Message)") }; continue }
        foreach ($r in $rows) {
            $n = ([string](Get-PackageKey $r) -split '\|', 2)[1]
            if (-not $out.ContainsKey($n)) { continue }
            # A library inside a tool's own environment is the tool's business: only the tool itself is listed.
            if ([string]$r.Scope -eq 'Tool' -and (Get-PackageKey $r) -ne (Get-PackageKey ([pscustomobject]@{ Ecosystem = 'Python'; Name = ([string]$r.Owner -replace '^[^:]+:\s*', '') }))) { continue }
            $o = $out[$n]
            $can = ([string]$o.Wanted -and (Compare-PackageVersion ([string]$r.Version) ([string]$o.Wanted)) -lt 0)
            $newer = ([string]$o.Latest -and (Compare-PackageVersion ([string]$r.Version) ([string]$o.Latest)) -lt 0)
            if (-not $can -and -not $newer) { continue }
            $project = ([string]$r.Scope -eq 'Project')
            $note = ''
            if ($can) {
                $plan = Get-PackageActionPlan -Row $r -Action Update -ExeMap $ExeMap
                if (-not $plan.Supported) {
                    # npm and corepack come with Node.js; a library that another package needs is not offered either.
                    if (-not $project) { continue }
                    $can = $false; $note = $plan.Reason
                }
                elseif ($project) { $note = 'Changes this project: test it afterwards.' }
                if ($can -and $newer -and [string]$o.Latest -ne [string]$o.Wanted) { $note += " Version $($o.Latest) exists, but the project does not allow it yet." }
            } else { $note = 'Not allowed by this project (package.json).' }
            [pscustomobject]@{
                Id = (Get-PackageUpdateId $r); Kind = $(if ($project) { 'Project package' } elseif ([string]$r.Scope -eq 'Tool') { 'Tool' } else { 'Global package' })
                Name = [string]$r.Name; Where = [string]$r.Owner; Version = [string]$r.Version; Available = $(if ($can) { [string]$o.Wanted } else { [string]$o.Latest })
                Note = $note.Trim(); Selectable = [bool]$can; Recommended = [bool]($can -and -not $project); WingetId = ''; Unknown = $false
                Ecosystem = [string]$r.Ecosystem; Scope = [string]$r.Scope; Owner = [string]$r.Owner; Location = [string]$r.Location; Folder = [string]$r.Folder
            }
        }
    }
}

function ConvertTo-ProgramUpdate($U) {
    $store = ([string]$U.Source -eq 'msstore')
    [pscustomobject]@{
        Id = 'app|' + [string]$U.Id; Kind = 'Program'; Name = [string]$U.Name; Where = 'This PC'; Version = [string]$U.Version; Available = [string]$U.Available
        Note = $(if ($store) { 'Comes from the Microsoft Store. Update it there.' } else { [string]$U.Note })
        Selectable = [bool]($U.Selectable -and -not $store); Recommended = [bool]($U.InAll -and -not $store); WingetId = [string]$U.Id; Unknown = [bool]$U.Unknown
        Ecosystem = ''; Scope = ''; Owner = ''; Location = ''; Folder = ''
    }
}

# The whole check: @{ Rows; Problems }. One source failing (no internet, a broken tool) never hides the others.
function Get-AllUpdates {
    param([string]$WingetPath, $Inventory, [hashtable]$ExeMap = @{}, [scriptblock]$Progress)
    $rows = New-Object Collections.Generic.List[object]; $problems = New-Object Collections.Generic.List[string]
    if ($Progress) { & $Progress 'Checking programs (winget)' }
    try { foreach ($u in @((Get-WingetUpgrades $WingetPath).Rows)) { if ($null -ne $u) { $rows.Add((ConvertTo-ProgramUpdate $u)) } } } catch { $problems.Add("Programs: $($_.Exception.Message)") }
    try {
        if ($null -eq $Inventory) { $s = Get-PccSettings; $Inventory = @(Get-PackageInventory -ProjectRoots @($s.ActiveProjectRoots) -DevRoot $s.DevRoot) }
        foreach ($u in @(Get-PackageUpdates -Inventory $Inventory -ExeMap $ExeMap -Problems $problems -Progress $Progress)) { if ($null -ne $u) { $rows.Add($u) } }
    } catch { $problems.Add("Packages: $($_.Exception.Message)") }
    [pscustomobject]@{ Rows = $rows.ToArray(); Problems = $problems.ToArray() }
}

# ---- Stored result (Logs\Checks\Updates.json): shown at once on the next start ----
function Read-UpdatesCache {
    $c = Read-CheckCache 'Updates'
    if ($null -eq $c) { return $null }
    $problems = @()
    try { $o = ConvertFrom-Json -InputObject (Get-Content -LiteralPath (Get-CheckCachePath 'Updates') -Raw); if ($o.PSObject.Properties['Problems']) { $problems = @(foreach ($p in $o.Problems) { [string]$p }) } } catch { }
    [pscustomobject]@{ Time = $c.Time; Rows = @(foreach ($r in $c.Rows) { if ($null -ne $r) { $r } }); Problems = $problems }
}

# When is the next automatic check due? Never while an operation or another check runs.
# At start: when the last result is older than 30 minutes. While open: every $Hours. After a failed check: 30 minutes later.
function Test-UpdateCheckDue([datetime]$Now, $LastResult, $LastAttempt, [bool]$Enabled, [bool]$Busy, [double]$Hours = 3) {
    if (-not $Enabled -or $Busy) { return $false }
    if ($null -eq $LastAttempt) { return ($null -eq $LastResult -or ($Now - [datetime]$LastResult).TotalMinutes -ge 30 -or [datetime]$LastResult -gt $Now) }
    if (($Now - [datetime]$LastAttempt).TotalMinutes -lt 30) { return $false }
    ($null -eq $LastResult -or ($Now - [datetime]$LastResult).TotalHours -ge $Hours)
}
