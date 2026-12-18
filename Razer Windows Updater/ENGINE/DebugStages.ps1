# Explicit stage launchers act only on the live machine. They do not resume
# the normal workflow, even when an older USB record or log exists.
function Invoke-DebugStage {
    param([ValidateRange(1,4)][int]$Number, $Context)
    if (!$Context.Elevated) { throw 'Launch this tool as administrator.' }
    Write-Note "DEBUG  Stage $Number only. Production checkpoints are ignored and unchanged." Yellow
    Assert-Idle
    switch ($Number) {
        1 {
            $iso = Get-MediaFile
            Write-Note "Run the in-place upgrade from $($iso.Name) and restart."
            Write-Note 'Starting confirms acceptance of the Microsoft license terms.' Yellow
            $word = 'START'
        }
        2 {
            Write-Note 'Restart this installation into Audit Mode.'
            $word = 'AUDIT'
        }
        3 {
            Write-Note 'Delete the local defaultuser0 account and unloaded profile, then restart to OOBE.' Yellow
            $word = 'DELETE'
        }
        4 {
            Write-Note 'Permanently remove Windows.old and upgrade files. Rollback will be lost.' Yellow
            Write-Note 'The current defaultuser0 account will be left alone.'
            $word = 'CLEAN'
        }
    }
    $answer = Read-Host "  Type $word to run stage $Number or press Enter to cancel"
    if (([string]$answer).Trim() -ine $word) { Write-Note "Debug stage $Number cancelled."; return }
    Write-Trace "Confirmed debug stage $Number"
    Assert-Idle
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
            $now = Get-WindowsContext
            if ($now.Unit -ne $Context.Unit -or $now.TempSid -ne $Context.TempSid) {
                throw 'The unit or user changed while awaiting confirmation. Reopen Stage 3.'
            }
            if ($now.TempSid) {
                Remove-TemporaryUser $now $now.TempSid
            } else {
                Write-Note 'No local defaultuser0 account found. Skipping account removal.'
            }
            Invoke-Reseal 'oobe'
        }
        4 {
            Invoke-UpgradeCleanup $Context
            Write-Note 'Stage 4 complete. Leave the unit on the Windows welcome screen.' Green
        }
    }
}
