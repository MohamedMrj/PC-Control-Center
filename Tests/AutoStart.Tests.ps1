# Pester 3.4 syntax. Start with Windows (1.15.0), against a fake registry key: never the real Run key.
$engine = Join-Path (Split-Path -Parent $PSScriptRoot) 'Engine'
Describe 'Start with Windows (fake registry key)' {
    . "$engine\StartupManager.ps1"
    . "$engine\AutoStart.ps1"
    $root = 'HKCU:\Software\PccTest-' + [guid]::NewGuid().ToString('N')
    $src = Get-StartupSources $root $root (Join-Path $TestDrive 'none') (Join-Path $TestDrive 'none')
    $run = (Get-AutoStartSource $src).Path
    $dir = Join-Path $TestDrive 'My App'; [void](New-Item -ItemType Directory -Path $dir); Set-Content -LiteralPath "$dir\PC Control Center.exe" -Value 'x'
    It 'is off at first, even when the Run key does not exist, and turning it off then is harmless' {
        Test-AutoStart $dir $src | Should Be $false
        Set-AutoStart $dir $false $src
        Test-AutoStart $dir $src | Should Be $false
    }
    It 'turns on with the quoted launcher path and leaves other entries alone when turned off' {
        Set-AutoStart $dir $true $src
        Set-ItemProperty -LiteralPath $run -Name 'Other' -Value 'other.exe'
        (Get-Item -LiteralPath $run).GetValue('PC Control Center') | Should Be "`"$dir\PC Control Center.exe`" --minimized"
        Test-AutoStart $dir $src | Should Be $true
        Set-AutoStart $dir $false $src
        @((Get-Item -LiteralPath $run).GetValueNames()) -join ',' | Should Be 'Other'
    }
    It 'counts as off when switched off on the Startup page, and can be turned on again from Settings' {
        Set-AutoStart $dir $true $src
        [void](Set-StartupEntryState 'User' 'Run' 'PC Control Center' $false $src)
        Test-AutoStart $dir $src | Should Be $false
        Set-AutoStart $dir $true $src
        Test-AutoStart $dir $src | Should Be $true
    }
    It 'counts as off when the entry starts another copy of the app' {
        Test-AutoStart (Join-Path $TestDrive 'Elsewhere') $src | Should Be $false
    }
    It 'starts the dashboard through PowerShell when the launcher is missing' {
        Get-AutoStartCommand 'C:\x y' | Should Match 'powershell\.exe" .*-File "C:\\x y\\Dashboard\.ps1" -Minimized$'
    }
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
