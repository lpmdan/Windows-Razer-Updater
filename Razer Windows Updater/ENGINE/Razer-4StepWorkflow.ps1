#requires -Version 5.1
[CmdletBinding()]
param([switch]$Status,[switch]$Demo,[ValidateRange(0,4)][int]$Stage=0,
    [switch]$Manual,[switch]$IsoOnly,[string]$ResumeUnit,[string]$ResumePhase)

$ErrorActionPreference = 'Stop'
$script:Root = Split-Path -Parent $PSScriptRoot
$script:MountedHere = $null
$script:LogPath = $null
$script:StatePath = $null
. "$PSScriptRoot\Console.ps1"
. "$PSScriptRoot\KitLogs.ps1"
. "$PSScriptRoot\Checkpoint.ps1"
. "$PSScriptRoot\Processes.ps1"
. "$PSScriptRoot\Windows.ps1"
. "$PSScriptRoot\Cleanup.ps1"
. "$PSScriptRoot\Resume.ps1"
. "$PSScriptRoot\Feature.ps1"
. "$PSScriptRoot\..\POST_UPDATES\Platform.ps1"
. "$PSScriptRoot\..\POST_UPDATES\Progress.ps1"
. "$PSScriptRoot\..\POST_UPDATES\Cache.ps1"
. "$PSScriptRoot\..\POST_UPDATES\History.ps1"
. "$PSScriptRoot\Activation.ps1"
. "$PSScriptRoot\..\MAINTENANCE\Iso.ps1"
. "$PSScriptRoot\..\POST_UPDATES\Status.ps1"

function Write-UpdateLog { param([string]$Text) Write-Trace $Text }

function Offer-PostUpdates {
    param($Context)
    Write-KitRule
    Show-UpdateHistory
    Write-Note 'This is the same pass as choosing Y in POST_UPDATES.cmd. Both use this unit history.' Cyan
    Write-Note 'OPTIONAL   Install applicable USB fixes and check online for remaining software.'
    Write-Note 'Y accepts applicable update terms. Drivers stay manual. Restarts are offered.'
    Write-Note 'First check of the day may offer a longer USB refresh. N skips it.'
    $entry = Join-Path $script:Root 'POST_UPDATES\Update-Windows.ps1'
    if ((Test-Path -LiteralPath $entry -PathType Leaf) -and (Read-KitYes 'At a working welcome screen, run recommended updates now?')) {
        Write-Trace 'Technician approved the recommended post-update pass.'
        & $entry -FromWorkflow -ExpectedUnit $Context.Unit
        if ($LASTEXITCODE) { throw 'The Windows upgrade is complete. Review the update result and retry POST_UPDATES.cmd.' }
    } else {
        Write-Note 'Updates skipped. At OOBE use Shift+F10 and POST_UPDATES.cmd to finish later.'
        Write-DriverReminder
    }
}

