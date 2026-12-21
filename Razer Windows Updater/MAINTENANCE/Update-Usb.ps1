#requires -Version 5.1
[CmdletBinding()]
param([ValidateSet('Menu','Check','Refresh','Verify','Demo','Daily')][string]$Mode = 'Menu')

$ErrorActionPreference = 'Stop'
$script:PackageRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'POST_UPDATES'
$script:DailyFile = Join-Path $PSScriptRoot 'LastCheck.json'
$script:MaintenanceLog = $null
. "$PSScriptRoot\..\POST_UPDATES\Progress.ps1"
. "$PSScriptRoot\..\POST_UPDATES\Inventory.ps1"
. "$PSScriptRoot\..\POST_UPDATES\Platform.ps1"
. "$PSScriptRoot\Catalog.ps1"
. "$PSScriptRoot\Transfer.ps1"
. "$PSScriptRoot\Store.ps1"
. "$PSScriptRoot\Check.ps1"
. "$PSScriptRoot\Iso.ps1"

function Write-UpdateLog {
    param([string]$Text)
    if (!$script:MaintenanceLog) { return }
    try {
        $line = '[{0:yyyy-MM-dd HH:mm:ss}] {1}' -f (Get-Date),$Text
        [IO.File]::AppendAllText($script:MaintenanceLog,$line + [Environment]::NewLine)
    } catch {
        $script:MaintenanceLog = $null
        Write-Host '  Could not write the maintenance log. Check the USB.' -ForegroundColor Yellow
    }
}

function Open-MaintenanceLog {
    $path = Join-Path $PSScriptRoot 'Maintenance.log'
    Assert-KitPath $PSScriptRoot
    Assert-KitPath $path
    if ([IO.File]::Exists($path) -and [IO.FileInfo]::new($path).Length -ge 1MB) {
        $old = Join-Path $PSScriptRoot 'Maintenance.previous.log'
        Assert-KitPath $old
        [IO.File]::Delete($old)
        [IO.File]::Move($path,$old)
    }
    $script:MaintenanceLog = $path
    Write-UpdateLog "---- $Mode ----"
}

function Get-KitCacheState {
    param($Set)
    # Fast presence check. Hash verification is explicit and can take minutes.
    try {
        $dir = Join-Path $script:PackageRoot $Set.Directory
        Assert-KitPath $dir
        if (![IO.Directory]::Exists($dir)) { return 'MISSING' }
        $items = @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction Stop)
        foreach ($file in $Set.Files) {
            $path = Join-Path $dir $file.File
            Assert-KitPath $path
            if (![IO.File]::Exists($path)) { return 'MISSING' }
            if ([IO.FileInfo]::new($path).Length -ne $file.SizeBytes) { return 'INCOMPLETE' }
        }
        if ($items.Count -ne $Set.Files.Count) { return 'EXTRA FILES' }
        return 'PRESENT'
    } catch { return 'CHECK PATH' }
}

function Show-ReleaseReport {
    param($Current,$Report)
    $labels = @{Windows='Windows fixes'; DotNet='.NET Framework'; Baseline='Preparation'}
    foreach ($kind in 'Windows','DotNet','Baseline') {
        $saved = if ($kind -eq 'Windows') { $Current.Cumulative } else { $Current.$kind }
        $state = Get-KitCacheState $saved
        $id = $saved.KB
        if ($kind -eq 'Windows') { $id += " / $($Current.Build).$($saved.Revision)" }
        $offer = $Report.Changes | Where-Object Kind -eq $kind
        if ($offer) { Write-KitField $labels[$kind] "$id  $state  -> NEW $($offer.KB)" Yellow }
        elseif ($state -ne 'PRESENT') { Write-KitField $labels[$kind] "$id  $state  /  see 2 or 4" Yellow }
        elseif ($kind -eq 'Baseline') { Write-KitField $labels[$kind] "$id  PRESENT  /  fixed" }
        elseif ($Report) { Write-KitField $labels[$kind] "$id  PRESENT  /  current" Green }
        else { Write-KitField $labels[$kind] "$id  PRESENT  /  offline" Yellow }
    }
    if ($Report.Security) {
        $security = $Report.Security
        $status = if ($Current.Cumulative.Revision -gt $security.Revision) { 'USB targets a newer build' }
                  elseif ($Current.Cumulative.KB -eq $security.KB) { 'USB target' }
                  else { 'check release details' }
        Write-KitField 'Security release' "$($security.KB) / $($Current.Build).$($security.Revision)  $status"
    }
    if ([IO.File]::Exists((Join-Path $script:PackageRoot 'Packages.pending.json'))) {
        Write-KitField 'Previous attempt' 'Transfer pending. Retry the same menu action.' Yellow
    }
    Write-Host '  PRESENT checks names and sizes. Choose 2 to verify file hashes.' -ForegroundColor Gray
    $free = Get-KitFreeBytes $script:PackageRoot
    Write-KitField 'Kit drive free' ('{0:N2} GiB' -f ($free/1GB))
    if ($Report.Changes.Count) {
        $size = ($Report.Changes | Measure-Object SizeBytes -Sum).Sum
        Write-KitField 'Download' ('Up to {0:N0} MiB   /   includes prerequisites' -f ($size/1MB))
    }
}

