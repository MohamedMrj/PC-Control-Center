# Pester 3.4 syntax. winget results, the "install folder required" case (Battle.net) and
# a fake winget end to end. Nothing here installs anything: a .cmd stands in for winget and
# all logs go to a throw-away LOCALAPPDATA under TestDrive.
$engine = Join-Path (Split-Path -Parent $PSScriptRoot) 'Engine'
$app = Split-Path -Parent $PSScriptRoot

Describe 'winget exit codes' {
    . "$engine\Winget.ps1"
    It 'recognises the code from the Battle.net failure (-1978335137) as "install folder required"' {
        $i = Get-WingetExitInfo -1978335137
        $i.Name | Should Be 'LOCATION_REQUIRED'; $i.NeedsLocation | Should Be $true; $i.Hex | Should Be '0x8A15005F'
    }
    It 'accepts the same code as unsigned, as text, and as a long' {
        (Get-WingetExitInfo 2316632159).NeedsLocation | Should Be $true
        (Get-WingetExitInfo '-1978335137').NeedsLocation | Should Be $true
        (Get-WingetExitInfo ([int64]-1978335137)).NeedsLocation | Should Be $true
    }
    It 'treats 0 as success and never as a location problem' { $i = Get-WingetExitInfo 0; $i.Name | Should Be 'OK'; $i.NeedsLocation | Should Be $false }
    It 'handles null, empty and garbage without throwing' {
        foreach ($v in @($null, '', 'abc', '1.5', ' ')) { { Get-WingetExitInfo $v } | Should Not Throw; (Get-WingetExitInfo $v).NeedsLocation | Should Be $false }
    }
    It 'explains an unknown code with its hex form' {
        $i = Get-WingetExitInfo 12345
        $i.Known | Should Be $false; $i.Message | Should Match '0x00003039'
    }
    It 'gives every known code a message and a fix' {
        foreach ($k in $script:WingetCodes.Keys) { $script:WingetCodes[$k].Message.Length | Should BeGreaterThan 10; $script:WingetCodes[$k].Fix.Length | Should BeGreaterThan 10 }
    }
    It 'formats hex for negative, zero and extreme values' {
        ConvertTo-WingetHex 0 | Should Be '0x00000000'
        ConvertTo-WingetHex -1 | Should Be '0xFFFFFFFF'
        ConvertTo-WingetHex ([int]::MinValue) | Should Be '0x80000000'
    }
}

Describe 'Install folder for packages that insist on one' {
    . "$engine\Winget.ps1"
    It 'builds a folder from the package id' { Get-AutoInstallLocation 'C:\Software\Apps' 'Blizzard.BattleNet' | Should Be 'C:\Software\Apps\Blizzard.BattleNet' }
    It 'never lets an id escape the root or use reserved names' {
        (Get-SafeFolderName '..\..\Windows') | Should Not Match '[\\/:]'
        (Get-SafeFolderName 'a/b\c:d*e?f"g<h>i|j') | Should Not Match '[\\/:*?"<>|]'
        (Get-SafeFolderName 'CON') | Should Be '_CON'
        (Get-SafeFolderName 'nul.txt') | Should Be '_nul.txt'
        (Get-SafeFolderName '') | Should Be 'App'
        (Get-SafeFolderName '...') | Should Be 'App'
        (Get-SafeFolderName ('x' * 500)).Length | Should Be 60
    }
    It 'refuses a missing, relative or network root' {
        { Get-AutoInstallLocation '' 'A.B' } | Should Throw
        { Get-AutoInstallLocation 'Apps' 'A.B' } | Should Throw
        { Get-AutoInstallLocation '\\server\share' 'A.B' } | Should Throw
    }
    It 'creates the folder once and tolerates it already existing' {
        $p = Join-Path $TestDrive 'apps\X.Y'
        New-AutoInstallFolder $p | Should Be $p; Test-Path $p | Should Be $true
        { New-AutoInstallFolder $p } | Should Not Throw
    }
}

