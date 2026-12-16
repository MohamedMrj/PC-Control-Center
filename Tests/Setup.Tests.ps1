# Sharing with other people (1.18.0): profiles, requirements, screen fit, other display languages, and the
# real installer run in a throw-away folder. Nothing outside $TestDrive is touched, except a "-Test"
# entry in the current user's Uninstall key that the last test removes. Nothing is downloaded or installed.
$app = Split-Path -Parent $PSScriptRoot
$engine = Join-Path $app 'Engine'

Describe 'Configuration profiles' {
    $realLocal = $env:LOCALAPPDATA; $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"; . "$engine\Setup.ps1"; . "$engine\Profiles.ps1"
    $write = { param($t) $p = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.json'); [IO.File]::WriteAllText($p, $t); $p }
    It 'ships three valid profiles, the recommended one first' {
        $p = @(Get-PccProfiles); $p.Count | Should Be 3
        @(Get-ChildItem (Get-ProfileFolder) -Filter *.json).Count | Should Be 3
        $p[0].Name | Should Match 'recommended'; $p[0].UsesProjects | Should Be $false; $p[0].Settings.ShowAdvanced | Should Be $false
    }
    It 'applies a profile and fills in this PC''s system drive' {
        $d = @(Get-PccProfiles | Where-Object { $_.Name -eq 'Developer' })[0]
        $m = Merge-PccProfile (Get-PccDefaultSettings) $d
        $m.Note | Should Be ''; $m.Settings.DevRoot | Should Be "$env:SystemDrive\Development"; $m.Settings.ShowAdvanced | Should Be $true; $m.Settings.AlertFreeGB | Should Be 50
    }
    It 'saves and loads the same choices without personal details' {
        $s = Get-PccDefaultSettings; $s.DevRoot = "$env:USERPROFILE\Code"; $s.Theme = 'Dark'; $s.AlertFreeGB = 12
        $s.ExternalDrive.VolumeGuid = 'secret-guid'; $s.ExternalDrive.Label = 'MyDrive'
        $f = Join-Path $TestDrive 'mine.json'; Save-Json (New-PccProfile $s 'Mine') $f
        $t = [IO.File]::ReadAllText($f)
        $t | Should Not Match 'secret-guid|MyDrive'; $t | Should Not Match ([regex]::Escape($env:USERNAME)); $t | Should Match '%USERPROFILE%'
        $m = (Merge-PccProfile (Get-PccDefaultSettings) (Read-PccProfile $f)).Settings
        $m.DevRoot | Should Be "$env:USERPROFILE\Code"; $m.Theme | Should Be 'Dark'; $m.AlertFreeGB | Should Be 12; $m.ExternalDrive.VolumeGuid | Should Be ''
    }
    It 'refuses files that are not a profile and values that are not allowed' {
        { Read-PccProfile (& $write 'nonsense {') } | Should Throw 'not a valid profile'
        { Read-PccProfile (& $write '{"Name":"x"}') } | Should Throw 'not a PC Control Center profile'
        { Read-PccProfile (& $write '{"Format":"pcc-profile-1","Settings":{"AlertFreePercent":500}}') } | Should Throw 'AlertFreePercent'
        { Read-PccProfile (& $write '{"Format":"pcc-profile-1","Settings":{"Theme":"Pink"}}') } | Should Throw 'Theme'
        { Read-PccProfile (& $write '{"Format":"pcc-profile-1","Settings":{"ShowAdvanced":"yes"}}') } | Should Throw 'ShowAdvanced'
    }
    It 'ignores everything that is not a portable choice' {
        $p = Read-PccProfile (& $write '{"Format":"pcc-profile-1","Settings":{"ArchiveRoot":"X:\\","ExternalDrive":{"Letter":"X"},"Theme":"Dark"}}')
        @($p.Settings.Keys) -join ',' | Should Be 'Theme'
    }
    It 'keeps the folder of this PC when the one in the profile does not fit' {
        $p = Read-PccProfile (& $write '{"Format":"pcc-profile-1","Settings":{"DevRoot":"C:\\Windows","Theme":"Dark"}}')
        $m = Merge-PccProfile (Get-PccDefaultSettings) $p
        $m.Note | Should Match 'does not fit'; $m.Settings.DevRoot | Should Be (Get-PccDefaultSettings).DevRoot; $m.Settings.Theme | Should Be 'Dark'
    }
    $env:LOCALAPPDATA = $realLocal
}

Describe 'Requirements at start-up' {
    . "$engine\Common.ps1"; . "$engine\Requirements.ps1"
    It 'asks for nothing when winget is there, and names it when it is not' {
        @(Get-MissingRequirements { $true }).Count | Should Be 0
        $m = @(Get-MissingRequirements { $false }); $m.Count | Should Be 1; $m[0].Id | Should Be 'winget'; $m[0].Name | Should Match 'Microsoft'
    }
    It 'finds winget when only its folder is missing from PATH' {
        $old = $env:Path; $dir = Join-Path $TestDrive 'Alias'; New-Item -ItemType Directory $dir | Out-Null
        try {
            Test-WingetPresent { $null } $dir | Should Be $false; $env:Path | Should Be $old
            [IO.File]::WriteAllText("$dir\winget.exe", 'x')
            Test-WingetPresent { $null } $dir | Should Be $true; $env:Path.EndsWith($dir) | Should Be $true
        } finally { $env:Path = $old }
    }
    It 'refuses a download that Microsoft did not sign' {
        $f = Join-Path $TestDrive 'fake.msixbundle'; [IO.File]::WriteAllText($f, 'x'); { Assert-MicrosoftSigned $f } | Should Throw 'no valid Microsoft signature'
    }
    It 'picks the parts for this processor only' {
        $d = Join-Path $TestDrive 'Deps'; foreach ($a in 'x64', 'x86', 'arm64') { New-Item -ItemType Directory "$d\$a" -Force | Out-Null; [IO.File]::WriteAllText("$d\$a\lib.appx", 'x') }
        @(Get-DependencyPackages $d 'AMD64') -join ',' | Should Be "$d\x64\lib.appx"; @(Get-DependencyPackages $d 'ARM64') -join ',' | Should Be "$d\arm64\lib.appx"
    }
}

Describe 'Small screens' {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    . "$engine\UiKit.ps1"
    $area = New-Object Drawing.Rectangle(0, 0, 1366, 728)
    It 'keeps the window inside the screen' {
        Get-FittedBounds (New-Object Drawing.Rectangle(-7, -86, 1380, 900)) $area | Should Be $area
        $ok = New-Object Drawing.Rectangle(100, 50, 800, 600); Get-FittedBounds $ok $area | Should Be $ok
        (Get-FittedBounds (New-Object Drawing.Rectangle(900, 400, 800, 600)) $area).Right | Should Be 1366
    }
    It 'makes a dialog that is too tall scrollable' {
        $f = New-Object Windows.Forms.Form; $f.FormBorderStyle = 'FixedDialog'; $f.Size = New-Object Drawing.Size(640, 900)
        Set-FormFit $f $area; $f.AutoScroll | Should Be $true; $f.Height | Should Be 728; $f.Dispose()
    }
}

Describe 'Wi-Fi in other display languages' {
    . "$engine\Wifi.ps1"
    # Labels are deliberately unknown words: only the shape and order of the values may be used.
    $if = "    Aaa : Wi-Fi`n    Bbb : Adapter`n    GUID : 01234567-89ab-cdef-0123-456789abcdef`n    Ccc : aa:bb:cc:dd:ee:00`n    Ddd : xyz`n    SSID : Home`n    BSSID : aa:bb:cc:dd:ee:01`n    Eee : Infra`n    Fff : 802.11ax`n    Ggg : WPA2-Xyz`n    Hhh : CCMP`n    Iii : 5 GHz`n    Jjj : 44`n    Kkk (Mbps) : 866,7`n    Lll (Mbps) : 780`n    Mmm : 82%"
    It 'reads the connection' {
        $i = @(ConvertFrom-WlanInterfaces $if); $i.Count | Should Be 1; $i = $i[0]
        $i.Name | Should Be 'Wi-Fi'; $i.State | Should Be 'connected'; $i.Auth | Should Be 'WPA2-Xyz'; $i.Cipher | Should Be 'CCMP'; $i.Band | Should Be '5 GHz'
        $i.Channel | Should Be 44; $i.RxMbps | Should Be 866.7; $i.TxMbps | Should Be 780; $i.Signal | Should Be 82
    }
    It 'reads two adapters as two' { @(ConvertFrom-WlanInterfaces ($if + "`n`n" + $if)).Count | Should Be 2 }
    It 'reads the networks nearby' {
        $a = @(ConvertFrom-WlanNetworks "SSID 1 : Cafe`n    Aaa : Infra`n    Bbb : Xyz`n    Ccc : Nnn`n    BSSID 1 : 11:22:33:44:55:66`n         Ddd : 70%`n         Eee : 802.11n`n         Fff : 6")
        $a.Count | Should Be 1; $a[0].Auth | Should Be 'Xyz'; $a[0].Encryption | Should Be 'Nnn'; $a[0].Channel | Should Be 6; $a[0].Signal | Should Be 70
    }
    It 'never calls an unrecognised security type safe' {
        (Get-ProfileRisk 'Xyz' 'Nnn' $false)[0] | Should Be 'Warning'; (Get-ProfileRisk '' '' $false)[0] | Should Be 'Warning'
    }
}

Describe 'Package and installer' {
    $share = Join-Path $TestDrive 'Share'
    $log = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $app 'New-SharePackage.ps1') -OutFolder $share 2>&1 | Out-String
    $dir = @(Get-ChildItem -LiteralPath $share -Directory -ErrorAction SilentlyContinue)[0]
    It 'builds the setup file, the portable copy and the guide' {
        if (-not $dir) { throw $log }
        (@(Get-ChildItem -LiteralPath $dir.FullName | ForEach-Object { $_.Name -replace '-[\d.]+(?=\.(exe|zip)$)', '' }) -join ',') | Should Be 'PC-Control-Center-Portable.zip,PC-Control-Center-Setup.exe,Setup-Guide.html'
    }
    if (-not $dir) { return }
    $setup = (Get-ChildItem -LiteralPath $dir.FullName -Filter *.exe).FullName
    # A folder name with a space and letters outside English, like many user names.
    $realLocal = $env:LOCALAPPDATA; $env:LOCALAPPDATA = Join-Path $TestDrive ('Local ' + [char]0xC5 + 'sa ' + [char]0x141)
    $root = Join-Path $env:LOCALAPPDATA 'SystemManagement'; $links = Join-Path $TestDrive 'Links'
    New-Item -ItemType Directory -Path $env:LOCALAPPDATA, $links | Out-Null
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\PCControlCenter-Test'
    $run = { param($exe, $a) (Start-Process -FilePath $exe -ArgumentList (@($a) + @('--quiet', '--test-folder', "`"$links`"")) -Wait -PassThru).ExitCode }
    try {
        It 'installs with shortcuts and an entry in Installed apps' {
            & $run $setup @() | Should Be 0
            Test-Path -LiteralPath "$root\App\PC Control Center.exe" | Should Be $true
            Test-Path -LiteralPath "$links\PC Control Center.lnk" | Should Be $true; Test-Path -LiteralPath "$links\Menu\PC Control Center.lnk" | Should Be $true
            (Get-ItemProperty $key).InstallLocation | Should Be "$root\App"
            Add-Type -Path (Join-Path $engine 'ShellLink.cs'); [PCC.ShellLink]::Target("$links\PC Control Center.lnk") | Should Be "$root\App\PC Control Center.exe"
        }
        It 'contains no developer files' {
            @(Get-ChildItem -LiteralPath "$root\App" -Force | ForEach-Object { $_.Name } | Sort-Object) -join ',' | Should Be 'Dashboard.ps1,Docs,Engine,Launch Dashboard.cmd,Launcher,LICENSE,PC Control Center.exe,Profiles,SAFETY.md'
        }
        It 'starts after installation and passes the interface test' {
            $res = Join-Path $TestDrive 'smoke.txt'; $env:PCC_SMOKE_RESULT = $res
            try { $p = Start-Process -FilePath "$root\App\PC Control Center.exe" -PassThru; if (-not $p.WaitForExit(240000)) { & taskkill.exe /PID $p.Id /T /F | Out-Null; throw 'The app did not close.' } } finally { Remove-Item Env:\PCC_SMOKE_RESULT }
            $l = [IO.File]::ReadAllLines($res); (@($l | Where-Object { $_ -match ' FAIL ' }) -join "`n") | Should Be ''; $l.Count | Should BeGreaterThan 20
        }
        It 'updates without touching settings, and removes files of the old version' {
            New-Item -ItemType Directory -Path "$root\Configuration" -Force | Out-Null
            [IO.File]::WriteAllText("$root\Configuration\Settings.json", '{"Theme":"Dark"}'); [IO.File]::WriteAllText("$root\App\old-file.txt", 'x')
            & $run $setup @() | Should Be 0
            [IO.File]::ReadAllText("$root\Configuration\Settings.json") | Should Be '{"Theme":"Dark"}'
            Test-Path -LiteralPath "$root\App\old-file.txt" | Should Be $false; @(Get-ChildItem -LiteralPath $root -Filter 'App-*').Count | Should Be 0
        }
        It 'changes nothing while the app is in use' {
            $fs = [IO.File]::Open("$root\App\Dashboard.ps1", 'Open', 'Read', 'None')
            try { & $run $setup @() | Should Be 3 } finally { $fs.Dispose() }
            Test-Path -LiteralPath "$root\App\Engine\Common.ps1" | Should Be $true; @(Get-ChildItem -LiteralPath $root -Filter 'App-*').Count | Should Be 0
        }
        It 'never replaces or removes a development copy' {
            New-Item -ItemType Directory -Path "$root\App\.git" | Out-Null
            & $run $setup @() | Should Be 2; & $run $setup @('--uninstall') | Should Be 2
            Remove-Item -LiteralPath "$root\App\.git"; Test-Path -LiteralPath "$root\App\Dashboard.ps1" | Should Be $true
        }
        It 'uninstalls from Installed apps and keeps settings' {
            & $run "$root\Uninstall PC Control Center.exe" @('--uninstall') | Should Be 0
            for ($i = 0; $i -lt 60 -and ((Test-Path $key) -or (Test-Path -LiteralPath "$root\Uninstall PC Control Center.exe")); $i++) { Start-Sleep -Milliseconds 250 }
            Test-Path $key | Should Be $false; Test-Path -LiteralPath "$root\App" | Should Be $false; Test-Path -LiteralPath "$links\PC Control Center.lnk" | Should Be $false
            Test-Path -LiteralPath "$root\Configuration\Settings.json" | Should Be $true; Test-Path -LiteralPath "$root\Uninstall PC Control Center.exe" | Should Be $false
        }
    } finally {
        $env:LOCALAPPDATA = $realLocal
        if (Test-Path $key) { Remove-Item $key }
        Get-ChildItem ([IO.Path]::GetTempPath()) -Filter 'PCC-Uninstall-*.exe' | Remove-Item -ErrorAction SilentlyContinue
    }
}
