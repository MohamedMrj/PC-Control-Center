# Pester 3.4 syntax. Programs whose version winget cannot read, and updates that insist on a folder (1.16.1).
$app = Split-Path -Parent $PSScriptRoot
$engine = Join-Path $app 'Engine'

Describe 'Unknown versions are read from the program file (1.16.1)' {
    Set-StrictMode -Version 2
    . "$engine\Winget.ps1"
    $dir = Join-Path $TestDrive 'Prog'; [void](New-Item -ItemType Directory -Path $dir)
    Copy-Item -LiteralPath "$env:SystemRoot\System32\notepad.exe" -Destination (Join-Path $dir 'prog.exe')
    Copy-Item -LiteralPath "$env:SystemRoot\System32\notepad.exe" -Destination (Join-Path $dir 'unins000.exe')
    $script:entries = @()
    function Get-UninstallEntries { $script:entries }
    function Entry($n, $l, $i) { [pscustomobject]@{ Name = $n; Location = $l; Icon = $i } }
    function Row($avail, $section = 'Normal') { [pscustomobject]@{ Id = 'V.Prog'; Name = 'Prog'; Version = 'Unknown'; Available = $avail; Source = 'winget'; Section = $section; Unknown = $true; Selectable = $true; InAll = $false; Note = 'x' } }
    $exe = Join-Path $dir 'prog.exe'
    It 'compares versions by number and never guesses' {
        Test-VersionNotOlder '2.54.1.18107' '2.0.0.4232' | Should Be $true
        Test-VersionNotOlder '2.0' '2.0.0.0' | Should Be $true
        Test-VersionNotOlder '2.9' '2.10' | Should Be $false
        Test-VersionNotOlder '' '1.0' | Should Be $false
        Test-VersionNotOlder '2.0-beta' '1.0' | Should Be $false
    }
    It 'says no update is needed when the program is newer than the offer (the Battle.net case)' {
        $script:entries = @(Entry 'Prog' $dir "$exe,0")
        $r = @(Resolve-UnknownUpgrades @(Row '2.0.0.4232'))[0]
        $r.Selectable | Should Be $false; $r.Version | Should Match '^\d+\.\d+\.\d+\.\d+$'; $r.Note | Should Match 'No update needed'
    }
    It 'keeps a real update selectable and shows the version that was read' {
        $script:entries = @(Entry 'Prog' $dir "`"$exe`"")
        $r = @(Resolve-UnknownUpgrades @(Row '99999.0'))[0]
        $r.Selectable | Should Be $true; $r.InAll | Should Be $false; $r.Note | Should Match 'program file says'
    }
    It 'leaves the row alone when the version cannot be trusted' {
        foreach ($e in @(@(Entry 'Prog' $dir (Join-Path $dir 'unins000.exe')), @(Entry 'Prog' $dir 'C:\Windows\notepad.exe'), @(Entry 'Other' $dir $exe), @((Entry 'Prog' $dir $exe), (Entry 'Prog' 'C:\Else' '')), @(Entry 'Prog' '' $exe))) {
            $script:entries = @($e); $r = @(Resolve-UnknownUpgrades @(Row '1.0'))[0]
            $r.Selectable | Should Be $true; $r.Version | Should Be 'Unknown'
        }
    }
    It 'does not touch pinned rows or rows with a known version' {
        $script:entries = @(Entry 'Prog' $dir $exe)
        @(Resolve-UnknownUpgrades @(Row '1.0' 'Pinned'))[0].Note | Should Be 'x'
        $k = Row '1.0'; $k.Unknown = $false; $k.Version = '0.9'; @(Resolve-UnknownUpgrades @($k))[0].Version | Should Be '0.9'
        @(Resolve-UnknownUpgrades @()).Count | Should Be 0
    }
    It 'gives advice that fits an update when no folder is known' {
        $o = Get-UpgradeOutcome 'Unknown' 'Unknown' '' -1978335137
        $o.Result | Should Be 'Failed'; $o.Note | Should Match 'own update option'; $o.Note | Should Not Match 'Type a folder'
    }
}

Describe 'An update that insists on a folder uses the current one (1.16.1)' {
    # A throw-away entry in this user's list of programs, removed again below.
    $tag = 'PccTest ' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\' + $tag
    $dir = Join-Path $TestDrive 'My Prog'; [void](New-Item -ItemType Directory -Path $dir)
    $fake = Join-Path $TestDrive 'winget-upgrade.cmd'
    [IO.File]::WriteAllText($fake, "@echo off`r`nif `"%1`"==`"list`" (`r`necho Name              Id      Version  Available  Source`r`necho ----------------------------------------------------`r`necho $tag  V.Prog  Unknown  2.0        winget`r`nexit /b 0)`r`necho ARGS: %*`r`necho %* | %SystemRoot%\System32\find.exe `"--location`" >nul`r`nif errorlevel 1 exit /b -1978335137`r`nexit /b 0`r`n")
    $local = Join-Path $TestDrive 'local'; [void](New-Item -ItemType Directory -Path $local)
    function Run-Upgrade {
        $old = $env:LOCALAPPDATA; $env:LOCALAPPDATA = $local
        try { $ErrorActionPreference = 'Continue'; & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $engine 'Install-Tracked.ps1') -Id V.Prog -Action upgrade -IncludeUnknown -Apply -DashboardConfirmed -WingetPath $fake 2>&1 | Out-String -Width 400 } finally { $env:LOCALAPPDATA = $old }
    }
    It 'fails with fitting advice when Windows has no folder, then retries once with the folder on record' {
        $t = Run-Upgrade; $t | Should Not Match 'Retrying'; $t | Should Match 'own update option'
        try {
            [void](New-Item -Path $key -Force); Set-ItemProperty -LiteralPath $key -Name DisplayName -Value $tag; Set-ItemProperty -LiteralPath $key -Name InstallLocation -Value "$dir\"
            $t = Run-Upgrade
        } finally { Remove-Item -LiteralPath $key -Recurse -Force -ErrorAction SilentlyContinue }
        ([regex]::Matches($t, 'Retrying with')).Count | Should Be 1
        $t | Should Match ('--location "?' + [regex]::Escape($dir) + '"?'); $t | Should Match 'Result: Unverified'
    }
}
