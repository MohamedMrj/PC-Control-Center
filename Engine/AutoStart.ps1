#requires -Version 5.1
# "Start with Windows" (Settings, 1.15.0): one entry for this app in the current user's Run key. No administrator
# rights, no service, no scheduled task. Only the entry with this fixed name is ever written or removed.
# Windows can also switch an entry off with a flag (Startup page, Task Manager); that counts as off here too.
# Needs StartupManager.ps1. ASCII-only on purpose.

$script:AutoStartName = 'PC Control Center'

# Starts minimized to the taskbar. The launcher opens the app without a console window; without it, the same fallback as the desktop shortcut.
function Get-AutoStartCommand([string]$AppDir) {
    $exe = Join-Path $AppDir 'PC Control Center.exe'
    if (Test-Path -LiteralPath $exe -PathType Leaf) { return '"' + $exe + '" --minimized' }
    '"' + (Join-Path $PSHOME 'powershell.exe') + '" -NoLogo -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + (Join-Path $AppDir 'Dashboard.ps1') + '" -Minimized'
}

function Get-AutoStartSource($Sources = $null) {
    if (-not $Sources) { $Sources = Get-StartupSources }
    @($Sources | Where-Object { $_.Scope -eq 'User' -and $_.Kind -eq 'Run' })[0]
}

# On only when Windows will really start THIS copy of the app.
function Test-AutoStart([string]$AppDir, $Sources = $null) {
    $e = @(Get-StartupEntries @(Get-AutoStartSource $Sources) | Where-Object { $_.Name -eq $script:AutoStartName })
    ($e.Count -eq 1 -and $e[0].Enabled -and $e[0].Command -eq (Get-AutoStartCommand $AppDir))
}

function Set-AutoStart([string]$AppDir, [bool]$Enable, $Sources = $null) {
    $s = Get-AutoStartSource $Sources
    if ($Enable) {
        if (-not (Test-Path -LiteralPath $s.Path)) { [void](New-Item -Path $s.Path -Force) }
        Set-ItemProperty -LiteralPath $s.Path -Name $script:AutoStartName -Value (Get-AutoStartCommand $AppDir) -Type String
    } elseif (Test-Path -LiteralPath $s.Path) { Remove-ItemProperty -LiteralPath $s.Path -Name $script:AutoStartName -ErrorAction SilentlyContinue }
    # An old "switched off" flag would silently keep the new entry from running.
    if (Test-Path -LiteralPath $s.Approved) { Remove-ItemProperty -LiteralPath $s.Approved -Name $script:AutoStartName -ErrorAction SilentlyContinue }
    if ((Test-AutoStart $AppDir $Sources) -ne $Enable) { throw 'Windows did not keep the change to the startup entry.' }
}
