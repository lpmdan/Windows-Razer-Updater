# Native Windows Update Agent, using the device's configured update service.
function Set-OnlineBusyState {
    param($HResult)
    # WUA can report an installation conflict, self-update or Sysprep as an
    # exception or a per-update result. Never fall through to DISM on that run.
    if ($HResult -in 0x80240009,0x80240016,0x8024001B,0x80240041) {
        $script:Run.OnlineBusy = $true
    }
}

# Keep WUA and its COM objects on the calling thread. A separate display
# loop can fail or be unavailable without retrying or interrupting WUA.
function Invoke-OnlineOperation {
    param([string]$Label,[scriptblock]$Action)
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $done = $worker = $job = $null
    try {
        try {
            if ($script:UpdateLog -or ![Console]::IsOutputRedirected) {
                $done = [Threading.ManualResetEventSlim]::new()
                $worker = [PowerShell]::Create()
                $null = $worker.AddScript({
                    param($Source,$Label,$File,$Done)
                    $ErrorActionPreference = 'Stop'
                    . $Source
                    function Write-UpdateLog {
                        param([string]$Text)
                        if ($File) { try { Add-UpdateLogLine $File $Text } catch {} }
                    }
                    $meter = New-UpdateMeter $Label
                    if ($Done.Wait(500)) { return }
                    try {
                        do { Show-UpdateMeter $meter } until ($Done.Wait(200))
                    } finally { Close-UpdateMeter $meter }
                }).AddArgument("$PSScriptRoot\Progress.ps1").AddArgument($Label).AddArgument($script:UpdateLog).AddArgument($done)
                $job = $worker.BeginInvoke()
            }
        } catch { Write-UpdateLog "$Label running without a progress display." }
        & $Action
    } catch {
        $errorDetail = $_.Exception.GetBaseException()
        Set-OnlineBusyState $errorDetail.HResult
        Write-UpdateLog ('{0} failed  0x{1:X8}  {2}' -f $Label,$errorDetail.HResult,$errorDetail.Message)
        throw
    } finally {
        if ($done) { $done.Set() }
        if ($job) { try { $null = $worker.EndInvoke($job) } catch {} }
        if ($worker) { $worker.Dispose() }
        if ($done) { $done.Dispose() }
        Write-UpdateLog ('{0} returned after {1:hh\:mm\:ss}' -f $Label,$timer.Elapsed)
    }
}

function Get-OfferExclusion {
    param($Update, [bool]$Drivers)
    if ($Update.IsBeta -or $Update.Title -match '\b(preview|insider)\b') { return 'preview' }
    if ($Update.InstallationBehavior.CanRequestUserInput) { return 'requires interactive setup' }
    if ($Update.DriverClass -eq 'Firmware' -or $Update.Title -match '\b(Firmware|UEFI|BIOS)\b') { return 'firmware' }
    if (!$Drivers) {
        if ($Update.BrowseOnly) { return 'optional' }
        if ($Update.Title -match '\b(feature update|upgrade to Windows)\b|^Windows 1[01],?\s+version\s+\d{2}H\d\b') { return 'feature upgrade' }
        foreach ($category in $Update.Categories) {
            if ($category.CategoryID -eq '3689bdc8-b205-4af4-8d4a-a63924c5e9d5') { return 'feature upgrade' }
        }
    }
}

function Get-UpdateNumbers {
    param([string]$Answer, [int]$Count, [bool]$Drivers)
    $Answer = $Answer.Trim()
    if (!$Answer -or $Answer -in 'n','no' -or $Count -lt 1) { return }
    if (!$Drivers -and $Answer -in 'y','yes','all') { return 1..$Count }
    if ($Answer -notmatch '^[1-9]\d*(\s*,\s*[1-9]\d*)*$') { throw 'Enter listed update numbers separated by commas.' }
    $numbers = @($Answer.Split(',') | ForEach-Object { [int]$_ } | Select-Object -Unique)
    if (@($numbers | Where-Object { $_ -gt $Count }).Count) { throw 'That update number is not listed.' }
    return $numbers
}

