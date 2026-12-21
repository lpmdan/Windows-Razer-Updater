. "$PSScriptRoot\History.ps1"

# A receipt records what to verify after a reboot. It cannot authorize an
# installation, an account change or a restart. Never advance the setup state.
function New-UpdateRun {
    return @{
        Work=$false; Failed=$false; Reboot=$false; FullScan=$false; Blocked=$false
        Revision=0; Stack=''; DotNet=''; Companions=''; PendingSaved=$false; PreserveReceipt=$false
    }
}

function Read-UpdateReceipt {
    param($Context)
    $dir = Join-Path $script:Root 'STATE'
    $script:StatePath = Join-Path $dir ($Context.Unit + '.updates.json')
    Assert-KitPath $dir
    Assert-KitPath $script:StatePath
    try {
        if (Test-Path -LiteralPath ($script:StatePath + '.new')) { throw 'Interrupted receipt write in STATE. Preserve both files for review.' }
        if (!(Test-Path -LiteralPath $script:StatePath)) { return }
        $receipt = [IO.File]::ReadAllText($script:StatePath) | ConvertFrom-Json -ErrorAction Stop
        if ($receipt -isnot [pscustomobject] -or $receipt.Unit -isnot [string] -or $receipt.Unit -cne $Context.Unit -or
            $receipt.Schema -isnot [int] -or $receipt.Schema -ne 1 -or $receipt.Boot -isnot [long] -or $receipt.Boot -le 0 -or
            $receipt.Revision -isnot [int] -or $receipt.Revision -lt 0 -or
            $receipt.Stack -isnot [string] -or $receipt.DotNet -isnot [string] -or
            $receipt.Companions -isnot [string] -or ($receipt.Companions -and $receipt.Companions -notmatch '^\d{4}-\d\d-\d\d\z') -or
            ($receipt.Stack -and $receipt.Stack -notmatch '^26100\.\d+\.\d+\.\d+$') -or
            ($receipt.DotNet -and $receipt.DotNet -notmatch '^10\.0\.\d+\.\d+$')) { throw 'Unexpected restart record.' }
        if ($receipt.Companions -eq (Get-Date).ToString('yyyy-MM-dd')) { $script:Run.Companions = $receipt.Companions }
        foreach ($key in 'Revision','DotNet','Stack') { $script:Run[$key] = $receipt.$key }
        if ([math]::Abs($receipt.Boot - $Context.Boot) -lt 5) {
            $script:Run.Reboot = $true
            Write-UpdateMessage 'The previous pass is still waiting for a restart.' Yellow
            return
        }
        if (($receipt.Revision -and ($Context.BuildNumber -ne 26300 -or $Context.Revision -lt $receipt.Revision)) -or
            ($receipt.Stack -and (Get-InstalledPackageVersion Stack) -lt [version]$receipt.Stack) -or
            ($receipt.DotNet -and (Get-InstalledPackageVersion DotNet) -lt [version]$receipt.DotNet)) {
            $script:Run.Blocked = $true
            Write-UpdateMessage 'One or more previous fixes did not register after restart.' Yellow
            Write-UpdateMessage 'Automatic repeat blocked. Check option 2 or use option 5 for a confirmed USB retry.' Yellow
            Write-UpdateLog "Expected revision $($receipt.Revision) / .NET $($receipt.DotNet) / stack $($receipt.Stack)"
            return
        }
        if ($receipt.Revision -or $receipt.Stack -or $receipt.DotNet) {
            Write-UpdateMessage 'Restart confirmed. Previous USB targets verified.' Green
            Write-UpdateLog "Verified revision $($receipt.Revision) / .NET $($receipt.DotNet) / stack $($receipt.Stack)"
        } else { Write-UpdateMessage 'Restart confirmed. Checking for remaining fixes.' Green }
        $script:Run.Revision = 0
        $script:Run.Stack = ''
        $script:Run.DotNet = ''
        Remove-Item -LiteralPath $script:StatePath -Force -ErrorAction Stop
    } catch {
        $script:Run.PreserveReceipt = $true
        Write-UpdateMessage "Cannot verify the last restart. $($_.Exception.Message)" Yellow
        $script:Run.Blocked = $true
    }
}