function Invoke-Upgrade {
    param($Context, $State)
    Show-Stage 1 'In-place upgrade  /  first OOBE' 'Wait through every restart for the defaultuser0 desktop.'
    $iso = Get-MediaFile
    Write-Note ('MEDIA  {0}   {1:N2} GB' -f $iso.Name, ($iso.Length / 1GB)) White
    Write-Note 'Connect AC power. Leave the USB attached. Windows will restart.'
    Write-Note 'MANUAL STEP   Finish personalization. At the defaultuser0 desktop open this USB.' Yellow
    Write-Note 'Right-click RUN_WORKFLOW.cmd > Run as administrator for step 2. Use one window only.' Yellow
    Write-Note 'After Audit, at the final OOBE press Shift+F10 and run RUN_WORKFLOW.cmd again.' Cyan
    Write-Note 'ISO already on this USB. For a fresh verified copy cancel and use UPDATE_USB.cmd option 5.'
    Write-Note 'Y accepts the Microsoft license terms and starts the in-place upgrade.' Yellow
    $manualWelcome = !$Context.Oobe
    if ($manualWelcome) { Write-Note 'Welcome screen unconfirmed. Continue only at the first Windows OOBE.' Yellow }
    if ($State.Phase -eq 'SetupFailed' -and !(Confirm-Step 'Setup was attempted before. Have you resolved the error and want to retry?')) { return }
    if (!(Confirm-Step 'At the first welcome screen, start Windows Setup and restart?')) { return }
    Assert-UpdateIdle
    try {
        if ($iso.Name -eq (Get-ApprovedIso).Name) {
            Write-Note 'Checking the approved English x64 ISO before Setup...'
            if (!(Test-ApprovedIso (Get-IsoCachePath $script:Root) (Get-ApprovedIso))) {
                throw 'ISO size or SHA-256 mismatch. Use UPDATE_USB.cmd option 5 to restore the approved media.'
            }
        }
        Write-Note 'Preparing the virtual DVD...'
        $path = Open-SetupMedia $iso.FullName
        $Context = Confirm-Screen $Context $State -AllowMissingOobe:$manualWelcome
        if ($Context.Hold) { throw $Context.Hold }
        Assert-UpdateIdle
        # Hold only the first reboot so we can capture Setup's exit code and
        # flush the USB checkpoint before Windows leaves the down-level OS.
        $options = '/auto upgrade /quiet /eula accept /dynamicupdate disable /diagnosticprompt enable /noreboot'
        Write-Note 'LIVE = working without a reading. Percentages come from Setup.' Cyan
        Write-Note 'The loader ends at the first restart. Windows handles the rest.'
        Save-Checkpoint $State 'SetupRunning' $Context
        # Setup migrates sign-in entries while staging. Pin the exact future
        # Desktop checkpoint before starting, but publish it only on success.
        $desktop = $State.PSObject.Copy()
        $desktop.Phase = 'Desktop'
        $sha = [Security.Cryptography.SHA256]::Create()
        try {
            $stamp = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($desktop | ConvertTo-Json)))).Replace('-','')
        } finally { $sha.Dispose() }
        Request-BenchResume $Context $desktop $stamp
        try {
            $code = Invoke-BenchProcess $path $options 'Windows Setup' -Setup
            if ($code -notin 0,3010) {
                Save-Checkpoint $State 'SetupFailed' $Context
                throw (Get-SetupFailure $code)
            }
            Save-Checkpoint $State 'Desktop' $Context -Timestamp $desktop.Updated
        } catch {
            try { Clear-BenchResume $Context.Unit } catch { Write-Trace "Reminder cleanup failed. $($_.Exception.Message)" }
            throw
        }
    } finally { Close-SetupMedia }
    Start-FirstRestart
}

function Invoke-DesktopRestart {
    param($Context,$State)
    # Windows can queue boot-critical work while the privacy page is open.
    # Keep the desktop and both accounts intact until that work has cleared.
    if ($State.DesktopRestart) {
        throw 'Windows still reports a pending restart after the desktop retry. Check CBS and the bench log before continuing. No account changes made.'
    }
    Write-Note 'Windows needs a normal restart before Audit Mode. Keep AC and USB connected.' Yellow
    Write-Note 'Your place is saved. No account or rollback files will be removed.'
    Write-Note 'After Windows finishes, right-click RUN_WORKFLOW.cmd > Run as administrator on this desktop.' Yellow
    if (!(Confirm-Step 'On the temporary desktop, restart to finish Windows servicing?')) { return }
    $now = Confirm-Screen $Context $State
    if (!(Test-RestartNeeded)) { Write-Note 'The restart cleared. Reopen RUN_WORKFLOW.cmd to enter Audit Mode.' Green; return }
    $State | Add-Member NoteProperty DesktopRestart $true -Force
    $State.Boot = $now.Boot
    Save-Checkpoint $State 'Desktop' $now
    Request-BenchResume $now $State
    Start-FirstRestart
}

function Invoke-Handoff {
    param($Context, $State, [ValidateSet('Audit','Oobe')][string]$To)
    # Sysprep can reboot before returning. This records the screen to wait for.
    # A later launch must prove a new boot, the live mode and desktop identity.
    Save-Checkpoint $State $To $Context
    if ($To -eq 'Audit') { Request-BenchResume $Context $State }
    if ($To -eq 'Oobe') {
        # Emergency copy for a VM snapshot whose matching USB state was lost.
        Write-Trace ('Final handoff ' + ($State | ConvertTo-Json -Compress))
    }
    try { Invoke-Reseal $To.ToLowerInvariant() }
    catch {
        $message = $_.Exception.Message
        if ($To -eq 'Audit') {
            try { Clear-BenchResume $Context.Unit } catch { Write-Trace "Reminder cleanup failed. $($_.Exception.Message)" }
        }
        Save-Checkpoint $State 'SysprepFailed' $Context
        throw "$message Check Sysprep\Panther and keep the log."
    }
}