Describe 'CLIXML error text (regression: raw XML shown in the Activity page)' {
    . "$engine\Worker.ps1"
    $ns = 'xmlns="http://schemas.microsoft.com/powershell/2004/04"'
    It 'shows warnings as readable text, not XML' {
        $p = Join-Path $TestDrive 'w.txt'
        Set-Content $p "#< CLIXML`r`n<Objs Version=`"1.1.0.1`" $ns><S S=`"warning`">Winget did not report success (exit code: -1978335137). Review its output.</S></Objs>"
        $t = Read-TaskErrors $p
        $t | Should Match 'Warning: Winget did not report success'
        $t | Should Not Match '<Objs|CLIXML|<S '
    }
    It 'decodes _x000D__x000A_ line breaks' {
        $p = Join-Path $TestDrive 'e.txt'
        Set-Content $p "#< CLIXML<Objs Version=`"1.1.0.1`" $ns><S S=`"Error`">first_x000D__x000A_second</S></Objs>"
        $t = Read-TaskErrors $p
        $t | Should Match 'Error: first'; $t | Should Match 'second'; $t | Should Not Match '_x000D_'
    }
    It 'drops progress and information records' {
        $p = Join-Path $TestDrive 'p.txt'
        Set-Content $p "#< CLIXML<Objs Version=`"1.1.0.1`" $ns><S S=`"progress`">x</S><S S=`"information`">y</S></Objs>"
        Read-TaskErrors $p | Should Be ''
    }
    It 'returns broken or hostile XML untouched instead of throwing' {
        $p = Join-Path $TestDrive 'b.txt'
        Set-Content $p '#< CLIXML<Objs><S S="Error">unclosed'
        { Read-TaskErrors $p } | Should Not Throw
        Read-TaskErrors $p | Should Match 'unclosed'
        Set-Content $p '#< CLIXML<!DOCTYPE x [<!ENTITY a "b">]><Objs><S S="Error">&a;</S></Objs>'
        { Read-TaskErrors $p } | Should Not Throw
    }
    It 'handles missing, empty and whitespace-only files' {
        Read-TaskErrors (Join-Path $TestDrive 'nope.txt') | Should Be ''
        Read-TaskErrors $null | Should Be ''
        $p = Join-Path $TestDrive 'ws.txt'; Set-Content $p '   '; Read-TaskErrors $p | Should Be ''
    }
}

