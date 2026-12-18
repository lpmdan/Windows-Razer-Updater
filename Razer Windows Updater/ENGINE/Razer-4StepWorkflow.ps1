#requires -Version 5.1
[CmdletBinding()]
param([switch]$Status, [switch]$Demo, [ValidateRange(0,4)][int]$Stage = 0)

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

function Invoke-Upgrade {
    param($Context, $State)
    Show-Stage 1 'In-place upgrade  /  first OOBE' 'Wait through every restart for the defaultuser0 desktop.'
    $iso = Get-MediaFile
    Write-Note ('MEDIA  {0}   {1:N2} GB' -f $iso.Name, ($iso.Length / 1GB)) White
    # Optional package status has no authority over Setup or its checkpoints.
    $maintenance = Join-Path $script:Root 'MAINTENANCE\Update-Usb.ps1'
    if (Test-Path -LiteralPath $maintenance -PathType Leaf) {
        try { & $maintenance -Mode Preflight }
        catch { Write-Note "USB update status unavailable. Setup can continue. $($_.Exception.Message)" Yellow }
    }
    Write-Note 'Connect AC power. Leave the USB attached. Windows will restart.'
    Write-Note 'Starting confirms acceptance of the Microsoft license terms.' Yellow
    $manual = $State.Phase -eq 'Ready' -and !$Context.Oobe
    if ($manual) {
        Write-Note 'Windows did not detect OOBE. No previous checkpoint for this unit.' Yellow
        $answer = Read-Host '  Are you at first OOBE and ready to start Setup anyway? [y/N]'
        if (([string]$answer).Trim() -ine 'Y') {
            Write-Note 'Cancelled. Setup was not started.' Yellow
            return
        }
        Write-Note 'Technician confirmed first OOBE manually for this launch.' Cyan
    } elseif (!(Confirm-Step 'START')) { return }
    try {
        Write-Note 'Preparing the virtual DVD...'
        $path = Open-SetupMedia $iso.FullName
        $Context = Confirm-Screen $Context $State -AllowMissingOobe:$manual
        # Hold only the first reboot so we can capture Setup's exit code and
        # flush the USB checkpoint before Windows leaves the down-level OS.
        $options = '/auto upgrade /quiet /eula accept /dynamicupdate disable /diagnosticprompt enable /noreboot'
        Write-Note 'LIVE = working without a reading. Percentages come from Setup.' Cyan
        Write-Note 'The loader ends at the first restart. Windows handles the rest.'
        Save-Checkpoint $State 'SetupRunning' $Context
        $code = Invoke-BenchProcess $path $options 'Windows Setup' -Setup
        if ($code -notin 0,3010) {
            Save-Checkpoint $State 'SetupFailed' $Context
            throw (Get-SetupFailure $code)
        }
        Save-Checkpoint $State 'Desktop' $Context
    } finally { Close-SetupMedia }
    Start-FirstRestart
}

function Invoke-Handoff {
    param($Context, $State, [ValidateSet('Audit','Oobe')][string]$To)
    # Sysprep can reboot before returning. This records the screen to wait for.
    # A later launch must prove a new boot, the live mode and desktop identity.
    Save-Checkpoint $State $To $Context
    if ($To -eq 'Oobe') {
        # Emergency copy for a VM snapshot whose matching USB state was lost.
        Write-Trace ('Final handoff ' + ($State | ConvertTo-Json -Compress))
    }
    try { Invoke-Reseal $To.ToLowerInvariant() }
    catch {
        $message = $_.Exception.Message
        Save-Checkpoint $State 'SysprepFailed' $Context
        throw "$message Check Sysprep\Panther before restoring the VM or F9 image."
    }
}