function Invoke-Checkpoint {
    param($Context, $State)
    Assert-NoRecoveryOobe $Context
    if ($State.Phase -eq 'Complete') {
        Write-Note 'ISO upgrade already completed. Account and cleanup steps will not repeat.' Green
        $factory = $Context.TempSid -and $Context.TempSid -ne $State.OldSid -and
            ($Context.DesktopSid -eq $Context.TempSid -or (!$Context.DesktopSid -and $Context.Oobe))
        if ($factory -and !$Context.Audit -and !$Context.OldWindows -and (Get-UpgradeRoute $Context) -eq 'Current' -and
            $Context.TokenSid -in $Context.TempSid,'S-1-5-18') {
            if (!(Test-UpdateBusy) -and !(Test-RestartNeeded)) { Invoke-BenchActivation }
            Offer-PostUpdates $Context
        } else {
            Write-KitHint 'Use POST_UPDATES.cmd at the welcome screen to finish any updates.'
            Write-DriverReminder
        }
        return
    }
    Wait-AuditDialog $Context $State
    $manualFinal = $State.Phase -eq 'Oobe' -and !$Context.Oobe
    Assert-Screen $Context $State -AllowMissingOobe
    switch ($State.Phase) {
        { $_ -in 'Ready','SetupFailed','FeatureStack','FeaturePrep','FeatureSwitch','FeatureStopped','FeatureComplete' } {
            if ($State.Phase -eq 'SetupFailed') { Write-Note 'Previous Setup failed. Retry only after resolving its error.' Yellow }
            Invoke-FeatureRoute $Context $State -UseIso:$IsoOnly
        }
        'Desktop' {
            if (Test-RestartNeeded) { Invoke-DesktopRestart $Context $State; return }
            Show-Stage 2 'Enter Audit Mode' 'On the Administrator desktop, cancel the Sysprep dialog.'
            Write-Note 'Confirm Setup finished and this is the defaultuser0 desktop.'
            Write-Note 'Do not restart back to OOBE yet.' Yellow
            Write-Note 'Finish any personalization screen before continuing.'
            if (!(Confirm-Step 'On the defaultuser0 desktop, restart into Audit Mode?')) { return }
            $Context = Confirm-Screen $Context $State
            Assert-ResealReady $Context
            $State.OldSid = $Context.TempSid
            $profile = Get-OldProfile $Context.TempSid
            if ($profile) { $State.ProfileName = Get-TemporaryProfileName $profile $Context.TempSid }
            Write-Trace "Captured desktop SID $($State.OldSid) / profile $($State.ProfileName)"
            Invoke-Handoff $Context $State 'Audit'
        }
        'Audit' {
            Show-Stage 3 'Remove the old defaultuser0' 'Wait for the first OOBE screen, then press Shift+F10.'
            Write-Note 'This removes the old account and its unloaded profile.' Yellow
            Write-Note 'Windows will restart directly into OOBE.'
            Write-Note 'MANUAL STEP   At the final country/language screen press Shift+F10.' Yellow
            Write-Note 'Check the USB letter with dir E:\ and run E:\RUN_WORKFLOW.cmd for step 4.' Yellow
            Write-Note 'If the kit is in a folder use "E:\FINAL BUILD\RUN_WORKFLOW.cmd". Replace E as needed.'
            if (!(Confirm-Step 'Remove only the recorded defaultuser0 and restart to OOBE?')) { return }
            $Context = Confirm-Screen $Context $State
            Assert-ResealReady $Context
            Remove-AuditUser $Context $State
            $State.Removed = $true
            Invoke-Handoff $Context $State 'Oobe'
        }
        'Oobe' {
            Show-Stage 4 'Final OOBE  /  cleanup' 'Leave the unit on OOBE for the customer.'
            Assert-OldUserGone $State.OldSid
            Write-Note 'A replacement defaultuser0 exists. Windows owns this new account.' Green
            if ($manualFinal) { Write-Note 'Windows did not confirm OOBE. Verify the visible welcome screen yourself.' Yellow }
            Write-Note 'Confirm the region or language screen responds.' Yellow
            Write-Note 'Y permanently deletes Windows.old, previous files and rollback.' Yellow
            Write-Note 'If connected after cleanup, Windows will try activation and check its license.'
            if (!(Confirm-Step 'Is the final Windows welcome screen working and safe to clean?')) { return }
            $Context = Confirm-Screen $Context $State -AllowMissingOobe:$manualFinal
            Clear-UpgradeFiles $Context $State -AllowMissingOobe:$manualFinal
            Save-Checkpoint $State 'Complete' $Context
            Invoke-BenchActivation
            Write-Note 'COMPLETE   Leave the laptop at the Windows welcome screen.' Green
            Offer-PostUpdates $Context
        }
        default { throw 'Unrecognized checkpoint. No action taken.' }
    }
}

