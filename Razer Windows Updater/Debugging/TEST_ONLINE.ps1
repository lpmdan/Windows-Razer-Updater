#requires -Version 5.1
# Simulated WUA only. No network calls, service changes, real installs or writes.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\POST_UPDATES\Online.ps1"
$script:Count = 0
function Check {
    param([bool]$Ok,[string]$Name)
    if (!$Ok) { throw "FAIL: $Name" }
    $script:Count++
    Write-Host "  PASS  $Name" -ForegroundColor Green
}

function New-UpdateCollection {
    $collection = [pscustomobject]@{ Values=@(); Count=0 }
    $collection | Add-Member ScriptMethod Add { param($item) $this.Values += $item; $this.Count++ }
    $collection | Add-Member ScriptMethod Item { param($index) $this.Values[$index] }
    return $collection
}

function New-TestOffer {
    param($Title,$Id,[int]$Revision=1)
    return [pscustomobject]@{
        Title=$Title; Identity=@{ UpdateID=$Id; RevisionNumber=$Revision }; KBArticleIDs=@()
        EulaAccepted=$true; IsDownloaded=$true; IsInstalled=$false; MaxDownloadSize=2MB
        InstallationBehavior=@{ CanRequestUserInput=$false; Impact=0; RebootBehavior=2 }
    }
}

function Start-TestPass {
    param([object[]]$Items)
    $script:Run = @{ Failed=$false; Reboot=$false; FullScan=$false; Companions='' }
    $script:Lab = @{
        Items=(New-UpdateCollection); History=(New-UpdateCollection); Log=@(); Prompts=@()
        Downloads=0; Installed=@(); Answer=$false; Reboot=$false; ScanCount=0; Saves=@()
        DownloadResult=2; InstallResult=2; HistoryLimit=0
    }
    foreach ($item in $Items) { $script:Lab.Items.Add($item) }
}

function Assert-UpdateIdle {}
function Test-RestartNeeded { return $false }
function Read-KitYes { param($Question) $script:Lab.Prompts += $Question; $script:Lab.Answer }
function Read-Host { throw 'Unexpected interactive choice' }
function Write-UpdateLog { param($Text) $script:Lab.Log += $Text }
function Write-UpdateMessage { param($Text) Write-UpdateLog $Text }
function Write-UpdateIssue { param($Text) $script:Run.Failed = $true; Write-UpdateLog $Text }
function Get-UpdateAttempt { param($Key) $script:Records[$Key] }
function Save-UpdateAttempt {
    param($Key,$Label,$Status)
    $script:Records[$Key] = @{ Label=$Label; Status=$Status; Utc='2026-12-20T18:00:00Z' }
    $script:Lab.Saves += "$Status $Label"
}

function New-TestResult {
    param($ResultCode)
    $result = [pscustomobject]@{ResultCode=$ResultCode; HResult=0; RebootRequired=$script:Lab.Reboot}
    $result | Add-Member ScriptMethod GetUpdateResult { return $this }
    return $result
}

function New-UpdateSession {
    $session = [pscustomobject]@{
        Online=$false; Updates=$null; AllowSourcePrompts=$true; ForceQuiet=$false
        IsBusy=$false; RebootRequiredBeforeInstallation=$false
    }
    $session | Add-Member ScriptMethod CreateUpdateSearcher { return $this }
    $session | Add-Member ScriptMethod CreateUpdateDownloader { return $this }
    $session | Add-Member ScriptMethod CreateUpdateInstaller { return $this }
    $session | Add-Member ScriptMethod Search {
        $script:Lab.ScanCount++
        if ($script:Lab.FailRescan -and $script:Lab.ScanCount -gt 1) { throw 'Simulated rescan failure' }
        return @{ ResultCode=2; Updates=$script:Lab.Items }
    }
    $session | Add-Member ScriptMethod GetTotalHistoryCount { return $script:Lab.History.Count }
    $session | Add-Member ScriptMethod QueryHistory {
        param($offset,$limit)
        $script:Lab.HistoryLimit = $limit
        return $script:Lab.History
    }
    $session | Add-Member ScriptMethod Download {
        $script:Lab.Downloads += $this.Updates.Count
        if ($script:Lab.NetworkError) { throw 'Simulated network interruption' }
        return New-TestResult $script:Lab.DownloadResult
    }
    $session | Add-Member ScriptMethod Install {
        foreach ($offer in $this.Updates.Values) { $script:Lab.Installed += (Get-OfferKey $offer) }
        if ($script:Lab.Interrupt) { throw 'Simulated install interruption' }
        return New-TestResult $script:Lab.InstallResult
    }
    return $session
}

