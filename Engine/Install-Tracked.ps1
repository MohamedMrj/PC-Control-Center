#requires -Version 5.1
[CmdletBinding()]
param([ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._+-]+$')][string]$Id,[ValidatePattern('^[^\x00-\x1f"''`$;|&<>]{2,150}$')][string]$Name,[switch]$Apply,[string]$Location,[string]$Version,[ValidateSet('install','uninstall','upgrade')][string]$Action='install',[switch]$DashboardConfirmed,[string]$AutoLocationRoot,[ValidateScript({Test-Path -LiteralPath $_ -PathType Leaf})][string]$WingetPath,[switch]$IncludeUnknown,[string]$ResultFile)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Common.ps1"
. "$PSScriptRoot\Winget.ps1"
if($Action -ne 'install' -and ($Location -or $Version)){throw 'Location and Version are install-only options.'}
if($Action -eq 'upgrade' -and -not $Id){throw 'Updating needs a package Id.'}
if($IncludeUnknown -and $Action -ne 'upgrade'){throw 'IncludeUnknown is for updates only.'}
if(-not $Id -and -not $Name){throw 'Give a package Id, or (uninstall only) the exact name of an installed program.'}
if($Id -and $Name){throw 'Give either Id or Name, not both.'}
if($Name -and $Action -ne 'uninstall'){throw 'Name is for uninstalling an installed program only.'}
$winget=$(if($WingetPath){$WingetPath}else{(Get-Command winget.exe -ErrorAction Stop).Source})
$argsList=if($Name){@('uninstall','--name',$Name,'--exact')}else{@($Action,'--id',$Id,'--exact','--source','winget')}
# An update was confirmed in the dashboard with this exact command, agreements included (1.12.0).
if($Action -eq 'upgrade'){$argsList+=@('--accept-package-agreements','--accept-source-agreements'); if($IncludeUnknown){$argsList+=@('--include-unknown')}}
if($Location){Assert-ExternalPath $Location}
if($Location){$argsList+=@('--location',$Location)}
if($Version){$argsList+=@('--version',$Version)}
Write-Host ("Proposed operation: winget " + ($argsList -join ' ')) -ForegroundColor Cyan
if(-not $Apply){Write-Host 'Preview only. Add -Apply to run. Inspect package details with winget show --id <ID> --exact --source winget.';return}
if(-not $DashboardConfirmed -and (Read-Host "Type $Action to confirm") -cne $Action){Write-Host 'Cancelled.';return}
$run=New-RunFolder (Join-Path (Get-ManagementRoot) 'Logs\Installations') 'Tracked'
$beforeApps=@(Get-AppSnapshot); $beforeDrives=@(Get-DriveSnapshot)
Save-Json $beforeApps (Join-Path $run 'BeforeApps.json'); Save-Json $beforeDrives (Join-Path $run 'BeforeDrives.json')
Save-Json ([pscustomobject]@{Action=$Action;Id=$(if($Id){$Id}else{$Name});RequestedLocation=$Location;RequestedVersion=$Version;Started=(Get-Date).ToString('o')}) (Join-Path $run 'Request.json')
$exitCode=$null
$beforeVersion=$null
if($Action -eq 'upgrade'){$beforeVersion=Get-VersionForCheck $Id $winget; Write-Host ("Installed now: "+$(if($beforeVersion){$beforeVersion}else{'(not found by winget)'}))}
if($DashboardConfirmed){$argsList+=@('--disable-interactivity')}
try{
    # Interactive installers remain interactive. Do not silently accept agreements.
    & $winget @argsList
    $exitCode=$LASTEXITCODE
    # Some packages (for example Battle.net) refuse to install without an install folder.
    # winget stops before changing anything, so it is safe to retry once with a folder.
    if($exitCode -ne 0 -and -not $Location -and $Action -eq 'install' -and $AutoLocationRoot -and (Get-WingetExitInfo $exitCode).NeedsLocation){
        $auto=Get-AutoInstallLocation $AutoLocationRoot $Id
        Assert-ExternalPath $auto
        [void](New-AutoInstallFolder $auto)
        Write-Host "This package needs an install folder. Retrying with: $auto" -ForegroundColor Yellow
        $Location=$auto; $argsList+=@('--location',$auto)
        Save-Json ([pscustomobject]@{Action=$Action;Id=$Id;RequestedLocation=$Location;AutoLocation=$true;Started=(Get-Date).ToString('o')}) (Join-Path $run 'Request.json')
        & $winget @argsList
        $exitCode=$LASTEXITCODE
    }
    # The same refusal for an update (1.16.1): use the folder the program is in now, never a new one.
    if($Action -eq 'upgrade' -and $exitCode -ne 0 -and (Get-WingetExitInfo $exitCode).NeedsLocation){
        $inst=Get-WingetInstalledInfo $Id $winget
        $facts=$(if($inst){Get-InstalledProgramFacts $inst.Name}else{$null})
        if($facts -and (Test-Path -LiteralPath $facts.Location -PathType Container)){
            Assert-ExternalPath $facts.Location
            Write-Host "This update needs the install folder. Retrying with the folder the program is in now: $($facts.Location)" -ForegroundColor Yellow
            $argsList+=@('--location',$facts.Location)
            Save-Json ([pscustomobject]@{Action=$Action;Id=$Id;RequestedLocation=$facts.Location;ExistingLocation=$true;Started=(Get-Date).ToString('o')}) (Join-Path $run 'Request.json')
            & $winget @argsList
            $exitCode=$LASTEXITCODE
        }
    }
}finally{
    $afterApps=@(Get-AppSnapshot); $afterDrives=@(Get-DriveSnapshot)
    Save-Json $afterApps (Join-Path $run 'AfterApps.json'); Save-Json $afterDrives (Join-Path $run 'AfterDrives.json')
    $changes=@(Get-AppChanges $beforeApps $afterApps)
    $changes | Export-Csv (Join-Path $run 'AppChanges.csv') -NoTypeInformation -Encoding UTF8
    $delta=@(foreach($d in $afterDrives){$o=$beforeDrives | Where-Object Drive -eq $d.Drive | Select-Object -First 1;if($o){[pscustomobject]@{Drive=$d.Drive;UsedChangeGiB=[math]::Round(($d.UsedBytes-$o.UsedBytes)/1GB,3)}}})
    $delta | Export-Csv (Join-Path $run 'DriveChanges.csv') -NoTypeInformation -Encoding UTF8
    Save-Json ([pscustomobject]@{WingetExitCode=$exitCode;Finished=(Get-Date).ToString('o')}) (Join-Path $run 'Result.json')
    $delta | Format-Table -AutoSize
    $changes | Format-Table -AutoSize
    Write-Host "Installation records: $run" -ForegroundColor Green
}
if($Action -eq 'upgrade'){
    # Verify by reading the installed version back; the exit code alone never counts as success.
    $afterVersion=$null; try{ $afterVersion=Get-VersionForCheck $Id $winget }catch{ Write-Host "Could not read the version back: $($_.Exception.Message)" }
    $o=Get-UpgradeOutcome $beforeVersion $afterVersion '' $exitCode
    $o | Add-Member -NotePropertyName Id -NotePropertyValue $Id -Force
    Save-Json $o (Join-Path $run 'Upgrade.json')
    if($ResultFile){ Save-Json $o $ResultFile }
    Write-Host ("Result: {0} ({1} -> {2}) {3}" -f $o.Result,$(if($o.Before){$o.Before}else{'?'}),$(if($o.After){$o.After}else{'?'}),$o.Note).Trim() -ForegroundColor $(if($o.Result -eq 'Succeeded'){'Green'}else{'Yellow'})
    if($o.Result -eq 'Failed' -and $DashboardConfirmed -and -not $ResultFile){throw "Update did not finish: $($o.Note)"}
    return
}
if($Action -eq 'install' -and $null -ne $exitCode -and $exitCode -ne 0 -and $Id -and ($script:AlreadyInstalledCodes -contains (Get-WingetExitInfo $exitCode).Name)){
    # winget found the program already installed (it then tries an upgrade, finds none and returns a code).
    # That is not a failed install: confirm it by reading the installed version back (1.13.1).
    $have=$null; try{ $have=Get-WingetInstalledInfo $Id $winget }catch{ Write-Host "Could not read the installed version: $($_.Exception.Message)" }
    if($have){
        $o=[pscustomobject]@{Outcome='AlreadyInstalled';Id=$Id;Name=$have.Name;Version=$have.Version;Available=$have.Available;WingetExitCode=$exitCode}
        Save-Json $o (Join-Path $run 'AlreadyInstalled.json')
        if($ResultFile){ Save-Json $o $ResultFile }
        Write-Host ("`nAlready installed: {0} {1} is on this PC. Nothing was installed or changed. {2}" -f $have.Name,$have.Version,$(if($have.Available){"A newer version ($($have.Available)) is available: use Update app on the Apps page."}else{'It is already the newest version winget offers.'})) -ForegroundColor Green
        return
    }
}
if($null -eq $exitCode -or $exitCode -ne 0){
    $info=Get-WingetExitInfo $exitCode
    $why="$($info.Message) $($info.Fix)".Trim()
    Write-Host "`nWhat happened: $why" -ForegroundColor Yellow
    if($DashboardConfirmed){throw "Installation did not finish: $why (winget code $($info.Hex))"}
    Write-Warning "Winget did not report success (exit code: $exitCode). $why"
}
Write-Host 'Storage changes are net volume changes, not exact installer attribution. Installer locations are honored only when supported.'
