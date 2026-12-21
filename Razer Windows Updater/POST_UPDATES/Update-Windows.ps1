#requires -Version 5.1
[CmdletBinding()]
param([switch]$Verify,[switch]$Demo,[switch]$Status,[switch]$FromWorkflow,[string]$ExpectedUnit)

$ErrorActionPreference = 'Stop'
$script:UpdateLog = $null
$script:KitRoot = Split-Path -Parent $PSScriptRoot
$script:Root = $script:KitRoot
$script:Stage = 0
. "$PSScriptRoot\Progress.ps1"
. "$PSScriptRoot\Platform.ps1"
. "$PSScriptRoot\Session.ps1"
. "$script:Root\ENGINE\KitLogs.ps1"
. "$script:Root\ENGINE\Checkpoint.ps1"
. "$script:Root\ENGINE\Windows.ps1"
. "$script:Root\ENGINE\Activation.ps1"
$script:Run = New-UpdateRun
. "$PSScriptRoot\Cache.ps1"
. "$PSScriptRoot\Status.ps1"
. "$PSScriptRoot\Online.ps1"

function Write-UpdateMessage {
    param([string]$Text, [ConsoleColor]$Color = 'Gray')
    Write-Host "  $Text" -ForegroundColor $Color
    Write-UpdateLog $Text
}

function Write-UpdateLog {
    param([string]$Text)
    if ($script:UpdateLog) {
        try {
            Add-UpdateLogLine $script:UpdateLog $Text
        } catch {
            $script:UpdateLog = $null
            Write-Host '  USB log unavailable. Keep this console open.' -ForegroundColor Yellow
        }
    }
}

function Write-Note { param([string]$Text,[ConsoleColor]$Color='Gray') Write-UpdateMessage $Text $Color }
function Write-Trace { param([string]$Text) Write-UpdateLog $Text }

function Write-UpdateIssue {
    param([string]$Text)
    $script:Run.Failed = $true
    Write-UpdateMessage $Text Yellow
}

function Confirm-UpdateInstall {
    param([string]$Label)
    return Read-KitYes "Install $Label and accept the applicable terms?"
}

function Invoke-DailyRefresh {
    try { & "$script:KitRoot\MAINTENANCE\Update-Usb.ps1" -Mode Daily }
    catch { Write-UpdateMessage "Daily check unavailable. Using existing USB files. $($_.Exception.Message)" Yellow }
}

function Invoke-RecommendedPass {
    param($Os,$Inventory)
    if ($script:Run.Blocked) {
        Write-UpdateIssue 'Previous work is unverified. Review online with option 2 or confirm a retry with option 5.'
        return
    }
    $local = $Inventory -and (Test-MonthlyPlatform $Os $Inventory)
    $win = if ($local) { Get-WindowsTarget $Os $Inventory }
    $connected = Test-UpdateNetwork
    if ($connected) {
        # The USB already contains the large OS payloads. Avoid downloading
        # them a second time and avoid repeating the same early scan per boot.
        if (!$win -or $script:Run.Companions -ne (Get-Date).ToString('yyyy-MM-dd')) {
            try { Invoke-OnlineUpdates -Recommended -Companions:([bool]$win) }
            catch {
                Write-UpdateIssue "Online pass incomplete. $($_.Exception.Message)"
                Write-UpdateLog $_.ScriptStackTrace
            }
        }
    } else { Write-UpdateMessage 'Offline. Connect later and choose 2 to check Windows Update.' Yellow }
    if ($script:Run.OnlineBusy -or $script:Run.Reboot -or (Test-RestartNeeded)) { return }
    if ($local) {
        Invoke-CachedUpdates (Get-UpdateOs) -Inventory $Inventory
    } elseif (!$connected) { Write-UpdateIssue 'No suitable local batch. Connect to Windows Update or check this USB.' }
}

function Show-ScanOutcome {
    param($Inventory)
    # A clean scan only covers the configured service and its filters.
    # An optional cumulative update on the kit may still be outstanding.
    $os = Get-UpdateOs
    if ($Inventory -and (Test-MonthlyPlatform $os $Inventory)) {
        $next = Get-WindowsTarget $os $Inventory
        if ($next) {
            Write-UpdateMessage "Online scan clear. USB target $($next.KB) is still due. Choose Y to continue." Yellow
            return
        }
        try {
            $target = $script:Run.CheckedNetVersion
            if (!$target) {
                $path = Test-PackageSet $PSScriptRoot DotNet $Inventory
                $target = Get-DotNetTargetVersion $path
            }
            if ((Get-InstalledPackageVersion DotNet) -lt [version]$target) {
                Write-UpdateMessage "Online scan clear. USB target $($Inventory.DotNet.KB) is still due. Choose 4 to continue." Yellow
                return
            }
        } catch {
            Write-UpdateIssue "Online scan clear. USB .NET status is unverified. $($_.Exception.Message)"
            return
        }
    }
    Write-UpdateMessage 'No remaining eligible software in this scan. Check activation and drivers before handoff.' Green
}