$script:Records = @{}
$msrt = New-TestOffer 'Windows Malicious Software Removal Tool x64 - v5.148 (KB890830)' 'msrt'
$security = New-TestOffer '2026-12 Security Update (KB5143579) (26300.10251)' 'lcu'
$local = New-TestOffer 'Localized title' 'localized'
$local.KBArticleIDs = @('890830')
Check (Test-CompanionUpdate $local) 'Localized MSRT with possible restart qualifies for early scan'
$local.InstallationBehavior.RebootBehavior = 1
Check (!(Test-CompanionUpdate $local)) 'Always-reboot MSRT waits for full scan'
$local.InstallationBehavior.RebootBehavior = $null
Check (!(Test-CompanionUpdate $local)) 'Unknown restart behavior waits for full scan'
$local.InstallationBehavior.RebootBehavior = 0
$local.KBArticleIDs += '5143579'
Check (!(Test-CompanionUpdate $local)) 'Ambiguous multi-KB offer cannot authorize an early Windows rollup'
$fallback = Get-OfferKey @{Title=('Title' + [char]10 + 'a'*600)}
Check ($fallback.Length -eq 512 -and $fallback -notmatch '[\x00-\x1f]') 'Missing identity uses a bounded, single-line fallback'

Start-TestPass @($msrt,$security,$msrt)
$script:Lab.Reboot = $true
Invoke-OnlineUpdates -Recommended -Companions
Check (($script:Lab.Installed -join ',') -eq 'WUA/msrt/1') 'The screenshot MSRT runs once, ahead of USB rollups'
Check ($script:Lab.Log -match 'Deferred.*KB5143579' -and $script:Lab.Log -match 'already downloaded') 'Deferred security KB and cached download are visible'
Check ($script:Run.Reboot -and $script:Lab.ScanCount -eq 1 -and !$script:Run.Companions) 'MSRT restart request stops further work'
Check ($script:Records['WUA/msrt/1'].Status -eq 'Restart') 'Online restart remains distinguishable from success'

Start-TestPass @($msrt)
Invoke-OnlineUpdates -Recommended
Check (!$script:Lab.Installed.Count -and $script:Lab.Prompts.Count -eq 1 -and !$script:Run.FullScan) 'Reopening after restart requires extra approval and declining never clears handoff'
$script:Lab.Answer = $true
Invoke-OnlineUpdates -Recommended
Check ($script:Lab.Installed.Count -eq 1 -and !$script:Lab.Downloads -and $script:Records['WUA/msrt/1'].Status -eq 'Accepted') 'Approved retry reuses Windows cache and records the reported result'
Start-TestPass @($msrt)
Invoke-OnlineUpdates -Recommended
Check ($script:Lab.Prompts[0] -match 'Reinstall' -and !$script:Lab.Installed.Count) 'Prior online success has distinct reinstall warning'

$release = New-TestOffer 'MSRT KB890830 vNext' 'msrt' 2
Start-TestPass @($msrt,$release)
Invoke-OnlineUpdates -Recommended
Check (($script:Lab.Installed -join ',') -eq 'WUA/msrt/2' -and $script:Lab.Prompts.Count -eq 1) 'A newer revision proceeds while an earlier revision stays declined across rescans'
$release.IsInstalled = $true
Start-TestPass @($release)
Install-OnlineGroup (New-UpdateSession) @($release)
Check (!$script:Lab.Installed.Count -and $script:Records['WUA/msrt/2'].Status -eq 'Verified') 'An offer installed in the meantime is skipped'