function New-UpdateCollection {
    # Do not let PowerShell enumerate an empty COM collection on return.
    return ,(New-Object -ComObject Microsoft.Update.UpdateColl)
}

function New-UpdateSession {
    $session = New-Object -ComObject Microsoft.Update.Session
    $session.ClientApplicationID = 'Razer USB post-upgrade servicing'
    return $session
}

function Get-OfferKbs {
    param($Update)
    # WUA can supply an article number even when a localized title omits it.
    $numbers = @{}
    foreach ($id in $Update.KBArticleIDs) {
        if ($id -match '^(?:KB)?([0-9]{6,8})$') { $numbers["KB$($Matches[1])"] = $true }
    }
    foreach ($match in [regex]::Matches($Update.Title,'(?i)\bKB[0-9]{6,8}\b')) {
        $numbers[$match.Value.ToUpperInvariant()] = $true
    }
    return $numbers.Keys
}

function Test-CompanionUpdate {
    param($Update)
    # MSRT may request a restart after removing malware. Honor that request
    # before starting DISM. Always-reboot and unknown offers wait for a full scan.
    $behavior = $Update.InstallationBehavior.RebootBehavior
    $kb = @(Get-OfferKbs $Update)
    if ($kb.Count -ne 1 -or $null -eq $behavior) { return $false }
    if ($kb[0] -eq 'KB890830') { return $behavior -in 0,2 }
    return ($behavior -eq 0 -and $kb[0] -in 'KB5007651','KB2267602','KB4052623')
}

function Get-OfferKey {
    param($Item)
    $id = $Item.Identity.UpdateID
    if ($id) { return "WUA/$id/$($Item.Identity.RevisionNumber)" }
    $title = $Item.Title -replace '[\x00-\x1f\x7f]',' '
    return 'WUA/Title/' + $title.Substring(0,[math]::Min(502,$title.Length))
}

function Save-OnlineAttempt {
    param($Item,[string]$Status,[string]$Stage = 'Install')
    $label = "$Stage  $($Item.Title)" -replace '[\x00-\x1f\x7f]',' '
    Save-UpdateAttempt -Key (Get-OfferKey $Item) -Label $label.Substring(0,[math]::Min(512,$label.Length)) -Status $Status
}

function Get-RecentOnlineAttempts {
    param($Searcher)
    # Read the device's recent history once per pass. It can cover an earlier
    # kit or another USB. A past result alone never proves current applicability.
    $history = @{}
    try {
        $count = [math]::Min(256,[int]$Searcher.GetTotalHistoryCount())
        if ($count -gt 0) {
            $entries = $Searcher.QueryHistory(0,$count)
            for ($i=0; $i -lt $entries.Count; $i++) {
                $entry = $entries.Item($i)
                $identity = $entry.UpdateIdentity
                if (!$identity.UpdateID -or $entry.Operation -ne 1) { continue }
                $key = "WUA/$($identity.UpdateID)/$($identity.RevisionNumber)"
                if ($history.ContainsKey($key)) { continue }
                $status = if ($entry.ResultCode -eq 2) { 'Accepted' } else { 'Failed' }
                $history[$key] = @{ Status=$status; Label='Windows Update history'; Utc=$entry.Date }
            }
        }
    } catch { Write-UpdateLog "Windows Update history unavailable. Checking USB records. $($_.Exception.Message)" }
    return $history
}

function Confirm-OnlineRetry {
    param($Item,$History)
    $key = Get-OfferKey $Item
    $attempt = Get-UpdateAttempt -Key $key
    if (!$attempt) {
        foreach ($kb in (Get-OfferKbs $Item)) {
            $attempt = Get-UpdateAttempt -Key "USB/$kb"
            if ($attempt) { break }
        }
    }
    if (!$attempt) { $attempt = $History[$key] }
    if (!$attempt) { return $true }
    $summary = switch ($attempt.Status) {
        'Verified' { 'Previously confirmed installed' }
        'Accepted' { 'Windows previously reported success' }
        'Restart'  { 'Previous installation requested a restart' }
        'Failed'   { 'Previous attempt did not finish successfully' }
        default    { 'Previous attempt started with no recorded result' }
    }
    Write-UpdateMessage "$summary  /  $($attempt.Utc)  /  $($attempt.Label)" Yellow
    Write-UpdateMessage "Windows is offering this update again  /  $($Item.Title)" Yellow
    $question = if ($attempt.Status -in 'Verified','Accepted') { 'Reinstall this update if still applicable?' }
                else { 'Retry this update now?' }
    return Read-KitYes $question
}

