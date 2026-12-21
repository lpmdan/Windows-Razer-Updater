# Read-only diagnostics. No file extraction, network, sign-in or state changes.
function Show-ServicingStatus {
    param($Context)
    $root = $PSScriptRoot
    $os = Get-UpdateOs
    $restart = Test-RestartNeeded
    Write-KitRule
    Write-KitField 'Windows' "$($os.Release)   /   $($os.Build).$($os.Revision)   /   $($os.Architecture)"
    Write-KitField 'Restart pending' ([string]$restart)
    Write-KitField 'Setup tools active' ([string](Test-UpdateBusy))
    if (!$Context) {
        try { $Context = Get-WindowsContext }
        catch { Write-KitField 'Unit history' 'Unit identity unavailable' Yellow }
    }
    if ($Context.Evidence -eq 'Recovery OOBE') {
        try { Assert-NoRecoveryOobe $Context } catch { Write-KitField 'Recovery' $_.Exception.Message Yellow }
        return
    }
    if ($os.Architecture -eq 'AMD64' -and $os.Build -in 26100,26200,26300) {
        foreach ($kind in 'Stack','DotNet') {
            $label = if ($kind -eq 'Stack') { 'Installed stack' } else { 'Installed .NET' }
            try {
                $installed = Get-InstalledPackageVersion $kind
                if ($installed.Major) { Write-KitField $label ([string]$installed) }
                else { Write-KitField $label 'No matching CBS package found' Yellow }
            } catch { Write-KitField $label 'Unavailable' Yellow }
        }
    }
    try {
        $inventory = Get-KitInventory $root
        Write-KitField 'USB Windows' "$($inventory.Cumulative.KB)   /   build $($inventory.Build).$($inventory.Cumulative.Revision)"
        Write-KitField 'USB .NET' "$($inventory.DotNet.KB)   /   $($inventory.DotNet.Date)"
        if ($restart) { Write-KitHint 'Finish the restart before selecting another package.' }
        elseif (Test-MonthlyPlatform $os $inventory) {
            $win = Get-WindowsTarget $os $inventory
            if ($win) {
                Write-KitField 'Next Windows fix' "$($win.KB)   /   $($win.Label)" Green
                if ($win.Folder -eq 'Cumulative' -and (Get-InstalledPackageVersion Stack) -lt [version]'26100.9971.0.0') {
                    Write-KitField 'Stack first' (Get-PlatformPackage Stack).KB Yellow
                }
            } else { Write-KitField 'Windows USB fixes' 'Current or newer' Green }
        } elseif ($Context -and (Get-Command Get-UpgradeRoute -CommandType Function -ErrorAction SilentlyContinue) -and
            (Get-UpgradeRoute $Context) -in 'Prepare','Enable') {
            $plan = Get-FeaturePlan $Context (Get-UpgradeRoute $Context)
            if ($plan.Stack) { Write-KitField 'Stack first' (Get-PlatformPackage Stack).KB Yellow }
            Write-KitField 'First package' "$($plan.KB)   /   $($plan.Kind)" Green
        } else { Write-KitHint 'Check RUN_WORKFLOW.cmd status before applying offline packages.' }
    } catch { Write-KitField 'USB package check' $_.Exception.Message Yellow }
    if ($Context) {
        try {
            Initialize-UpdateHistory $Context
            Show-UpdateHistory
            $activation = Get-UpdateAttempt 'Activation/Windows'
            if ($activation) { Write-KitField 'Last license check' "$($activation.Status)   $($activation.Utc)" }
        } catch { Write-KitField 'Unit history' 'Unavailable. Review STATE and LOGS.' Yellow }
        finally { $script:AttemptBook = $null }
        $record = Join-Path (Split-Path -Parent $root) ("STATE\{0}.updates.json" -f $Context.Unit)
        if (Test-Path -LiteralPath ($record + '.new')) { Write-KitField 'Restart receipt' 'Interrupted write. Keep both files for review.' Yellow }
        elseif ([IO.File]::Exists($record)) { Write-KitHint 'A restart receipt is waiting. Use POST_UPDATES.cmd to check it.' }
        if (Get-Command Get-BenchReminder -CommandType Function -ErrorAction SilentlyContinue) {
            try {
                $r = Get-BenchReminder $Context.Unit
                $current = (Get-ItemProperty -LiteralPath $r.Key -Name $r.Name -ErrorAction SilentlyContinue).($r.Name)
                $file = [IO.File]::Exists($r.File)
                if ($current -ceq $r.Command -and $file) { Write-KitField 'Desktop reminder' 'One sign-in request pending' }
                elseif ($current -or $file) { Write-KitField 'Desktop reminder' 'Incomplete or already launched. Use the manual launcher.' Yellow }
            } catch { Write-KitField 'Desktop reminder' 'Unavailable. Run manually if needed.' Yellow }
        }
    }
    Write-KitHint 'Use POST_UPDATES.cmd verify for a full file check.'
}