function Show-ReleaseDetails {
    param($Current,$Report)
    Write-KitField 'Windows branch' "$($Current.Build)   /   x64"
    foreach ($name in 'Baseline','Cumulative','DotNet') {
        $set = $Current.$name
        Write-KitField $name "$($set.KB)   /   $($set.Date)"
    }
    foreach ($offer in $Report.Changes) { Write-KitField 'Offered by Microsoft' "$($offer.KB)   /   $($offer.Date)" Yellow }
    Write-KitHint 'KB890830 (MSRT) changes version. Open POST_UPDATES.cmd and choose 2 for online review.'
    Write-KitRule
}

function Test-ActivePackages {
    param($Current)
    foreach ($name in 'Baseline','Cumulative','DotNet') {
        Write-KitField 'Checking' "$name   /   $($Current.$name.KB)"
        $null = Test-PackageSet $script:PackageRoot $name $Current
    }
    foreach ($name in 'Enablement','Stack') {
        Write-KitField 'Checking' "$name   /   $((Get-PlatformPackage $name).KB)"
        $null = Test-PlatformFile $name $script:PackageRoot
    }
    Write-UpdateLog 'All active files passed SHA-256 verification.'
    Write-KitHint 'All update files passed verification. Nothing installed.'
}

function Invoke-KitRefresh {
    param($Report)
    Repair-KitCommit $script:PackageRoot
    $current = Get-KitInventory $script:PackageRoot
    if (!$Report -or $Report.Windows -ne $current.Cumulative.KB -or $Report.Framework -ne $current.DotNet.KB) {
        $Report = Get-ReleaseReport $current $script:DailyFile
    }
    if (!$Report.Changes.Count) {
        Show-ReleaseReport $current $Report
        Write-KitHint 'No newer Windows or .NET packages found. Use menu 4 to download the saved versions again.'
        return
    }
    Write-KitHint 'Keep the USB connected. The current files stay active during download.'
    Sync-KitPackages $script:PackageRoot $current $Report.Changes
    $active = Get-KitInventory $script:PackageRoot
    $complete = New-ReleaseReport $active @()
    $complete.Security = $Report.Security
    Save-ReleaseReport $script:DailyFile $complete
    Show-ReleaseReport $active $complete
    Write-KitHint 'Refresh complete. New packages verified and old files retired.'
}

