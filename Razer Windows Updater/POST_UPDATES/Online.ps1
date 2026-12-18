# Native Windows Update Agent, using the device's configured update service.
# Keep WUA and its COM objects on the calling thread. A separate display
# loop can fail or be unavailable without retrying or interrupting WUA.
function Invoke-OnlineOperation {
    param([string]$Label,[scriptblock]$Action)
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $done = $worker = $job = $null
    try {
        if ($script:UpdateLog) {
            try {
                $done = [Threading.ManualResetEventSlim]::new()
                $worker = [PowerShell]::Create()
                $null = $worker.AddScript({
                    param($Source,$Label,$File,$Done)
                    $ErrorActionPreference = 'Stop'
                    . $Source
                    function Write-UpdateLog {
                        param([string]$Text)
                        try { Add-UpdateLogLine $File $Text } catch {}
                    }
                    $meter = New-UpdateMeter $Label
                    if ($Done.Wait(500)) { return }
                    try {
                        do { Show-UpdateMeter $meter } until ($Done.Wait(200))
                    } finally { Close-UpdateMeter $meter }
                }).AddArgument("$PSScriptRoot\Progress.ps1").AddArgument($Label).AddArgument($script:UpdateLog).AddArgument($done)
                $job = $worker.BeginInvoke()
            } catch { Write-UpdateLog "$Label running without a progress display." }
        }
        & $Action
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

function Test-CompanionUpdate {
    param($Update)
    # Avoid duplicate OS rollups and reserve reboot-requiring work for
    # the Windows + .NET batch. Unknown metadata is deferred to a full scan.
    return ($null -ne $Update.InstallationBehavior.RebootBehavior -and
        $Update.InstallationBehavior.RebootBehavior -eq 0 -and
        $Update.Title -match '\bKB(5007651|890830|2267602|4052623)\b')
}

function Install-OnlineGroup {
    param($Session,[object[]]$Group)
    if (!$Group.Count -or $script:Run.Reboot) { return }
    Assert-UpdateIdle
    $installer = $Session.CreateUpdateInstaller()
    if ($installer.IsBusy) { throw 'Another Windows installation is active. Wait, then rescan.' }
    if ($installer.RebootRequiredBeforeInstallation) { $script:Run.Reboot = $true; return }
    $collection = New-UpdateCollection
    foreach ($item in $Group) { $null = $collection.Add($item) }
    $installer.Updates = $collection
    $installer.AllowSourcePrompts = $false
    $installer.ForceQuiet = $true
    Write-UpdateMessage "Installing $($collection.Count) update(s). Keep AC power connected." Cyan
    $install = Invoke-OnlineOperation 'Installing online' { $installer.Install() }
    $failed = $install.ResultCode -ne 2
    if ($install.RebootRequired) { $script:Run.Reboot = $true }
    for ($i=0; $i -lt $collection.Count; $i++) {
        $result = $install.GetUpdateResult($i)
        if ($result.RebootRequired) { $script:Run.Reboot = $true }
        if ($result.ResultCode -eq 2) { $label = 'OK'; $script:Run.Work = $true }
        else { $label = 'INCOMPLETE'; $failed = $true }
        Write-UpdateMessage ('{0}  0x{1:X8}  {2}' -f $label,$result.HResult,$collection.Item($i).Title)
    }
    if (Test-RestartNeeded) { $script:Run.Reboot = $true }
    if ($failed) { Write-UpdateIssue 'Some installations did not finish. Check the codes above and rescan.' }
}

function Get-OfferKey {
    param($Item)
    $id = $Item.Identity.UpdateID
    if ($id) { return [string]$id }
    return "Title/$($Item.Title)"
}

function Invoke-OnlineUpdates {
    param([switch]$Drivers,[switch]$Recommended,[switch]$Companions)
    if ($Drivers -and ($Recommended -or $Companions)) { throw 'Select drivers individually.' }
    $seen = @{}
    # A security platform update may unlock a second version of the same KB.
    # Recheck only after progress, never install an identical offer in a loop.
    for ($round=1; $round -le 3; $round++) {
        $before = $seen.Count
        if ($round -gt 1) { Write-UpdateMessage "Checking for newly applicable software   /   pass $round of 3" Cyan }
        Invoke-OnlineRound -Drivers:$Drivers -Recommended:$Recommended -Companions:$Companions -Seen $seen
        if (!$Recommended -or $seen.Count -eq $before -or $script:Run.Failed -or $script:Run.Reboot) { return }
        if (Test-RestartNeeded) { $script:Run.Reboot = $true; return }
    }
    Write-UpdateMessage 'Three software batches finished. Use option 2 for a final scan.' Cyan
}

function Invoke-OnlineRound {
    param([switch]$Drivers,[switch]$Recommended,[switch]$Companions,[hashtable]$Seen)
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
    $repeated = $false
    for ($i=0; $i -lt $scan.Updates.Count; $i++) {
        $update = $scan.Updates.Item($i)
        $reason = Get-OfferExclusion $update $Drivers.IsPresent
        if ($reason) { Write-UpdateLog "Skipped ($reason)  $($update.Title)"; continue }
        if ($Companions -and !(Test-CompanionUpdate $update)) {
            Write-UpdateLog "Deferred to USB or full scan  $($update.Title)"
            continue
        }
        if ($Seen.ContainsKey((Get-OfferKey $update))) {
            $repeated = $true
            Write-UpdateLog "Already attempted this pass  $($update.Title)"
            continue
        }
        $offers += $update
        $estimate = if ($update.IsDownloaded) { 'downloaded' } else { '{0:N0} MB max' -f ($update.MaxDownloadSize/1MB) }
        Write-UpdateMessage ('[{0}] {1}  ({2})' -f $offers.Count, $update.Title, $estimate) White
    }
    # A technician can decline all or part of a scan. Only a clean software
    # scan with no remaining eligible items can produce the handoff message.
    if (!$Drivers -and !$Companions) { $script:Run.FullScan = !$offers.Count -and !$repeated }
    if ($repeated) { Write-UpdateMessage 'Windows offered an update again. Skipping the repeat. Check later with option 2.' Yellow }
    if (!$offers.Count) {
        if ($repeated) { return }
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
    $selected = @()
    $hasTerms = $false
    foreach ($n in $numbers) {
        $item = $offers[$n-1]
        $selected += $item
        if (!$Recommended) { Write-UpdateMessage "Selected  $($item.Title)" }
        if (!$item.EulaAccepted) { Write-Host $item.EulaText; $hasTerms = $true }
    }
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
        $download = Invoke-OnlineOperation 'Downloading' { $downloader.Download() }
        $failed = $download.ResultCode -ne 2
        for ($i=0; $i -lt $needed.Count; $i++) {
            $result = $download.GetUpdateResult($i)
            $item = $needed.Item($i)
            Write-UpdateLog ('Download result {0} / 0x{1:X8}  {2}' -f $result.ResultCode,$result.HResult,$item.Title)
            if ($result.ResultCode -eq 2) { $ready += $item }
            else {
                $failed = $true
                Write-UpdateMessage "Download incomplete  $($item.Title)" Yellow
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
        Install-OnlineGroup $session @($item)
    }
    foreach ($item in $ready) { $Seen[(Get-OfferKey $item)] = $true }
    if ($Companions -and !$script:Run.Failed) { $script:Run.Companions = (Get-Date).ToString('yyyy-MM-dd') }
}