Describe 'Install-Tracked with a fake winget (end to end)' {
    $script = Join-Path $engine 'Install-Tracked.ps1'
    $fakeDir = Join-Path $TestDrive 'fake'; New-Item -ItemType Directory $fakeDir | Out-Null
    # Behaves like Battle.net: fails with 0x8A15005F unless --location is given.
    $needsLoc = Join-Path $fakeDir 'winget-needsloc.cmd'
    [IO.File]::WriteAllText($needsLoc, "@echo off`r`necho ARGS: %*`r`necho %* | %SystemRoot%\System32\find.exe `"--location`" >nul`r`nif errorlevel 1 (echo This package requires an install location& exit /b -1978335137)`r`nexit /b 0`r`n")
    $ok = Join-Path $fakeDir 'winget-ok.cmd';       [IO.File]::WriteAllText($ok, "@echo off`r`necho ARGS: %*`r`nexit /b 0`r`n")
    $admin = Join-Path $fakeDir 'winget-admin.cmd'; [IO.File]::WriteAllText($admin, "@echo off`r`nexit /b -1978335207`r`n")
    $other = Join-Path $fakeDir 'winget-other.cmd'; [IO.File]::WriteAllText($other, "@echo off`r`nexit /b 7`r`n")
    $always = Join-Path $fakeDir 'winget-alwaysloc.cmd'; [IO.File]::WriteAllText($always, "@echo off`r`necho %* | %SystemRoot%\System32\find.exe `"--location`" >nul`r`nexit /b -1978335137`r`n")
    $root = Join-Path $TestDrive 'apps'
    $fakeLocal = Join-Path $TestDrive 'localappdata'; New-Item -ItemType Directory $fakeLocal | Out-Null
    function Run-Tracked([string[]]$ArgList) {
        $old = $env:LOCALAPPDATA; $env:LOCALAPPDATA = $fakeLocal
        try { $ErrorActionPreference = 'Continue'; $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script @ArgList 2>&1 | Out-String; $code = $LASTEXITCODE }
        finally { $env:LOCALAPPDATA = $old }
        [pscustomobject]@{ Out = $out; Code = $code }
    }
    It 'retries a package that needs an install folder, in the chosen root (the Battle.net case)' {
        $r = Run-Tracked @('-Id', 'Blizzard.BattleNet', '-Apply', '-DashboardConfirmed', '-AutoLocationRoot', $root, '-WingetPath', $needsLoc)
        $r.Code | Should Be 0
        $r.Out | Should Match 'Retrying with: .*Blizzard\.BattleNet'
        $r.Out | Should Match '--location'
        Test-Path (Join-Path $root 'Blizzard.BattleNet') | Should Be $true
    }
    It 'fails with a plain explanation (not a raw code) when no install root is given' {
        $r = Run-Tracked @('-Id', 'Blizzard.BattleNet', '-Apply', '-DashboardConfirmed', '-WingetPath', $needsLoc)
        $r.Code | Should Not Be 0
        $r.Out | Should Match 'requires an install folder'
        $r.Out | Should Match '0x8A15005F'
    }
    It 'does not retry when you chose a folder yourself' {
        $mine = Join-Path $TestDrive 'mine'; New-Item -ItemType Directory $mine | Out-Null
        $r = Run-Tracked @('-Id', 'A.B', '-Apply', '-DashboardConfirmed', '-Location', $mine, '-AutoLocationRoot', $root, '-WingetPath', $needsLoc)
        $r.Code | Should Be 0; $r.Out | Should Not Match 'Retrying'
    }
    It 'retries only once, then reports the failure' {
        $r = Run-Tracked @('-Id', 'A.B', '-Apply', '-DashboardConfirmed', '-AutoLocationRoot', $root, '-WingetPath', $always)
        $r.Code | Should Not Be 0; ([regex]::Matches($r.Out, 'Retrying with')).Count | Should Be 1
    }
    It 'never retries for other errors, and explains them' {
        $r = Run-Tracked @('-Id', 'A.B', '-Apply', '-DashboardConfirmed', '-AutoLocationRoot', $root, '-WingetPath', $admin)
        $r.Code | Should Not Be 0; $r.Out | Should Not Match 'Retrying'; $r.Out | Should Match 'administrator'
        $r = Run-Tracked @('-Id', 'A.B', '-Apply', '-DashboardConfirmed', '-AutoLocationRoot', $root, '-WingetPath', $other)
        $r.Code | Should Not Be 0; $r.Out | Should Match 'failed with code 7'
    }
    It 'reports success normally and writes its records' {
        $r = Run-Tracked @('-Id', 'A.B', '-Apply', '-DashboardConfirmed', '-WingetPath', $ok)
        $r.Code | Should Be 0; $r.Out | Should Match 'Installation records'
    }
    It 'never auto-picks a folder for an uninstall' {
        $r = Run-Tracked @('-Id', 'A.B', '-Action', 'uninstall', '-Apply', '-DashboardConfirmed', '-AutoLocationRoot', $root, '-WingetPath', $needsLoc)
        $r.Out | Should Not Match 'Retrying'
    }
    It 'rejects a winget path that does not exist' {
        $r = Run-Tracked @('-Id', 'A.B', '-Apply', '-DashboardConfirmed', '-WingetPath', (Join-Path $TestDrive 'missing.cmd'))
        $r.Code | Should Not Be 0
    }
    It 'rejects dangerous package ids' {
        foreach ($bad in @('A.B; calc', 'A B', '..\x', 'a"b', '$(calc)')) {
            (Run-Tracked @('-Id', $bad, '-WingetPath', $ok)).Code | Should Not Be 0
        }
    }
}

Describe 'winget failure text for search and details' {
    . "$engine\Winget.ps1"
    It 'gives a sentence with the code for known, unknown and missing codes' {
        Get-WingetFailText -1978335212 'Package details' | Should Match 'Package details did not finish'
        Get-WingetFailText 99 'Search' | Should Match '0x00000063'
        { Get-WingetFailText $null } | Should Not Throw
    }
    It 'dashboard search and details tasks use it' {
        $d = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'Dashboard.ps1') -Raw
        # Search runs through Engine\Search-Apps.ps1 since 1.13.0.
        (Get-Content -LiteralPath "$engine\Search-Apps.ps1" -Raw).Contains("Get-WingetFailText `$r.Code 'Search'") | Should Be $true
        $d.Contains("Search-Apps.ps1'))+' -Query '") | Should Be $true
        $d.Contains('Get-WingetFailText $LASTEXITCODE "Package details"') | Should Be $true
    }
}

# ---- 1.13.1: a program that is already installed is reported as such, never as a failed install ----
Describe 'Installed state from winget list (1.13.1)' {
    . "$engine\Winget.ps1"
    $hdr4 = "Name          Id              Version`n" + ('-' * 40) + "`n"
    $hdr5 = "Name          Id              Version  Available Source`n" + ('-' * 56) + "`n"
    It 'reads name and version when no update exists (no Available column)' {
        $i = ConvertFrom-WingetListInfo ($hdr4 + "iVCam         e2eSoft.iVCam   7.2.5`n") 'e2eSoft.iVCam'
        $i.Name | Should Be 'iVCam'; $i.Version | Should Be '7.2.5'; $i.Available | Should Be ''
    }
    It 'reads the newer version when winget adds the Available column' {
        $i = ConvertFrom-WingetListInfo ($hdr5 + "iVCam         e2eSoft.iVCam   7.2.5    7.3.0     winget`n") 'e2eSoft.iVCam'
        $i.Available | Should Be '7.3.0'
    }
    It 'returns nothing when the package is not installed or the id differs' {
        ConvertFrom-WingetListInfo 'No installed package found matching input criteria.' 'e2eSoft.iVCam' | Should Be $null
        ConvertFrom-WingetListInfo ($hdr4 + "Other         Vendor.Other    1.0`n") 'e2eSoft.iVCam' | Should Be $null
    }
    It 'treats the update-not-applicable family as already installed' {
        $script:AlreadyInstalledCodes -contains (Get-WingetExitInfo -1978335189).Name | Should Be $true   # 0x8A15002B, the iVCam case
        $script:AlreadyInstalledCodes -contains (Get-WingetExitInfo -1978335135).Name | Should Be $true   # 0x8A150061
        $script:AlreadyInstalledCodes -contains (Get-WingetExitInfo -1978335207).Name | Should Be $false  # needs admin
    }
}