function Invoke-Runner {
    if ($Demo) { Show-Demo; return }
    Show-Banner
    if (![Environment]::Is64BitProcess) { throw 'Use RUN_WORKFLOW.cmd from native 64-bit Windows.' }
    $ctx = Get-WindowsContext
    if (!$Status -and !$ctx.Elevated) { throw 'Use Shift+F10 at OOBE or Run as administrator on the desktop.' }
    # Direct debug commands never open, validate or advance workflow state.
    if ($Stage -and !$Status) {
        . "$PSScriptRoot\DebugStages.ps1"
        $script:LogPath = New-UnitLog $script:Root $ctx.Unit
        Show-Context $ctx ([pscustomobject]@{ Phase="Debug $Stage" })
        Invoke-DebugStage $Stage $ctx
        return
    }
    $state = Read-Checkpoint $ctx
    if ($ResumeUnit -or $ResumePhase) {
        if ($ctx.Unit -ne $ResumeUnit -or $state.Phase -ne $ResumePhase -or
            $ResumePhase -notin 'Desktop','Audit') { throw 'Resume data changed. Start manually.' }
    }
    if (!$Status) {
        Open-BenchLog $ctx
        if ($state.Phase -in 'Desktop','Audit','Oobe','SysprepFailed') {
            try { Clear-BenchResume $ctx.Unit } catch { Write-Trace "Reminder cleanup failed. $($_.Exception.Message)" }
        }
    }
    Show-Context $ctx $state
    if ($Status) {
        Write-Host "  $($ctx.Flags)"
        Write-Host "  ROUTE  $(Get-UpgradeRoute $ctx)   /   checkpoint takes precedence"
        if ($ctx.Hold) { Write-Note $ctx.Hold Yellow }
        Write-Host "  ACTIVE $(@(Get-BusyTools) -join ', ')"
        Write-Host "  USB    $script:StatePath"
        if ($state.OldSid) { Write-Host "  OLD    $($state.OldSid)   Removed=$($state.Removed)" }
        Show-ServicingStatus $ctx
        Write-Host '  Read-only status. No changes made.' -ForegroundColor Cyan
        return
    }
    Initialize-UpdateHistory $ctx
    if (($state.Phase -notin 'Complete','FeatureComplete' -and (Get-UpgradeRoute $ctx) -ne 'Current') -or
        $state.Phase -in 'Desktop','Audit','Oobe') {
        Write-Note 'BENCH   Stay offline during Setup, Audit and cleanup to avoid background updates.' Yellow
        Write-Note 'If connected, use Settings > Windows Update > Pause updates where available.'
        Write-Note 'Resume updates there before the online pass. No Windows Update policy is changed.'
    }
    try {
        Invoke-Checkpoint $ctx $state
    }
    catch {
        if ($state.Phase -in 'SetupRunning','SetupFailed','Desktop') {
            Write-Note 'Setup logs: $WINDOWS.~BT\Sources\Panther and Windows\Logs\SetupDiag' Yellow
        }
        if ($state.Phase -eq 'SysprepFailed') {
            Write-Note "See $env:SystemRoot\System32\Sysprep\Panther\setuperr.log" Yellow
            Write-Note 'Reseal failed. Do not retry Sysprep.' Red
            Write-Note 'After confirming failure with the lead, reset this bench unit and update normally.' Yellow
        }
        throw
    }
}

# Allow the offline tests to load functions without touching the host.
if ($MyInvocation.InvocationName -eq '.') { return }
$rc = 0
$owned = $false
$mutex = $null
try {
    if (!$Status -and !$Demo) {
        $mutex = [Threading.Mutex]::new($false, 'Global\RazerUsbWindowsUpgrade')
        try { $owned = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owned = $true }
        if (!$owned) { throw 'The upgrade console is already running. Return to that window.' }
    }
    Invoke-Runner
} catch {
    $rc = 1
    Write-Note ("STOP   " + $_.Exception.Message) Red
    Write-Trace $_.ScriptStackTrace
    if ($script:LogPath) { Write-Host "  Keep this log: $script:LogPath" -ForegroundColor Yellow }
} finally {
    if ($owned) { $mutex.ReleaseMutex() }
    if ($mutex) { $mutex.Dispose() }
}
exit $rc