function Save-UpdateReceipt {
    param($Context)
    if ($script:Run.PreserveReceipt) {
        Write-UpdateMessage 'Keeping the earlier receipt for review. Check the next build manually.' Yellow
        return
    }
    $record = [ordered]@{
        Schema=1; Unit=$Context.Unit; Boot=$Context.Boot; Revision=$script:Run.Revision
        Stack=$script:Run.Stack; DotNet=$script:Run.DotNet; Companions=$script:Run.Companions
    }
    try {
        $dir = Split-Path -Parent $script:StatePath
        foreach ($path in $dir,$script:StatePath,($script:StatePath + '.new')) { Assert-KitPath $path }
        $null = [IO.Directory]::CreateDirectory($dir)
        $next = $script:StatePath + '.new'
        $stream = [IO.File]::Open($next,'CreateNew','Write','None')
        try {
            $data = [Text.Encoding]::UTF8.GetBytes(($record | ConvertTo-Json -Compress))
            $stream.Write($data,0,$data.Length)
            $stream.Flush($true)
        } finally { $stream.Dispose() }
        Move-Item -LiteralPath $next -Destination $script:StatePath -Force -ErrorAction Stop
        $script:Run.PendingSaved = $true
    } catch { Write-UpdateMessage "Restart record unavailable. Check the build manually. $($_.Exception.Message)" Yellow }
}

function Show-RestartInstructions {
    param($Context)
    Write-KitRule
    Write-UpdateMessage 'RESTART NEEDED   Leave this USB and AC power connected.' Yellow
    Write-UpdateMessage 'At the welcome screen press Shift+F10 and run POST_UPDATES.cmd again.' Cyan
    Write-UpdateMessage 'Choose Y to verify the restart and pick up any remaining fixes.'
    Write-UpdateMessage 'For a later restart, close the tool and run shutdown /r /t 0'
    if (Test-UpdateBusy) { Write-UpdateMessage 'Let the other Windows tools finish before restarting.' Yellow; return }
    Save-UpdateReceipt $Context
    if (!(Read-KitYes 'Save your work first. Restart this laptop now?')) { Write-UpdateLog 'Restart deferred.'; return }
    if (Test-UpdateBusy) { throw 'Windows is busy. Finish the other installation before restarting.' }
    Write-UpdateMessage 'Restart requested. Let Windows finish before reopening this tool.' Cyan
    & "$env:SystemRoot\System32\shutdown.exe" /r /t 0
    if ($LASTEXITCODE) { throw 'Restart was not accepted. Close the tool and restart Windows normally.' }
}

function Get-PostContext {
    $ctx = Get-WindowsContext
    Assert-NoRecoveryOobe $ctx
    if (![Environment]::Is64BitProcess -or !$ctx.Elevated) { throw 'Use Shift+F10 at OOBE or Run as administrator.' }
    if ($ExpectedUnit -and $ctx.Unit -cne $ExpectedUnit) { throw 'This is a different installation. Run the launcher manually.' }
    $checkpoint = Read-Checkpoint $ctx
    if ($ctx.Audit -or $checkpoint.Phase -notin 'Ready','Complete','FeatureComplete','FeatureStopped') {
        throw 'Finish setup and Audit first. Run RUN_WORKFLOW.cmd status to check the next step.'
    }
    if ($FromWorkflow -and (!$ExpectedUnit -or $ctx.BuildNumber -ne 26300)) { throw 'Cannot confirm the completed setup. Check status.' }
    $script:Run.CompletedIso = $checkpoint.Phase -eq 'Complete' -and $ctx.Oobe -and !$ctx.OldWindows -and $ctx.BuildNumber -eq 26300
    return $ctx
}
