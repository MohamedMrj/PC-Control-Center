#requires -Version 5.1
# Configuration profiles (1.18.0): a small JSON file with the choices a new user would otherwise make one by one.
# Profiles\*.json ship with the app and are offered in the first-time setup; Settings can save and load one.
# A profile holds portable choices only. It never holds a drive identity, a history, a list of programs or a
# command, and reading one never runs anything: unknown keys are ignored and every value is checked.
# Needs Common.ps1 and Setup.ps1. ASCII-only on purpose.

$script:ProfileFormat = 'pcc-profile-1'

function Get-ProfileFolder { Join-Path (Split-Path -Parent $PSScriptRoot) 'Profiles' }

# Only these two variables are filled in. Everything else in a path is taken literally.
function Expand-ProfilePath([string]$Path) {
    $p = $Path
    foreach ($v in @('SystemDrive', 'USERPROFILE')) { $p = [regex]::Replace($p, "(?i)%$v%", [string][Environment]::GetEnvironmentVariable($v).Replace('$', '$$')) }
    $p
}
# The reverse, so a saved profile works for another user on another PC.
function Compress-ProfilePath([string]$Path) {
    foreach ($v in @('USERPROFILE', 'SystemDrive')) {
        $r = ([string][Environment]::GetEnvironmentVariable($v)).TrimEnd([char]92)
        if ($r -and ($Path.Equals($r, 'OrdinalIgnoreCase') -or $Path.StartsWith($r + [char]92, 'OrdinalIgnoreCase'))) { return "%$v%" + $Path.Substring($r.Length) }
    }
    $Path
}

# Returns the checked value, or throws a plain sentence.
function Test-ProfileValue([string]$Key, $Value) {
    $range = @{ AlertFreePercent = @(1, 90); AlertFreeGB = @(1, 2000); InactiveDays = @(1, 3650) }
    if ($range.ContainsKey($Key)) {
        $r = $range[$Key]
        if (-not ($Value -is [int] -or $Value -is [long]) -or $Value -lt $r[0] -or $Value -gt $r[1]) { throw "$Key must be a whole number from $($r[0]) to $($r[1])." }
        return [int]$Value
    }
    if ($Key -in @('ShowAdvanced', 'AutoUpdateCheck')) { if ($Value -isnot [bool]) { throw "$Key must be true or false." }; return $Value }
    if ($Key -eq 'Theme') { if ($Value -isnot [string] -or $Value -notin @('Light', 'Dark')) { throw 'Theme must be Light or Dark.' }; return $(if ($Value -eq 'Dark') { 'Dark' } else { 'Light' }) }
    if ($Key -eq 'DevRoot') { if ($Value -isnot [string] -or -not $Value.Trim() -or $Value.Length -gt 200) { throw 'DevRoot must be a folder path.' }; return $Value.Trim() }
    throw "Unknown setting: $Key"
}

function Read-PccProfile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Profile not found: $Path" }
    if ((Get-Item -LiteralPath $Path).Length -gt 64KB) { throw 'This file is too large to be a profile.' }
    try { $d = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)) } catch { throw 'This file is not a valid profile (it is not readable JSON).' }
    if ($null -eq $d -or -not $d.PSObject.Properties['Format'] -or [string]$d.Format -ne $script:ProfileFormat) { throw 'This file is not a PC Control Center profile.' }
    $text = { param($n, $max) if ($d.PSObject.Properties[$n]) { $t = ([string]$d.$n -replace '[\x00-\x1f]', ' ').Trim(); if ($t.Length -gt $max) { $t.Substring(0, $max) } else { $t } } else { '' } }
    $values = [ordered]@{}
    if ($d.PSObject.Properties['Settings'] -and $null -ne $d.Settings) {
        foreach ($k in @('DevRoot', 'Theme', 'ShowAdvanced', 'AutoUpdateCheck', 'AlertFreePercent', 'AlertFreeGB', 'InactiveDays')) {
            if ($d.Settings.PSObject.Properties[$k]) { $values[$k] = Test-ProfileValue $k $d.Settings.$k }
        }
    }
    $name = & $text 'Name' 60
    if (-not $name) { $name = [IO.Path]::GetFileNameWithoutExtension($Path) }
    [pscustomobject]@{
        Name = $name; Description = (& $text 'Description' 300); Order = $(if ($d.PSObject.Properties['Order'] -and $d.Order -is [int]) { $d.Order } else { 100 })
        UsesProjects = $(if ($d.PSObject.Properties['UsesProjects'] -and $d.UsesProjects -is [bool]) { $d.UsesProjects } else { $true }); Settings = $values; Path = $Path
    }
}

# The profiles offered in setup. A damaged file is left out, never fatal.
function Get-PccProfiles([string]$Folder = (Get-ProfileFolder)) {
    if (-not (Test-Path -LiteralPath $Folder -PathType Container)) { return }
    $all = foreach ($f in @(Get-ChildItem -LiteralPath $Folder -Filter '*.json' -File)) { try { Read-PccProfile $f.FullName } catch { } }
    $all | Sort-Object Order, Name
}

# Puts a profile into a settings object. Returns the settings and a note about anything that does not fit this PC.
function Merge-PccProfile($Settings, $ProfileData) {
    $note = ''
    foreach ($k in $ProfileData.Settings.Keys) {
        if ($k -ne 'DevRoot') { $Settings[$k] = $ProfileData.Settings[$k]; continue }
        $p = Expand-ProfilePath $ProfileData.Settings.DevRoot
        $err = Test-DevRootValid $p
        if ($err) { $note = "The development folder in this profile ($p) does not fit this PC, so yours was kept. $err"; continue }
        $root = [IO.Path]::GetFullPath($p).TrimEnd([char]92)
        # The same folder: keep any project folders that were added by hand.
        if ($root -ne [string]$Settings.DevRoot) { $Settings.DevRoot = $root; $Settings.ActiveProjectRoots = @($root + '\ActiveProjects'); $Settings.RestoreRoot = $root + '\ActiveProjects' }
    }
    [pscustomobject]@{ Settings = $Settings; Note = $note }
}

# What is saved to a file: the portable choices and nothing else.
function New-PccProfile($Settings, [string]$Name) {
    [pscustomobject][ordered]@{
        Format = $script:ProfileFormat; Name = $Name; Description = 'Saved from PC Control Center.'; UsesProjects = $true
        Settings = [pscustomobject][ordered]@{
            DevRoot = (Compress-ProfilePath ([string]$Settings.DevRoot)); Theme = [string]$Settings.Theme; ShowAdvanced = [bool]$Settings.ShowAdvanced
            AutoUpdateCheck = [bool]$Settings.AutoUpdateCheck; AlertFreePercent = [int]$Settings.AlertFreePercent; AlertFreeGB = [int]$Settings.AlertFreeGB; InactiveDays = [int]$Settings.InactiveDays
        }
    }
}
