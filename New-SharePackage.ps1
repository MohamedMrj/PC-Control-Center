#requires -Version 5.1
# Builds what you give to other people, in one folder:
#   PC-Control-Center-Setup-<version>.exe     one file that installs, updates and removes the app
#   PC-Control-Center-Portable-<version>.zip  the same app without an installer
#   Setup-Guide.html                          step-by-step guide for new users
# Only the files listed below are packed: no logs, archives, settings, history, tests or .git folder.
# The build stops when it finds this PC's names or drive identity in any packed file.
# Usage: powershell -ExecutionPolicy Bypass -File New-SharePackage.ps1 [-OutFolder <folder>]
param([string]$OutFolder = [Environment]::GetFolderPath('Desktop'))
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$version = [regex]::Match([IO.File]::ReadAllText((Join-Path $root 'Engine\Common.ps1')), "PccVersion = '([^']+)'").Groups[1].Value
if (-not $version) { throw 'Version not found in Engine\Common.ps1.' }
$final = Join-Path $OutFolder "PC Control Center $version"
if (Test-Path -LiteralPath $final) { throw "Already exists, not overwritten: $final" }
$stage = Join-Path ([IO.Path]::GetTempPath()) ('pcc-share-' + [guid]::NewGuid().ToString('N'))
$app = Join-Path $stage 'PC-Control-Center'
New-Item -ItemType Directory -Path $app -Force | Out-Null
try {
    $files = @('Dashboard.ps1', 'Launch Dashboard.cmd', 'LICENSE', 'SAFETY.md', 'Launcher\app.ico', 'Docs\Handbook.md', 'Docs\AI-Instructions.md', 'Docs\Setup-Guide.html', 'Engine\ShellLink.cs')
    $files += @(Get-ChildItem -LiteralPath (Join-Path $root 'Engine') -Filter '*.ps1' -File | ForEach-Object { 'Engine\' + $_.Name })
    $files += @(Get-ChildItem -LiteralPath (Join-Path $root 'Profiles') -Filter '*.json' -File | ForEach-Object { 'Profiles\' + $_.Name })
    $build = Join-Path $root 'Launcher\Build-Launcher.ps1'
    & $build -OutFile (Join-Path $app 'PC Control Center.exe')
    foreach ($rel in $files) {
        $dest = Join-Path $app $rel
        New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $root $rel) -Destination $dest
    }

    # Nothing personal leaves this PC.
    $private = @($env:USERNAME, $env:COMPUTERNAME, $env:USERPROFILE)
    $settings = Join-Path $env:LOCALAPPDATA 'SystemManagement\Configuration\Settings.json'
    if (Test-Path -LiteralPath $settings) {
        $x = (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($settings))).ExternalDrive
        if ($x) { $private += @([string]$x.VolumeGuid, [string]$x.SerialNumber, [string]$x.Label) }
    }
    $private = @($private | Where-Object { $_ -and $_.Length -ge 4 } | Sort-Object -Unique)
    # LICENSE names the author on purpose.
    $found = @(foreach ($f in @(Get-ChildItem -LiteralPath $app -Recurse -File | Where-Object { $_.Name -ne 'LICENSE' })) {
        $bytes = [IO.File]::ReadAllBytes($f.FullName)
        $texts = if ($f.Extension -eq '.exe') { [Text.Encoding]::ASCII.GetString($bytes), [Text.Encoding]::Unicode.GetString($bytes) } else { , [Text.Encoding]::UTF8.GetString($bytes) }
        foreach ($p in $private) { if (@($texts | Where-Object { $_ -match ('(?i)(?<![A-Za-z0-9])' + [regex]::Escape($p) + '(?![A-Za-z0-9])') }).Count) { "$($f.Name) contains '$p'" } }
    })
    if ($found.Count) { throw ("Not built: personal details found.`n" + ($found -join "`n")) }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $payload = Join-Path $stage 'payload.zip'
    $out = Join-Path $stage 'out'; New-Item -ItemType Directory -Path $out | Out-Null
    [IO.Compression.ZipFile]::CreateFromDirectory($app, $payload, 'Optimal', $false)
    [IO.Compression.ZipFile]::CreateFromDirectory($app, (Join-Path $out "PC-Control-Center-Portable-$version.zip"), 'Optimal', $true)
    & $build -OutFile (Join-Path $out "PC-Control-Center-Setup-$version.exe") -Source (Join-Path $root 'Launcher\Setup.cs') -Payload $payload
    Copy-Item -LiteralPath (Join-Path $root 'Docs\Setup-Guide.html') -Destination $out
    New-Item -ItemType Directory -Path $OutFolder -Force | Out-Null
    # Copy, not move: the temporary folder can be on another drive.
    Copy-Item -LiteralPath $out -Destination $final -Recurse
    Write-Host "Created $final"
    Get-ChildItem -LiteralPath $final | ForEach-Object { Write-Host ("  {0}  ({1:N0} KB)  SHA-256 {2}" -f $_.Name, ($_.Length / 1KB), (Get-FileHash -LiteralPath $_.FullName).Hash) }
} finally { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
