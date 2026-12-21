# Use the installed license only. Never retrieve, install or log a product key.
function Test-ActivationNetwork {
    try {
        if (!(Test-UpdateNetwork)) { return $false }
        $profiles = Get-NetConnectionProfile -ErrorAction Stop
        return [bool]@($profiles | Where-Object {
            $_.IPv4Connectivity -eq 'Internet' -or $_.IPv6Connectivity -eq 'Internet'
        }).Count
    } catch { return $false }
}

function Invoke-LicenseCommand {
    param([ValidateSet('/ato','/xpr')][string]$Option)
    $system = Join-Path $env:SystemRoot 'System32'
    $lines = & "$system\cscript.exe" //NoLogo //T:90 "$system\slmgr.vbs" $Option 2>&1
    $code = $LASTEXITCODE
    $message = (($lines -join ' ') -replace '\s+',' ').Trim()
    $message = $message -replace '(?i)\b(?:[a-z0-9]{5}-){4}[a-z0-9]{5}\b','[redacted]'
    return [pscustomobject]@{ Code=$code; Text=$message }
}

function Get-WindowsLicenseState {
    # An exit code from the script host alone cannot prove activation.
    $filter = "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL AND LicenseIsAddon=FALSE"
    $products = @(Get-CimInstance -ClassName SoftwareLicensingProduct -Filter $filter -Property LicenseStatus -OperationTimeoutSec 20 -ErrorAction Stop)
    if ($products.Count -ne 1 -or $null -eq $products[0].LicenseStatus) { return 'Unknown' }
    switch ([int]$products[0].LicenseStatus) {
        0 { 'Unlicensed' }
        1 { 'Licensed' }
        2 { 'Initial grace period' }
        3 { 'Additional grace period' }
        4 { 'Non-genuine grace period' }
        5 { 'Notification' }
        6 { 'Extended grace period' }
        default { 'Unknown' }
    }
}

function Invoke-BenchActivation {
    if (!(Test-ActivationNetwork)) {
        Write-Note 'OFFLINE   Activation and license check skipped. Connect and reopen RUN_WORKFLOW.cmd at final OOBE.' Yellow
        return
    }
    $prior = Get-UpdateAttempt 'Activation/Windows'
    if ($prior.Status -eq 'Verified') {
        Write-Note "Windows activation previously confirmed on $($prior.Utc)." Green
        return
    }
    Write-Note 'ONLINE   Activating Windows with the existing license. No key changes.' Cyan
    foreach ($option in '/ato','/xpr') {
        if ($option -eq '/xpr' -and !(Test-ActivationNetwork)) {
            Write-Note 'CHECK SKIPPED   Connection lost. Reopen RUN_WORKFLOW.cmd when online.' Yellow
            return
        }
        $label = if ($option -eq '/ato') { 'ACTIVATION' } else { 'LICENSE CHECK' }
        try {
            $result = Invoke-LicenseCommand $option
            $color = if ($result.Code -eq 0) { 'White' } else { 'Yellow' }
            Write-Note ('{0}   {1} exit 0x{2:X8}   {3}' -f $label,$option,$result.Code,$result.Text) $color
        } catch { Write-Note "$label   $option failed. $($_.Exception.Message)" Yellow }
    }
    try { $state = Get-WindowsLicenseState }
    catch { $state = 'Unknown'; Write-Trace "License query failed. $($_.Exception.Message)" }
    if ($state -eq 'Licensed') {
        Write-Note 'CONFIRMED   Windows is activated.' Green
        Save-UpdateAttempt 'Activation/Windows' 'Windows license' Verified
    } else {
        Write-Note "REVIEW   Windows license status is $state. Check Settings > System > Activation before handoff." Yellow
        Save-UpdateAttempt 'Activation/Windows' 'Windows license' Failed
    }
}
