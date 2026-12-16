#requires -Version 5.1
# Is there a newer version of PC Control Center itself? (1.19.0) Reads the newest release of the public GitHub
# repository. It only looks: nothing is downloaded or installed, and the page that opens is always the fixed
# address below, never one taken from the answer. Nothing about this PC is sent.
# Needs Common.ps1. ASCII-only on purpose.

$script:AppReleaseApi = 'https://api.github.com/repos/MohamedMrj/PC-Control-Center/releases/latest'
$script:AppReleasePage = 'https://github.com/MohamedMrj/PC-Control-Center/releases/latest'

# 'v1.19.0' or '1.19.0' -> '1.19.0'; anything else -> ''.
function ConvertTo-AppVersion([string]$Tag) { if ($Tag -match '^v?(\d{1,5}\.\d{1,5}\.\d{1,5})$') { $Matches[1] } else { '' } }
function Test-NewerAppVersion([string]$Latest, [string]$Current = $script:PccVersion) {
    $l = ConvertTo-AppVersion $Latest; $c = ConvertTo-AppVersion $Current
    [bool]($l -and $c -and [version]$l -gt [version]$c)
}

function Get-LatestAppVersion([scriptblock]$Fetch) {
    if (-not $Fetch) {
        $Fetch = {
            $ProgressPreference = 'SilentlyContinue'
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            Invoke-RestMethod -Uri $script:AppReleaseApi -Headers @{ Accept = 'application/vnd.github+json' } -UserAgent 'PC-Control-Center' -TimeoutSec 15
        }
    }
    $r = & $Fetch
    $v = if ($r -and $r.PSObject.Properties['tag_name']) { ConvertTo-AppVersion ([string]$r.tag_name) } else { '' }
    if (-not $v) { throw 'the answer had no version number.' }
    $v
}

# Saves the result. After a failed check the last known version is kept, so a notice does not disappear offline.
function Update-AppVersionCache([scriptblock]$Fetch) {
    $latest = ''; $err = ''
    try { $latest = Get-LatestAppVersion $Fetch }
    catch { $err = ($_.Exception.Message -replace '\s+', ' ').Trim(); $old = Read-AppVersionCache; if ($old) { $latest = $old.Latest } }
    Write-CheckCache 'AppVersion' @([pscustomobject]@{ Latest = $latest; Error = $err })
    [pscustomobject]@{ Latest = $latest; Error = $err }
}
function Read-AppVersionCache {
    $c = Read-CheckCache 'AppVersion'
    if (-not $c -or -not $c.Rows.Count -or -not $c.Rows[0].PSObject.Properties['Latest'] -or -not $c.Rows[0].PSObject.Properties['Error']) { return $null }
    [pscustomobject]@{ Time = $c.Time; Latest = (ConvertTo-AppVersion ([string]$c.Rows[0].Latest)); Error = [string]$c.Rows[0].Error }
}
