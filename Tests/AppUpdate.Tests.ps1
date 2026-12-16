# The check for a new version of the app itself (1.19.0). No network: the answers are fakes.
$engine = Join-Path (Split-Path -Parent $PSScriptRoot) 'Engine'
Describe 'New version of the app' {
    $realLocal = $env:LOCALAPPDATA; $env:LOCALAPPDATA = Join-Path $TestDrive 'Local'
    . "$engine\Common.ps1"; . "$engine\AppUpdate.ps1"
    It 'compares versions as numbers' {
        Test-NewerAppVersion 'v1.20.0' '1.19.0' | Should Be $true; Test-NewerAppVersion '1.100.0' '1.19.0' | Should Be $true
        Test-NewerAppVersion 'v1.19.0' '1.19.0' | Should Be $false; Test-NewerAppVersion '1.9.0' '1.19.0' | Should Be $false
    }
    It 'ignores anything that is not a plain version' {
        foreach ($x in '', 'latest', 'v2', '2.0.0-beta', '2.0.0; calc', '99999999999.0.0') { Test-NewerAppVersion $x '1.19.0' | Should Be $false }
    }
    It 'saves what it finds' {
        Read-AppVersionCache | Should Be $null
        (Update-AppVersionCache { [pscustomobject]@{ tag_name = 'v9.1.0' } }).Latest | Should Be '9.1.0'
        (Read-AppVersionCache).Latest | Should Be '9.1.0'; (Read-AppVersionCache).Error | Should Be ''
    }
    It 'keeps the last known version when the check fails' {
        $r = Update-AppVersionCache { throw 'No internet' }; $r.Error | Should Be 'No internet'; $r.Latest | Should Be '9.1.0'
        (Update-AppVersionCache { [pscustomobject]@{ message = 'Not Found' } }).Error | Should Match 'no version number'
        (Read-AppVersionCache).Latest | Should Be '9.1.0'
    }
    $env:LOCALAPPDATA = $realLocal
}