Describe 'Install of a program that is already installed (fake winget, 1.13.1)' {
    $script = Join-Path $engine 'Install-Tracked.ps1'
    $fakeDir = Join-Path $TestDrive 'fakeinst'; New-Item -ItemType Directory $fakeDir | Out-Null
    $have = Join-Path $fakeDir 'winget-have.cmd'
    [IO.File]::WriteAllText($have, "@echo off`r`nif `"%1`"==`"list`" goto list`r`necho Found an existing package already installed.`r`nexit /b -1978335189`r`n:list`r`necho Name          Id              Version`r`necho ----------------------------------------`r`necho iVCam         e2eSoft.iVCam   7.2.5`r`nexit /b 0`r`n")
    $gone = Join-Path $fakeDir 'winget-gone.cmd'
    [IO.File]::WriteAllText($gone, "@echo off`r`nif `"%1`"==`"list`" (echo No installed package found matching input criteria.& exit /b -1978335212)`r`nexit /b -1978335189`r`n")
    $fakeLocal = Join-Path $TestDrive 'localappdata2'; New-Item -ItemType Directory $fakeLocal | Out-Null
    function Run-Tracked2([string[]]$ArgList) {
        $old = $env:LOCALAPPDATA; $env:LOCALAPPDATA = $fakeLocal
        try { $ErrorActionPreference = 'Continue'; $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script @ArgList 2>&1 | Out-String; $code = $LASTEXITCODE }
        finally { $env:LOCALAPPDATA = $old }
        [pscustomobject]@{ Out = $out; Code = $code }
    }
    It 'reports "already installed" with the version read back, not a failure (the iVCam case)' {
        $rf = Join-Path $TestDrive 'have.json'
        $r = Run-Tracked2 @('-Id', 'e2eSoft.iVCam', '-Apply', '-DashboardConfirmed', '-WingetPath', $have, '-ResultFile', $rf)
        $r.Code | Should Be 0
        $r.Out | Should Match 'Already installed: iVCam 7\.2\.5'
        $r.Out | Should Not Match 'Installation did not finish'
        (Get-Content $rf -Raw | ConvertFrom-Json).Outcome | Should Be 'AlreadyInstalled'
    }
    It 'still fails when winget says so but the program cannot be found afterwards' {
        $r = Run-Tracked2 @('-Id', 'e2eSoft.iVCam', '-Apply', '-DashboardConfirmed', '-WingetPath', $gone)
        $r.Code | Should Not Be 0
        $r.Out | Should Match 'Installation did not finish'
    }
    It 'Check-Installed.ps1 writes the installed state (read-only)' {
        $out = Join-Path $TestDrive 'chk'; New-Item -ItemType Directory $out | Out-Null
        $ErrorActionPreference = 'Continue'
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $engine 'Check-Installed.ps1') -Id 'e2eSoft.iVCam' -ResultFolder $out -WingetPath $have 2>&1 | Out-Null
        $c = Get-Content (Join-Path $out 'Installed.json') -Raw | ConvertFrom-Json
        $c.Installed | Should Be $true; $c.Version | Should Be '7.2.5'
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $engine 'Check-Installed.ps1') -Id 'e2eSoft.iVCam' -ResultFolder $out -WingetPath $gone 2>&1 | Out-Null
        (Get-Content (Join-Path $out 'Installed.json') -Raw | ConvertFrom-Json).Installed | Should Be $false
    }
    It 'the dashboard checks before every install and offers actions instead' {
        $d = [IO.File]::ReadAllText((Join-Path $app 'Dashboard.ps1'))
        $d | Should Match "if\(\`$action -eq 'install'\)\{ Start-InstallCheck \`$id \`$loc; return \}"
        $d | Should Match "Text='Show in installed list'"
        $d | Should Match "Confirm-PackageAction 'install' \`$p\.Id \`$p\.Loc"
    }
}