function Invoke-KitRedownload {
    param($Current)
    Write-KitHint 'Keep the same versions. Use option 1 on the main menu for newer releases.'
    Write-KitChoice '1' 'Windows' $Current.Cumulative.KB
    Write-KitChoice '2' '.NET Framework' $Current.DotNet.KB
    Write-KitChoice '3' 'Both monthly sets' 'Windows + .NET Framework'
    Write-KitChoice '4' 'Preparation only' $Current.Baseline.KB
    $choice = Read-Host '  Choose 1-4 or press Enter to cancel'
    $names = switch ($choice) {
        '1' { 'Cumulative' }
        '2' { 'DotNet' }
        '3' { 'Cumulative'; 'DotNet' }
        '4' { 'Baseline' }
        default { return }
    }
    $size = 0L
    $kbs = foreach ($name in $names) {
        $saved = $Current.$name
        $state = Get-KitCacheState $saved
        if ($state -eq 'PRESENT') { $state = 'ALREADY ON USB' }
        Write-KitField $saved.KB "$state  /  $($saved.Date)" Yellow
        foreach ($file in $saved.Files) { $size += [long]$file.SizeBytes }
        $saved.KB
    }
    $label = $kbs -join ' + '
    Write-KitField 'Up to' ('{0:N0} MiB including checkpoints' -f ($size / 1MB)) Yellow
    Write-KitHint 'This replaces the USB files after verification. It does not reinstall Windows updates.'
    if (!(Read-KitYes "Download $label again and replace these files?")) {
        Write-UpdateLog "Redownload declined for $label."
        Write-KitHint 'Cancelled. Kept existing files.'
        return
    }
    Write-UpdateLog "Redownload approved for $label."
    Repair-KitCommit $script:PackageRoot
    Restore-KitPackages $script:PackageRoot $Current $names
    Write-KitHint "$label verified and active on this USB."
}

function Read-RefreshChoice {
    param([int]$Seconds=12)
    # No unattended write to the kit. A key press is enough here. The
    # ordinary installation and restart questions always require Enter.
    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return $false }
    Write-Host "  Refresh this USB first? [y/N]   Skips in $Seconds seconds." -ForegroundColor Yellow
    $clock = [Diagnostics.Stopwatch]::StartNew()
    try {
        while ($clock.Elapsed.TotalSeconds -lt $Seconds) {
            if ([Console]::KeyAvailable) {
                $key = [Console]::ReadKey($true)
                if ($key.Key -eq 'Y') { return $true }
                if ($key.Key -in 'N','Enter','Escape') { return $false }
            }
            Start-Sleep -Milliseconds 100
        }
    } catch { return $false }
    return $false
}

function Invoke-DailyCheck {
    param($Current)
    foreach ($name in 'Cumulative','DotNet') {
        $saved = $Current.$name
        $state = Get-KitCacheState $saved
        if ($state -eq 'PRESENT') { Write-KitField 'On USB' "$($saved.KB)  /  $($saved.Date)" }
        else { Write-KitField 'USB file check' "$($saved.KB)  $state  /  UPDATE_USB.cmd, option 4" Yellow }
    }
    if (!(Test-UpdateNetwork)) {
        $saved = Read-RecentCheck $script:DailyFile $Current
        if ($saved.Changes.Count) {
            $kbs = @($saved.Changes | ForEach-Object KB) -join ', '
            Write-KitField 'NEW earlier today' "$kbs   /   refresh when connected" Yellow
        } else { Write-KitField 'USB updates' 'Offline. Keeping the existing USB set.' }
        Write-UpdateLog 'No network adapter is online. Daily check deferred.'
        return
    }
    $report = Get-ReleaseReport $Current $script:DailyFile -Quick
    if (!$report.Changes.Count) {
        Write-KitField 'USB updates' 'No newer packages at today''s check' Green
        return
    }
    foreach ($change in $report.Changes) {
        Write-KitField 'NEW on Microsoft' "$($change.KB)   /   $($change.Kind)   /   $($change.Date)" Yellow
    }
    if ($report.Prompted) {
        Write-KitHint 'Refresh later with UPDATE_USB.cmd. Continuing with the saved files.'
        return
    }
    $size = ($report.Changes | Measure-Object SizeBytes -Sum).Sum
    Write-KitField 'Extra download' ('Up to {0:N0} MiB. This can take considerably longer.' -f ($size/1MB)) Yellow
    Write-Host '  Y refreshes the shared USB for this and later laptops. N keeps the current files.'
    $report.Prompted = $true
    Save-ReleaseReport $script:DailyFile $report
    if (Read-RefreshChoice) {
        # Never treat a disk cache as trusted download instructions.
        Invoke-KitRefresh
    } else {
        Write-UpdateLog 'Refresh skipped. Continue with active files.'
        Write-KitHint 'Using the current files. To refresh later run UPDATE_USB.cmd.'
    }
}

