# Standalone diagnostics never read or advance workflow checkpoints.
function Assert-DebugScreen {
    param([int]$Number,$Context)
    Assert-NoRecoveryOobe $Context
    if (!$Context.Elevated) { throw 'Launch this tool as administrator.' }
    Assert-Idle
    if ($Number -in 2,3) { Assert-ResealReady $Context }
    else { Assert-UpdateIdle }
    $factory = $Context.TempSid -and $Context.DesktopSid -eq $Context.TempSid
    if ($Number -eq 1) {
        if ($Context.Hold) { throw $Context.Hold }
        if ((Get-UpgradeRoute $Context) -in 'Unsupported','Current' -or $Context.OldWindows -or $Context.Audit -or
            (!$factory -and (!$Context.Oobe -or $Context.DesktopSid))) { throw 'Use the first OOBE on an eligible older factory image.' }
    }
    if ($Number -eq 2 -and ($Context.Audit -or !$factory)) { throw 'Use the interactive defaultuser0 desktop.' }
    if ($Number -eq 3 -and (!$Context.Audit -or $Context.DesktopSid -ne $Context.AdminSid -or
        $Context.TokenSid -ne $Context.AdminSid -or !$Context.TempSid)) {
        throw 'Use the built-in Administrator in Audit Mode with the old temporary SID still present.'
    }
    if ($Number -eq 4 -and ($Context.Audit -or !$Context.TempSid -or (!$factory -and (!$Context.Oobe -or $Context.DesktopSid)))) {
        throw 'Use only at the final, working welcome screen. Preserve rollback files.'
    }
}

function Invoke-DebugStage {
    param([ValidateRange(1,4)][int]$Number,$Context)
    Write-Note "DEBUG   Stage $Number only. No workflow record, automatic resume or next step." Yellow
    if ($Number -eq 3) { Wait-AuditDialog $Context ([pscustomobject]@{Phase='Audit'}) }
    Assert-DebugScreen $Number $Context
    switch ($Number) {
        1 {
            $iso = Get-MediaFile
            Write-Note "Install from $($iso.Name) at the first OOBE. Y accepts the Microsoft terms." Yellow
            Write-Note 'Keep AC and USB attached. After personalization use debug Stage 2 on the desktop.'
            $question = 'Start the full ISO upgrade and restart?'
        }
        2 {
            Write-Note 'After restart, cancel the idle Sysprep dialog. Run debug Stage 3 in Audit Mode.'
            $question = 'Restart the defaultuser0 desktop into Audit Mode?'
        }
        3 {
            Write-Note "Current defaultuser0 SID  $($Context.TempSid)" Yellow
            Write-Note 'No saved identity check. Confirm this belongs to the old factory desktop.' Yellow
            Write-Note 'After restart check the new OOBE before using debug Stage 4.'
            $question = 'Delete that account and unloaded profile, then restart to OOBE?'
        }
        4 {
            Write-Note 'Verify the new OOBE responds with no password prompt. No stored SID comparison.' Yellow
            Write-Note 'Windows.old and rollback will be permanently lost. No account will be removed.' Yellow
            $question = 'At the working welcome screen, run permanent cleanup?'
        }
    }
    if (!(Read-KitYes $question)) { Write-Note "Debug stage $Number cancelled."; return }
    $now = Get-WindowsContext
    foreach ($field in 'Unit','Boot','TempSid','TokenSid','DesktopSid','BuildNumber','Revision') {
        if ($now.$field -ne $Context.$field) { throw 'Machine, boot or user changed. Reopen the debug stage.' }
    }
    Assert-DebugScreen $Number $now
    Write-Trace "Confirmed debug stage $Number"
    switch ($Number) {
        1 {
            try {
                $path = Open-SetupMedia $iso.FullName
                $options = '/auto upgrade /quiet /eula accept /dynamicupdate disable /diagnosticprompt enable /noreboot'
                $code = Invoke-BenchProcess $path $options 'Windows Setup' -Setup
                if ($code -notin 0,3010) { throw (Get-SetupFailure $code) }
            } finally { Close-SetupMedia }
            Start-FirstRestart
        }
        2 { Invoke-Reseal 'audit' }
        3 {
            Remove-TemporaryUser $now $now.TempSid
            Invoke-Reseal 'oobe'
        }
        4 {
            Invoke-UpgradeCleanup $now
            Write-Note 'Stage 4 complete. Use POST_UPDATES.cmd from Shift+F10 at OOBE.' Green
            Write-DriverReminder
        }
    }
}
