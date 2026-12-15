# Pester 3.4 syntax. Updates page (1.15.0): parsers, the combined check, when it runs, and Update-Selected end to end.
# Fake winget, uv and npm only: nothing here updates anything real or uses the network. Everything is under TestDrive.
$app = Split-Path -Parent $PSScriptRoot
$engine = Join-Path $app 'Engine'

Describe 'Updates (1.15.0)' {
    . "$engine\Common.ps1"
    . "$engine\Winget.ps1"
    . "$engine\DevCaches.ps1"
    . "$engine\Packages.ps1"
    . "$engine\PackageActions.ps1"
    . "$engine\Updates.ps1"
    $realLocal = $env:LOCALAPPDATA
    $base = Join-Path $TestDrive 'up'
    $env:LOCALAPPDATA = "$base\Local"
    $fake = "$base\fake"; $web = "$base\Dev\ActiveProjects\web"; $py = "$base\Dev\ActiveProjects\api"
    New-Item -ItemType Directory -Path $fake, $web, "$base\Local\SystemManagement\Configuration" -Force | Out-Null
    Save-Json ([pscustomobject]@{ DevRoot = "$base\Dev"; ActiveProjectRoots = @("$base\Dev\ActiveProjects"); FirstRunDone = $true }) "$base\Local\SystemManagement\Configuration\Settings.json"

    function Reset-Web {
        foreach ($n in 'react', 'react-dom', 'old') { New-Item -ItemType Directory -Path "$web\node_modules\$n" -Force | Out-Null; [IO.File]::WriteAllText("$web\node_modules\$n\package.json", "{`"name`":`"$n`",`"version`":`"1.0.0`"}") }
        [IO.File]::WriteAllText("$web\package.json", '{"name":"web","dependencies":{"react":"^1.0.0","react-dom":"^1.0.0","old":"^1.0.0"}}')
        [IO.File]::WriteAllText("$web\package-lock.json", '{"v":1}')
        Remove-Item "$fake\calls.txt" -ErrorAction SilentlyContinue
    }
    [IO.File]::WriteAllText("$fake\out.json", '{"react":{"current":"1.0.0","wanted":"1.2.0","latest":"1.2.0"},"react-dom":{"current":"1.0.0","wanted":"1.2.0","latest":"2.0.0"},"old":{"current":"1.0.0","wanted":"1.0.0","latest":"9.0.0"},"gone":{"wanted":"1.0.0","latest":"1.0.0"}}')
    [IO.File]::WriteAllText("$fake\new.json", '{"version":"1.2.0"}')
    # npm: "outdated" lists and exits with 1 (as the real one does, with a warning on stderr); "update" changes both packages and the lockfile.
    $npm = "$fake\npm.cmd"
    [IO.File]::WriteAllText($npm, "@echo off`r`necho %*>>`"$fake\calls.txt`"`r`nif `"%1`"==`"outdated`" goto o`r`ncopy /y `"$fake\new.json`" node_modules\react\package.json >nul`r`ncopy /y `"$fake\new.json`" node_modules\react-dom\package.json >nul`r`necho {}> package-lock.json`r`nexit /b 0`r`n:o`r`necho npm warn something 1>&2`r`ntype `"$fake\out.json`"`r`nexit /b 1`r`n")
    $npmDown = "$fake\npm-down.cmd"; [IO.File]::WriteAllText($npmDown, "@echo off`r`necho npm error network is down 1>&2`r`nexit /b 1`r`n")

    # One Python project with two packages; uv updates "foo" and keeps "bar".
    $site = "$py\.venv\Lib\site-packages"
    function Reset-Py {
        if (Test-Path $site) { Remove-Item $site -Recurse -Force }
        New-Item -ItemType Directory -Path "$site\foo-1.0.dist-info", "$site\bar_x-1.0.dist-info", "$py\.venv\Scripts" -Force | Out-Null
        [IO.File]::WriteAllText("$py\.venv\pyvenv.cfg", 'home = x'); [IO.File]::WriteAllText("$py\.venv\Scripts\python.exe", 'x')
        Remove-Item "$fake\broken.txt" -ErrorAction SilentlyContinue
    }
    $uv = "$fake\uv.cmd"
    [IO.File]::WriteAllText($uv, "@echo off`r`necho %*>>`"$fake\calls.txt`"`r`nif `"%2`"==`"list`" goto l`r`nif `"%2`"==`"check`" goto c`r`nrmdir /s /q `"$site\foo-1.0.dist-info`"`r`nmkdir `"$site\foo-2.0.dist-info`"`r`necho x>`"$fake\broken.txt`"`r`nexit /b 0`r`n:l`r`necho Using Python 3.12 at [somewhere] 1>&2`r`necho [{`"name`":`"foo`",`"version`":`"1.0`",`"latest_version`":`"2.0`"},{`"name`":`"bar-x`",`"version`":`"1.0`",`"latest_version`":`"1.1`"}]`r`nexit /b 0`r`n:c`r`nif exist `"$fake\broken.txt`" (echo The package ``bar-x`` requires ``foo^<2``, but ``2.0`` is installed 1>&2 & exit /b 1)`r`nexit /b 0`r`n")
    $map = @{ 'npm.cmd' = $npm; 'uv.exe' = $uv }
    Reset-Web; Reset-Py
    function Get-Inv { @(Get-PackageInventory -ProjectRoots @("$base\Dev\ActiveProjects") -DevRoot "$base\Dev" -UserProfile "$base\none" -AppData "$base\none") }

    It 'reads uv and npm lists, and never takes an error for "no updates"' {
        (ConvertFrom-UvOutdatedJson '[{"name":"Foo.Bar","version":"1","latest_version":"2"}]')['foo-bar'].Latest | Should Be '2'
        (ConvertFrom-UvOutdatedJson '[]').Count | Should Be 0
        { ConvertFrom-UvOutdatedJson 'error: no such environment' } | Should Throw
        (ConvertFrom-NodeOutdatedJson '').Count | Should Be 0
        (ConvertFrom-NodeOutdatedJson '{"a":[{"current":"1","wanted":"2","latest":"3"},{"current":"1","wanted":"1","latest":"3"}]}')['a'].Wanted | Should Be '2'
        (ConvertFrom-NodeOutdatedJson '{"ms":{"current":"2.0.0","latest":"2.1.3","wanted":"2.0.0"}}' -Pnpm)['ms'].Wanted | Should Be '2.1.3'
        { ConvertFrom-NodeOutdatedJson '{"error":{"code":"ENOTFOUND","summary":"offline"}}' } | Should Throw
        { ConvertFrom-NodeOutdatedJson 'npm error' } | Should Throw
    }
    It 'still lists a package that is really called "error"' {
        (ConvertFrom-NodeOutdatedJson '{"error":{"current":"1.0.0","wanted":"2.0.0","latest":"2.0.0"}}')['error'].Wanted | Should Be '2.0.0'
    }
    It 'lists project packages unticked, offers only what the project allows, and explains the rest' {
        $problems = New-Object 'System.Collections.Generic.List[string]'
        $u = @(Get-PackageUpdates -Inventory (Get-Inv) -ExeMap $map -Problems $problems)
        $problems.Count | Should Be 0
        $u.Count | Should Be 5
        $r = @($u | Where-Object { $_.Name -eq 'react-dom' })[0]
        $r.Available | Should Be '1.2.0'; $r.Selectable | Should Be $true; $r.Recommended | Should Be $false
        $r.Note | Should Match '2\.0\.0 exists'
        $o = @($u | Where-Object { $_.Name -eq 'old' })[0]
        $o.Selectable | Should Be $false; $o.Available | Should Be '9.0.0'
        @($u.Id | Select-Object -Unique).Count | Should Be 5
    }
    It 'reports a source that failed and keeps the others' {
        $r = Get-AllUpdates -WingetPath $npmDown -Inventory (Get-Inv) -ExeMap @{ 'npm.cmd' = $npmDown; 'uv.exe' = $uv }
        @($r.Rows).Count | Should Be 2
        (@($r.Problems) -join ' ') | Should Match 'Programs: '
        (@($r.Problems) -join ' ') | Should Match 'web: .*network is down'
    }
    It 'does not offer Microsoft Store rows, pinned programs or unknown versions in Update all' {
        $mk = { param($src, $sel, $all) ConvertTo-ProgramUpdate ([pscustomobject]@{ Id = 'A.B'; Name = 'A'; Version = '1'; Available = '2'; Source = $src; Selectable = $sel; InAll = $all; Unknown = $false; Note = 'n' }) }
        (& $mk 'winget' $true $true).Recommended | Should Be $true
        (& $mk 'msstore' $true $true).Selectable | Should Be $false
        (& $mk 'winget' $false $false).Selectable | Should Be $false
        (& $mk 'winget' $true $false).Recommended | Should Be $false
    }
    It 'updates several packages of one project with one command, although the first change makes the lockfile uncommitted' {
        Reset-Web
        $git = Get-Command git.exe -ErrorAction SilentlyContinue
        if ($git) { Push-Location $web; try { & git.exe init -q 2>$null; & git.exe add package.json package-lock.json 2>$null; & git.exe -c user.name=t -c user.email=t@example.invalid commit -q -m t 2>$null } finally { Pop-Location } }
        $rows = @(Get-Inv | Where-Object { $_.Name -in 'react', 'react-dom' })
        $r = @(Invoke-PackageBatchUpdate -Rows $rows -ExeMap $map)
        @($r | Where-Object { $_.Result -eq 'Succeeded' -and $_.Before -eq '1.0.0' -and $_.After -eq '1.2.0' }).Count | Should Be 2
        @(Get-Content "$fake\calls.txt").Count | Should Be 1
        (Get-Content "$fake\calls.txt" -Raw).Trim() | Should Be 'update react react-dom'
        if ($git) {
            # Now the lockfile has uncommitted changes: the next batch is refused and nothing runs.
            $again = @(Invoke-PackageBatchUpdate -Rows $rows -ExeMap $map)
            @($again | Where-Object { $_.Result -eq 'Refused' -and $_.Note -match 'uncommitted' }).Count | Should Be 2
            @(Get-Content "$fake\calls.txt").Count | Should Be 1
            Remove-Item "$web\.git" -Recurse -Force
        }
    }
    It 'refuses to mix places in one batch' {
        { Get-PackageBatchPlan -Rows (Get-Inv) -ExeMap $map } | Should Throw
    }
    It 'says so when a Python update leaves packages that no longer fit together' {
        Reset-Py
        $r = @(Invoke-PackageBatchUpdate -Rows @(Get-Inv | Where-Object { $_.Ecosystem -eq 'Python' }) -ExeMap $map)
        $foo = @($r | Where-Object { $_.Row.Name -eq 'foo' })[0]; $bar = @($r | Where-Object { $_.Row.Name -eq 'bar_x' })[0]
        $foo.Result | Should Be 'Succeeded'; $foo.Look | Should Be $true; $foo.Note | Should Match 'no longer fit together'
        $bar.Result | Should Be 'Unchanged'
    }
    It 'decides when the automatic check runs' {
        $now = [datetime]'2026-12-15T12:00:00'
        Test-UpdateCheckDue $now $null $null $true $false | Should Be $true
        Test-UpdateCheckDue $now $now.AddMinutes(-10) $null $true $false | Should Be $false
        Test-UpdateCheckDue $now $now.AddMinutes(-40) $null $true $false | Should Be $true
        Test-UpdateCheckDue $now $now.AddHours(-2) $now.AddHours(-2) $true $false | Should Be $false
        Test-UpdateCheckDue $now $now.AddHours(-4) $now.AddHours(-4) $true $false | Should Be $true
        # a failed attempt waits 30 minutes
        Test-UpdateCheckDue $now $now.AddHours(-9) $now.AddMinutes(-5) $true $false | Should Be $false
        Test-UpdateCheckDue $now $null $null $false $false | Should Be $false
        Test-UpdateCheckDue $now $null $null $true $true | Should Be $false
    }
    It 'keeps the result and its problems for the next start' {
        Write-CheckCache 'Updates' @([pscustomobject]@{ Id = 'app|A.B'; Name = 'A' }) @{ Problems = @('npm global: offline') }
        $c = Read-UpdatesCache
        @($c.Rows).Count | Should Be 1; $c.Problems[0] | Should Be 'npm global: offline'
        Write-CheckCache 'Updates' @() @{ Problems = @() }
        $c = Read-UpdatesCache
        @($c.Rows).Count | Should Be 0; @($c.Problems).Count | Should Be 0
    }
    It 'Update-Selected checks every id again, updates programs and packages together and reports each one' {
        Reset-Web; Reset-Py
        # Fake winget: one program, updated by "upgrade --id".
        $wg = "$fake\winget.cmd"; $flag = "$fake\app-new.txt"
        $line = '-' * 60
        [IO.File]::WriteAllText("$fake\w-up.txt", "Name    Id      Version Available Source`r`n$line`r`nAlpha   A.B     1.0     2.0       winget`r`n")
        foreach ($v in '1.0', '2.0') { [IO.File]::WriteAllText("$fake\w-$v.txt", "Name    Id      Version Source`r`n$line`r`nAlpha   A.B     $v     winget`r`n") }
        [IO.File]::WriteAllText($wg, "@echo off`r`nif `"%1`"==`"list`" goto l`r`nif `"%2`"==`"--id`" goto u`r`ntype `"$fake\w-up.txt`"`r`nexit /b 0`r`n:u`r`necho x>`"$flag`"`r`nexit /b 0`r`n:l`r`nif exist `"$flag`" (type `"$fake\w-2.0.txt`") else (type `"$fake\w-1.0.txt`")`r`nexit /b 0`r`n")
        $inv = Get-Inv
        $id = { param($n) Get-PackageUpdateId (@($inv | Where-Object { $_.Name -eq $n })[0]) }
        $out = "$base\result"; New-Item -ItemType Directory -Path $out -Force | Out-Null
        Save-Json @('app|A.B', 'app|Not.There', (& $id 'react'), (& $id 'react-dom'), (& $id 'old'), 'pkg|node|project|c:\nowhere|x', 'calc.exe') "$base\ids.json"
        & "$engine\Update-Selected.ps1" -IdsFile "$base\ids.json" -ResultFolder $out -WingetPath $wg -ExeMap $map 6>$null | Out-Null
        $rows = @(foreach ($r in (Get-Content "$out\UpdateResult.json" -Raw | ConvertFrom-Json).Rows) { $r })
        $res = @{}; foreach ($r in $rows) { $res[$r.Id] = $r }
        $rows.Count | Should Be 7
        $res['app|A.B'].Result | Should Be 'Succeeded'; $res['app|A.B'].After | Should Be '2.0'
        $res['app|Not.There'].Result | Should Be 'Refused'
        $res[(& $id 'react')].Result | Should Be 'Succeeded'
        $res[(& $id 'react-dom')].Result | Should Be 'Succeeded'
        $res[(& $id 'old')].Result | Should Be 'Refused'
        $res['pkg|node|project|c:\nowhere|x'].Result | Should Be 'Refused'
        $res['calc.exe'].Result | Should Be 'Refused'
        @(Get-Content "$fake\calls.txt" | Where-Object { $_ -match '^update' }).Count | Should Be 1
    }
    It 'the check only lists: no update, install or delete command in its source' {
        $src = [IO.File]::ReadAllText("$engine\Updates.ps1") + [IO.File]::ReadAllText("$engine\Check-Updates.ps1")
        $src | Should Not Match "'install'|'update'|'upgrade'|'uninstall'|Remove-Item|Invoke-PackageBatchUpdate|Invoke-PackageAction|Install-Tracked"
    }
    It 'the dashboard asks before it starts an update and never starts one by itself' {
        $d = [IO.File]::ReadAllText((Join-Path $app 'Dashboard.ps1'))
        $f = $d.Substring($d.IndexOf('function Start-SelectedUpdates')); $f = $f.Substring(0, $f.IndexOf('function Copy-PackageList'))
        ($f.IndexOf('Show-TextDialog') -gt 0 -and $f.IndexOf('Show-TextDialog') -lt $f.IndexOf('Start-Task ')) | Should Be $true
        $s = $d.Substring($d.IndexOf('function Step-UpdateCheck')); $s = $s.Substring(0, $s.IndexOf('# One confirmation'))
        $s | Should Not Match 'Start-SelectedUpdates|Start-ProgramUpdate|Update-Selected'
    }
    $env:LOCALAPPDATA = $realLocal
}
