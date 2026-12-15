#requires -Version 5.1
# The other ways a program starts with the PC (1.16.0): Windows services, scheduled tasks that run at startup or
# sign-in, Microsoft Store apps and policy Run entries. Adds them to the entries of StartupManager.ps1.
# Only services of installed programs can be changed here: "off" sets the start type to Manual (the service can
# still be started when its program needs it), "on" puts back the automatic start it had. Windows, Microsoft,
# security and driver services are view only. A running service is never stopped and nothing is deleted.
# Needs StartupManager.ps1. ASCII-only on purpose.

# Services this app set to Manual, with the start type to put back (value name = service, data = Auto | AutoDelayed).
# In HKLM because the change is for the whole PC and is made with administrator rights.
$script:ServiceRecordKey = 'HKLM:\SOFTWARE\PC Control Center\StartupServices'

# --- Read (each source separately, so one failure never hides the others) ---
function Get-ServiceFacts {
    Get-CimInstance Win32_Service -Property Name, DisplayName, StartMode, State, PathName, DelayedAutoStart -ErrorAction Stop
}

function Get-ServiceRecord {
    $h = @{}
    if (Test-Path -LiteralPath $script:ServiceRecordKey) {
        $k = Get-Item -LiteralPath $script:ServiceRecordKey
        foreach ($n in $k.GetValueNames()) { $v = [string]$k.GetValue($n); if ($v -cin @('Auto', 'AutoDelayed')) { $h[$n] = $v } }
    }
    $h
}

# Folders of the antivirus and firewall products registered with Windows Security.
function Get-SecurityProductFolders {
    foreach ($c in @('AntiVirusProduct', 'FirewallProduct')) {
        foreach ($p in @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName $c -ErrorAction SilentlyContinue)) {
            $exe = Get-CommandExecutable ([string]$p.pathToSignedReportingExe)
            if ($exe -match '^[A-Za-z]:\\.+\\') { Split-Path -Parent $exe }
        }
    }
}

function Test-ServiceLaunchProtected([string]$Name) {
    $k = Get-Item -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$Name" -ErrorAction SilentlyContinue
    [bool]($k -and $k.GetValue('LaunchProtected'))
}