function Show-UpdateMenu {
    param($Os)
    Write-KitField 'This laptop' "Windows $($Os.Release)   /   $($Os.Build).$($Os.Revision)"
    Write-UpdateMessage 'Shared history from RUN_WORKFLOW.cmd and POST_UPDATES.cmd on this USB.' Cyan
    try {
        Initialize-UpdateHistory (Get-WindowsContext)
        Show-UpdateHistory
    } catch { Write-UpdateMessage 'Cannot preview this unit history. The kit will recheck before installation.' Yellow }
    finally { $script:AttemptBook = $null }
    try {
        $inventory = Get-KitInventory $PSScriptRoot
        Write-KitField 'USB targets' "$($inventory.Cumulative.KB)   /   .NET $($inventory.DotNet.KB)"
        $next = Get-WindowsTarget $Os $inventory
        if ($next) {
            if ($next.Folder -eq 'Cumulative') { Write-KitField 'Baseline confirmed' "$($inventory.Baseline.KB) or newer" Green }
            Write-KitField 'Next Windows fix' "$($next.KB)   /   $($next.Label)" Green
        } elseif (Test-MonthlyPlatform $Os $inventory) {
            Write-KitField 'Windows confirmed' "$($inventory.Cumulative.KB) target or newer already installed" Green
        }
    } catch { Write-KitField 'USB packages' 'Check the kit with UPDATE_USB.cmd' Yellow }
    Write-KitRule
    Write-KitChoice 'Y' 'Recommended' 'USB fixes and eligible online software'
    Write-KitChoice '1' 'USB only' 'Windows and .NET, grouped when possible'
    Write-KitChoice '2' 'Review online' 'Software scan and selection'
    Write-KitChoice '3' 'Hardware drivers' 'Select individual devices only'
    Write-KitChoice '4' '.NET only' 'Use the verified USB rollup'
    Write-KitChoice '5' 'Retry / reinstall' 'One USB target with separate confirmation'
    Write-KitRule
    Write-KitHint 'For fresh downloads close this tool and use UPDATE_USB.cmd, option 4 or 5.'
    Write-KitHint 'Y accepts applicable update terms. Restarts require a separate Y.'
    Write-UpdateMessage 'The first check today may offer a slower USB refresh. Ignore to skip.'
    return ([string](Read-Host '  Run recommended updates? [y/N] or choose 1-5')).Trim()
}

