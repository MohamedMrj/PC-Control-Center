#requires -Version 5.1
# The problems the Fix problems page looks for (1.17.0). One entry: what is wrong, why it matters, how it is solved.
# Every check only reads. How checks and fixes run, and the rules for them: Problems.ps1.
# Never in here: turning Defender, the firewall, Windows Update or any other protection off or down. For those the
# button opens the Windows page. Nothing is ticked that deletes personal files, and nothing here restarts the PC itself.
# Needs Common.ps1, Problems.ps1, Junk.ps1, Scripts.ps1, EnvCheck.ps1, StartupManager.ps1, StartupSystem.ps1, Wifi.ps1.
# ASCII-only on purpose.

$script:WinCV = 'Software\Microsoft\Windows\CurrentVersion'
$script:FactReaders = @{
    FreshPath  = { Get-FreshPath }
    Services   = { Get-CimInstance Win32_Service -Property Name, DisplayName, StartMode, State, ExitCode, PathName -ErrorAction Stop | Select-Object Name, DisplayName, StartMode, State, ExitCode, PathName }
    Os         = { Get-CimInstance Win32_OperatingSystem -ErrorAction Stop }
    Computer   = { Get-CimInstance Win32_ComputerSystem -ErrorAction Stop }
    Drives     = { [IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady } | ForEach-Object { [pscustomobject]@{ Letter = $_.Name.Substring(0, 1); Free = [long]$_.AvailableFreeSpace; Size = [long]$_.TotalSize } } }
    SystemDisk = { [string](Get-Partition -DriveLetter $env:SystemDrive.Substring(0, 1) -ErrorAction Stop | Select-Object -First 1).DiskNumber }
    Disks      = { Get-PhysicalDisk -ErrorAction Stop | Select-Object FriendlyName, HealthStatus, MediaType }
    SystemLog  = { Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = (Get-Date).AddDays(-14); Id = 7, 17, 18, 19, 20, 41, 51, 55, 153, 1001, 4101, 7031, 7034 } -ErrorAction SilentlyContinue | Select-Object Id, ProviderName, TimeCreated, @{ n = 'Arg'; e = { if ($_.Properties.Count) { [string]$_.Properties[0].Value } else { '' } } } }
    AppLog     = { Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = (Get-Date).AddDays(-7); Id = 1000, 1002 } -ErrorAction SilentlyContinue | Where-Object { $_.ProviderName -match 'Application (Error|Hang)' } | Select-Object Id, TimeCreated, @{ n = 'Arg'; e = { if ($_.Properties.Count) { [string]$_.Properties[0].Value } else { '' } } } }
    Defender   = { Get-MpComputerStatus -ErrorAction Stop }
    Firewall   = { Get-NetFirewallProfile -ErrorAction Stop | Select-Object Name, Enabled }
    Devices    = { Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode<>0' -ErrorAction Stop | Select-Object Name, DeviceID, ConfigManagerErrorCode }
    Adapters   = { Get-NetAdapter -Physical -ErrorAction Stop | Select-Object Name, Status, LinkSpeed, ReceiveLinkSpeed, PhysicalMediaType, InterfaceIndex }
    Printers   = { Get-CimInstance Win32_Printer -ErrorAction Stop | Select-Object Name, WorkOffline, Default, PrinterState }
    PrintJobs  = { Get-CimInstance Win32_PrintJob -ErrorAction Stop }
    Video      = { Get-CimInstance Win32_VideoController -ErrorAction Stop | Select-Object Name, CurrentRefreshRate, MaxRefreshRate, DriverDate }
    Appx       = { Get-AppxPackage -ErrorAction Stop }
    EnvRows    = { $p = Get-Fact 'FreshPath'; Get-EnvCheck -ProcessPath $p -ResolveCommand { param($n) Find-OnPath $n } }
    Startup    = { Get-StartupEntries }
    Uninstall  = { Get-UninstallRows }
    WifiProfiles = { foreach ($n in @(ConvertFrom-WlanProfileList (Invoke-Netsh @('wlan', 'show', 'profiles')))) { $q = ConvertFrom-WlanProfile (Invoke-Netsh @('wlan', 'show', 'profile', "name=$n")); [pscustomobject]@{ Name = $n; Auth = $q.Auth; Cipher = $q.Cipher; Auto = $q.AutoConnect } } }
    OwnPc      = { $c = Get-Fact 'Computer'; -not $c.PartOfDomain -and -not (Get-ChildItem -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Enrollments' -ErrorAction SilentlyContinue | Where-Object { $_.GetValue('ProviderID') -eq 'MS DM Server' }) }
}
function Get-UninstallRows {
    foreach ($h in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall') {
        foreach ($k in @(Get-ChildItem -LiteralPath $h -ErrorAction SilentlyContinue)) {
            if ($k.GetValue('DisplayName') -and -not $k.GetValue('SystemComponent')) { [pscustomobject]@{ Name = [string]$k.GetValue('DisplayName'); Uninstall = [string]$k.GetValue('UninstallString'); Location = [string]$k.GetValue('InstallLocation') } }
        }
    }
}
function Get-BytesSum($Files) { $s = [long]0; foreach ($f in @($Files)) { if ($f) { $s += [long]$f.Length } }; $s }
function Get-DriveFact([string]$Letter) { @(Get-Fact 'Drives' | Where-Object { $_.Letter -eq $Letter }) | Select-Object -First 1 }
# Read and write errors per disk. The log names the disk by number (\Device\Harddisk1\DR5).
function Get-DiskErrors([bool]$SystemDisk) {
    $n = Get-Fact 'SystemDisk'
    @(Get-Fact 'SystemLog' | Where-Object { $_.ProviderName -eq 'disk' -and $_.Id -in @(7, 51, 153) -and $_.Arg -match 'Harddisk(\d+)' -and (($Matches[1] -eq $n) -eq $SystemDisk) })
}
function Get-MainDrive { Get-DriveFact $env:SystemDrive.Substring(0, 1) }
function Assert-Defender { $m = Get-Fact 'Defender'; if ([string]$m.AMRunningMode -notmatch '^Normal|^EDR') { Skip-Check 'Another antivirus protects this PC.' }; $m }
# The program Windows really uses: newer versions keep the choice in UserChoiceLatest and leave the old key behind.
function Get-DefaultProgId([string]$Key) {
    $v = [string](Get-RegRaw "$Key\UserChoiceLatest\ProgId" 'ProgId'); if (-not $v) { $v = [string](Get-RegRaw "$Key\UserChoice" 'ProgId') }; $v
}
function Get-LocalPortOpen([int]$Port) { @([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | Where-Object { $_.Port -eq $Port }).Count -gt 0 }
# The local port of a proxy address such as 127.0.0.1:8080 or http=localhost:8080. 0 = not a local proxy.
function Get-LocalProxyPort([string]$Server) { $m = [regex]::Match($Server, '(?i)(127\.0\.0\.1|localhost|\[::1\]):(\d{1,5})'); if ($m.Success) { [int]$m.Groups[2].Value } else { 0 } }
function Get-GitExe { $g = @(Find-OnPath 'git.exe'); if (-not $g.Count) { Skip-Check 'Git is not installed.' }; $g[0] }
function Get-GitSetting([string]$Name) { $o = & (Get-GitExe) config --get $Name 2>$null; "$($o | Select-Object -First 1)".Trim() }
function Get-ProjectFolders { foreach ($r in @((Get-PccSettings).ActiveProjectRoots)) { if (Test-Path -LiteralPath $r -PathType Container) { Get-ChildItem -LiteralPath $r -Directory -Force -ErrorAction SilentlyContinue | Where-Object { -not (Test-Link $_) } } } }
# npm keeps its global tools in %APPDATA%\npm unless it was told otherwise.
function Get-NpmGlobalFolder {
    if (-not @(Find-OnPath 'npm.cmd').Count) { return '' }
    $v = [string](Get-RegRaw $script:EnvKey.User 'NPM_CONFIG_PREFIX'); if ($v) { return [Environment]::ExpandEnvironmentVariables($v) }
    $rc = Join-Path $env:USERPROFILE '.npmrc'
    if (Test-Path -LiteralPath $rc) { foreach ($l in @(Get-Content -LiteralPath $rc)) { if ($l -match '^\s*prefix\s*=\s*(.+?)\s*$') { return [Environment]::ExpandEnvironmentVariables($Matches[1].Trim('"')) } } }
    Join-Path $env:APPDATA 'npm'
}
function Get-CpuLimit([string]$Which) {
    $o = (& powercfg.exe /query SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 2>&1 | Out-String); $m = [regex]::Matches($o, '0x([0-9a-fA-F]{8})')
    if ($m.Count -lt 2) { Skip-Check 'This PC does not offer this power setting.' }
    [Convert]::ToInt32($m[$m.Count - $(if ($Which -eq 'AC') { 2 } else { 1 })].Groups[1].Value, 16)
}

function Get-ProblemCatalog {
    $L = New-Object 'System.Collections.Generic.List[object]'
    $sys = $env:SystemRoot; $local = $env:LOCALAPPDATA; $hkcv = "HKCU:\$script:WinCV"; $hkmcv = "HKLM:\$script:WinCV"
    # A catalog script of the Scripts page as the fix: same command, same words.
    $run = { param($id) [scriptblock]::Create("Invoke-CatalogScript '$id'") }

    # ==== Programs that cannot be found (PATH) ===============================================================
    $a = 'Programs not found'
    $L.Add((New-Problem 'path-dead' $a 'warn' 'Your PATH lists folders that no longer exist' 'Left behind by removed programs. Windows looks in them every time a command is started.' 'auto' 'Removes only these folders from your PATH. Nothing is deleted.' {
        $npm = Get-NpmGlobalFolder; $d = @((Get-PathPlan (Get-PathText 'User') @($npm)).Dead); if ($d.Count) { New-Finding '' ($d -join '; ') } } {
        Repair-Path 'User' 'Dead' @(Get-NpmGlobalFolder) } @{ Undo = $true }))
    $L.Add((New-Problem 'path-duplicate' $a 'warn' 'Your PATH lists the same folder twice' 'Usually an installer that ran twice. It makes PATH longer, and a PATH that is too long stops working.' 'auto' 'Keeps the first one and removes the copies.' {
        $d = @((Get-PathPlan (Get-PathText 'User')).Duplicate | Select-Object -Unique); if ($d.Count) { New-Finding '' ($d -join '; ') } } { Repair-Path 'User' 'Duplicate' } @{ Undo = $true }))
    $L.Add((New-Problem 'path-empty' $a 'info' 'Your PATH has empty or quoted entries' 'Some programs stop reading PATH at such an entry and then miss the rest.' 'auto' 'Removes the empty entries and the quotes.' {
        $t = Get-PathText 'User'; $n = (Get-PathPlan $t).Empty; if ($n -gt 0 -or $t.Contains('"')) { New-Finding '' "$n empty entr$(if ($n -eq 1) { 'y' } else { 'ies' })$(if ($t.Contains('"')) { ', and quotes' })" } } { Repair-Path 'User' 'Empty' } @{ Undo = $true; Tick = $true }))
    $L.Add((New-Problem 'path-dead-all' $a 'info' 'The PATH for all users lists folders that no longer exist' 'Left behind by removed programs.' 'admin' 'Removes only these folders from the PATH for all users.' {
        $d = @((Get-PathPlan (Get-PathText 'Machine')).Dead); if ($d.Count) { New-Finding '' ($d -join '; ') } } { Repair-Path 'Machine' 'Dead' } @{ Undo = $true }))
    $L.Add((New-Problem 'path-duplicate-all' $a 'info' 'The PATH for all users lists the same folder twice' 'Usually an installer that ran twice.' 'admin' 'Keeps the first one and removes the copies.' {
        $d = @((Get-PathPlan (Get-PathText 'Machine')).Duplicate | Select-Object -Unique); if ($d.Count) { New-Finding '' ($d -join '; ') } } { Repair-Path 'Machine' 'Duplicate' } @{ Undo = $true }))
    $L.Add((New-Problem 'path-long' $a 'warn' 'PATH is close to its maximum length' 'Above about 8,000 characters commands stop being found, and some older installers cut PATH off.' 'open' 'Opens the Windows window for variables, where you can remove what you no longer use.' {
        $n = ([string](Get-Fact 'FreshPath')).Length; if ($n -gt 6000) { New-Finding '' "$n characters" } } $null @{ Open = 'envvars' }))
    $L.Add((New-Problem 'path-windows' $a 'bad' 'Windows commands cannot be found' 'The Windows folders are missing from PATH, so ping, ipconfig and many installers fail with "not recognized".' 'admin' 'Adds the missing standard Windows folders to the PATH for all users.' {
        $m = @(foreach ($d in '%SystemRoot%\system32', '%SystemRoot%', '%SystemRoot%\System32\Wbem', '%SystemRoot%\System32\WindowsPowerShell\v1.0') { if (-not (Test-OnPath $d)) { $d } }); if ($m.Count) { New-Finding '' ("Missing: " + ($m -join '; ')) } } {
        foreach ($d in '%SystemRoot%\System32\WindowsPowerShell\v1.0', '%SystemRoot%\System32\Wbem', '%SystemRoot%', '%SystemRoot%\system32') { if (-not (Test-OnPath $d)) { Add-PathEntry 'Machine' $d $true } } } @{ Undo = $true }))
    $L.Add((New-Problem 'path-ext' $a 'bad' 'Windows no longer knows which files are programs' 'The PATHEXT variable misses .EXE, .CMD or .BAT, so commands only work with their full name.' 'admin' 'Puts the Windows default back.' {
        $v = [string](Get-RegRaw $script:EnvKey.Machine 'PATHEXT'); $m = @(foreach ($e in '.COM', '.EXE', '.BAT', '.CMD') { if (($v.ToUpperInvariant() -split ';') -notcontains $e) { $e } }); if ($m.Count) { New-Finding '' ('Missing: ' + ($m -join ', ')) } } {
        Set-FixReg $script:EnvKey.Machine 'PATHEXT' '.COM;.EXE;.BAT;.CMD;.VBS;.VBE;.JS;.JSE;.WSF;.WSH;.MSC' 'String'; Send-EnvironmentChange } @{ Undo = $true }))
    foreach ($t in @(
        @('path-store-apps', 'winget and Store apps', "$local\Microsoft\WindowsApps", 'winget.exe', 'This is why a terminal says that winget is not recognized.'),
        @('path-winget-links', 'command-line programs installed with winget', "$local\Microsoft\WinGet\Links", '*.exe', 'They are installed, but a terminal cannot find them.'),
        @('path-vscode', 'VS Code (code)', "$local\Programs\Microsoft VS Code\bin", 'code.cmd', 'Other programs and terminals cannot open files in VS Code.'),
        @('path-git', 'Git', "$env:ProgramFiles\Git\cmd", 'git.exe', 'VS Code and other tools then say that Git is not installed.'),
        @('path-node', 'Node.js', "$env:ProgramFiles\nodejs", 'node.exe', 'node and npm are then "not recognized".'),
        @('path-dotnet', '.NET', "$env:ProgramFiles\dotnet", 'dotnet.exe', 'dotnet commands and some programs then fail.'),
        @('path-docker', 'Docker', "$env:ProgramFiles\Docker\Docker\resources\bin", 'docker.exe', 'docker commands then fail, although Docker Desktop runs.'),
        @('path-local-bin', 'your own command-line tools (uv, pipx)', "$env:USERPROFILE\.local\bin", '*.exe', 'Tools installed with uv or pipx are then "not recognized".'))) {
        $find = [scriptblock]::Create("if (-not (Get-ChildItem -Path (Join-Path $(ConvertTo-CodeText $t[2]) '$($t[3])') -Force -ErrorAction SilentlyContinue | Select-Object -First 1)) { Skip-Check 'Not installed.' }; if (-not (Test-OnPath $(ConvertTo-CodeText $t[2]))) { New-Finding '' ('Not on PATH: ' + $(ConvertTo-CodeText $t[2])) }")
        $L.Add((New-Problem $t[0] $a 'warn' "Windows cannot find $($t[1])" $t[4] 'auto' 'Adds its folder to your PATH. Open a new terminal afterwards.' $find ([scriptblock]::Create("Add-PathEntry 'User' $(ConvertTo-CodeText $t[2])")) @{ Undo = $true }))
    }
    $L.Add((New-Problem 'path-npm' $a 'warn' 'Programs installed with npm cannot be found' 'The folder for global npm packages is not on PATH, so their commands are "not recognized".' 'auto' 'Adds that folder to your PATH.' {
        $d = Get-NpmGlobalFolder; if (-not $d) { Skip-Check 'npm is not installed.' }; if ((Test-Path -LiteralPath $d) -and @(Get-ChildItem -LiteralPath $d -Filter '*.cmd' -ErrorAction SilentlyContinue).Count -and -not (Test-OnPath $d)) { New-Finding '' $d } } {
        Add-PathEntry 'User' (Get-NpmGlobalFolder) } @{ Undo = $true }))
    $L.Add((New-Problem 'npm-folder' $a 'warn' 'The folder for global npm packages is missing' 'npx and npm install -g then stop with the error ENOENT.' 'auto' 'Creates the empty folder again.' {
        $d = Get-NpmGlobalFolder; if (-not $d) { Skip-Check 'npm is not installed.' }; if ((Split-Path -Qualifier $d -ErrorAction SilentlyContinue) -and -not (Test-Path -LiteralPath $d)) { New-Finding '' $d } } { [void](New-Item -ItemType Directory -Path (Get-NpmGlobalFolder) -Force) }))
    $L.Add((New-Problem 'python-path' $a 'info' 'Python is installed by uv, but plain "python" does not work' 'Fine if you always use uv run. Programs and assistants that start plain python will say it is missing.' 'auto' 'Optional. Puts the newest uv Python first on your PATH. Hide this row if you want it as it is.' {
        if (@(Get-Fact 'EnvRows' | Where-Object { $_.Item -eq 'Python is installed by uv but not on PATH' }).Count) { New-Finding '' ('Found in ' + (Get-UvPythonFolder)) } } {
        $d = Get-UvPythonFolder; if (-not $d) { throw 'No uv Python folder found.' }; Add-PathEntry 'User' $d $true } @{ Undo = $true }))
    $L.Add((New-Problem 'python-store' $a 'warn' 'Typing python opens the Microsoft Store' 'A Windows shortcut answers instead of a real Python.' 'open' 'Opens the Windows page. Turn off python.exe and python3.exe under App execution aliases.' {
        if (@(Get-Fact 'EnvRows' | Where-Object { $_.Item -eq 'Windows Store python shortcut' }).Count) { New-Finding '' 'python.exe and python3.exe are Store shortcuts' } } $null @{ Open = 'aliases' }))
    $L.Add((New-Problem 'python-two' $a 'info' 'A second Python is installed next to the one of uv' 'Packages can end up in the wrong one.' 'open' 'Opens Apps. Check Used by there before you uninstall it.' {
        foreach ($r in @(Get-Fact 'EnvRows' | Where-Object { $_.Item -in @('Two separate Pythons', 'Global Python outside the development folder') })) { New-Finding '' $r.Detail } } $null @{ Open = 'page:apps' }))
    $L.Add((New-Problem 'tool-twice' $a 'info' 'The same tool is installed twice' 'The first one on PATH is used, so an update of the other one seems to do nothing.' 'open' 'Opens Apps, where you can uninstall the extra copy.' {
        foreach ($r in @(Get-Fact 'EnvRows' | Where-Object { $_.Item -like '*found in several places' })) { New-Finding ($r.Item -split ' ')[0] $r.Detail $r.Item } } $null @{ Open = 'page:apps' }))

    # ==== Developer settings =====================================================================================
    $a = 'Developer settings'
    $L.Add((New-Problem 'var-dead' $a 'warn' 'A variable points to a folder that is gone' 'Build tools then look in the wrong place and fail with confusing errors.' 'auto' 'Removes this variable from your account.' {
        foreach ($n in 'JAVA_HOME', 'JDK_HOME', 'ANDROID_HOME', 'ANDROID_SDK_ROOT', 'GRADLE_HOME', 'MAVEN_HOME', 'M2_HOME', 'GOROOT', 'DOTNET_ROOT', 'NVM_HOME', 'PYENV', 'PYENV_ROOT', 'VCPKG_ROOT', 'FLUTTER_ROOT', 'CUDA_PATH') {
            $v = [string](Get-RegRaw $script:EnvKey.User $n); if ($v -and (Test-PathEntryDead $v)) { New-Finding $n "$n = $v" "$n points to a folder that is gone" } } } {
        param($f) Set-FixReg $script:EnvKey.User $f.Target $null 'String'; Send-EnvironmentChange } @{ Undo = $true }))
    $L.Add((New-Problem 'var-python' $a 'warn' 'PYTHONHOME or PYTHONPATH is set for all Pythons' 'It forces every Python to use the same files and breaks virtual environments ("No module named encodings").' 'auto' 'Removes this variable from your account.' {
        foreach ($n in 'PYTHONHOME', 'PYTHONPATH') { $v = [string](Get-RegRaw $script:EnvKey.User $n); if ($v) { New-Finding $n "$n = $v" "$n is set for every Python" } } } {
        param($f) Set-FixReg $script:EnvKey.User $f.Target $null 'String'; Send-EnvironmentChange } @{ Undo = $true }))
    $L.Add((New-Problem 'var-folders' $a 'warn' 'A development folder setting is not as planned' 'uv, pip, npm and others then keep their caches somewhere else, often in AppData.' 'auto' 'Sets this variable to your development folder. Existing files are not moved.' {
        if (-not (Test-Path -LiteralPath (Get-PccSettings).DevRoot -PathType Container)) { Skip-Check 'There is no development folder on this PC.' }
        $w = Get-ExpectedPaths; foreach ($n in $w.Keys) { $v = [string](Get-RegRaw $script:EnvKey.User $n); if ((Expand-PathEntry $v) -ne (Expand-PathEntry $w[$n])) { New-Finding $n "Now: $(if ($v) { $v } else { 'not set' }). Planned: $($w[$n])" "$n is not as planned" } } } {
        param($f) Set-FixReg $script:EnvKey.User $f.Target ([string](Get-ExpectedPaths)[$f.Target]) 'String'; Send-EnvironmentChange } @{ Undo = $true }))
    $L.Add((New-Problem 'var-proxy' $a 'warn' 'Command-line tools use a proxy that is not running' 'git, npm, pip and curl cannot reach the internet. Left behind by a VPN, proxy or debugging tool.' 'auto' 'Removes this variable from your account.' {
        foreach ($n in 'HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY') { $v = [string](Get-RegRaw $script:EnvKey.User $n); $port = Get-LocalProxyPort $v; if ($port -and -not (Get-LocalPortOpen $port)) { New-Finding $n "$n = $v, and nothing listens there" "$n points to a proxy that is not running" } } } {
        param($f) Set-FixReg $script:EnvKey.User $f.Target $null 'String'; Send-EnvironmentChange } @{ Undo = $true }))
    $L.Add((New-Problem 'temp-folder' $a 'bad' 'The folder for temporary files is missing' 'Installers and many programs fail to start.' 'auto' 'Creates the folder again.' {
        foreach ($n in 'TEMP', 'TMP') { $v = [string](Get-RegRaw $script:EnvKey.User $n); if ($v -and (Test-PathEntryDead $v)) { New-Finding $n "$n = $v" } } } {
        param($f) [void](New-Item -ItemType Directory -Path (Expand-PathEntry (Get-RegRaw $script:EnvKey.User $f.Target)) -Force) }))
    $L.Add((New-Problem 'long-paths' $a 'info' 'Windows refuses file paths longer than 260 characters' 'Deep project folders (node_modules) then fail to copy, build or archive.' 'admin' 'Turns on long paths, a supported Windows setting.' {
        if ([int](Get-RegRaw 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'LongPathsEnabled') -ne 1) { New-Finding '' 'Long paths are off' } } { Set-FixReg 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'LongPathsEnabled' 1 } @{ Undo = $true; Tick = $true }))
    $L.Add((New-Problem 'git-long-paths' $a 'info' 'Git cannot handle long file names' 'Cloning some projects stops with "Filename too long".' 'auto' 'Runs: git config --global core.longpaths true' {
        if ((Get-GitSetting 'core.longpaths') -ne 'true') { New-Finding '' 'core.longpaths is off' } } { & (Get-GitExe) config --global core.longpaths true; if ($LASTEXITCODE) { throw 'Git refused the change.' } } @{ Tick = $true }))
    $L.Add((New-Problem 'git-login' $a 'info' 'Git does not remember your sign-in' 'It asks for a password at every push, and GitHub no longer accepts passwords.' 'auto' 'Runs: git config --global credential.helper manager (it comes with Git).' {
        if (-not (Get-GitSetting 'credential.helper')) { New-Finding '' 'No credential helper is set' } } { & (Get-GitExe) config --global credential.helper manager; if ($LASTEXITCODE) { throw 'Git refused the change.' } } @{ Tick = $true }))
    $L.Add((New-Problem 'git-lock' $a 'warn' 'A project is locked by a Git command that stopped halfway' 'Git says "Another git process seems to be running" and refuses to commit.' 'auto' 'Removes only the lock file .git\index.lock, if it is over an hour old and Git is not running.' {
        if (@(Get-Process -Name git -ErrorAction SilentlyContinue).Count) { Skip-Check 'Git is busy right now.' }
        foreach ($d in @(Get-ProjectFolders)) { $x = Join-Path $d.FullName '.git\index.lock'; if ((Test-Path -LiteralPath $x -PathType Leaf) -and (Get-Item -LiteralPath $x -Force).LastWriteTime -lt (Get-Date).AddHours(-1)) { New-Finding $d.FullName $x "Git is locked in $($d.Name)" } } } {
        param($f) [IO.File]::Delete((Join-Path $f.Target '.git\index.lock')) }))
    $L.Add((New-Problem 'node-old' $a 'info' 'Node.js is an old version' 'It no longer gets security fixes.' 'open' 'Opens Updates. If Node.js is not listed there, install OpenJS.NodeJS.LTS on the Apps page.' {
        $n = @(Find-OnPath 'node.exe'); if (-not $n.Count) { Skip-Check 'Node.js is not installed.' }; $v = (Get-Item -LiteralPath $n[0]).VersionInfo.ProductVersion; if ([int](($v -split '\.')[0]) -lt 22) { New-Finding '' "Version $v" } } $null @{ Open = 'page:updates' }))
    $L.Add((New-Problem 'project-broken' $a 'warn' 'A project misses something it needs' 'For example a .venv whose Python was removed.' 'open' 'Opens Projects. Select it and click Restore dependencies.' {
        $c = Read-CheckCache 'Dependencies'; if (-not $c) { Skip-Check 'No projects were checked yet.' }; foreach ($r in @($c.Rows | Where-Object { $_.Status -in @('Broken', 'Missing') })) { New-Finding "$($r.Project)/$($r.Needs)" "$($r.Needs): $($r.Detail)" "$($r.Project) misses something it needs" } } $null @{ Open = 'page:projects' }))

    # ==== Disk space and drives ====================================================================================
    $a = 'Disk space and drives'
    $L.Add((New-Problem 'disk-full' $a 'bad' 'The Windows drive is almost full' 'Windows gets slow, and updates and programs start to fail.' 'open' 'Opens Clean up.' {
        $d = Get-MainDrive; if ($d.Free -lt 25GB -or $d.Free / $d.Size -lt 0.10) { New-Finding '' "$(Format-ProblemSize $d.Free) free of $(Format-ProblemSize $d.Size)" } } $null @{ Open = 'page:cleanup' }))
    $L.Add((New-Problem 'disk-full-other' $a 'warn' 'Another drive is almost full' 'Copies and backups to it will fail.' 'open' 'Opens Storage, where you can see what uses the space.' {
        $m = Get-MainDrive; foreach ($d in @(Get-Fact 'Drives' | Where-Object { $_.Letter -ne $m.Letter -and $_.Size -gt 20GB -and $_.Free / $_.Size -lt 0.05 })) { New-Finding $d.Letter "$(Format-ProblemSize $d.Free) free of $(Format-ProblemSize $d.Size)" "Drive $($d.Letter): is almost full" } } $null @{ Open = 'page:storage' }))
    $L.Add((New-Problem 'temp-files' $a 'warn' 'Old temporary files take up space' 'Programs leave them behind.' 'auto' 'Deletes temporary files older than 2 days. Files in use are skipped.' {
        $p = Get-TempPlan ([IO.Path]::GetTempPath().TrimEnd('\')) 2; if ($p.Bytes -gt 1GB) { New-Finding '' "$(Format-ProblemSize $p.Bytes) in $($p.FileCount) files" } } {
        $r = Invoke-TempCleanup ([IO.Path]::GetTempPath().TrimEnd('\')) 2; Write-Host "Removed $($r.Deleted) files, $(Format-ProblemSize $r.Bytes). Skipped $($r.Skipped) in use." }))
    $L.Add((New-Problem 'recycle-bin' $a 'info' 'The Recycle Bin is large' 'Deleted files still use disk space.' 'auto' 'Empties the Recycle Bin for good. Look inside first.' {
        $b = Get-RecycleBinInfo; if ($b.Bytes -gt 2GB) { New-Finding '' "$(Format-ProblemSize $b.Bytes), $($b.Items) item(s)" } } { [void](Clear-RecycleBinSafe) }))
    $L.Add((New-Problem 'crash-dumps-user' $a 'info' 'Old crash files of programs take up space' 'Only useful while somebody is looking into that crash.' 'auto' 'Deletes program crash files older than 7 days.' {
        $s = Get-BytesSum @(Get-OldFiles "$env:LOCALAPPDATA\CrashDumps" '\.dmp$' 7); if ($s -gt 200MB) { New-Finding '' (Format-ProblemSize $s) } } { Remove-CacheFiles 'CrashDumps' } @{ Tick = $true }))
    $L.Add((New-Problem 'crash-dump-windows' $a 'info' 'A large Windows crash file takes up space' 'Written at a blue screen. Keep it while you are still looking into the crash.' 'admin' 'Deletes MEMORY.DMP and the small crash files next to it.' {
        $f = Get-Item -LiteralPath "$env:SystemRoot\MEMORY.DMP" -Force -ErrorAction SilentlyContinue; if ($f) { New-Finding '' "MEMORY.DMP, $(Format-ProblemSize $f.Length), from $($f.LastWriteTime.ToString('yyyy-MM-dd'))" } } (& $run 'crash-dumps')))
    $L.Add((New-Problem 'error-reports' $a 'info' 'Old Windows error reports take up space' 'Already sent or no longer useful.' 'auto' 'Deletes your error reports older than 7 days.' {
        $s = Get-BytesSum @(Get-OldFiles "$env:LOCALAPPDATA\Microsoft\Windows\WER\ReportArchive" '.' 7); if ($s -gt 50MB) { New-Finding '' (Format-ProblemSize $s) } } { Remove-CacheFiles 'ErrorReports' } @{ Tick = $true }))
    $L.Add((New-Problem 'shader-cache' $a 'info' 'Old graphics caches take up space' 'Left behind by games you no longer play, or by older graphics drivers.' 'auto' 'Deletes graphics cache files not changed for 30 days. A game may take longer to load once.' {
        $s = [long]0; foreach ($n in 'ShaderD3D', 'ShaderNvidia', 'ShaderAmd') { $c = (Get-CacheFolders)[$n]; $s += (Get-BytesSum @(Get-OldFiles $c.Path $c.Pattern $c.Days)) }; if ($s -gt 1GB) { New-Finding '' (Format-ProblemSize $s) } } { Remove-CacheFiles 'ShaderD3D', 'ShaderNvidia', 'ShaderAmd' }))
    $L.Add((New-Problem 'thumbnail-cache' $a 'info' 'The cache for icons and previews is very large' 'It can also show wrong or blank icons.' 'auto' 'Clears the cache and restarts the taskbar and desktop. Open folder windows close.' {
        $s = Get-BytesSum @(Get-ChildItem -LiteralPath "$env:LOCALAPPDATA\Microsoft\Windows\Explorer" -Filter '*cache*.db' -File -Force -ErrorAction SilentlyContinue); if ($s -gt 1GB) { New-Finding '' (Format-ProblemSize $s) } } (& $run 'icon-cache')))
    $L.Add((New-Problem 'update-cache' $a 'info' 'Windows keeps many update files to share with other PCs' 'They are downloaded again if needed.' 'admin' 'Clears the Delivery Optimization cache with the Windows command for it.' {
        $s = [long](Get-DeliveryOptimizationPerfSnap -WarningAction SilentlyContinue -ErrorAction Stop).CacheSizeBytes; if ($s -gt 1GB) { New-Finding '' (Format-ProblemSize $s) } } (& $run 'delivery-cache')))
    $L.Add((New-Problem 'windows-old' $a 'info' 'A previous Windows version is still on the disk' 'Often 10 to 30 GB. Once it is gone you can no longer go back to that version.' 'open' 'Opens the Windows storage page. Choose Temporary files there.' {
        foreach ($d in 'Windows.old', '$WINDOWS.~BT', '$Windows.~WS') { if (Test-Path -LiteralPath "$env:SystemDrive\$d") { New-Finding $d "$env:SystemDrive\$d" } } } $null @{ Open = 'storage' }))
    $L.Add((New-Problem 'downloads' $a 'info' 'Your Downloads folder is full of old files' 'Installers and archives you probably no longer need.' 'open' 'Opens the folder, so you can decide yourself.' {
        $d = [string](Get-RegRaw "HKCU:\$script:WinCV\Explorer\User Shell Folders" '{374DE290-123F-4565-9164-39C4925E467B}'); $d = $(if ($d) { [Environment]::ExpandEnvironmentVariables($d) } else { "$env:USERPROFILE\Downloads" }); if (-not (Test-Path -LiteralPath $d)) { Skip-Check 'No Downloads folder.' }
        $s = Get-BytesSum @(Get-ChildItem -LiteralPath $d -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-90) }); if ($s -gt 5GB) { New-Finding '' "$(Format-ProblemSize $s) not changed for 90 days" } } $null @{ Open = 'downloads' }))
    $L.Add((New-Problem 'hibernate-file' $a 'info' 'The hibernation file is large while the disk is nearly full' 'It is as large as a good part of your memory.' 'admin' 'Makes it smaller. Fast start keeps working; Hibernate disappears from the power menu. To undo: powercfg /h /type full.' {
        $d = Get-MainDrive; $f = Get-Item -LiteralPath "$env:SystemDrive\hiberfil.sys" -Force -ErrorAction SilentlyContinue; if (-not $f) { Skip-Check 'Hibernation is off.' }; if ($f.Length -gt 8GB -and $d.Free / $d.Size -lt 0.15) { New-Finding '' (Format-ProblemSize $f.Length) } } { Invoke-Native 'powercfg.exe' @('/h', '/type', 'reduced') } @{ Recheck = $false }))
    $L.Add((New-Problem 'storage-sense' $a 'info' 'Windows does not tidy up by itself while space is low' 'Storage Sense removes temporary files automatically.' 'open' 'Opens the Windows storage page, where you can turn it on.' {
        $d = Get-MainDrive; if ($d.Free / $d.Size -lt 0.20 -and [int](Get-RegRaw "HKCU:\$script:WinCV\StorageSense\Parameters\StoragePolicy" '01') -ne 1) { New-Finding '' 'Storage Sense is off' } } $null @{ Open = 'storage' }))
    $L.Add((New-Problem 'disk-health' $a 'bad' 'A disk reports that it is failing' 'It can stop working at any time.' 'open' 'Opens the Windows disk page. Copy your important files to another drive today.' {
        foreach ($d in @(Get-Fact 'Disks' | Where-Object { $_.HealthStatus -ne 'Healthy' })) { New-Finding $d.FriendlyName "$($d.FriendlyName): $($d.HealthStatus)" } } $null @{ Open = 'disks' }))
    $L.Add((New-Problem 'disk-errors' $a 'bad' 'The Windows disk had read or write errors' 'A failing disk or a loose cable. Make a backup first.' 'admin' 'Scans the Windows drive for errors while Windows keeps running. It repairs nothing yet.' {
        $e = @(Get-DiskErrors $true); if ($e.Count) { New-Finding '' "$($e.Count) in 14 days, last $($e[0].TimeCreated.ToString('yyyy-MM-dd HH:mm'))" } } (& $run 'chkdsk-scan') @{ Recheck = $false }))
    $L.Add((New-Problem 'disk-errors-other' $a 'info' 'Another drive had read or write errors' 'For a USB drive this is often unplugging it too early, or a bad cable or port.' 'open' 'Opens the Windows disk page. If it keeps happening, copy the files off that drive.' {
        $e = @(Get-DiskErrors $false); if ($e.Count) { New-Finding '' "$($e.Count) in 14 days, last $($e[0].TimeCreated.ToString('yyyy-MM-dd HH:mm'))" } } $null @{ Open = 'disks' }))
    $L.Add((New-Problem 'file-system' $a 'bad' 'Windows found damage in the file system' 'Files can become unreadable.' 'admin' 'Scans the Windows drive for errors. If it finds damage, it says what to do next.' {
        $e = @(Get-Fact 'SystemLog' | Where-Object { $_.ProviderName -match 'Ntfs' -and $_.Id -eq 55 }); if ($e.Count) { New-Finding '' "$($e.Count) in 14 days" } } (& $run 'chkdsk-scan') @{ Recheck = $false }))
    $L.Add((New-Problem 'trim-off' $a 'warn' 'Your SSD is not told which space is free' 'An SSD gets slower over time without TRIM.' 'admin' 'Turns TRIM on (the Windows default).' {
        if ([int](Get-RegRaw 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'DisableDeleteNotification') -eq 1) { New-Finding '' 'TRIM is off' } } { Set-FixReg 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'DisableDeleteNotification' 0 } @{ Undo = $true }))
    $L.Add((New-Problem 'drive-care' $a 'warn' 'The weekly drive optimization is off' 'Windows uses it to keep SSDs and hard disks fast.' 'admin' 'Turns the Windows task ScheduledDefrag on again.' {
        $t = @(Get-ScheduledTask -TaskPath '\Microsoft\Windows\Defrag\' -TaskName 'ScheduledDefrag' -ErrorAction SilentlyContinue); if (-not $t.Count) { Skip-Check 'This Windows has no such task.' }; if ([string]$t[0].State -eq 'Disabled') { New-Finding '' 'The task is disabled' } } {
        [void](Enable-ScheduledTask -TaskPath '\Microsoft\Windows\Defrag\' -TaskName 'ScheduledDefrag' -ErrorAction Stop) }))
    $L.Add((New-Problem 'shortcuts-desktop' $a 'info' 'Shortcuts on your desktop or taskbar lead nowhere' 'The program behind them was removed.' 'auto' 'Moves these shortcuts to the Recycle Bin.' {
        $x = @(Get-DeadShortcuts @([Environment]::GetFolderPath('Desktop'), "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar") $false); if ($x.Count) { New-Finding '' (($x | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_.File) }) -join ', ') } } {
        Get-DeadShortcuts @([Environment]::GetFolderPath('Desktop'), "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar") $false | ForEach-Object { Send-ToRecycleBin $_.File } } @{ Tick = $true }))
    $L.Add((New-Problem 'shortcuts-start' $a 'info' 'Your Start menu has shortcuts that lead nowhere' 'The program behind them was removed.' 'auto' 'Moves these shortcuts to the Recycle Bin.' {
        $x = @(Get-DeadShortcuts @([Environment]::GetFolderPath('Programs')) $true); if ($x.Count) { New-Finding '' (($x | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_.File) }) -join ', ') } } {
        Get-DeadShortcuts @([Environment]::GetFolderPath('Programs')) $true | ForEach-Object { Send-ToRecycleBin $_.File } } @{ Tick = $true }))

    # ==== Slow PC and startup =====================================================================================
    $a = 'Slow PC and startup'
    $L.Add((New-Problem 'startup-dead' $a 'warn' 'A program that is gone still tries to start when you sign in' 'It can show an error at every sign-in.' 'auto' 'Turns the entry off. You can turn it on again on the Startup page.' {
        foreach ($e in @(Get-Fact 'Startup' | Where-Object { $_.Enabled -and -not $_.NeedsAdmin -and $_.Kind -ne 'Folder' })) { $x = Get-CommandExecutable $e.Command; if (Test-FileGone $x) { New-Finding "$($e.Scope)|$($e.Kind)|$($e.Name)" $x "$($e.Name) is gone but still tries to start" } } } {
        param($f) $p = $f.Target.Split([char[]]@('|'), 3); [void](Set-StartupEntryState $p[0] $p[1] $p[2] $false) }))
    $L.Add((New-Problem 'startup-dead-all' $a 'warn' 'A removed program still tries to start for all users' 'It can show an error at every sign-in.' 'admin' 'Turns the entry off. You can turn it on again on the Startup page.' {
        foreach ($e in @(Get-Fact 'Startup' | Where-Object { $_.Enabled -and $_.NeedsAdmin -and $_.Kind -ne 'Folder' })) { $x = Get-CommandExecutable $e.Command; if (Test-FileGone $x) { New-Finding "$($e.Scope)|$($e.Kind)|$($e.Name)" $x "$($e.Name) is gone but still tries to start" } } } {
        param($f) $p = $f.Target.Split([char[]]@('|'), 3); [void](Set-StartupEntryState $p[0] $p[1] $p[2] $false) }))
    $L.Add((New-Problem 'startup-many' $a 'info' 'Many programs start when you sign in' 'Signing in takes longer, and they keep using memory.' 'open' 'Opens Startup, where you choose what may start.' {
        $n = @(Get-Fact 'Startup' | Where-Object { $_.Enabled }).Count; if ($n -gt 12) { New-Finding '' "$n programs" } } $null @{ Open = 'page:startup' }))
    $L.Add((New-Problem 'power-saver' $a 'warn' 'The PC is set to save power, which makes it slow' 'The processor is slowed down.' 'auto' 'Chooses the Balanced power plan (the Windows default).' {
        $o = (& powercfg.exe /getactivescheme 2>&1 | Out-String); if ($o -match 'a1841308-3541-4fab-bc81-f71556f20b4a') { New-Finding '' 'Power saver is active' } } (& $run 'power-balanced')))
    $L.Add((New-Problem 'cpu-limit' $a 'warn' 'The processor is not allowed to run at full speed' 'A power setting limits it, often set by a tool against heat or noise.' 'auto' 'Sets the limit back to 100% when plugged in.' {
        $v = Get-CpuLimit 'AC'; if ($v -lt 99) { New-Finding '' "Limited to $v%" } } { Invoke-Native 'powercfg.exe' @('/setacvalueindex', 'SCHEME_CURRENT', 'SUB_PROCESSOR', 'PROCTHROTTLEMAX', '100'); Invoke-Native 'powercfg.exe' @('/setactive', 'SCHEME_CURRENT') }))
    $L.Add((New-Problem 'restart-pending' $a 'warn' 'Windows waits for a restart to finish an update' 'Until then the update is not complete, and new installs can fail.' 'open' 'Restarts the PC, after you confirm.' {
        foreach ($k in "HKLM:\$script:WinCV\Component Based Servicing\RebootPending", "HKLM:\$script:WinCV\WindowsUpdate\Auto Update\RebootRequired") { if (Test-Path -LiteralPath $k) { New-Finding '' 'An update is waiting'; break } } } $null @{ Open = 'restart' }))
    $L.Add((New-Problem 'restart-long-ago' $a 'info' 'The PC has not been restarted for a long time' 'A restart clears memory and stuck programs. Shut down does not do the same.' 'open' 'Restarts the PC, after you confirm.' {
        $d = ((Get-Date) - (Get-Fact 'Os').LastBootUpTime).TotalDays; if ($d -gt 14) { New-Finding '' ('{0:N0} days ago' -f $d) } } $null @{ Open = 'restart' }))
    $L.Add((New-Problem 'memory-full' $a 'warn' 'Memory is almost full right now' 'Windows then uses the much slower disk instead.' 'open' 'Opens Task Manager. Close what you do not need.' {
        $o = Get-Fact 'Os'; $p = 100.0 * $o.FreePhysicalMemory / $o.TotalVisibleMemorySize; if ($p -lt 10) { $t = @(Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 3 | ForEach-Object { "$($_.ProcessName) $(Format-ProblemSize $_.WorkingSet64)" }); New-Finding '' ("{0:N0}% free. Largest: {1}" -f $p, ($t -join ', ')) } } $null @{ Open = 'taskmgr' }))
    $L.Add((New-Problem 'page-file' $a 'warn' 'Windows has no page file' 'Programs crash with "out of memory", although there is memory left.' 'open' 'Opens Performance Options. On Advanced, Change, tick Automatically manage.' {
        if (-not (Get-Fact 'Computer').AutomaticManagedPagefile -and -not @(Get-CimInstance Win32_PageFileUsage -ErrorAction Stop).Count) { New-Finding '' 'The page file is turned off' } } $null @{ Open = 'performance' }))

    # ==== Windows services (a sound, printing or Wi-Fi problem is often one of these) ===============================
    $a = 'Windows services'
    foreach ($s in @(
        @('Audiosrv', 'Auto', 'There is no sound', 1), @('AudioEndpointBuilder', 'Auto', 'Windows does not see speakers and headphones', 1), @('Spooler', 'Auto', 'Printing does not work', 1),
        @('WlanSvc', 'Auto', 'Wi-Fi networks are not shown', 1), @('Dhcp', 'Auto', 'The PC gets no network address', 1), @('LanmanWorkstation', 'Auto', 'Shared folders on the network cannot be opened', 1),
        @('WSearch', 'Delayed', 'Searching in Start and folders is slow or finds nothing', 1), @('Themes', 'Auto', 'Windows looks old-fashioned or colors are wrong', 1), @('FontCache', 'Auto', 'Programs start slowly or show wrong letters', 0),
        @('bthserv', 'Manual', 'Bluetooth does not work', 0), @('W32Time', 'Manual', 'The clock is not kept right', 0), @('BITS', 'Manual', 'Downloads in the background fail (Store, updates)', 0),
        @('CryptSvc', 'Auto', 'Programs and websites fail with certificate errors', 1), @('msiserver', 'Manual', 'Programs cannot be installed or removed', 0), @('TrustedInstaller', 'Manual', 'Windows parts cannot be installed or repaired', 0),
        @('InstallService', 'Manual', 'Store apps cannot be installed', 0), @('AppXSvc', 'Manual', 'Store apps do not start', 0), @('VSS', 'Manual', 'Backups and restore points fail', 0),
        @('stisvc', 'Manual', 'The scanner is not found', 0), @('FrameServer', 'Manual', 'The camera does not work', 0), @('WpnService', 'Auto', 'Programs no longer show notifications', 0),
        @('wlidsvc', 'Manual', 'Signing in with a Microsoft account fails', 0), @('ShellHWDetection', 'Auto', 'USB sticks and cards are not noticed', 0), @('Winmgmt', 'Auto', 'System tools show no information', 0))) {
        $n = $s[0]; $find = [scriptblock]::Create("`$s = Get-ServiceFact '$n'; if (-not `$s) { Skip-Check 'This Windows does not have this service.' }; " + $(if ($n -eq 'WlanSvc') { "if (-not @(Get-Fact 'Adapters' | Where-Object { `$_.PhysicalMediaType -like '*802.11*' }).Count) { Skip-Check 'This PC has no Wi-Fi.' }; " }) +
            "if (`$s.StartMode -eq 'Disabled') { New-Finding '' ('The service `"' + `$s.DisplayName + '`" is turned off') }" + $(if ($s[3]) { " elseif (`$s.State -eq 'Stopped' -and ((Get-Date) - (Get-Fact 'Os').LastBootUpTime).TotalMinutes -gt 10) { New-Finding '' ('The service `"' + `$s.DisplayName + '`" is not running') }" }))
        $L.Add((New-Problem "svc-$($n.ToLowerInvariant())" $a 'warn' $s[2] "Windows needs the service $n for this." 'admin' 'Gives the service its normal Windows start type and starts it.' $find ([scriptblock]::Create("if ((Get-ServiceFact '$n').StartMode -eq 'Disabled') { Set-FixService '$n' '$($s[1])' }; Start-Service -Name '$n' -ErrorAction Stop")) @{ Undo = $true }))
    }
    $L.Add((New-Problem 'svc-program' $a 'info' 'The background service of a program did not start' 'The program may not work properly.' 'admin' 'Starts the service.' {
        $win = $env:SystemRoot.TrimEnd('\') + '\'
        foreach ($s in @(Get-Fact 'Services' | Where-Object { $_.StartMode -eq 'Auto' -and $_.State -eq 'Stopped' -and $_.ExitCode -notin @(0, 1077) -and $_.PathName -notlike "*$win*" })) { New-Finding $s.Name "Error $($s.ExitCode)" "$($s.DisplayName) did not start" } } {
        param($f) Start-Service -Name $f.Target -ErrorAction Stop }))
    $L.Add((New-Problem 'svc-crash' $a 'info' 'The background service of a program keeps crashing' 'An update or a reinstall of that program usually helps.' 'open' 'Opens Updates, to look for a newer version.' {
        foreach ($g in @(Get-Fact 'SystemLog' | Where-Object { $_.Id -in @(7031, 7034) -and $_.ProviderName -eq 'Service Control Manager' } | Group-Object Arg | Where-Object { $_.Count -ge 3 })) { New-Finding $g.Name "$($g.Count) times in 14 days" "$($g.Name) keeps crashing" } } $null @{ Open = 'page:updates' }))

    # ==== Crashes and errors ========================================================================================
    $a = 'Crashes and errors'
    $L.Add((New-Problem 'blue-screen' $a 'bad' 'Windows crashed with a blue screen' 'Often a driver, memory or damaged Windows files.' 'admin' 'Checks the Windows files and repairs damaged ones (sfc /scannow, 5 to 15 minutes).' {
        $e = @(Get-Fact 'SystemLog' | Where-Object { $_.Id -eq 1001 -and $_.ProviderName -match 'SystemErrorReporting|BugCheck' }); if ($e.Count) { New-Finding '' "$($e.Count) in 14 days, last $($e[0].TimeCreated.ToString('yyyy-MM-dd HH:mm'))" } } (& $run 'sfc') @{ Recheck = $false }))
    $L.Add((New-Problem 'sudden-off' $a 'warn' 'The PC went off without shutting down' 'A power cut, the power button, overheating or a crash.' 'open' 'Opens the Windows reliability history, which shows what happened on that day.' {
        $e = @(Get-Fact 'SystemLog' | Where-Object { $_.Id -eq 41 -and $_.ProviderName -match 'Kernel-Power' }); if ($e.Count) { New-Finding '' "$($e.Count) in 14 days, last $($e[0].TimeCreated.ToString('yyyy-MM-dd HH:mm'))" } } $null @{ Open = 'reliability' }))
    $L.Add((New-Problem 'explorer-crash' $a 'warn' 'The taskbar and folder windows keep crashing' 'A damaged icon cache is a common cause.' 'auto' 'Clears the icon cache and restarts them. Open folder windows close.' {
        $n = @(Get-Fact 'AppLog' | Where-Object { $_.Arg -eq 'explorer.exe' }).Count; if ($n -ge 3) { New-Finding '' "$n times in 7 days" } } (& $run 'icon-cache') @{ Recheck = $false }))
    $L.Add((New-Problem 'app-crash' $a 'info' 'A program keeps crashing' 'An update or a reinstall of the program usually helps.' 'open' 'Opens Updates, to look for a newer version.' {
        foreach ($g in @(Get-Fact 'AppLog' | Where-Object { $_.Id -eq 1000 -and $_.Arg -ne 'explorer.exe' } | Group-Object Arg | Where-Object { $_.Count -ge 3 })) { New-Finding $g.Name "$($g.Count) times in 7 days" "$($g.Name) keeps crashing" } } $null @{ Open = 'page:updates' }))
    $L.Add((New-Problem 'app-hang' $a 'info' 'A program keeps freezing' 'Too little memory, a slow disk or an old version.' 'open' 'Opens Task Manager, where you can see what it waits for.' {
        foreach ($g in @(Get-Fact 'AppLog' | Where-Object { $_.Id -eq 1002 -and $_.Arg -ne 'explorer.exe' } | Group-Object Arg | Where-Object { $_.Count -ge 3 })) { New-Finding $g.Name "$($g.Count) times in 7 days" "$($g.Name) keeps freezing" } } $null @{ Open = 'taskmgr' }))
    $L.Add((New-Problem 'graphics-reset' $a 'warn' 'The graphics driver stopped and restarted' 'The screen goes black for a moment, or a game closes.' 'open' 'Opens the optional updates of Windows, where newer drivers are listed.' {
        $n = @(Get-Fact 'SystemLog' | Where-Object { $_.Id -eq 4101 -and $_.ProviderName -eq 'Display' }).Count; if ($n) { New-Finding '' "$n times in 14 days" } } $null @{ Open = 'drivers' }))
    $L.Add((New-Problem 'hardware-errors' $a 'warn' 'Windows recorded hardware errors' 'Processor, memory or a card. Overclocking and heat are common causes.' 'open' 'Opens the Windows reliability history.' {
        $n = @(Get-Fact 'SystemLog' | Where-Object { $_.ProviderName -match 'WHEA' }).Count; if ($n) { New-Finding '' "$n in 14 days" } } $null @{ Open = 'reliability' }))

    # ==== Security ===================================================================================================
    $a = 'Security'
    $L.Add((New-Problem 'antivirus-off' $a 'bad' 'Virus protection is off' 'Nothing checks the files you open.' 'open' 'Opens Windows Security, where you turn it on.' {
        $m = Get-Fact 'Defender'; if ([string]$m.AMRunningMode -match 'Passive|SxS') { Skip-Check 'Another antivirus protects this PC.' }; if (-not $m.AntivirusEnabled -or -not $m.RealTimeProtectionEnabled) { New-Finding '' 'Real-time protection is off' } } $null @{ Open = 'security' }))
    $L.Add((New-Problem 'antivirus-old' $a 'warn' 'Virus protection is out of date' 'It does not know the newest threats.' 'auto' 'Downloads the newest virus definitions.' {
        $m = Assert-Defender; if ([long]$m.AntivirusSignatureAge -gt 3) { New-Finding '' "$($m.AntivirusSignatureAge) days old" } } { Update-MpSignature -ErrorAction Stop }))
    $L.Add((New-Problem 'antivirus-scan' $a 'info' 'The PC has not been scanned for viruses for a month' 'Windows normally does a quick scan every week.' 'auto' 'Updates the definitions and runs a quick scan (a few minutes).' {
        $m = Assert-Defender; if ([long]$m.QuickScanAge -gt 30 -and [long]$m.FullScanAge -gt 30) { New-Finding '' 'No quick or full scan in 30 days' } } (& $run 'defender-scan')))
    $L.Add((New-Problem 'threats' $a 'bad' 'A threat was found and is still active' 'It needs your decision.' 'open' 'Opens Windows Security. Choose the recommended action there.' {
        [void](Assert-Defender); foreach ($t in @(Get-MpThreat -ErrorAction Stop | Where-Object { $_.IsActive })) { New-Finding ([string]$t.ThreatID) $t.ThreatName } } $null @{ Open = 'security' }))
    $L.Add((New-Problem 'tamper-off' $a 'warn' 'Virus protection can be turned off by other programs' 'Tamper Protection is off.' 'open' 'Opens Windows Security: Virus and threat protection, Manage settings.' {
        $m = Assert-Defender; if (-not $m.IsTamperProtected) { New-Finding '' 'Tamper Protection is off' } } $null @{ Open = 'security' }))
    $L.Add((New-Problem 'firewall-off' $a 'bad' 'The firewall is off' 'Other devices on the network can reach this PC.' 'open' 'Opens Windows Security, where you turn it on.' {
        $x = @(Get-Fact 'Firewall' | Where-Object { -not [bool][int]$_.Enabled }); if ($x.Count) { New-Finding '' ('Off for: ' + (($x | ForEach-Object { $_.Name }) -join ', ')) } } $null @{ Open = 'security' }))
    $L.Add((New-Problem 'uac-off' $a 'bad' 'Windows no longer asks before a program changes the PC' 'Every program can change everything without you noticing.' 'open' 'Opens User Account Control. Put the slider on the second line from the top.' {
        $k = "HKLM:\$script:WinCV\Policies\System"; $e = Get-RegRaw $k 'EnableLUA'; $c = Get-RegRaw $k 'ConsentPromptBehaviorAdmin'; if ($e -eq 0 -or $c -eq 0) { New-Finding '' 'User Account Control is off' } } $null @{ Open = 'uac' }))
    $L.Add((New-Problem 'smartscreen-off' $a 'warn' 'Windows no longer warns about unknown downloads' 'SmartScreen is off.' 'open' 'Opens Windows Security: App and browser control.' {
        if ([string](Get-RegRaw "HKLM:\$script:WinCV\Explorer" 'SmartScreenEnabled') -eq 'Off') { New-Finding '' 'SmartScreen is off' } } $null @{ Open = 'security' }))
    $L.Add((New-Problem 'sign-in-hijack' $a 'bad' 'An unknown program starts with the Windows sign-in' 'Windows itself uses fixed values here. Malware likes this place.' 'open' 'Opens Windows Security. Run a full scan first.' {
        $k = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'; $s = [string](Get-RegRaw $k 'Shell'); $u = [string](Get-RegRaw $k 'Userinit')
        if ($s -and $s.Trim() -notmatch '^(?i)explorer\.exe$') { New-Finding 'Shell' "Shell = $s" }; if ($u -and $u.Trim(' ', ',') -notmatch '^(?i)(C:\\Windows|%SystemRoot%)\\system32\\userinit\.exe$') { New-Finding 'Userinit' "Userinit = $u" } } $null @{ Open = 'security' }))
    $L.Add((New-Problem 'program-hijack' $a 'bad' 'A Windows tool is redirected to another program' 'When you start it, something else opens. Some tools do this on purpose (Process Explorer).' 'open' 'Opens Windows Security. Run a full scan first.' {
        foreach ($n in 'taskmgr.exe', 'regedit.exe', 'cmd.exe', 'powershell.exe', 'msconfig.exe', 'explorer.exe', 'SecurityHealthSystray.exe', 'sethc.exe', 'utilman.exe') { $v = [string](Get-RegRaw "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\$n" 'Debugger'); if ($v) { New-Finding $n "$n opens $v" "$n is redirected to another program" } } } $null @{ Open = 'security' }))
    $L.Add((New-Problem 'exe-hijack' $a 'bad' 'Starting a program goes through something else' 'Your account has its own rule for .exe files. Windows does not need one.' 'open' 'Opens Windows Security. Run a full scan first.' {
        $v = [string](Get-RegRaw 'HKCU:\Software\Classes\.exe' ''); $c = [string](Get-RegRaw 'HKCU:\Software\Classes\exefile\shell\open\command' ''); if (($v -and $v -ne 'exefile') -or ($c -and $c -notmatch '^"%1" %\*$')) { New-Finding '' ("$v $c".Trim()) } } $null @{ Open = 'security' }))
    $L.Add((New-Problem 'auto-sign-in' $a 'warn' 'Your Windows password is stored as readable text' 'A tool for automatic sign-in saved it where every program can read it.' 'open' 'Opens User Accounts. Tick "Users must enter a user name and password".' {
        $k = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'; if ([string](Get-RegRaw $k 'DefaultPassword')) { New-Finding '' 'Automatic sign-in with a stored password' } } $null @{ Open = 'netplwiz' }))
    $L.Add((New-Problem 'guest-on' $a 'warn' 'The Guest account is turned on' 'Anyone can use the PC without a password.' 'admin' 'Turns the Guest account off.' {
        $g = @(Get-LocalUser -ErrorAction Stop | Where-Object { [string]$_.SID -like '*-501' -and $_.Enabled }); if ($g.Count) { New-Finding '' $g[0].Name } } { Get-LocalUser -ErrorAction Stop | Where-Object { [string]$_.SID -like '*-501' } | Disable-LocalUser -ErrorAction Stop }))
    $L.Add((New-Problem 'smb1' $a 'warn' 'An old, unsafe way of sharing files is on' 'SMB 1 was used by the WannaCry attack. Only very old devices need it.' 'admin' 'Turns sharing over SMB 1 off.' {
        if ((Get-RegRaw 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters' 'SMB1') -eq 1) { New-Finding '' 'SMB 1 is turned on' } } { Set-FixReg 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters' 'SMB1' 0 } @{ Undo = $true; Restart = $true }))
    $L.Add((New-Problem 'remote-desktop' $a 'info' 'This PC can be controlled over the network' 'Remote Desktop is on. Fine if you use it.' 'open' 'Opens the Remote Desktop page.' {
        if ((Get-RegRaw 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections') -eq 0) { New-Finding '' 'Remote Desktop is on' } } $null @{ Open = 'remotedesktop' }))
    $L.Add((New-Problem 'secure-boot' $a 'info' 'Secure Boot is off' 'It stops malware that starts before Windows. Some games need it too.' 'open' 'Opens System Information. It can only be turned on in the UEFI settings of the PC.' {
        $v = Get-RegRaw 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' 'UEFISecureBootEnabled'; if ($null -eq $v) { Skip-Check 'This PC does not report Secure Boot.' }; if ($v -eq 0) { New-Finding '' 'Secure Boot is off' } } $null @{ Open = 'msinfo' }))

    # ==== Windows and updates ========================================================================================
    $a = 'Windows and updates'
    $L.Add((New-Problem 'windows-end' $a 'bad' 'This Windows version no longer gets security updates' 'New holes stay open.' 'open' 'Opens Windows Update, to install the newer version.' {
        $b = [string](Get-RegRaw 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'CurrentBuild'); $end = @{ '19044' = '2023-06-13'; '19045' = '2025-10-14'; '22000' = '2023-10-10'; '22621' = '2024-10-08'; '22631' = '2025-11-11'; '26100' = '2026-10-13'; '26200' = '2027-10-12' }[$b]
        if ([string](Get-RegRaw 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'EditionID') -notmatch '^(Core|Professional)') { Skip-Check 'Other dates apply to this edition.' }; if (-not $end) { Skip-Check "No end date is known here for build $b." }; if ((Get-Date) -gt [datetime]$end) { New-Finding '' "Build $b, support ended $end" } } $null @{ Open = 'update' }))
    $L.Add((New-Problem 'update-late' $a 'warn' 'Windows has not been updated for a long time' 'Security fixes come every month.' 'open' 'Opens Windows Update.' {
        $h = @(Get-HotFix -ErrorAction Stop | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending | Select-Object -First 1); if (-not $h.Count) { Skip-Check 'Windows gives no update history.' }; $d = ((Get-Date) - $h[0].InstalledOn).TotalDays; if ($d -gt 45) { New-Finding '' ('Last update {0:N0} days ago' -f $d) } } $null @{ Open = 'update' }))
    $L.Add((New-Problem 'update-failed' $a 'warn' 'A Windows update failed' 'It is often solved by trying again.' 'open' 'Opens Windows Update. Click Retry.' {
        $e = @(Get-Fact 'SystemLog' | Where-Object { $_.ProviderName -eq 'Microsoft-Windows-WindowsUpdateClient' -and $_.Id -in @(19, 20) }); if ($e.Count -and $e[0].Id -eq 20) { New-Finding '' "Last tried $($e[0].TimeCreated.ToString('yyyy-MM-dd HH:mm'))" } } $null @{ Open = 'update' }))
    $L.Add((New-Problem 'update-paused' $a 'info' 'Windows updates are paused' 'You get no security fixes until then.' 'open' 'Opens Windows Update. Click Resume.' {
        $v = [string](Get-RegRaw 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' 'PauseUpdatesExpiryTime'); $t = [datetime]::MinValue; if ($v -and [datetime]::TryParse($v, [ref]$t) -and $t -gt (Get-Date)) { New-Finding '' "Until $($t.ToString('yyyy-MM-dd'))" } } $null @{ Open = 'update' }))
    $L.Add((New-Problem 'update-off' $a 'bad' 'Windows Update is turned off' 'You get no security fixes at all. Some "optimizer" tools do this.' 'open' 'Opens Services. Set Windows Update to Manual there.' {
        $s = Get-ServiceFact 'wuauserv'; if (-not $s) { Skip-Check 'This Windows does not have this service.' }; if ($s.StartMode -eq 'Disabled') { New-Finding '' 'The service Windows Update is turned off' } } $null @{ Open = 'services' }))
    $L.Add((New-Problem 'not-activated' $a 'warn' 'Windows is not activated' 'Some settings are locked and a watermark is shown.' 'open' 'Opens the activation page.' {
        $p = @(Get-CimInstance SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL" -Property LicenseStatus -ErrorAction Stop); if (-not @($p | Where-Object { $_.LicenseStatus -eq 1 }).Count) { New-Finding '' 'No activated license' } } $null @{ Open = 'activation' }))
    $L.Add((New-Problem 'restore-off' $a 'info' 'Windows makes no restore points' 'A restore point can undo a bad driver or update.' 'admin' 'Turns System Protection on for the Windows drive. It uses a few percent of the disk.' {
        if ((Get-RegRaw 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' 'RPSessionInterval') -ne 1) { New-Finding '' 'System Protection is off' } } { Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop } @{ Tick = $true }))
    $L.Add((New-Problem 'clock-manual' $a 'warn' 'The clock is not set automatically' 'A wrong clock causes certificate errors and failed sign-ins.' 'admin' 'Lets Windows set the clock from the internet again.' {
        if ((Get-Fact 'Computer').PartOfDomain) { Skip-Check 'The network of your organization sets the clock.' }; if ([string](Get-RegRaw 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters' 'Type') -eq 'NoSync') { New-Finding '' 'Automatic time is off' } } {
        Set-FixReg 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters' 'Type' 'NTP' 'String'; Start-Service W32Time -ErrorAction SilentlyContinue; & w32tm.exe /config /update | Out-Null } @{ Undo = $true }))

    # ==== Internet and network ======================================================================================
    $a = 'Internet and network'
    $L.Add((New-Problem 'proxy-dead' $a 'bad' 'Windows sends internet traffic to a proxy that is not running' 'Websites do not open, although the connection is fine. Left behind by a VPN, filter or malware.' 'auto' 'Turns this proxy off.' {
        $k = "HKCU:\$script:WinCV\Internet Settings"; $s = [string](Get-RegRaw $k 'ProxyServer'); $port = Get-LocalProxyPort $s; if ((Get-RegRaw $k 'ProxyEnable') -eq 1 -and $port -and -not (Get-LocalPortOpen $port)) { New-Finding '' "$s, and nothing listens there" } } { Set-FixReg "HKCU:\$script:WinCV\Internet Settings" 'ProxyEnable' 0 } @{ Undo = $true }))
    $L.Add((New-Problem 'proxy-script' $a 'info' 'A script decides how Windows reaches the internet' 'Normal at work. At home it is usually not needed.' 'open' 'Opens the proxy page.' {
        $v = [string](Get-RegRaw "HKCU:\$script:WinCV\Internet Settings" 'AutoConfigURL'); if ($v) { New-Finding '' $v } } $null @{ Open = 'proxy' }))
    $L.Add((New-Problem 'proxy-system' $a 'warn' 'Windows itself uses a proxy that is not running' 'Updates and the Store fail, while the browser works.' 'admin' 'Resets it to a direct connection (netsh winhttp reset proxy).' {
        $b = Get-RegRaw "HKLM:\$script:WinCV\Internet Settings\Connections" 'WinHttpSettings'; if ($b -is [byte[]] -and $b.Length -gt 16 -and ($b[8] -band 2)) { $n = [BitConverter]::ToInt32($b, 12); if ($n -gt 0 -and $n -le $b.Length - 16) { $s = [Text.Encoding]::ASCII.GetString($b, 16, $n); $port = Get-LocalProxyPort $s; if ($port -and -not (Get-LocalPortOpen $port)) { New-Finding '' $s } } } } { Invoke-Native 'netsh.exe' @('winhttp', 'reset', 'proxy') }))
    $L.Add((New-Problem 'dns-local-dead' $a 'bad' 'Website names are looked up on this PC, where nothing answers' 'Left behind by an ad blocker or VPN that was removed. Pages do not open.' 'admin' 'Lets the router choose the DNS server again.' {
        $open = @([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveUdpListeners() | Where-Object { $_.Port -eq 53 }).Count
        foreach ($d in @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object { $_.ServerAddresses -contains '127.0.0.1' })) { if (-not $open) { New-Finding $d.InterfaceAlias "$($d.InterfaceAlias) uses 127.0.0.1" } } } {
        param($f) Set-DnsClientServerAddress -InterfaceAlias $f.Target -ResetServerAddresses -ErrorAction Stop; Clear-DnsClientCache }))
    $L.Add((New-Problem 'no-address' $a 'bad' 'The router did not give this PC an address' 'The PC is connected, but has no internet.' 'admin' 'Asks the router for a new address. The connection drops for a few seconds.' {
        $up = @(Get-Fact 'Adapters' | Where-Object { $_.Status -eq 'Up' }); if (-not $up.Count) { Skip-Check 'No network is connected.' }
        foreach ($x in $up) { $ip = @(Get-NetIPAddress -InterfaceIndex $x.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object { $_.IPAddress }); if ($ip.Count -and -not @($ip | Where-Object { $_ -notlike '169.254.*' }).Count) { New-Finding $x.Name "$($x.Name): $($ip -join ', ')" } } } (& $run 'renew-ip')))
    $L.Add((New-Problem 'no-internet' $a 'warn' 'Connected, but without internet' 'The network works, but Windows cannot reach the internet.' 'open' 'Opens Wi-Fi, with a connection test and the fixes. Restart the router if other devices have it too.' {
        $c = @(Get-NetConnectionProfile -ErrorAction SilentlyContinue); if (-not $c.Count) { Skip-Check 'No network is connected.' }; if (-not @($c | Where-Object { [string]$_.IPv4Connectivity -eq 'Internet' -or [string]$_.IPv6Connectivity -eq 'Internet' }).Count) { New-Finding '' (($c | ForEach-Object { $_.Name }) -join ', ') } } $null @{ Open = 'page:wifi' }))
    $L.Add((New-Problem 'adapter-off' $a 'info' 'A network adapter is turned off' 'Wi-Fi or the cable cannot work until it is on.' 'admin' 'Turns the adapter on.' {
        foreach ($x in @(Get-Fact 'Adapters' | Where-Object { $_.Status -eq 'Disabled' })) { New-Finding $x.Name $x.Name "The network adapter $($x.Name) is turned off" } } { param($f) Enable-NetAdapter -Name $f.Target -Confirm:$false -ErrorAction Stop }))
    $L.Add((New-Problem 'airplane' $a 'info' 'Airplane mode is on' 'Wi-Fi and Bluetooth are off.' 'open' 'Opens the airplane mode page.' {
        if ((Get-RegRaw 'HKLM:\SYSTEM\CurrentControlSet\Control\RadioManagement\SystemRadioState' '') -eq 1) { New-Finding '' 'Airplane mode is on' } } $null @{ Open = 'airplane' }))
    $L.Add((New-Problem 'hosts-block' $a 'warn' 'The hosts file redirects well-known websites' 'These sites do not open or lead somewhere else. Ad blockers and malware both do this.' 'open' 'Opens the hosts file to read. Saving a change needs a text editor started as administrator.' {
        $x = @(Get-Content -LiteralPath "$env:SystemRoot\System32\drivers\etc\hosts" -ErrorAction Stop | Where-Object { $_ -match '^\s*[0-9a-fA-F.:]+\s+\S*(microsoft|windowsupdate|google|github|apple|bankid|paypal|facebook|defender|office)\S*' }); if ($x.Count) { New-Finding '' "$($x.Count) line(s), for example: $($x[0].Trim())" } } $null @{ Open = 'hosts' }))
    $L.Add((New-Problem 'cable-slow' $a 'info' 'The network cable is slow' 'An old or damaged cable, or a bad plug, limits it to 100 Mbps.' 'open' 'Opens the network page. Try another cable (Cat 5e or better).' {
        $e = @(Get-Fact 'Adapters' | Where-Object { $_.PhysicalMediaType -eq '802.3' -and $_.Status -eq 'Up' }); if (-not $e.Count) { Skip-Check 'No network cable is connected.' }; foreach ($x in $e) { if ([double]$x.ReceiveLinkSpeed -le 100e6) { New-Finding $x.Name "$($x.Name): $($x.LinkSpeed)" } } } $null @{ Open = 'network' }))
    $L.Add((New-Problem 'wifi-weak' $a 'info' 'The Wi-Fi signal is weak' 'Pages load slowly and calls break up.' 'open' 'Opens Wi-Fi, which shows the signal live while you move around.' {
        $w = Get-WifiBasicInfo; if (-not $w) { Skip-Check 'This PC has no Wi-Fi.' }; if ($w.State -ne 'connected' -or -not $w.Signal) { Skip-Check 'Wi-Fi is not connected.' }; if ($w.Signal -lt 40) { New-Finding '' "Signal $($w.Signal)%" } } $null @{ Open = 'page:wifi' }))
    $L.Add((New-Problem 'wifi-open' $a 'warn' 'The PC joins an unprotected Wi-Fi by itself' 'Anyone can set up a network with the same name and watch your traffic.' 'auto' 'Keeps the network, but no longer joins it automatically.' {
        $w = @(Get-Fact 'WifiProfiles'); if (-not $w.Count) { Skip-Check 'No saved Wi-Fi networks.' }; foreach ($x in $w) { if ($x.Auto -and $x.Auth -match '(?i)(^open$|^.ppen)' -and $x.Name -notmatch '["]') { New-Finding $x.Name $x.Name "The PC joins the unprotected Wi-Fi $($x.Name) by itself" } } } {
        param($f) Invoke-Native 'netsh.exe' @('wlan', 'set', 'profileparameter', "name=$($f.Target)", 'connectionmode=manual') }))

    # ==== Devices, sound and printers ==================================================================================
    $a = 'Devices, sound and printers'
    $L.Add((New-Problem 'device-off' $a 'info' 'A device is turned off' 'Turned off in Device Manager, by you or by a program.' 'admin' 'Turns the device on.' {
        foreach ($d in @(Get-Fact 'Devices' | Where-Object { $_.ConfigManagerErrorCode -eq 22 })) { New-Finding $d.DeviceID ([string]$d.Name) "$($d.Name) is turned off" } } { param($f) Enable-PnpDevice -InstanceId $f.Target -Confirm:$false -ErrorAction Stop }))
    $L.Add((New-Problem 'device-driver' $a 'warn' 'A device has no driver' 'It cannot work until a driver is installed.' 'open' 'Opens the optional updates of Windows, where drivers are listed.' {
        foreach ($d in @(Get-Fact 'Devices' | Where-Object { $_.ConfigManagerErrorCode -eq 28 })) { $n = $(if ($d.Name) { [string]$d.Name } else { 'An unknown device' }); New-Finding $d.DeviceID $d.DeviceID "$n has no driver" } } $null @{ Open = 'drivers' }))
    $L.Add((New-Problem 'device-error' $a 'warn' 'A device does not work properly' 'Windows stopped it or could not start it.' 'admin' 'Restarts the device, like unplugging it and plugging it in.' {
        foreach ($d in @(Get-Fact 'Devices' | Where-Object { $_.ConfigManagerErrorCode -in @(10, 31, 37, 39, 43, 48) })) { New-Finding $d.DeviceID "Error $($d.ConfigManagerErrorCode)" "$($d.Name) does not work properly" } } { param($f) Invoke-Native 'pnputil.exe' @('/restart-device', $f.Target) }))
    $L.Add((New-Problem 'graphics-basic' $a 'warn' 'Windows uses the emergency graphics driver' 'Low resolution, slow video and no games.' 'open' 'Opens the optional updates of Windows, where graphics drivers are listed.' {
        if (@(Get-Fact 'Video' | Where-Object { $_.Name -match 'Basic Display|Basic Render' }).Count) { New-Finding '' 'Microsoft Basic Display Adapter' } } $null @{ Open = 'drivers' }))
    $L.Add((New-Problem 'graphics-old' $a 'info' 'The graphics driver is old' 'Newer games and programs can crash or look wrong.' 'open' 'Opens the optional updates of Windows. The website of the maker is often newer.' {
        foreach ($v in @(Get-Fact 'Video' | Where-Object { $_.DriverDate -and $_.Name -match 'NVIDIA|AMD|Radeon|Intel' -and $_.DriverDate -lt (Get-Date).AddYears(-2) })) { New-Finding $v.Name "From $($v.DriverDate.ToString('yyyy-MM-dd'))" "The driver of $($v.Name) is old" } } $null @{ Open = 'drivers' }))
    $L.Add((New-Problem 'refresh-rate' $a 'info' 'Your screen may run below its best refresh rate' 'Moving and scrolling look less smooth.' 'open' 'Opens the advanced display page. Choose the highest refresh rate there.' {
        foreach ($v in @(Get-Fact 'Video' | Where-Object { $_.CurrentRefreshRate -gt 0 -and $_.MaxRefreshRate -ge 75 -and $_.CurrentRefreshRate -lt 0.9 * $_.MaxRefreshRate })) { New-Finding $v.Name "$($v.Name): $($v.CurrentRefreshRate) Hz, up to $($v.MaxRefreshRate) Hz" } } $null @{ Open = 'display' }))
    foreach ($s in @(@('sound-off', 'Render', 'No speakers or headphones are turned on', 'There is no sound.'), @('microphone-none', 'Capture', 'Every microphone is turned off', 'Others cannot hear you in calls.'))) {
        $L.Add((New-Problem $s[0] $a 'warn' $s[2] $s[3] 'open' 'Opens the sound page. Turn the device on under All sound devices.' ([scriptblock]::Create("`$st = @(Get-ChildItem -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\$($s[1])' -ErrorAction Stop | ForEach-Object { [int64]`$_.GetValue('DeviceState') -band 15 }); if (-not @(`$st | Where-Object { `$_ -in @(1, 2) }).Count) { Skip-Check 'None is connected.' }; if (`$st -notcontains 1) { New-Finding '' 'All of them are turned off' }")) $null @{ Open = 'sound' }))
    }
    foreach ($s in @(@('camera-blocked', 'webcam', 'the camera', 'camera'), @('microphone-blocked', 'microphone', 'the microphone', 'microphone'), @('location-blocked', 'location', 'your location', 'location'))) {
        $L.Add((New-Problem $s[0] $a 'info' "Programs may not use $($s[2])" $(if ($s[1] -eq 'location') { 'Fine if you want it so. Windows then also hides the details of nearby Wi-Fi networks.' } else { 'Fine if you want it so. It is also why video calls do not work.' }) 'open' 'Opens the privacy page, where you decide.' ([scriptblock]::Create("if ([string](Get-RegRaw 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\$($s[1])' 'Value') -eq 'Deny') { New-Finding '' 'Turned off in the privacy settings' }")) $null @{ Open = "privacy-$($s[3])" }))
    }
    $L.Add((New-Problem 'print-stuck' $a 'warn' 'A print job is stuck' 'Everything after it waits too.' 'auto' 'Removes this print job. Print the document again.' {
        foreach ($j in @(Get-Fact 'PrintJobs' | Where-Object { $_.TimeSubmitted -and $_.TimeSubmitted -lt (Get-Date).AddMinutes(-30) })) { New-Finding ([string]$j.Name) "$($j.Document), since $($j.TimeSubmitted.ToString('yyyy-MM-dd HH:mm'))" } } {
        param($f) Get-Fact 'PrintJobs' | Where-Object { [string]$_.Name -ceq $f.Target } | Remove-CimInstance -ErrorAction Stop }))
    $L.Add((New-Problem 'printer-paused' $a 'warn' 'A printer is paused' 'Documents wait and nothing is printed.' 'auto' 'Lets the printer continue.' {
        foreach ($p in @(Get-Fact 'Printers' | Where-Object { [long]$_.PrinterState -band 1 })) { New-Finding $p.Name $p.Name "The printer $($p.Name) is paused" } } {
        param($f) $r = Get-CimInstance Win32_Printer | Where-Object { $_.Name -ceq $f.Target } | Invoke-CimMethod -MethodName Resume -ErrorAction Stop; if ($r.ReturnValue) { throw "Windows refused (code $($r.ReturnValue))." } }))
    $L.Add((New-Problem 'printer-offline' $a 'info' 'Your default printer is offline' 'It is off, or not on the same network.' 'open' 'Opens the printers page.' {
        foreach ($p in @(Get-Fact 'Printers' | Where-Object { $_.Default -and $_.WorkOffline })) { New-Finding $p.Name $p.Name } } $null @{ Open = 'printers' }))
    $L.Add((New-Problem 'battery-worn' $a 'info' 'The battery is worn' 'It holds much less than when it was new.' 'open' 'Opens Scripts. Battery report there shows the details.' {
        $d = @(Get-CimInstance -Namespace root/wmi BatteryStaticData -ErrorAction SilentlyContinue); $f = @(Get-CimInstance -Namespace root/wmi BatteryFullChargedCapacity -ErrorAction SilentlyContinue); if (-not $d.Count -or -not $f.Count -or -not $d[0].DesignedCapacity) { Skip-Check 'This PC has no battery, or it gives no details.' }
        $p = 100.0 * $f[0].FullChargedCapacity / $d[0].DesignedCapacity; if ($p -lt 60) { New-Finding '' ('{0:N0}% of its original capacity' -f $p) } } $null @{ Open = 'page:scripts' }))
    foreach ($s in @(@('keys-filter', 'Keyboard Response', 'Filter keys is on', 'Short key presses are ignored, so the keyboard seems broken.'), @('keys-sticky', 'StickyKeys', 'Sticky keys is on', 'Shift, Ctrl and Alt stay pressed, so typing goes wrong.'), @('keys-mouse', 'MouseKeys', 'Mouse keys is on', 'The number pad moves the pointer instead of typing numbers.'))) {
        $L.Add((New-Problem $s[0] $a 'info' $s[2] "$($s[3]) Easily turned on by accident." 'open' 'Opens the accessibility page of the keyboard.' ([scriptblock]::Create("if ([int](Get-RegRaw 'HKCU:\Control Panel\Accessibility\$($s[1])' 'Flags') -band 1) { New-Finding '' 'Turned on' }")) $null @{ Open = $(if ($s[0] -eq 'keys-mouse') { 'mousekeys' } else { 'keyboard' }) }))
    }

    # ==== Desktop, files and apps ======================================================================================
    $a = 'Desktop, files and apps'
    $L.Add((New-Problem 'desktop-icons' $a 'info' 'All icons on your desktop are hidden' 'The files are still there. One click in the desktop menu does this.' 'auto' 'Shows them again. Sign out and in, or restart Explorer on the Scripts page, to see them.' {
        if ((Get-RegRaw "HKCU:\$script:WinCV\Explorer\Advanced" 'HideIcons') -eq 1) { New-Finding '' 'Show desktop icons is off' } } { Set-FixReg "HKCU:\$script:WinCV\Explorer\Advanced" 'HideIcons' 0 } @{ Undo = $true }))
    $L.Add((New-Problem 'file-endings' $a 'info' 'The type of a file is not shown in its name' 'A harmful "invoice.pdf.exe" then looks like "invoice.pdf". This is the Windows default.' 'auto' 'Shows file name endings. Folder windows that are open need a refresh (F5).' {
        $v = Get-RegRaw "HKCU:\$script:WinCV\Explorer\Advanced" 'HideFileExt'; if ($null -eq $v -or $v -eq 1) { New-Finding '' 'File name endings are hidden' } } { Set-FixReg "HKCU:\$script:WinCV\Explorer\Advanced" 'HideFileExt' 0 } @{ Undo = $true }))
    $L.Add((New-Problem 'notifications-off' $a 'info' 'Notifications are off for all programs' 'You miss messages, calendar reminders and security warnings.' 'auto' 'Turns notifications on.' {
        if ((Get-RegRaw "HKCU:\$script:WinCV\PushNotifications" 'ToastEnabled') -eq 0) { New-Finding '' 'Notifications are off' } } { Set-FixReg "HKCU:\$script:WinCV\PushNotifications" 'ToastEnabled' 1 } @{ Undo = $true }))
    $L.Add((New-Problem 'text-smooth' $a 'info' 'Text looks rough' 'Smoothing of letters is off.' 'auto' 'Turns it on. You see it after signing out and in.' {
        if ([string](Get-RegRaw 'HKCU:\Control Panel\Desktop' 'FontSmoothing') -eq '0') { New-Finding '' 'Smoothing is off' } } { Set-FixReg 'HKCU:\Control Panel\Desktop' 'FontSmoothing' '2' 'String' } @{ Undo = $true; Tick = $true }))
    $L.Add((New-Problem 'folder-missing' $a 'bad' 'One of your own folders is missing' 'Programs cannot save, and Windows says "Location is not available".' 'auto' 'Creates the empty folder again. Look in the Recycle Bin if files are missing.' {
        $k = "HKCU:\$script:WinCV\Explorer\User Shell Folders"
        foreach ($n in @(@('Desktop', 'Desktop'), @('Personal', 'Documents'), @('My Pictures', 'Pictures'), @('My Music', 'Music'), @('My Video', 'Videos'), @('{374DE290-123F-4565-9164-39C4925E467B}', 'Downloads'))) { $v = [string](Get-RegRaw $k $n[0]); if ($v -and (Test-PathEntryDead $v)) { New-Finding $n[1] (Expand-PathEntry $v) "Your folder $($n[1]) is missing" } } } {
        param($f) $real = @{ Desktop = 'Desktop'; Documents = 'Personal'; Pictures = 'My Pictures'; Music = 'My Music'; Videos = 'My Video'; Downloads = '{374DE290-123F-4565-9164-39C4925E467B}' }[$f.Target]; [void](New-Item -ItemType Directory -Path (Expand-PathEntry (Get-RegRaw "HKCU:\$script:WinCV\Explorer\User Shell Folders" $real)) -Force -ErrorAction Stop) }))
    foreach ($s in @(@('http', 'web pages', 'HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\http'), @('pdf', 'PDF files', "HKCU:\$script:WinCV\Explorer\FileExts\.pdf"), @('mailto', 'e-mail links', 'HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\mailto'))) {
        $L.Add((New-Problem "default-$($s[0])" $a 'warn' "The program that opens $($s[1]) is gone" 'Clicking one does nothing or shows an error.' 'open' 'Opens Default apps, where you choose another program.' ([scriptblock]::Create("`$v = Get-DefaultProgId '$($s[2])'; if (-not `$v) { Skip-Check 'Windows uses its own choice.' }; if (-not (Test-Path -LiteralPath ('Registry::HKEY_CLASSES_ROOT\' + `$v))) { New-Finding '' 'The program you chose is no longer installed' }")) $null @{ Open = 'defaultapps' }))
    }
    foreach ($s in @(@('taskmgr', 'System', 'DisableTaskMgr', 'Task Manager is blocked'), @('regedit', 'System', 'DisableRegistryTools', 'The registry editor is blocked'), @('control', 'Explorer', 'NoControlPanel', 'Settings and Control Panel are blocked'), @('run', 'Explorer', 'NoRun', 'The Run window is blocked'),
        @('drives', 'Explorer', 'NoDrives', 'Drives are hidden in File Explorer'), @('desktop', 'Explorer', 'NoDesktop', 'The desktop is switched off'), @('menu', 'Explorer', 'NoViewContextMenu', 'Right-clicking does nothing'), @('winkeys', 'Explorer', 'NoWinKeys', 'Shortcuts with the Windows key do not work'))) {
        $L.Add((New-Problem "blocked-$($s[0])" $a 'warn' $s[3] 'A rule in your account does this. On a PC of your own it is left behind by malware or a "tweak" tool.' 'admin' 'Removes this rule. You see it after signing out and in.' ([scriptblock]::Create("if (-not (Get-Fact 'OwnPc')) { Skip-Check 'An organization manages this PC.' }; `$v = Get-RegRaw 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\$($s[1])' '$($s[2])'; if (`$v -is [int] -and `$v -ne 0) { New-Finding '' '$($s[2]) is set' }")) ([scriptblock]::Create("Set-FixReg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\$($s[1])' '$($s[2])' `$null")) @{ Undo = $true }))
    }
    $L.Add((New-Problem 'store-missing' $a 'warn' 'The Microsoft Store is missing' 'Store apps no longer get updates.' 'auto' 'Asks Windows to install the Store again (wsreset -i). It can take a few minutes.' {
        if (-not @(Get-Fact 'Appx' | Where-Object { $_.Name -eq 'Microsoft.WindowsStore' }).Count) { New-Finding '' 'Microsoft Store is not installed' } } { Start-Process -FilePath 'wsreset.exe' -ArgumentList '-i' -Wait } @{ Recheck = $false }))
    $L.Add((New-Problem 'winget-missing' $a 'warn' 'winget is missing' 'This app needs it to find, install and update programs.' 'auto' 'Registers App Installer, the Windows part that contains winget, for your account.' {
        if (-not @(Get-Fact 'Appx' | Where-Object { $_.Name -eq 'Microsoft.DesktopAppInstaller' }).Count) { New-Finding '' 'App Installer is not installed' } } { Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -ErrorAction Stop }))
    $L.Add((New-Problem 'app-damaged' $a 'warn' 'A Store app is damaged' 'It does not start or closes at once.' 'auto' 'Registers the app again. Its data stays.' {
        foreach ($p in @(Get-Fact 'Appx' | Where-Object { [string]$_.Status -ne 'Ok' -and $_.InstallLocation })) { New-Finding $p.PackageFullName "Status: $($p.Status)" "The app $($p.Name) is damaged" } } {
        param($f) $p = @(Get-Fact 'Appx' | Where-Object { $_.PackageFullName -ceq $f.Target })[0]; Add-AppxPackage -DisableDevelopmentMode -Register (Join-Path $p.InstallLocation 'AppxManifest.xml') -ErrorAction Stop }))
    foreach ($s in @(@('x64', '64-bit'), @('x86', '32-bit'))) {
        $L.Add((New-Problem "vcredist-$($s[0])" $a $(if ($s[0] -eq 'x64') { 'warn' } else { 'info' }) "A common Windows component for $($s[1]) programs is missing" 'Programs stop with "VCRUNTIME140.dll was not found".' 'open' 'Installs Microsoft Visual C++ Redistributable with winget, after you confirm.' ([scriptblock]::Create("`$r = @(foreach (`$k in 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\$($s[0])', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\$($s[0])') { if ((Get-RegRaw `$k 'Installed') -eq 1) { 1 } }); if (-not `$r.Count) { New-Finding '' 'Visual C++ 2015-2022 ($($s[0])) is not installed' }")) $null @{ Open = "install:Microsoft.VCRedist.2015+.$($s[0])" }))
    }
    $L.Add((New-Problem 'webview-missing' $a 'warn' 'The Windows component for web content is missing' 'Many programs then show an empty window or do not start (WebView2).' 'open' 'Installs Microsoft Edge WebView2 Runtime with winget, after you confirm.' {
        $g = '{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'; $v = @(foreach ($k in "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\$g", "HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\$g", "HKCU:\Software\Microsoft\EdgeUpdate\Clients\$g") { $x = [string](Get-RegRaw $k 'pv'); if ($x -and $x -ne '0.0.0.0') { $x } }); if (-not $v.Count) { New-Finding '' 'WebView2 is not installed' } } $null @{ Open = 'install:Microsoft.EdgeWebView2Runtime' }))
    $L.Add((New-Problem 'app-remains' $a 'info' 'The app list shows programs that are already gone' 'Their files were deleted without uninstalling.' 'open' 'Opens Apps. Try Uninstall there; Windows then offers to remove the entry.' {
        $x = @(foreach ($u in @(Get-Fact 'Uninstall')) { if ($u.Uninstall -and $u.Uninstall -notmatch '(?i)msiexec|winget') { $e = Get-CommandExecutable $u.Uninstall; if ((Test-FileGone $e) -and (-not $u.Location -or (Test-FileGone $u.Location.Trim('"')))) { $u.Name } } }); if ($x.Count) { New-Finding '' ($x -join ', ') } } $null @{ Open = 'page:apps' }))
    $L.ToArray()
}
# A path as PowerShell text for the small generated checks.
function ConvertTo-CodeText([string]$s) { "'" + $s.Replace("'", "''") + "'" }
# The folder of the newest Python that uv installed. uv keeps a short name per version (3.14) that follows its updates.
function Get-UvPythonFolder {
    $d = [string](Get-RegRaw $script:EnvKey.User 'UV_PYTHON_INSTALL_DIR'); if (-not $d) { $d = Join-Path (Get-PccSettings).DevRoot 'SDKs\Python' }
    $x = @(Get-ChildItem -LiteralPath $d -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^cpython-(\d+)\.(\d+)-' -and (Test-Path -LiteralPath (Join-Path $_.FullName 'python.exe')) } | Sort-Object { [version]([regex]::Match($_.Name, '(\d+\.\d+)').Value) } -Descending)
    if (-not $x.Count) { $x = @(Get-ChildItem -LiteralPath $d -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^cpython-' -and (Test-Path -LiteralPath (Join-Path $_.FullName 'python.exe')) } | Sort-Object Name -Descending) }
    if ($x.Count) { $x[0].FullName } else { '' }
}