function Invoke-Checkpoint {
    param($Context, $State)
    if ($State.Phase -eq 'Complete') {
        Write-Note 'Already completed for this installation. No action taken.' Green
        return
    }
    $manualFinal = $State.Phase -eq 'Oobe' -and !$Context.Oobe
    Assert-Screen $Context $State -AllowMissingOobe:($State.Phase -eq 'Ready' -or $manualFinal)
    switch ($State.Phase) {
        { $_ -in 'Ready','SetupFailed' } {
            if ($State.Phase -eq 'SetupFailed') { Write-Note 'Previous Setup failed. Retry only after resolving its error.' Yellow }
            Invoke-Upgrade $Context $State
        }
        'Desktop' {
            Show-Stage 2 'Enter Audit Mode' 'On the Administrator desktop, cancel the Sysprep dialog.'
            Write-Note 'Confirm Setup finished and this is the defaultuser0 desktop.'
            Write-Note 'Do not restart back to OOBE yet.' Yellow
            if (!(Confirm-Step 'AUDIT')) { return }
            $Context = Confirm-Screen $Context $State
            $State.OldSid = $Context.TempSid
            Invoke-Handoff $Context $State 'Audit'
        }
        'Audit' {
            Show-Stage 3 'Remove the old defaultuser0' 'Wait for the first OOBE screen, then press Shift+F10.'
            Write-Note 'This removes the old account and its unloaded profile.' Yellow
            Write-Note 'Windows will restart directly into OOBE.'
            if (!(Confirm-Step 'DELETE')) { return }
            $Context = Confirm-Screen $Context $State
            Remove-AuditUser $Context $State
            $State.Removed = $true
            Invoke-Handoff $Context $State 'Oobe'
        }
        'Oobe' {
            Show-Stage 4 'Final OOBE  /  cleanup' 'Leave the unit on OOBE for the customer.'
            Assert-OldUserGone $State.OldSid
            Write-Note 'A replacement defaultuser0 exists. Windows owns this new account.' Green
            if ($manualFinal) {
                Write-Note 'Stage 3 was recorded and the account changed, but Windows reports OOBE off.' Yellow
                $answer = Read-Host '  Is the final Windows welcome screen visible and responding? [y/N]'
                if (([string]$answer).Trim() -ine 'Y') {
                    Write-Note 'Cancelled. Windows.old and the final checkpoint are unchanged.' Yellow
                    return
                }
                Write-Note 'Technician confirmed final OOBE for this launch.' Cyan
            }
            Write-Note 'Verify the welcome screen is working. This removes Windows.old,' Yellow
            Write-Note 'including prior files and the option to roll back Windows.' Yellow
            if (!(Confirm-Step 'CLEAN')) { return }
            $Context = Confirm-Screen $Context $State -AllowMissingOobe:$manualFinal
            Clear-UpgradeFiles $Context $State -AllowMissingOobe:$manualFinal
            Save-Checkpoint $State 'Complete' $Context
            Write-Note 'COMPLETE   Leave the laptop at the Windows welcome screen.' Green
            Write-KitHint 'Run POST_UPDATES.cmd for final fixes, or close and remove the USB.'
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
    if (!$Status) { Open-BenchLog $ctx }
    $state = Read-Checkpoint $ctx
    Show-Context $ctx $state
    if ($Status) {
        Write-Host "  $($ctx.Flags)"
        Write-Host "  ACTIVE $(@(Get-BusyTools) -join ', ')"
        Write-Host "  USB    $script:StatePath"
        if ($state.OldSid) { Write-Host "  OLD    $($state.OldSid)   Removed=$($state.Removed)" }
        Write-Host '  Read-only status. No changes made.' -ForegroundColor Cyan
        return
    }
    try {
        Invoke-Checkpoint $ctx $state
    }
    catch {
        if ($state.Phase -in 'SetupRunning','SetupFailed','Desktop') {
            Write-Note 'Setup logs: $WINDOWS.~BT\Sources\Panther and Windows\Logs\SetupDiag' Yellow
        }
        if ($state.Phase -eq 'SysprepFailed') { Write-Note "See $env:SystemRoot\System32\Sysprep\Panther\setuperr.log" Yellow }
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
