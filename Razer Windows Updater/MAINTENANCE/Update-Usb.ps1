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

function Show-ReleaseReport {
    param($Current,$Report)
    $labels = @{Windows='Windows fixes'; DotNet='.NET Framework'}
    foreach ($kind in 'Windows','DotNet') {
        $saved = if ($kind -eq 'Windows') { $Current.Cumulative } else { $Current.DotNet }
        $offer = $Report.Changes | Where-Object Kind -eq $kind
        if ($offer) { Write-KitField $labels[$kind] "$($saved.Date)  ->  $($offer.Date)    NEW" Yellow }
        elseif ($Report) { Write-KitField $labels[$kind] "$($saved.Date)                  CURRENT" Green }
        else { Write-KitField $labels[$kind] "$($saved.Date)                  OFFLINE" Yellow }
    }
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
        Write-KitHint 'No newer Windows or .NET packages were found.'
        return
    }
    Write-KitHint 'Keep the USB connected. The current files stay active during download.'
    Sync-KitPackages $script:PackageRoot $current $Report.Changes
    $active = Get-KitInventory $script:PackageRoot
    $complete = New-ReleaseReport $active @()
    Save-ReleaseReport $script:DailyFile $complete
    Show-ReleaseReport $active $complete
    Write-KitHint 'Refresh complete. New packages verified and old files retired.'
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
    $current = Get-KitInventory $script:PackageRoot
    Write-UpdateLog "Active Windows $($current.Cumulative.KB) / .NET $($current.DotNet.KB)"
    if ($Mode -eq 'Daily') { Invoke-DailyCheck $current; return }
    Show-KitHeader 'USB MAINTENANCE' 'PACKAGE CENTER'
    if ($Mode -eq 'Demo') {
        Write-KitHint 'Preview only. Simulated dates and download size.'
        $sample = [pscustomobject]@{Changes=@([pscustomobject]@{
            Kind='Windows'; Date=([datetime]::Parse($current.Cumulative.Date).AddMonths(1).ToString('yyyy-MM-dd'))
            SizeBytes=5GB
        })}
        Show-ReleaseReport $current $sample
        Write-KitRule
        Write-KitChoice '1' 'Refresh USB' 'Download and replace old packages'
        Write-KitChoice '2' 'Verify files' 'Check every stored update'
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
    Write-KitRule
    if ($Mode -eq 'Check') { Show-ReleaseDetails $current $report; return }
    Write-KitChoice '1' 'Refresh USB' 'Download and replace old packages'
    Write-KitChoice '2' 'Verify files' 'Check every stored update'
    Write-KitChoice '3' 'View details' 'Show update numbers'
    Write-KitRule
    if ($report.Changes.Count) { Write-KitHint 'Choose 1 to bring this kit up to date.' }
    elseif ($report) { Write-KitHint 'No newer packages found.' }
    else { Write-KitHint 'Choose 1 to retry or 2 to check the current files.' }
    Write-Host '  Updates this kit only. Nothing installs on the laptop.' -ForegroundColor Gray
    do {
        $choice = Read-Host '  Choose 1-3 or press Enter to close'
        switch ($choice) {
            '1' { Invoke-KitRefresh $report }
            '2' { Test-ActivePackages $current }
            '3' { Show-ReleaseDetails $current $report }
        }
    } while ($choice -eq '3')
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