function Install-OnlineGroup {
    param($Session,[object[]]$Group)
    if (!$Group.Count -or $script:Run.Reboot -or $script:Run.OnlineBusy) { return }
    Assert-UpdateIdle
    $installer = $Session.CreateUpdateInstaller()
    if ($installer.IsBusy) {
        $script:Run.OnlineBusy = $true
        throw 'Another Windows installation is active. Wait, then rescan.'
    }
    if ($installer.RebootRequiredBeforeInstallation) {
        Write-UpdateMessage 'Windows requires a restart first. Installation deferred.' Yellow
        $script:Run.Reboot = $true
        return
    }
    $collection = New-UpdateCollection
    foreach ($item in $Group) {
        if ($item.IsInstalled) {
            Write-UpdateMessage "Already installed. Skipping  $($item.Title)" Green
            Save-OnlineAttempt $item Verified
        } else { $null = $collection.Add($item) }
    }
    if (!$collection.Count) { return }
    $installer.Updates = $collection
    $installer.AllowSourcePrompts = $false
    $installer.ForceQuiet = $true
    Write-UpdateMessage "Installing $($collection.Count) update(s). Keep AC power connected." Cyan
    for ($i=0; $i -lt $collection.Count; $i++) {
        $item = $collection.Item($i)
        Write-UpdateMessage "Installing  $($item.Title)"
        Save-OnlineAttempt $item Started
    }
    $install = Invoke-OnlineOperation 'Installing online' { $installer.Install() }
    Set-OnlineBusyState $install.HResult
    $failed = $install.ResultCode -ne 2
    if ($install.RebootRequired) { $script:Run.Reboot = $true }
    for ($i=0; $i -lt $collection.Count; $i++) {
        $result = $install.GetUpdateResult($i)
        Set-OnlineBusyState $result.HResult
        if ($result.RebootRequired) { $script:Run.Reboot = $true }
        $item = $collection.Item($i)
        if ($result.ResultCode -eq 2) {
            $label = 'OK'
            $script:Run.Work = $true
            $status = if ($result.RebootRequired -or $install.RebootRequired) { 'Restart' } else { 'Accepted' }
        } else { $label = 'INCOMPLETE'; $failed = $true; $status = 'Failed' }
        Write-UpdateMessage ('{0}  0x{1:X8}  {2}' -f $label,$result.HResult,$item.Title)
        Save-OnlineAttempt $item $status
    }
    if (Test-RestartNeeded) { $script:Run.Reboot = $true }
    if ($failed) { Write-UpdateIssue 'Some installations did not finish. Check the codes above and rescan.' }
}

function Invoke-OnlineUpdates {
    param([switch]$Drivers,[switch]$Recommended,[switch]$Companions)
    if ($Drivers -and ($Recommended -or $Companions)) { throw 'Select drivers individually.' }
    $pass = @{ Seen=@{}; Declined=@{}; Deferred=@{}; History=$null }
    if (!$Drivers -and !$Companions) { $script:Run.FullScan = $false }
    # A security platform update may unlock a second version of the same KB.
    # Recheck only after progress, never install an identical offer in a loop.
    for ($round=1; $round -le 3; $round++) {
        $before = $pass.Seen.Count
        if ($round -gt 1) { Write-UpdateMessage "Checking for newly applicable software   /   pass $round of 3" Cyan }
        Invoke-OnlineRound -Drivers:$Drivers -Recommended:$Recommended -Companions:$Companions -Pass $pass
        if (!$Recommended -or $pass.Seen.Count -eq $before -or $script:Run.Failed -or $script:Run.Reboot) { return }
        if (Test-RestartNeeded) { $script:Run.Reboot = $true; return }
    }
    Write-UpdateMessage 'Three software batches finished. Use option 2 for a final scan.' Cyan
}

