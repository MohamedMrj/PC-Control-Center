# Pester 3.4 syntax. Services, tasks, Store apps and policy entries on the Startup page (1.16.0).
# Fake services and fake registry keys only: no real service is read for a change or changed.
$app = Split-Path -Parent $PSScriptRoot
$engine = Join-Path $app 'Engine'

Describe 'Startup: services, tasks and Store apps (1.16.0)' {
    Set-StrictMode -Version 2
    . "$engine\StartupManager.ps1"
    . "$engine\StartupSystem.ps1"
    $root = 'HKCU:\Software\PccTest-' + [guid]::NewGuid().ToString('N')
    $script:ServiceRecordKey = "$root\Services"
    $script:calls = @(); $script:admin = $true; $script:refuse = $false
    function New-Svc($n, $path, $mode = 'Auto', $delayed = $false) { [pscustomobject]@{ Name = $n; DisplayName = "$n display"; StartMode = $mode; State = 'Running'; PathName = $path; DelayedAutoStart = $delayed } }
    $script:svcs = @(
        (New-Svc 'RemoteMouseService' 'C:\Program Files (x86)\Remote Mouse\RemoteMouseService.exe')
        (New-Svc 'Slow Service' '"C:\Program Files\Slow\slow.exe" /svc' 'Auto' $true)
        (New-Svc 'Dnscache' 'C:\WINDOWS\system32\svchost.exe -k NetworkService')
        (New-Svc 'OnDemand' 'C:\Program Files\X\x.exe' 'Manual')
        (New-Svc 'AvSvc' 'C:\Program Files\Guard\guard.exe')
    )
    function Get-ServiceFacts { $script:svcs }
    function Get-SecurityProductFolders { 'C:\Program Files\Guard' }
    function Test-ServiceLaunchProtected { $false }
    function Test-StartupAdmin { $script:admin }
    function Invoke-ServiceConfig([string]$Name, [string]$Start) {
        $script:calls += "$Name=$Start"; if ($script:refuse) { return }
        $s = $script:svcs | Where-Object { $_.Name -ceq $Name }
        $s.StartMode = $(if ($Start -eq 'demand') { 'Manual' } else { 'Auto' }); $s.DelayedAutoStart = ($Start -eq 'delayed-auto')
    }

    It 'lists automatic services, not the ones that start on demand' {
        $e = @(Get-ServiceStartupEntries); $e.Count | Should Be 4
        $rm = $e | Where-Object { $_.Name -eq 'RemoteMouseService' }
        $rm.Enabled | Should Be $true; $rm.CanChange | Should Be $true; $rm.NeedsAdmin | Should Be $true; $rm.Type | Should Be 'Service'
        @($e | Where-Object { $_.Name -eq 'OnDemand' }).Count | Should Be 0
    }
    It 'protects Windows, Microsoft, security and driver services' {
        Get-ServiceProtection 'a' 'A' 'C:\Windows\System32\svchost.exe' '' | Should Be 'Windows'
        Get-ServiceProtection 'edgeupdate' 'Edge' 'C:\Program Files (x86)\Microsoft\EdgeUpdate\u.exe' 'Microsoft Corporation' | Should Be 'Windows'
        Get-ServiceProtection 'a' 'A' "$env:SystemRoot\System32\DriverStore\x\a.exe" 'Some Vendor' | Should Be 'Driver'
        Get-ServiceProtection 'NvContainerLocalSystem' 'NVIDIA LocalSystem Container' 'C:\Program Files\NVIDIA Corporation\nvcontainer.exe' '' | Should Be 'Driver'
        Get-ServiceProtection 'g' 'G' 'C:\Program Files\Guard\guard.exe' '' @('C:\Program Files\Guard') | Should Be 'Security'
        Get-ServiceProtection 'g' 'G' 'C:\Program Files\Guardian\g.exe' '' @('C:\Program Files\Guard') | Should Be ''
        Get-ServiceProtection 'g' 'G' 'C:\x\g.exe' '' @() $true | Should Be 'Security'
        Get-ServiceProtection 'm' 'Malwarebytes Service' 'C:\Program Files\M\m.exe' '' | Should Be 'Security'
        Get-ServiceProtection 'a' 'A' '' '' | Should Be 'Unknown program'
        Get-ServiceProtection 'Tailscale' 'Tailscale' 'C:\Program Files\Tailscale\tailscaled.exe' 'Tailscale Inc.' | Should Be ''
    }
    It 'turns a service off (Manual), keeps it in the list as Off, and turns it on again' {
        $script:calls = @()
        (Set-ServiceStartupState 'RemoteMouseService' $false).Status | Should Be 'Off'
        @(Get-ServiceStartupEntries | Where-Object { $_.Name -eq 'RemoteMouseService' })[0].Where | Should Match 'manual'
        (Set-ServiceStartupState 'RemoteMouseService' $true).Status | Should Be 'On'
        $script:calls -join ',' | Should Be 'RemoteMouseService=demand,RemoteMouseService=auto'
    }
    It 'puts a delayed start back as delayed' {
        $script:calls = @()
        [void](Set-ServiceStartupState 'Slow Service' $false); [void](Set-ServiceStartupState 'Slow Service' $true)
        $script:calls -join ',' | Should Be 'Slow Service=demand,Slow Service=delayed-auto'
    }
    It 'refuses protected, unlisted and wildcard names and changes nothing' {
        $script:calls = @()
        { Set-ServiceStartupState 'Dnscache' $false } | Should Throw 'view only'
        { Set-ServiceStartupState 'AvSvc' $false } | Should Throw 'view only'
        { Set-ServiceStartupState 'OnDemand' $true } | Should Throw 'No startup service'
        { Set-ServiceStartupState 'Remote*' $false } | Should Throw 'No startup service'
        { Set-ServiceStartupState 'remotemouseservice' $false } | Should Throw 'No startup service'
        $script:calls.Count | Should Be 0
    }
    It 'needs administrator rights' {
        $script:admin = $false; $script:calls = @()
        try { { Set-ServiceStartupState 'RemoteMouseService' $false } | Should Throw 'administrator' } finally { $script:admin = $true }
        $script:calls.Count | Should Be 0
    }
    It 'reports a change that did not happen' {
        $script:refuse = $true
        try { { Set-ServiceStartupState 'RemoteMouseService' $false } | Should Throw 'could not be verified' } finally { $script:refuse = $false }
    }
    It 'reads Store apps: 2 and 4 are on, the rest off, and they are view only' {
        $i = 0
        foreach ($st in 0, 1, 2, 3, 4) { $p = "$root\Store\Vendor.MyApp$($st)_abc\Task$st"; [void](New-Item -Path $p -Force); Set-ItemProperty -LiteralPath $p -Name State -Value $st -Type DWord; $i++ }
        [void](New-Item -Path "$root\Store\Vendor.NoTask_abc\Other" -Force)
        $e = @(Get-StoreStartupEntries "$root\Store"); $e.Count | Should Be 5
        (@($e | Where-Object { $_.Enabled } | ForEach-Object { $_.Command }) -join ',') | Should Be 'Task2,Task4'
        @($e | Where-Object { $_.CanChange }).Count | Should Be 0
        $e[0].Title | Should Be 'My App0'
        @(Get-StoreStartupEntries "$root\Nope").Count | Should Be 0
    }
    It 'reads policy Run entries as view only' {
        $p = "$root\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run"; [void](New-Item -Path $p -Force); Set-ItemProperty -LiteralPath $p -Name 'Corp' -Value 'C:\c.exe'
        $e = @(Get-PolicyStartupEntries $root "$root\none"); $e.Count | Should Be 1; $e[0].CanChange | Should Be $false
    }
    It 'marks Windows tasks as built in and other tasks as view only here' {
        function Get-TaskFacts { [pscustomobject]@{ Path = '\Microsoft\Windows\T'; Name = 'T'; Enabled = $true; When = 'at sign-in'; Command = ''; Author = '' }; [pscustomobject]@{ Path = '\Vendor Task'; Name = 'Vendor Task'; Enabled = $false; When = 'at startup'; Command = '"C:\v.exe"'; Author = 'Vendor' } }
        $e = @(Get-TaskStartupEntries)
        $e[0].BuiltIn | Should Be $true; $e[1].BuiltIn | Should Be $false; $e[1].Status | Should Be 'Off'; $e[1].Publisher | Should Be 'Vendor'; $e[1].CanChange | Should Be $false
    }
    It 'names a source that could not be read and still lists the rest' {
        function Get-TaskFacts { throw 'task service down' }
        $r = Get-StartupReport
        $r.Problems.Count | Should Be 1; $r.Problems[0] | Should Match 'scheduled tasks.*task service down'
        @($r.Entries | Where-Object { $_.Name -eq 'RemoteMouseService' }).Count | Should Be 1
    }
    It 'never stops a service and never deletes anything' {
        $s = [IO.File]::ReadAllText("$engine\StartupSystem.ps1")
        foreach ($bad in @('Remove-Item', 'Stop-Service', 'StopService', 'sc.exe stop', 'sc.exe delete', '.Delete(', 'Invoke-Expression', "'disabled'")) { $s.IndexOf($bad, [StringComparison]::OrdinalIgnoreCase) | Should Be -1 }
    }
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Startup-Action.ps1 with a service (1.16.0, refusals only)' {
    It 'refuses a Windows service and a kind that is view only' {
        $err = ''
        try { & "$engine\Startup-Action.ps1" -Action Disable -Entry 'Machine|Service|Dnscache', 'Machine|Task|\X' -ResultFolder $TestDrive 6>$null } catch { $err = $_.Exception.Message }
        $err | Should Match '2 of 2 startup changes failed'
        $d = Get-Content (Join-Path $TestDrive 'StartupResult.json') -Raw | ConvertFrom-Json
        @($d.Rows)[0].Note | Should Match 'view only'; @($d.Rows)[1].Note | Should Match 'Not a valid'
        (Get-Service Dnscache).StartType | Should Be 'Automatic'
    }
}