function Invoke-UpdateMenu {
    Show-KitHeader 'LAPTOP UPDATES' 'WINDOWS 11'
    if ($Demo) { Show-UpdateDemo; return }
    if ($Status) { Show-ServicingStatus; Write-UpdateMessage 'Read-only status. No changes made.' Cyan; return }
    if ($Verify) {
        foreach ($folder in 'Baseline','Cumulative','DotNet') { $path = Test-PackageSet $PSScriptRoot $folder }
        Write-KitField '.NET package' ([string](Get-DotNetTargetVersion $path))
        foreach ($kind in 'Stack','Enablement') { $null = Test-PlatformFile $kind }
        Write-UpdateMessage 'All USB update files verified. Nothing installed.' Green
        return
    }
    if (Get-RecoveryOobeFlag) { Assert-NoRecoveryOobe (Get-WindowsContext) }
    $script:Run = New-UpdateRun
    $os = Get-UpdateOs
    $pending = Test-RestartNeeded
    if ($pending) {
        Write-KitField 'This laptop' "Windows $($os.Release)   /   $($os.Build).$($os.Revision)"
        Write-UpdateMessage 'Finish the pending Windows restart before selecting more fixes.' Yellow
        $choice = 'Restart'
    } elseif ($FromWorkflow) { $choice = 'Y' }
    else { $choice = Show-UpdateMenu $os }
    if (!$pending -and $choice -notin 'y','yes','1','2','3','4','5') {
        Write-UpdateMessage 'Skipped. Reopen POST_UPDATES.cmd to continue later.'
        Write-DriverReminder
        return
    }
    $ctx = Get-PostContext
    Initialize-UpdateHistory $ctx
    $script:UpdateLog = New-UnitLog $script:Root $ctx.Unit -Updates
    $timer = [Diagnostics.Stopwatch]::StartNew()
    Write-UpdateLog "Unit $($ctx.Unit)   Windows $($os.Build).$($os.Revision)   $($os.Architecture)   Option $choice"
    Read-UpdateReceipt $ctx
    if (@($script:AttemptBook.Latest.Values | Where-Object {
        $_.Status -eq 'Restart' -and [math]::Abs($_.Boot - $ctx.Boot) -lt 5
    }).Count) {
        Write-UpdateMessage 'A recorded installer requested a restart on this boot. Finish it first.' Yellow
        $script:Run.Reboot = $true
    }
    if ($pending) { $script:Run.Reboot = $true }
    try {
        if (Test-UpdateBusy) { throw 'Setup or another servicing tool is active. Wait for it to finish.' }
        if (!$script:Run.Reboot -and !(Test-RestartNeeded)) {
            if (!$FromWorkflow -and $script:Run.CompletedIso) { Invoke-BenchActivation }
            if ($script:AttemptBook.Damaged -and !(Read-KitYes 'A history record is damaged. Have you checked the unit log and want to continue?')) {
                Write-UpdateMessage 'Skipped. Keep the unit history and logs for review.' Yellow
                return
            }
            if ($choice -ne '5') { Invoke-DailyRefresh }
            $inventory = $null
            try { $inventory = Get-KitInventory $PSScriptRoot }
            catch { Write-UpdateMessage "USB list unavailable. $($_.Exception.Message)" Yellow }
            Assert-UpdateIdle
            $os = Get-UpdateOs
            Sync-UsbHistory $os $inventory
            switch ($choice) {
                '1' {
                    if ($script:Run.Blocked) { throw 'Check the earlier incomplete update with option 2 first.' }
                    if (Confirm-UpdateInstall 'applicable Windows and .NET USB packages') { Invoke-CachedUpdates $os -Inventory $inventory }
                }
                '2' { Invoke-OnlineUpdates }
                '3' { Invoke-OnlineUpdates -Drivers }
                '4' {
                    if ($script:Run.Blocked) { throw 'Check the earlier incomplete update with option 2 first.' }
                    if (Confirm-UpdateInstall 'the applicable .NET USB package') { Invoke-CachedUpdates $os -DotNet -Inventory $inventory }
                }
                '5' {
                    if ($script:Run.PreserveReceipt) { throw 'Resolve the damaged restart record before a USB retry.' }
                    Write-UpdateMessage 'Recheck the USB copy. Windows may skip a package that is already installed.' Yellow
                    $pick = ([string](Read-Host '  Choose W for Windows, D for .NET or Enter to cancel')).Trim()
                    if ($pick -in 'W','D') {
                        Invoke-CachedUpdates $os -Inventory $inventory -Recovery -DotNet:($pick -eq 'D')
                    } else { Write-UpdateMessage 'Retry cancelled.' }
                }
                default { Invoke-RecommendedPass $os $inventory }
            }
        }
    } catch {
        Write-UpdateIssue $_.Exception.Message
        Write-UpdateLog $_.ScriptStackTrace
    }
    if (!$pending) { Write-UpdateMessage ('Pass time   {0:hh\:mm\:ss}' -f $timer.Elapsed) }
    if ($script:Run.Failed) { Write-UpdateMessage 'Some work remains. Keep the log and use option 2 to retry online.' Yellow }
    Write-DriverReminder
    if ($script:Run.OnlineBusy) { Write-UpdateMessage 'Wait for the other Windows installation to finish. Do not restart yet.' Yellow }
    elseif ($script:Run.Reboot -or (Test-RestartNeeded)) { Show-RestartInstructions $ctx }
    elseif ($script:Run.Blocked) { Write-UpdateIssue 'HOLD   The previous USB target or restart record still needs verification. Check status and the log.' }
    elseif (!$script:Run.FullScan) {
        Write-UpdateMessage 'Reopen POST_UPDATES.cmd and choose 2 for a final online check.' Cyan
    } elseif (!$script:Run.Failed) { Show-ScanOutcome $inventory }
}

if ($MyInvocation.InvocationName -eq '.') { return }
$rc = 0
$owned = $false
$lock = $null
try {
    if (!$Demo -and !$Status) {
        # Share only the live operation lock with the USB launcher.
        $lock = [Threading.Mutex]::new($false,'Global\RazerUsbWindowsUpgrade')
        try { $owned = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owned = $true }
        if (!$owned) { throw 'Close the running upgrade or update console first.' }
    }
    Invoke-UpdateMenu
    if ($script:Run.Failed) { $rc = 1 }
} catch {
    $rc = 1
    Write-UpdateMessage ("STOP   " + $_.Exception.Message) Red
    if ($script:UpdateLog) {
        Write-UpdateLog ('Exception 0x{0:X8} at {1}' -f $_.Exception.HResult,$_.InvocationInfo.ScriptLineNumber)
        Write-Host "  Keep this log for your lead technician: $script:UpdateLog" -ForegroundColor Yellow
    }
} finally {
    if ($owned) { $lock.ReleaseMutex() }
    if ($lock) { $lock.Dispose() }
}
exit $rc