function Invoke-OnlineRound {
    param([switch]$Drivers,[switch]$Recommended,[switch]$Companions,[hashtable]$Pass)
    # A successful first batch must not hide a failed or declined follow-up.
    if ($Companions) { $script:Run.Companions = '' }
    Assert-UpdateIdle
    $type = if ($Drivers) { 'Driver' } else { 'Software' }
    $query = "IsInstalled=0 and IsHidden=0 and Type='$type' and DeploymentAction='Installation'"
    if (!$Drivers) { $query += ' and BrowseOnly=0' }
    Write-UpdateMessage "Checking for $type updates online. This can take several minutes." Cyan
    if ($Drivers) { Write-UpdateMessage 'Choose only the drivers needed for this model. Skip if unsure.' Yellow }
    if ($Companions) { Write-UpdateMessage 'Looking for independent security tools before the USB batch.' }
    $session = New-UpdateSession
    $searcher = $session.CreateUpdateSearcher()
    $searcher.Online = $true
    $scan = Invoke-OnlineOperation 'Online scan' { $searcher.Search($query) }
    if ($scan.ResultCode -ne 2) { throw "Incomplete Windows Update scan (result $($scan.ResultCode)). Check the network and update policy." }
    $offers = @()
    $listed = @{}
    $repeated = $false
    for ($i=0; $i -lt $scan.Updates.Count; $i++) {
        $update = $scan.Updates.Item($i)
        $reason = Get-OfferExclusion $update $Drivers.IsPresent
        if ($reason) { Write-UpdateLog "Skipped ($reason)  $($update.Title)"; continue }
        $key = Get-OfferKey $update
        if ($listed.ContainsKey($key)) { continue }
        $listed[$key] = $true
        if ($Companions -and !(Test-CompanionUpdate $update)) {
            if (!$Pass.Deferred.ContainsKey($key)) {
                Write-UpdateMessage "Deferred until after USB fixes  /  $($update.Title)" Cyan
                $Pass.Deferred[$key] = $true
            }
            continue
        }
        if ($Pass.Seen.ContainsKey($key) -or $Pass.Declined.ContainsKey($key)) {
            $repeated = $true
            Write-UpdateLog "Already attempted or declined this pass  $($update.Title)"
            continue
        }
        $offers += $update
        $estimate = if ($update.IsDownloaded) { 'already downloaded on this PC' } else { '{0:N0} MB max' -f ($update.MaxDownloadSize/1MB) }
        Write-UpdateMessage ('[{0}] {1}  ({2})' -f $offers.Count, $update.Title, $estimate) White
    }
    # A technician can decline all or part of a scan. Only a clean software
    # scan with no remaining eligible items can produce the handoff message.
    if (!$Drivers -and !$Companions) { $script:Run.FullScan = !$offers.Count -and !$repeated }
    if ($repeated) { Write-UpdateMessage 'Windows offered an update again. Skipping the repeat. Check later with option 2.' Yellow }
    if (!$offers.Count) {
        if ($repeated) {
            if ($Companions -and !$Pass.Declined.Count) { $script:Run.Companions = (Get-Date).ToString('yyyy-MM-dd') }
            return
        }
        if ($Companions) {
            $script:Run.Companions = (Get-Date).ToString('yyyy-MM-dd')
            Write-UpdateLog 'No independent security tools due. Full scan follows the Windows fixes.'
        } else { Write-UpdateMessage "No more eligible $type updates in this scan." Green }
        return
    }
    if ($Recommended) { $numbers = 1..$offers.Count }
    else {
        $hint = if ($Drivers) { 'Choose device numbers, e.g. 1,3' } else { 'Y to install all software and accept terms, or select numbers, e.g. 1,3' }
        $selection = Read-Host "  $hint, or Enter to skip"
        $numbers = @(Get-UpdateNumbers $selection $offers.Count $Drivers.IsPresent)
    }
    if (!$numbers.Count) { Write-UpdateMessage 'Scan finished. Nothing selected.'; return }
    if ($null -eq $Pass.History) { $Pass.History = Get-RecentOnlineAttempts $searcher }
    $selected = @()
    $hasTerms = $false
    foreach ($n in $numbers) {
        $item = $offers[$n-1]
        if (!(Confirm-OnlineRetry $item $Pass.History)) {
            $Pass.Declined[(Get-OfferKey $item)] = $true
            Write-UpdateMessage "Skipped repeat  $($item.Title)" Yellow
            continue
        }
        $selected += $item
        if (!$Recommended) { Write-UpdateMessage "Selected  $($item.Title)" }
        if (!$item.EulaAccepted) { Write-Host $item.EulaText; $hasTerms = $true }
    }
    if (!$selected.Count) { return }
    $approved = $Recommended -or (!$Drivers -and ([string]$selection).Trim() -in 'y','yes')
    if ((!$approved -or $hasTerms) -and !(Confirm-UpdateInstall "$($selected.Count) selected $type update(s)")) {
        Write-UpdateMessage 'Online selection skipped. Nothing downloaded.'
        return
    }
    Assert-UpdateIdle
    $needed = New-UpdateCollection
    $ready = @()
    foreach ($item in $selected) {
        if (!$item.EulaAccepted) { $null = $item.AcceptEula() }
        if ($item.IsDownloaded) { $ready += $item } else { $null = $needed.Add($item) }
    }
    if ($needed.Count) {
        Write-UpdateMessage "Downloading $($needed.Count) selected update(s)..." Cyan
        $downloader = $session.CreateUpdateDownloader()
        $downloader.Updates = $needed
        for ($i=0; $i -lt $needed.Count; $i++) { Save-OnlineAttempt $needed.Item($i) Started Download }
        $download = Invoke-OnlineOperation 'Downloading' { $downloader.Download() }
        Set-OnlineBusyState $download.HResult
        $failed = $download.ResultCode -ne 2
        for ($i=0; $i -lt $needed.Count; $i++) {
            $result = $download.GetUpdateResult($i)
            Set-OnlineBusyState $result.HResult
            $item = $needed.Item($i)
            Write-UpdateLog ('Download result {0} / 0x{1:X8}  {2}' -f $result.ResultCode,$result.HResult,$item.Title)
            if ($result.ResultCode -eq 2) { $ready += $item }
            else {
                $failed = $true
                Save-OnlineAttempt $item Failed Download
                Write-UpdateMessage ('Download incomplete  0x{0:X8}  {1}' -f $result.HResult,$item.Title) Yellow
            }
        }
        if ($failed) {
            if (!$Recommended) { throw 'Download incomplete. No installation started. Rescan to retry.' }
            Write-UpdateIssue 'Download incomplete. Continuing only with available fixes.'
        }
    }
    # WUA marks some updates as exclusive. Install normal offers once,
    # then one exclusive offer per session, stopping at a reboot boundary.
    $normal = @($ready | Where-Object { $_.InstallationBehavior.Impact -ne 2 })
    $exclusive = @($ready | Where-Object { $_.InstallationBehavior.Impact -eq 2 })
    Install-OnlineGroup $session $normal
    foreach ($item in $exclusive) {
        if ($script:Run.Reboot) { Write-UpdateMessage 'Rescan after restart for remaining fixes.' Yellow; break }
        if ($script:Run.Failed) { Write-UpdateMessage 'Review the failure before installing an exclusive update.' Yellow; break }
        Install-OnlineGroup $session @($item)
    }
    foreach ($item in $ready) { $Pass.Seen[(Get-OfferKey $item)] = $true }
    if ($Companions -and !$script:Run.Failed -and !$script:Run.Reboot -and !$Pass.Declined.Count) {
        $script:Run.Companions = (Get-Date).ToString('yyyy-MM-dd')
    }
}
