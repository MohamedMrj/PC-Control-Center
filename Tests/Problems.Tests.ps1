# Pester 3.4 syntax. Fix problems (1.17.0). Everything runs against throw-away registry keys and folders, with the
# parts that would change Windows replaced by fakes. No real setting, PATH or service is touched.
$engine = Join-Path (Split-Path -Parent $PSScriptRoot) 'Engine'

Describe 'Fix problems' {
    $realLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'; [void](New-Item -ItemType Directory -Path $env:LOCALAPPDATA)
    . "$engine\ProblemSet.ps1"
    $name = 'PccTest-' + [guid]::NewGuid().ToString('N'); $base = "HKCU:\Software\$name"
    $script:FixRoot = @{ User = "$base\FixUser"; Machine = "$base\FixMachine" }
    $script:EnvKey = @{ User = "$base\EnvUser"; Machine = "$base\EnvMachine" }
    $script:WinCV = "Software\$name\CV"
    foreach ($k in $script:EnvKey.Values) { [void](New-Item -Path $k -Force) }
    $script:sent = 0; function Send-EnvironmentChange { $script:sent++ }
    $script:scCalls = New-Object 'System.Collections.Generic.List[string]'; function Invoke-ScConfig([string]$Name, [string]$Word) { $script:scCalls.Add("$Name=$Word") }
    $script:ticker = 0
    $good = Join-Path $TestDrive 'Good Tools'; [void](New-Item -ItemType Directory -Path $good)
    $gone = Join-Path $TestDrive 'Gone'
    $catalog = @(Get-ProblemCatalog)
    function Get-Newest([string]$Scope) { @(Get-FixRecords $Scope | Sort-Object Name)[-1] }
    function Set-Env([string]$Scope, [string]$Name, [string]$Value, [string]$Kind = 'String') { New-ItemProperty -LiteralPath $script:EnvKey[$Scope] -Name $Name -Value $Value -PropertyType $Kind -Force | Out-Null }
    function Get-Env([string]$Scope, [string]$Name) { [string](Get-RegRaw $script:EnvKey[$Scope] $Name) }
    function Fix([string[]]$Keys, [bool]$Admin = $false, $Cat = $catalog) { @(Invoke-ProblemFixes $Cat $Keys $Admin 6>$null) }

    Context 'The catalog' {
        It 'knows more than 100 problems, over 100 of them with a fix of their own' {
            $catalog.Count -gt 150 | Should Be $true
            @($catalog | Where-Object { $_.Mode -ne 'open' }).Count -ge 100 | Should Be $true
            @($catalog | Select-Object -ExpandProperty Id -Unique).Count | Should Be $catalog.Count
        }
        It 'describes every problem completely, and every one can be solved' {
            foreach ($p in $catalog) {
                foreach ($f in 'Id', 'Area', 'Title', 'Why', 'Action') { if (-not $p.$f) { throw "$($p.Id) has no $f" } }
                if ($p.Id -notmatch '^[a-z0-9-]+$') { throw "bad id $($p.Id)" }
                if ($p.Level -notin 'bad', 'warn', 'info') { throw "bad level in $($p.Id)" }
                if ($p.Mode -eq 'open') { if (-not $p.Open -or $p.Fix -or $p.Tick) { throw "bad open entry $($p.Id)" } }
                elseif ($p.Mode -notin 'auto', 'admin' -or -not $p.Fix) { throw "no fix in $($p.Id)" }
            }
        }
        It 'every catalog script it uses exists and needs the same rights' {
            $n = 0
            foreach ($p in $catalog | Where-Object { $_.Fix }) { $m = [regex]::Match([string]$p.Fix, "Invoke-CatalogScript '([^']+)'"); if ($m.Success) { $n++; $s = Get-ScriptById $m.Groups[1].Value; if (-not $s -or $s.Admin -ne ($p.Mode -eq 'admin')) { throw $p.Id } } }
            $n -gt 5 | Should Be $true
        }
        It 'never turns protection off, never disables a service and never runs text as a command' {
            $src = Get-Content -LiteralPath "$engine\ProblemCatalog.ps1", "$engine\Problems.ps1", "$engine\Fix-Problems.ps1" -Raw | Out-String
            $src | Should Not Match 'Set-MpPreference|Add-MpPreference|Set-NetFirewall|advfirewall|DisableRealtime|Invoke-Expression|Stop-Service|Set-Service|Uninstall-|shutdown|Restart-Computer|Set-ExecutionPolicy'
            foreach ($p in $catalog | Where-Object { $_.Area -eq 'Security' -and $_.Fix }) { $p.Id | Should Match '^(antivirus-old|antivirus-scan|guest-on|smb1)$' }
        }
        It 'the check reads only: no writing command in any Find' {
            foreach ($p in $catalog) { if ([string]$p.Find -match 'Set-FixReg|Set-FixService|New-Item\b|Set-Item|Remove-|Start-Service|Start-Process|\.Delete\(|Enable-|Disable-|Add-PathEntry|Repair-Path') { throw "$($p.Id) writes while checking" } }
        }
    }

    Context 'PATH' {
        It 'removes only dead folders, keeps the rest as written, and can be undone' {
            $before = "%SystemRoot%\system32;$gone;$good;Q:\NotConnected\bin;\\server\share;%NoSuchVar%\x"
            Set-Env 'User' 'Path' $before 'ExpandString'
            $r = Fix 'path-dead|'
            $r[0].Result | Should Be 'Fixed'
            Get-Env 'User' 'Path' | Should Be "%SystemRoot%\system32;$good;Q:\NotConnected\bin;\\server\share;%NoSuchVar%\x"
            (Get-Item -LiteralPath $script:EnvKey.User).GetValueKind('Path') | Should Be 'ExpandString'
            $script:sent -gt 0 | Should Be $true
            $rec = @(Get-FixRecords 'User'); $rec.Count | Should Be 1; $rec[0].What | Should Be 'Path'
            [void](Undo-Fix 'User' $rec[0].Name)
            Get-Env 'User' 'Path' | Should Be $before
            @(Get-FixRecords 'User').Count | Should Be 0
        }
        It 'refuses to undo when PATH was changed again later' {
            Set-Env 'User' 'Path' "$good;$gone"
            (Fix 'path-dead|')[0].Result | Should Be 'Fixed'
            Set-Env 'User' 'Path' "$good;C:\Windows"
            $rec = (Get-Newest 'User')
            { Undo-Fix 'User' $rec.Name } | Should Throw 'changed again'
            Get-Env 'User' 'Path' | Should Be "$good;C:\Windows"
            Remove-Item -LiteralPath $script:FixRoot.User -Recurse
        }
        It 'removes duplicates (first one stays) and empty or quoted entries' {
            Set-Env 'User' 'Path' "$good;C:\Windows;$good\;c:\windows"
            (Fix 'path-duplicate|')[0].Result | Should Be 'Fixed'
            Get-Env 'User' 'Path' | Should Be "$good;C:\Windows"
            Set-Env 'User' 'Path' "`"$good`";;C:\Windows;"
            (Fix 'path-empty|')[0].Result | Should Be 'Fixed'
            Get-Env 'User' 'Path' | Should Be "$good;C:\Windows"
        }
        It 'does not call one semicolon at the end a problem, and never writes an empty PATH' {
            (Get-PathPlan "$good;").Empty | Should Be 0
            { Set-PathText 'User' ';' } | Should Throw 'empty'
            Set-Env 'User' 'Path' $gone
            (Fix 'path-dead|')[0].Result | Should Be 'Failed'
            Get-Env 'User' 'Path' | Should Be $gone
        }
        It 'adds a folder at the end or in front, and refuses one that does not exist' {
            Set-Env 'User' 'Path' 'C:\Windows'
            Start-FixRecord 'x' 'x' 'User'
            Add-PathEntry 'User' $good; Get-Env 'User' 'Path' | Should Be "C:\Windows;$good"
            Add-PathEntry 'User' "$TestDrive" $true; Get-Env 'User' 'Path' | Should Be "$TestDrive;C:\Windows;$good"
            { Add-PathEntry 'User' $gone } | Should Throw 'not found'
            [void](Undo-Fix 'User' (Get-Newest 'User').Name)
        }
        It 'puts missing Windows folders back on the PATH for all users, in the Windows order' {
            Set-Env 'Machine' 'Path' $good; Set-Env 'User' 'Path' $good
            (Fix 'path-windows|' $true)[0].Result | Should Be 'Fixed'
            Get-Env 'Machine' 'Path' | Should Be "%SystemRoot%\system32;%SystemRoot%;%SystemRoot%\System32\Wbem;%SystemRoot%\System32\WindowsPowerShell\v1.0;$good"
            [void](Undo-Fix 'Machine' (Get-Newest 'Machine').Name)
            Get-Env 'Machine' 'Path' | Should Be $good
        }
    }

    Context 'Settings' {
        It 'removes a variable whose folder is gone; undo brings it back' {
            Set-Env 'User' 'JAVA_HOME' $gone; Set-Env 'User' 'GOROOT' $good
            $r = Fix 'var-dead|JAVA_HOME'
            $r[0].Result | Should Be 'Fixed'
            (Get-Item -LiteralPath $script:EnvKey.User).GetValueNames() -contains 'JAVA_HOME' | Should Be $false
            Get-Env 'User' 'GOROOT' | Should Be $good
            [void](Undo-Fix 'User' (Get-Newest 'User').Name)
            Get-Env 'User' 'JAVA_HOME' | Should Be $gone
            Remove-ItemProperty -LiteralPath $script:EnvKey.User -Name 'JAVA_HOME'
        }
        It 'turns off a proxy that is not running, and leaves a running or remote one alone' {
            $k = "HKCU:\$script:WinCV\Internet Settings"; [void](New-Item -Path $k -Force)
            $l = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback), 0; $l.Start(); $port = $l.LocalEndpoint.Port
            Set-ItemProperty -LiteralPath $k -Name ProxyEnable -Value 1 -Type DWord; Set-ItemProperty -LiteralPath $k -Name ProxyServer -Value "127.0.0.1:$port"
            (Fix 'proxy-dead|')[0].Result | Should Be 'Already solved'
            $l.Stop()
            Set-ItemProperty -LiteralPath $k -Name ProxyServer -Value 'proxy.example.org:8080'
            (Fix 'proxy-dead|')[0].Result | Should Be 'Already solved'
            Set-ItemProperty -LiteralPath $k -Name ProxyServer -Value "127.0.0.1:$port"
            (Fix 'proxy-dead|')[0].Result | Should Be 'Fixed'
            Get-RegRaw $k 'ProxyEnable' | Should Be 0
        }
        It 'undo removes a value that did not exist before the fix' {
            $k = "HKCU:\$script:WinCV\Explorer\Advanced"
            (Fix 'file-endings|')[0].Result | Should Be 'Fixed'
            Get-RegRaw $k 'HideFileExt' | Should Be 0
            [void](Undo-Fix 'User' (Get-Newest 'User').Name)
            (Get-Item -LiteralPath $k).GetValueNames() -contains 'HideFileExt' | Should Be $false
        }
        It 'recreates a missing personal folder' {
            $k = "HKCU:\$script:WinCV\Explorer\User Shell Folders"; [void](New-Item -Path $k -Force)
            $docs = Join-Path $TestDrive 'Docs'; New-ItemProperty -LiteralPath $k -Name 'Personal' -Value $docs -PropertyType ExpandString | Out-Null
            (Fix 'folder-missing|Documents')[0].Result | Should Be 'Fixed'
            Test-Path -LiteralPath $docs | Should Be $true
        }
        It 'uses the new place of default programs before the old one' {
            $k = "$base\Assoc"; [void](New-Item -Path "$k\UserChoice" -Force); Set-ItemProperty -LiteralPath "$k\UserChoice" -Name ProgId -Value 'Old'
            Get-DefaultProgId $k | Should Be 'Old'
            [void](New-Item -Path "$k\UserChoiceLatest\ProgId" -Force); Set-ItemProperty -LiteralPath "$k\UserChoiceLatest\ProgId" -Name ProgId -Value 'New'
            Get-DefaultProgId $k | Should Be 'New'
        }
    }

    Context 'Services (fakes)' {
        It 'finds a disabled service, sets the Windows default start type and records the old one' {
            $script:FactReaders['Services'] = { [pscustomobject]@{ Name = 'Spooler'; DisplayName = 'Print Spooler'; StartMode = $script:mode; State = 'Running'; ExitCode = 0; PathName = 'x' } }
            function Start-Service { $script:mode = 'Auto' }
            $script:mode = 'Disabled'; $script:scCalls.Clear()
            (Fix 'svc-spooler|' $true)[0].Result | Should Be 'Fixed'
            $script:scCalls -join ',' | Should Be 'Spooler=auto'
            $rec = (Get-Newest 'Machine'); $rec.What | Should Be 'Service Spooler'
            [void](Undo-Fix 'Machine' $rec.Name)
            $script:scCalls -join ',' | Should Be 'Spooler=auto,Spooler=disabled'
        }
        It 'says when a fix did not help' {
            function Start-Service { }
            $script:mode = 'Disabled'
            (Fix 'svc-spooler|' $true)[0].Result | Should Be 'Still there'
        }
    }

    Context 'Rules' {
        $fake = @(
            (New-Problem 'one' 'A' 'warn' 'One' 'w' 'auto' 'a' { if ($script:one) { New-Finding 'x|y' 'd' } } { param($f) $script:ran += "one:$($f.Target);"; $script:one = $false }),
            (New-Problem 'fails' 'A' 'warn' 'Fails' 'w' 'auto' 'a' { New-Finding '' 'd' } { throw 'no luck' }),
            (New-Problem 'adm' 'A' 'warn' 'Adm' 'w' 'admin' 'a' { New-Finding '' 'd' } { $script:ran += 'adm;' }),
            (New-Problem 'opens' 'A' 'warn' 'Opens' 'w' 'open' 'a' { New-Finding '' 'd' } $null @{ Open = 'update' }),
            (New-Problem 'na' 'A' 'warn' 'Na' 'w' 'auto' 'a' { Skip-Check 'no such thing' } { $script:ran += 'na;' }),
            (New-Problem 'err' 'A' 'warn' 'Err' 'w' 'auto' 'a' { throw 'cannot read' } { $script:ran += 'err;' }))
        It 'one failure does not stop the others; a target may contain the separator' {
            $script:ran = ''; $script:one = $true
            $r = Fix @('fails|', 'one|x|y') $false $fake
            ($r | ForEach-Object { $_.Result }) -join ',' | Should Be 'Failed,Fixed'
            $script:ran | Should Be 'one:x|y;'
        }
        It 'refuses unknown keys, wrong rights and open entries, and leaves solved ones alone' {
            $script:ran = ''; $script:one = $false
            $r = Fix @('nope|', 'ONE|x|y', 'adm|', 'opens|', 'one|x|y', 'fails|other', 'err|', 'na|') $false $fake
            ($r | ForEach-Object { $_.Result }) -join ',' | Should Be 'Refused,Refused,Refused,Refused,Already solved,Already solved,Failed,Already solved'
            (Fix 'one|x|y' $true $fake)[0].Result | Should Be 'Refused'
            $script:ran | Should Be ''
        }
        It 'the check tells apart fine, not here and could not check' {
            $script:one = $false
            $s = Invoke-ProblemScan $fake
            ($s.Checks | ForEach-Object { $_.State }) -join ',' | Should Be 'OK,Problem,Problem,Problem,Not on this PC,Could not check'
            @($s.Rows).Count | Should Be 3
        }
        It 'a source that cannot be read is reported for every check that needs it' {
            Clear-Facts; $script:FactReaders['Broken'] = { throw 'down' }
            { Get-Fact 'Broken' } | Should Throw 'down'; { Get-Fact 'Broken' } | Should Throw 'down'
        }
    }

    Context 'Files' {
        It 'only a file on a fixed disk of this PC can be gone' {
            Test-FileGone $gone | Should Be $true
            Test-FileGone (Join-Path $env:SystemRoot 'explorer.exe') | Should Be $false
            foreach ($x in 'Q:\a.exe', '\\server\a.exe', 'explorer.exe', '', 'C:\Program Files\WindowsApps\x\y.exe') { Test-FileGone $x | Should Be $false }
        }
        It 'finds dead shortcuts and leaves working ones' {
            $d = Join-Path $TestDrive 'Links'; [void](New-Item -ItemType Directory -Path $d); $sh = New-Object -ComObject WScript.Shell
            foreach ($x in @(@('dead', "$gone\a.exe"), @('ok', "$env:SystemRoot\explorer.exe"))) { $s = $sh.CreateShortcut("$d\$($x[0]).lnk"); $s.TargetPath = $x[1]; $s.Save() }
            @(Get-DeadShortcuts @($d, $gone) $false | ForEach-Object { [IO.Path]::GetFileName($_.File) }) -join ',' | Should Be 'dead.lnk'
        }
        It 'deletes only old files, only in the listed cache folders' {
            $c = Join-Path $env:LOCALAPPDATA 'CrashDumps'; [void](New-Item -ItemType Directory -Path $c -Force)
            foreach ($n in 'old.dmp', 'new.dmp', 'old.txt') { Set-Content -LiteralPath "$c\$n" -Value 'x' }
            foreach ($n in 'old.dmp', 'old.txt') { (Get-Item -LiteralPath "$c\$n").LastWriteTime = (Get-Date).AddDays(-30) }
            Remove-CacheFiles 'CrashDumps' 6>$null
            @(Get-ChildItem -LiteralPath $c | Sort-Object Name | ForEach-Object { $_.Name }) -join ',' | Should Be 'new.dmp,old.txt'
            { Remove-CacheFiles 'C:\Windows' } | Should Throw 'Not an allowed'
        }
    }

    Context 'Hidden problems and the stored result' {
        It 'keeps hidden problems, also a single one and none' {
            Save-HiddenProblems @('a|', 'b|x'); @(Read-HiddenProblems) -join ',' | Should Be 'a|,b|x'
            Save-HiddenProblems @('a|'); @(Read-HiddenProblems) -join ',' | Should Be 'a|'
            Save-HiddenProblems @(); @(Read-HiddenProblems).Count | Should Be 0
        }
        It 'reads an empty result as no problems, and no file as no result' {
            Read-ProblemCache | Should Be $null
            Write-CheckCache 'Problems' @() @{ Checks = @([pscustomobject]@{ Id = 'a'; State = 'OK' }) }
            $c = Read-ProblemCache; @($c.Rows).Count | Should Be 0; @($c.Checks).Count | Should Be 1
        }
    }
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
    $env:LOCALAPPDATA = $realLocal
}