function Invoke-Maintenance {
    $kitRoot = Split-Path -Parent $script:PackageRoot
    $current = Get-KitInventory $script:PackageRoot
    Write-UpdateLog "Active Windows $($current.Cumulative.KB) / .NET $($current.DotNet.KB)"
    if ($Mode -eq 'Daily') { Invoke-DailyCheck $current; return }
    Show-KitHeader 'USB MAINTENANCE' 'PACKAGE CENTER'
    if ($Mode -eq 'Demo') {
        Write-KitHint 'Preview only. Simulated dates and download size.'
        $sample = [pscustomobject]@{Changes=@([pscustomobject]@{
            Kind='Windows'; KB='KB0000000'; Date=([datetime]::Parse($current.Cumulative.Date).AddMonths(1).ToString('yyyy-MM-dd'))
            SizeBytes=5GB
        })}
        Show-ReleaseReport $current $sample
        Write-KitRule
        Show-MaintenanceChoices
        Show-UpdateDemo
        return
    }
    if ($Mode -eq 'Verify') { Test-ActivePackages $current; return }
    if ($Mode -eq 'Refresh') { Invoke-KitRefresh; return }
    $report = $null
    try { $report = Get-ReleaseReport $current $script:DailyFile }
    catch {
        if ($Mode -ne 'Menu') { throw }
        Write-UpdateLog "Scan failed. $($_.Exception.Message)"
        Write-Host '  Catalog check unavailable. Check the network or try again later.' -ForegroundColor Yellow
    }
    Show-ReleaseReport $current $report
    Show-IsoCache -Root $kitRoot
    Write-KitRule
    if ($Mode -eq 'Check') { Show-ReleaseDetails $current $report; return }
    Show-MaintenanceChoices
    Write-KitRule
    if ($report.Changes.Count) { Write-KitHint 'Choose 1 to bring this kit up to date.' }
    elseif ($report) { Write-KitHint 'No newer packages found. Choose 4 to download the same KBs again.' }
    else { Write-KitHint 'Choose 1 to retry or 2 to check the current files.' }
    Write-Host '  Updates this kit only. Nothing installs on the laptop.' -ForegroundColor Gray
    do {
        $choice = Read-Host '  Choose 1-5 or press Enter to close'
        switch ($choice) {
            '1' { Invoke-KitRefresh $report }
            '2' { Test-ActivePackages $current }
            '3' { Show-ReleaseDetails $current $report }
            '4' { Invoke-KitRedownload $current }
            '5' { Invoke-IsoRefresh -Root $kitRoot }
        }
    } while ($choice -eq '3')
}

function Show-MaintenanceChoices {
    Write-KitChoice '1' 'Refresh USB' 'Download newer Windows and .NET fixes'
    Write-KitChoice '2' 'Verify updates' 'Check stored KBs and prerequisites'
    Write-KitChoice '3' 'View details' 'Show update numbers and dates'
    Write-KitChoice '4' 'Re-download KBs' 'Replace selected sets at the same version'
    Write-KitChoice '5' 'Refresh ISO' 'Review and replace the setup image'
}

if ($MyInvocation.InvocationName -eq '.') { return }
$lock = $null
$owned = $false
$rc = 0
try {
    if ($Mode -ne 'Demo') {
        # Recommended updates run this on the same thread and can re-enter
        # its own mutex. Other setup, update and maintenance sessions stop.
        $lock = [Threading.Mutex]::new($false,'Global\RazerUsbWindowsUpgrade')
        try { $owned = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owned = $true }
        if (!$owned) { throw 'Close the other setup or maintenance window first.' }
        Open-MaintenanceLog
    }
    Invoke-Maintenance
    Write-UpdateLog 'Finished.'
} catch {
    $rc = 1
    Write-UpdateLog "STOP   $($_.Exception.Message)   $($_.ScriptStackTrace)"
    if ($Mode -eq 'Daily') {
        Write-KitField 'USB updates' 'Check or refresh incomplete. Using available fixes.' Yellow
    } else {
        Write-Host "  STOP   $($_.Exception.Message)" -ForegroundColor Red
    }
    if ($script:MaintenanceLog) { Write-Host '  See MAINTENANCE\Maintenance.log for details.' -ForegroundColor Gray }
} finally {
    if ($owned) { $lock.ReleaseMutex() }
    if ($lock) { $lock.Dispose() }
}
if ($Mode -ne 'Daily') { exit $rc }