Start-TestPass @($security)
Save-UpdateAttempt 'USB/KB5143579' 'USB cumulative package' Verified
Invoke-OnlineUpdates -Recommended
Check (!$script:Lab.Installed.Count -and $script:Lab.Prompts[0] -match 'Reinstall' -and $script:Lab.Log -match 'confirmed installed') 'Exact prior USB KB causes a separate reinstall warning'
$script:Records.Clear()
$script:Lab.History.Add(@{ UpdateIdentity=$security.Identity; Operation=1; ResultCode=2 })
$script:Lab.History.Add(@{ UpdateIdentity=$security.Identity; Operation=1; ResultCode=4 })
Invoke-OnlineUpdates -Recommended
Check (!$script:Lab.Installed.Count -and $script:Lab.Prompts[-1] -match 'Reinstall' -and $script:Lab.Log -match 'Windows Update history') 'With no USB record the latest Windows installation event supplies the warning'

$security.IsDownloaded = $false
Start-TestPass @($security)
$script:Lab.NetworkError = $true
try { Invoke-OnlineUpdates -Recommended } catch { if ($_.Exception.Message -notmatch 'network interruption') { throw } }
Check ($script:Lab.Downloads -eq 1 -and $script:Lab.Saves[0] -match '^Started Download' -and !$script:Lab.Installed.Count) 'Before a network interruption there is a durable attempt, with no automatic replay'
Start-TestPass @($security)
Invoke-OnlineUpdates -Recommended
Check (!$script:Lab.Downloads -and $script:Lab.Log -match 'no recorded result') 'Interrupted download needs explicit retry'
$script:Lab.Answer = $true
$script:Lab.DownloadResult = 4
Invoke-OnlineUpdates -Recommended
Check ($script:Run.Failed -and $script:Records['WUA/lcu/1'].Status -eq 'Failed' -and $script:Lab.Log -match 'Download incomplete.*0x') 'Failed download records a visible result code'
Start-TestPass @($security)
$script:Lab.Answer = $true
$script:Lab.Interrupt = $true
try { Invoke-OnlineUpdates -Recommended } catch { if ($_.Exception.Message -notmatch 'install interruption') { throw } }
Check ($script:Lab.Installed.Count -eq 1 -and $script:Lab.Saves[-1] -match '^Started Install') 'Interrupted install records its stage and is never replayed'
Start-TestPass @($security)
Invoke-OnlineUpdates -Recommended
Check (!$script:Lab.Downloads -and $script:Lab.Prompts.Count -eq 1) 'An interrupted install needs approval before another download'
$script:Records.Clear()
$other = New-TestOffer 'Exclusive offer' 'exclusive'
$other.InstallationBehavior.Impact = 2
Start-TestPass @($security,$other)
$script:Lab.InstallResult = 4
Invoke-OnlineUpdates -Recommended
Check ($script:Lab.Installed.Count -eq 1 -and $script:Run.Failed -and $script:Records['WUA/lcu/1'].Status -eq 'Failed') 'Installation failure stops any following exclusive group'

Start-TestPass @($msrt)
$script:Lab.FailRescan = $true
try { Invoke-OnlineUpdates -Recommended -Companions } catch { if ($_.Exception.Message -notmatch 'rescan failure') { throw } }
Check ($script:Lab.ScanCount -eq 2 -and !$script:Run.Companions) 'A failed follow-up scan never suppresses later checks'

Start-TestPass @($security)
$session = New-UpdateSession
$session.IsBusy = $true
try { Install-OnlineGroup $session @($security) } catch { if ($_.Exception.Message -notmatch 'installation is active') { throw } }
Check ($script:Run.OnlineBusy -and !$script:Lab.Installed.Count) 'Busy Windows Update also blocks fallback to USB servicing'
Start-TestPass @($security)
try {
    Invoke-OnlineOperation 'Test busy' { throw [Runtime.InteropServices.COMException]::new('WUA conflict',0x80240016) }
} catch { if ($_.Exception.Message -notmatch 'WUA conflict') { throw } }
Check ($script:Run.OnlineBusy -and $script:Lab.Log -match '0x80240016') 'WUA busy exception keeps exact error code and blocks fallback'
Start-TestPass @($security)
Set-OnlineBusyState 0x8024001F
Check (!$script:Run.OnlineBusy) 'A simple disconnect still permits eligible offline packages'
Write-Host "  $script:Count online update checks passed. Simulated WUA only." -ForegroundColor Cyan
