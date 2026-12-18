# Native Windows Update Agent, using the device's configured update service.
function Get-OfferExclusion {
    param($Update, [bool]$Drivers)
    if ($Update.IsBeta -or $Update.Title -match '\b(preview|insider)\b') { return 'preview' }
    if ($Update.InstallationBehavior.CanRequestUserInput) { return 'requires interactive setup' }
    if ($Drivers) {
        if ($Update.DriverClass -eq 'Firmware' -or $Update.Title -match '\b(Firmware|UEFI|BIOS)\b') { return 'firmware' }
    } else {
        if ($Update.Title -match '\b(feature update|upgrade to Windows)\b') { return 'feature upgrade' }
        foreach ($category in $Update.Categories) {
            if ($category.CategoryID -eq '3689bdc8-b205-4af4-8d4a-a63924c5e9d5') { return 'feature upgrade' }
        }
    }
}

function Get-UpdateNumbers {
    param([string]$Answer, [int]$Count, [bool]$Drivers)
    $Answer = $Answer.Trim()
    if (!$Answer) { return }
    if (!$Drivers -and $Answer -ieq 'all') { return 1..$Count }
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

function Invoke-OnlineUpdates {
    param([switch]$Drivers)
    Assert-UpdateIdle
    $type = if ($Drivers) { 'Driver' } else { 'Software' }
    $query = "IsInstalled=0 and IsHidden=0 and Type='$type' and DeploymentAction='Installation'"
    if (!$Drivers) { $query += ' and BrowseOnly=0' }
    Write-UpdateMessage "Checking for $type updates online. This can take several minutes." Cyan
    if ($Drivers) {
        Write-UpdateMessage 'Select a driver only for a device that needs it. Skip this list if unsure.' Yellow
    } else {
        Write-UpdateMessage 'This includes fixes for .NET, a Windows component used by some apps.'
    }
    $session = New-UpdateSession
    $searcher = $session.CreateUpdateSearcher()
    $searcher.Online = $true
    $scan = $searcher.Search($query)
    if ($scan.ResultCode -ne 2) { throw "Incomplete Windows Update scan (result $($scan.ResultCode)). Check the network and Windows Update policy." }
    $offers = @()
    for ($i = 0; $i -lt $scan.Updates.Count; $i++) {
        $update = $scan.Updates.Item($i)
        $reason = Get-OfferExclusion $update $Drivers.IsPresent
        if ($reason) {
            Write-UpdateLog "Skipped ($reason)  $($update.Title)"
            continue
        }
        $offers += $update
        $estimate = if ($update.IsDownloaded) { 'downloaded' } else { '{0:N0} MB max' -f ($update.MaxDownloadSize/1MB) }
        Write-UpdateMessage ('[{0}] {1}  ({2})' -f $offers.Count, $update.Title, $estimate) White
    }
    if (!$offers.Count) {
        Write-UpdateMessage "No additional $type updates were found after filtering." Green
        if (!$Drivers) { Write-UpdateMessage 'Check the devices, then leave Windows at the first welcome screen.' }
        return
    }
    $hint = if ($Drivers) { 'Enter the driver numbers you need, e.g. 1,3' } else { 'Type ALL for the listed fixes or choose numbers such as 1,3' }
    $selection = Read-Host "  $hint, or press Enter to skip"
    $numbers = @(Get-UpdateNumbers $selection $offers.Count $Drivers.IsPresent)
    if (!$numbers.Count) { Write-UpdateMessage 'Scan finished. Nothing installed.'; return }
    $selected = New-UpdateCollection
    foreach ($n in $numbers) {
        $item = $offers[$n-1]
        if ($numbers.Count -gt 1 -and $item.InstallationBehavior.Impact -eq 2) {
            throw "Install this update by itself and rescan: $($item.Title)"
        }
        Write-UpdateMessage "Selected  $($item.Title)"
        if (!$item.EulaAccepted) { Write-Host $item.EulaText }
        $null = $selected.Add($item)
    }
    if (!(Confirm-UpdateInstall "$($selected.Count) selected $type update(s)")) {
        Write-UpdateMessage 'Cancelled. No installation started.'
        return
    }
    Assert-UpdateIdle
    $needed = New-UpdateCollection
    for ($i=0; $i -lt $selected.Count; $i++) {
        $item = $selected.Item($i)
        if (!$item.EulaAccepted) { $item.AcceptEula() }
        if (!$item.IsDownloaded) { $null = $needed.Add($item) }
    }
    if ($needed.Count) {
        Write-UpdateMessage "Downloading $($needed.Count) selected update(s)..." Cyan
        $downloader = $session.CreateUpdateDownloader()
        $downloader.Updates = $needed
        $download = $downloader.Download()
        for ($i=0; $i -lt $needed.Count; $i++) {
            $result = $download.GetUpdateResult($i)
            Write-UpdateLog ('Download result {0} / 0x{1:X8}  {2}' -f $result.ResultCode,$result.HResult,$needed.Item($i).Title)
            if ($result.ResultCode -ne 2) { throw 'Download incomplete. No installation started. Rescan to retry.' }
        }
        if ($download.ResultCode -ne 2) { throw 'Windows reported a partial download. No installation started.' }
    }
    Assert-UpdateIdle
    $installer = $session.CreateUpdateInstaller()
    if ($installer.IsBusy -or $installer.RebootRequiredBeforeInstallation) { throw 'Windows servicing is busy or waiting for a restart.' }
    $installer.Updates = $selected
    $installer.AllowSourcePrompts = $false
    $installer.ForceQuiet = $true
    Write-UpdateMessage 'Installing selected updates. Keep AC power connected.' Cyan
    $install = $installer.Install()
    $failed = $install.ResultCode -ne 2
    for ($i=0; $i -lt $selected.Count; $i++) {
        $result = $install.GetUpdateResult($i)
        $label = if ($result.ResultCode -eq 2) { 'OK' } else { $failed = $true; 'INCOMPLETE' }
        Write-UpdateMessage ('{0}  0x{1:X8}  {2}' -f $label,$result.HResult,$selected.Item($i).Title)
    }
    if ($install.RebootRequired) { Show-RestartInstructions 'Run POST_UPDATES.cmd and choose 2 to check again.' }
    if ($failed) { throw 'Some installations did not succeed. Review the per-update codes above and rescan.' }
    if (!$install.RebootRequired) { Write-UpdateMessage 'Selected updates installed. Run option 2 again to check for remaining fixes.' Green }
}
