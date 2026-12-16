#requires -Version 5.1
# What the app needs that a Windows PC can be missing (1.18.0). Windows PowerShell 5.1 and .NET Framework are part
# of Windows 10 and 11, so the only item is App Installer (winget), by Microsoft. It is absent on some older,
# freshly reset or stripped-down PCs. Nothing is installed here without a click in the window at start-up.
# Needs Common.ps1. ASCII-only on purpose.

$script:WingetBundleUrl = 'https://aka.ms/getwinget'
$script:WingetDepsUrl = 'https://github.com/microsoft/winget-cli/releases/latest/download/DesktopAppInstaller_Dependencies.zip'

# winget.exe is an app alias in one fixed folder. If that folder fell out of PATH, winget is installed but not
# found: add it for this process only (the PATH setting of the PC is not changed).
function Test-WingetPresent([scriptblock]$Find = { Get-Command winget.exe -CommandType Application -ErrorAction SilentlyContinue }, [string]$AliasFolder = (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps')) {
    if (& $Find) { return $true }
    if (@(Get-ChildItem -LiteralPath $AliasFolder -Filter 'winget.exe' -Force -ErrorAction SilentlyContinue).Count) {
        $env:Path = $env:Path.TrimEnd(';') + ';' + $AliasFolder
        return $true
    }
    $false
}

function Get-MissingRequirements([scriptblock]$HasWinget = { Test-WingetPresent }) {
    if (-not (& $HasWinget)) {
        [pscustomobject]@{ Id = 'winget'; Name = 'App Installer (winget), by Microsoft'; Why = 'Finds, installs and updates programs. The Apps and Updates pages need it.'; Source = 'Free, downloaded from Microsoft. Several hundred MB; no administrator rights needed.' }
    }
}

# Downloaded packages are installed only when Windows confirms Microsoft's signature.
function Assert-MicrosoftSigned([string]$Path) {
    $s = Get-AuthenticodeSignature -LiteralPath $Path
    if ([string]$s.Status -ne 'Valid' -or -not $s.SignerCertificate -or $s.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)') { throw "The download was not used: $(Split-Path -Leaf $Path) has no valid Microsoft signature." }
}

# The dependency packages for this PC's processor.
function Get-DependencyPackages([string]$Folder, [string]$Architecture = $(if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE })) {
    $a = switch ($Architecture.ToUpperInvariant()) { 'AMD64' { 'x64' } 'ARM64' { 'arm64' } default { 'x86' } }
    @(Get-ChildItem -LiteralPath $Folder -Recurse -File | Where-Object { $_.Extension -in '.appx', '.msix' -and $_.Directory.Name -eq $a } | ForEach-Object { $_.FullName })
}

function Save-WingetPackages([string]$Folder) {
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $bundle = Join-Path $Folder 'AppInstaller.msixbundle'; $zip = Join-Path $Folder 'Dependencies.zip'; $deps = Join-Path $Folder 'Dependencies'
    Write-Output 'STEP Downloading App Installer from Microsoft...'
    Invoke-WebRequest -Uri $script:WingetBundleUrl -OutFile $bundle -UseBasicParsing
    Write-Output 'STEP Downloading the parts it needs...'
    Invoke-WebRequest -Uri $script:WingetDepsUrl -OutFile $zip -UseBasicParsing
    Expand-Archive -LiteralPath $zip -DestinationPath $deps
    Write-Output 'STEP Checking the downloads...'
    Assert-MicrosoftSigned $bundle
    foreach ($d in @(Get-DependencyPackages $deps)) { Assert-MicrosoftSigned $d }
}

function Install-Winget {
    # Often it is on the PC but not yet set up for this user: that needs no download.
    Write-Output 'STEP Looking for App Installer on this PC...'
    try { Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -ErrorAction Stop } catch { }
    if (Test-WingetPresent) { return }
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('pcc-winget-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $dir | Out-Null
    try {
        Save-WingetPackages $dir
        Write-Output 'STEP Installing...'
        # A part that is already there in a newer version is fine: only the main package decides.
        foreach ($d in @(Get-DependencyPackages (Join-Path $dir 'Dependencies'))) { try { Add-AppxPackage -Path $d -ErrorAction Stop } catch { } }
        Add-AppxPackage -Path (Join-Path $dir 'AppInstaller.msixbundle') -ErrorAction Stop
        for ($i = 0; $i -lt 20; $i++) { if (Test-WingetPresent) { return }; Start-Sleep -Milliseconds 500 }
        throw 'Windows installed App Installer, but winget does not answer yet. Restart the PC and open the app again.'
    } finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
}
