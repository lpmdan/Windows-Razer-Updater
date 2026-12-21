# A release change and a monthly update are different operations. Use the
# 26H2 switch only on the documented shared platform, never on 26H1 or LTSC.
function Get-UpgradeRoute {
    param($Context)
    if ($Context.Evidence -eq 'Recovery OOBE') { return 'Recovery' }
    if ($Context.Architecture -ne 'AMD64' -or $Context.InstallType -ne 'Client' -or
        $Context.BuildNumber -gt 26300 -or $Context.BuildNumber -lt 10240) { return 'Unsupported' }
    if ($Context.BuildNumber -eq 26300) {
        if ($Context.Release -eq '26H2') { return 'Current' }
        return 'Unsupported'
    }
    if ($Context.Hold) { return 'Hold' }
    if ($Context.BuildNumber -in 26100,26200) {
        $version = if ($Context.BuildNumber -eq 26100) { '24H2' } else { '25H2' }
        if ($Context.Release -ne $version -or $Context.Edition -notin 'Core','CoreN','CoreSingleLanguage','Professional','ProfessionalN') {
            return 'Unsupported'
        }
        if ($Context.Revision -lt 9550) { return 'Prepare' }
        return 'Enable'
    }
    if ($Context.BuildNumber -gt 26100) { return 'Unsupported' }
    return 'ISO'
}

function Get-FeaturePreparation {
    param($Context,$Inventory)
    # The included December CU explicitly supports 24H2 and 25H2 with
    # KB5060842 or newer. A future Catalog listing for 26H2 alone cannot
    # establish that. Keep the fixed, documented fallback across refreshes.
    $cu = $Inventory.Cumulative
    $target = @($cu.Files | Where-Object KB -EQ $cu.KB)
    if ($Context.Revision -ge 4349 -and $cu.KB -eq 'KB5143899' -and $cu.Revision -eq 10253 -and
        $target.Count -eq 1 -and $target[0].SHA256 -eq '9E2EA74F98FF9C26788D9CF313F7F1666EBAA59B3410B0BAF5F7BFA2031B12FF') {
        return 'Cumulative'
    }
    if ($Inventory.Baseline.KB -ne 'KB5124010' -or $Inventory.Baseline.Revision -ne 9550) {
        throw 'The approved 24H2 / 25H2 prerequisite is missing.'
    }
    return 'Baseline'
}

function Get-FeaturePlan {
    param($Context,[string]$Route)
    $plan = [pscustomobject]@{ Kind='Enablement'; KB='KB5121794'; Stack=$false; Inventory=$null }
    if ($Route -eq 'Prepare') {
        $plan.Inventory = Get-KitInventory (Join-Path $script:Root 'POST_UPDATES')
        $plan.Kind = Get-FeaturePreparation $Context $plan.Inventory
        $plan.KB = $plan.Inventory.($plan.Kind).KB
        $plan.Stack = $plan.Kind -eq 'Cumulative' -and (Get-InstalledPackageVersion Stack) -lt [version]'26100.9971.0.0'
    }
    return $plan
}

function Assert-FeatureFiles {
    param($Plan)
    $path = Test-PlatformFile 'Enablement'
    $stack = $null
    if ($Plan.Stack) { $stack = Test-PlatformFile 'Stack' }
    if ($Plan.Kind -ne 'Enablement') {
        $dir = Join-Path $script:Root 'POST_UPDATES'
        $path = Test-PackageSet $dir $Plan.Kind $Plan.Inventory
    }
    return [pscustomobject]@{ Path=$path; Stack=$stack }
}