# Who owns a service. '' = an installed program (may be changed); otherwise the reason it is view only.
function Get-ServiceProtection([string]$Name, [string]$Title, [string]$Exe, [string]$Publisher, [string[]]$SecurityFolders = @(), [bool]$LaunchProtected = $false) {
    $win = $env:SystemRoot.TrimEnd('\') + '\'
    if (-not $Exe) { return 'Unknown program' }
    if ($Publisher -match '^Microsoft( |$)' -or $Exe -match '\\svchost\.exe$') { return 'Windows' }
    if ($LaunchProtected) { return 'Security' }
    foreach ($f in $SecurityFolders) { if ($f -and $Exe.StartsWith($f.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { return 'Security' } }
    $all = "$Name|$Title|$Exe|$Publisher"
    if ($all -match '(?i)antivirus|anti-?malware|firewall|endpoint (security|protection)|bitdefender|\bavast\b|\bAVG\b|\bavira\b|\bESET\b|kaspersky|malwarebytes|mcafee|norton|symantec|sophos|crowdstrike|sentinelone|f-secure|withsecure|trend micro|webroot|panda security') { return 'Security' }
    if ($Exe.StartsWith($win, [StringComparison]::OrdinalIgnoreCase)) { return 'Driver' }
    if ($all -match '(?i)\b(nvidia|AMD|advanced micro devices|intel|realtek|synaptics|qualcomm|mediatek|broadcom|elan microelectronics)\b') { return 'Driver' }
    ''
}

function New-SystemStartupEntry([string]$Kind, [string]$Name, [string]$Title, [bool]$Enabled, [string]$Where, [string]$Type, [string]$Command, [string]$Publisher, [string]$Locked, [string]$Scope = 'Machine') {
    [pscustomobject]@{
        Name = $Name; Title = $(if ($Title) { $Title } else { $Name }); Enabled = $Enabled; Status = $(if ($Enabled) { 'On' } else { 'Off' })
        Where = $Where; Scope = $Scope; Kind = $Kind; Type = $Type; Command = $Command; Publisher = $Publisher
        NeedsAdmin = ($Kind -eq 'Service'); CanChange = (-not $Locked); Locked = $Locked; BuiltIn = ($Locked -eq 'Windows')
    }
}

# Services that start with the PC, plus the ones this app turned off.
function Get-ServiceStartupEntries {
    $record = Get-ServiceRecord; $sec = $null
    foreach ($s in @(Get-ServiceFacts)) {
        $on = ($s.StartMode -eq 'Auto')
        if (-not $on -and -not $record.ContainsKey([string]$s.Name)) { continue }
        if ($null -eq $sec) { $sec = @(Get-SecurityProductFolders) }
        $exe = Get-CommandExecutable ([string]$s.PathName); $pub = Get-StartupPublisher $exe
        $locked = Get-ServiceProtection ([string]$s.Name) ([string]$s.DisplayName) $exe $pub $sec (Test-ServiceLaunchProtected ([string]$s.Name))
        $where = $(if (-not $on) { "Windows services ($(([string]$s.StartMode).ToLowerInvariant()))" } elseif ($s.DelayedAutoStart) { 'Windows services (delayed)' } else { 'Windows services' })
        New-SystemStartupEntry 'Service' ([string]$s.Name) ([string]$s.DisplayName) $on $where 'Service' ([string]$s.PathName) $pub $locked
    }
}

# Scheduled tasks with an active "at startup" (8) or "at sign-in" (9) trigger. Windows only shows the tasks this user may see.
function Get-TaskFacts {
    $svc = New-Object -ComObject Schedule.Service; $svc.Connect()
    $todo = New-Object 'System.Collections.Generic.Queue[object]'; $todo.Enqueue($svc.GetFolder('\'))
    while ($todo.Count) {
        $f = $todo.Dequeue()
        foreach ($sub in @($f.GetFolders(0))) { if ($sub) { $todo.Enqueue($sub) } }
        foreach ($t in @($f.GetTasks(1))) {
            if (-not $t) { continue }
            try {
                $d = $t.Definition; $when = ''
                foreach ($g in @($d.Triggers)) { if ($g -and $g.Enabled -and $g.Type -in @(8, 9)) { $when = $(if ($g.Type -eq 8) { 'at startup' } else { 'at sign-in' }); break } }
                if (-not $when) { continue }
                $cmd = ''
                foreach ($a in @($d.Actions)) { if ($a -and $a.Type -eq 0) { $cmd = ('"{0}" {1}' -f ([string]$a.Path).Trim('"'), [string]$a.Arguments).Trim(); break } }
                [pscustomobject]@{ Path = [string]$t.Path; Name = [string]$t.Name; Enabled = [bool]$t.Enabled; When = $when; Command = $cmd; Author = [string]$d.RegistrationInfo.Author }
            } catch { Write-Verbose "Task skipped: $($_.Exception.Message)" }
        }
    }
}
function Get-TaskStartupEntries {
    foreach ($t in @(Get-TaskFacts)) {
        $pub = Get-StartupPublisher (Get-CommandExecutable $t.Command)
        if (-not $pub) { $pub = $(if ($t.Author -match '^\$\(@') { '' } else { $t.Author }) }
        $locked = $(if ($t.Path -like '\Microsoft\*') { 'Windows' } else { 'Use Task Scheduler' })
        New-SystemStartupEntry 'Task' $t.Path $t.Name $t.Enabled "Task Scheduler ($($t.When))" 'Scheduled task' $t.Command $pub $locked
    }
}

# Store apps: Windows keeps one State per startup task. 2 = on, 4 = on by policy; 0, 1 and 3 = off.
function Get-StoreStartupEntries([string]$Root = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData') {
    if (-not (Test-Path -LiteralPath $Root)) { return }
    foreach ($pkg in @(Get-ChildItem -LiteralPath $Root -ErrorAction Stop)) {
        foreach ($k in @(Get-ChildItem -LiteralPath $pkg.PSPath -ErrorAction SilentlyContinue)) {
            $state = $k.GetValue('State'); if ($state -isnot [int]) { continue }
            $id = ($pkg.PSChildName -split '_')[0]; $dot = $id.IndexOf('.')
            $title = $(if ($dot -gt 0) { $id.Substring($dot + 1) } else { $id }) -creplace '(?<=[a-z])(?=[A-Z])', ' '
            New-SystemStartupEntry 'Store' "$($pkg.PSChildName)\$($k.PSChildName)" $title ($state -in @(2, 4)) 'Your sign-in (Store app)' 'Store app' $k.PSChildName $(if ($dot -gt 0) { $id.Substring(0, $dot) } else { '' }) 'Use Windows startup settings' 'User'
        }
    }
}

# Run entries set by policy (by an organisation, or by some programs). Windows has no on/off switch for these.
function Get-PolicyStartupEntries([string]$UserHive = 'HKCU:\', [string]$MachineHive = 'HKLM:\') {
    foreach ($h in @(@('User', $UserHive), @('Machine', $MachineHive))) {
        $p = Join-Path $h[1] 'Software\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run'
        if (-not (Test-Path -LiteralPath $p)) { continue }
        $k = Get-Item -LiteralPath $p
        foreach ($n in @($k.GetValueNames() | Where-Object { $_ })) {
            $cmd = [string]$k.GetValue($n, '', 'DoNotExpandEnvironmentNames')
            New-SystemStartupEntry 'Policy' $n '' $true 'Policy (registry)' 'Policy' $cmd (Get-StartupPublisher (Get-CommandExecutable $cmd)) 'Set by policy' $h[0]
        }
    }
}

# Everything that starts with the PC. Problems names each source that could not be read: the list is then incomplete.
function Get-StartupReport {
    $all = New-Object 'System.Collections.Generic.List[object]'; $problems = New-Object 'System.Collections.Generic.List[string]'
    $sources = [ordered]@{
        'sign-in entries' = { Get-StartupEntries | ForEach-Object { Add-Member -InputObject $_ -PassThru -NotePropertyMembers @{ Title = ($_.Name -replace '\.lnk$', ''); Type = 'Sign-in entry'; CanChange = $true; Locked = ''; BuiltIn = $false } } }
        'policy entries' = { Get-PolicyStartupEntries }
        'Store apps' = { Get-StoreStartupEntries }
        'services' = { Get-ServiceStartupEntries }
        'scheduled tasks' = { Get-TaskStartupEntries }
    }
    foreach ($n in $sources.Keys) {
        try { foreach ($e in @(& $sources[$n])) { if ($e) { $all.Add($e) } } } catch { $problems.Add("$n ($($_.Exception.Message.Trim()))") }
    }
    [pscustomobject]@{ Entries = $all.ToArray(); Problems = $problems.ToArray() }
}

# --- Change (services only) -------------------------------------------------
function Test-StartupAdmin {
    (New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
function Invoke-ServiceConfig([string]$Name, [string]$Start) {
    $o = & (Join-Path $env:SystemRoot 'System32\sc.exe') config $Name 'start=' $Start
    if ($LASTEXITCODE -ne 0) { throw "Windows refused the change (code $LASTEXITCODE): $((@($o) -join ' ').Trim())" }
}
function Save-ServiceRecord([string]$Name, [string]$Start) {
    if (-not (Test-Path -LiteralPath $script:ServiceRecordKey)) { [void](New-Item -Path $script:ServiceRecordKey -Force) }
    Set-ItemProperty -LiteralPath $script:ServiceRecordKey -Name $Name -Value $Start -Type String
}

# One service on or off. It must be in the list, exactly as named, and belong to an installed program.
function Set-ServiceStartupState([string]$Name, [bool]$Enable) {
    $e = @(Get-ServiceStartupEntries | Where-Object { $_.Name -ceq $Name }) | Select-Object -First 1
    if (-not $e) { throw "No startup service '$Name' found." }
    if (-not $e.CanChange) { throw "'$($e.Title)' is view only here ($($e.Locked)). Nothing was changed." }
    if ($Name -match '["\\/*?]') { throw 'This service name cannot be changed safely.' }
    if (-not (Test-StartupAdmin)) { throw 'Changing a service needs administrator rights.' }
    if ($Enable) {
        $was = (Get-ServiceRecord)[$Name]
        Invoke-ServiceConfig $Name $(if ($was -ceq 'AutoDelayed') { 'delayed-auto' } else { 'auto' })
    } else {
        # The record is written first: if it cannot be saved, the service is left alone and stays in the list.
        $f = @(Get-ServiceFacts | Where-Object { $_.Name -ceq $Name }) | Select-Object -First 1
        Save-ServiceRecord $Name $(if ($f.DelayedAutoStart) { 'AutoDelayed' } else { 'Auto' })
        Invoke-ServiceConfig $Name 'demand'
    }
    $after = @(Get-ServiceStartupEntries | Where-Object { $_.Name -ceq $Name }) | Select-Object -First 1
    if (-not $after -or $after.Enabled -ne $Enable) { throw "The change to '$($e.Title)' could not be verified." }
    $after
}