function Invoke-FeatureStep {
    param($Context,$State,[ValidateSet('Prepare','Enable')][string]$Route)
    Assert-UpdateIdle
    try { $plan = Get-FeaturePlan $Context $Route }
    catch {
        Write-Note "Unable to plan the package upgrade. $($_.Exception.Message)" Yellow
        Invoke-Upgrade $Context $State
        return
    }
    $preparing = $Route -eq 'Prepare'
    $manual = !$Context.Oobe
    $phase = if ($preparing) { 'FeaturePrep' } else { 'FeatureSwitch' }
    Write-KitRule
    Write-Note "FAST PATH   $($Context.Release)  /  Windows 11 26H2" Green
    if ($preparing) {
        if ($plan.Stack) { Write-Note 'First prepare the servicing stack (KB5135565).' }
        Write-Note "Install $($plan.KB) from this USB to meet the 26H2 prerequisite."
        if ($plan.Kind -eq 'Cumulative') { Write-Note 'This also covers the main monthly Windows package.' Green }
        Write-Note 'After restart, run this launcher again for the small 26H2 switch.' Cyan
    } else {
        Write-Note 'The Windows baseline is ready. Use the small 26H2 package (KB5121794).'
        Write-Note 'After restart, return here to verify build 26300 and finish updates.' Cyan
    }
    Write-Note 'Keep AC power and this USB connected. No ISO, Audit or account removal.'
    Write-Note 'This offline path cannot check every Windows Update compatibility hold.' Yellow
    Write-Note 'Use only on an approved factory-reset model. Y accepts the license terms.'
    if ($manual) { Write-Note 'Welcome screen unconfirmed. Continue only at the visible, working first OOBE.' Yellow }
    if (!(Confirm-Step 'At the welcome screen, install this step and restart?')) { return }
    if ($plan.Stack -and !(Confirm-UsbRetry 'KB5135565')) { return }
    if (!(Confirm-UsbRetry $plan.KB)) { return }
    try { $files = Assert-FeatureFiles $plan }
    catch {
        Write-Note "Fast path unavailable. $($_.Exception.Message)" Yellow
        Write-Note 'No package was started. The ISO upgrade is still available.' Cyan
        Invoke-Upgrade $Context $State
        return
    }
    $now = Confirm-Screen $Context $State -AllowMissingOobe:$manual
    if ((Get-UpgradeRoute $now) -ne $Route) { throw 'Eligibility changed. Check status and reopen the launcher.' }
    Assert-UpdateIdle
    $State | Add-Member NoteProperty SourceBuild ([int]$now.BuildNumber) -Force
    if ($files.Stack) {
        Save-Checkpoint $State 'FeatureStack' $now
        Write-Note 'Installing the required Microsoft servicing stack...' Cyan
        Save-UpdateAttempt 'USB/KB5135565' 'KB5135565' Started Stack '26100.10248.1.15'
        $code = Install-CachedPackage $files.Stack
        Write-Trace ('FeatureStack DISM exit 0x{0:X8}' -f $code)
        if ($code -notin 0,3010) {
            Save-UpdateAttempt 'USB/KB5135565' 'KB5135565' Failed Stack '26100.10248.1.15'
            Save-Checkpoint $State 'FeatureStopped' $now
            throw (Get-ServicingFailure $code)
        }
        if ($code -eq 3010 -or (Test-RestartNeeded)) {
            Save-UpdateAttempt 'USB/KB5135565' 'KB5135565' Restart Stack '26100.10248.1.15'
            Write-Note 'Finish the stack restart, then reopen RUN_WORKFLOW.cmd.' Yellow
            Start-FirstRestart
            return
        }
        $stackVersion = Get-InstalledPackageVersion Stack
        if ($stackVersion -lt [version]'26100.9971.0.0') {
            Save-UpdateAttempt 'USB/KB5135565' 'KB5135565' Failed Stack '26100.10248.1.15'
            Save-Checkpoint $State 'FeatureStopped' $now
            throw 'The servicing stack is still below the minimum. Use Windows Update or the ISO fallback.'
        }
        $stackResult = if ($stackVersion -ge [version]'26100.10248.1.15') { 'Verified' } else { 'Accepted' }
        Save-UpdateAttempt 'USB/KB5135565' 'KB5135565' $stackResult Stack '26100.10248.1.15'
    }
    Assert-UpdateIdle
    Save-Checkpoint $State $phase $now
    Write-Note "Installing $($plan.KB). Wait for the result." Cyan
    $kind = if ($preparing) { 'Windows' } else { 'Enablement' }
    $target = if ($preparing) { [string]$plan.Inventory.($plan.Kind).Revision } else { '26300' }
    Save-UpdateAttempt "USB/$($plan.KB)" $plan.KB Started $kind $target
    $code = Install-CachedPackage $files.Path
    Write-Trace ('{0} DISM exit 0x{1:X8}' -f $phase,$code)
    if ($code -notin 0,3010) {
        Save-UpdateAttempt "USB/$($plan.KB)" $plan.KB Failed $kind $target
        Save-Checkpoint $State 'FeatureStopped' $now
        Write-Note 'Resolve any restart first. Reopen RUN_WORKFLOW.cmd for the ISO fallback.' Yellow
        throw (Get-ServicingFailure $code)
    }
    Save-UpdateAttempt "USB/$($plan.KB)" $plan.KB Restart $kind $target
    Write-Note 'At the welcome screen press Shift+F10 and reopen RUN_WORKFLOW.cmd.' Cyan
    Start-FirstRestart
}

function Invoke-FeatureRoute {
    param($Context,$State,[switch]$UseIso)
    $route = Get-UpgradeRoute $Context
    Write-Trace "Route $route / checkpoint $($State.Phase)"
    if ($route -eq 'Hold') { throw $Context.Hold }
    if ($route -eq 'Unsupported') {
        throw 'This release, edition or CPU is outside the approved x64 upgrade path. Check status and use Windows Update.'
    }
    if ($route -eq 'Current') {
        if ($State.Phase -like 'Feature*') {
            if ($Context.Revision -lt 9550) { throw 'The enabled build is below the required baseline. Check Windows Update.' }
            Save-Checkpoint $State 'FeatureComplete' $Context
            Sync-UsbHistory (Get-UpdateOs)
        }
        Write-Note '26H2 VERIFIED   Build 26300. No in-place upgrade or reseal needed.' Green
        Offer-PostUpdates $Context
        return
    }
    if ($State.Phase -eq 'FeatureComplete') { throw 'Expected Windows 11 26H2. Review the earlier change before retrying.' }
    $stackMissing = $State.Phase -eq 'FeatureStack' -and (Get-InstalledPackageVersion Stack) -lt [version]'26100.9971.0.0'
    if ($stackMissing -or $State.Phase -in 'FeatureStopped','FeatureSwitch' -or ($State.Phase -eq 'FeaturePrep' -and $route -ne 'Enable')) {
        Write-Note 'The expected feature build was not reached. No automatic repeat.' Yellow
        Write-Note 'After checking servicing logs you may use the full ISO instead.'
        Assert-UpdateIdle
        $UseIso = $true
    }
    if ($UseIso -or $route -eq 'ISO' -or $State.Phase -eq 'SetupFailed') { Invoke-Upgrade $Context $State }
    else { Invoke-FeatureStep $Context $State $route }
}
