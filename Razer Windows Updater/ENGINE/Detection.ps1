# OOBEInProgress can be zero while the welcome experience owns a real shell.
# Microsoft's OOBEComplete API reports completion, not window visibility.
function Get-OobeComplete {
    try {
        if (!('Bench.Welcome' -as [type])) {
            Add-Type -Namespace Bench -Name Welcome -MemberDefinition @"
[System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError=true)]
public static extern bool OOBEComplete(out bool completed);
"@ -ErrorAction Stop
        }
        $done = $false
        if ([Bench.Welcome]::OOBEComplete([ref]$done)) { return $done }
    } catch { } # Missing export or constrained language. Keep the other signals.
    return $null
}

function Get-SetupImageState {
    # Get-ItemPropertyValue throws for an absent value in Windows PowerShell
    # even with SilentlyContinue. OEM images can omit this optional signal.
    $state = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Setup\State' -ErrorAction SilentlyContinue
    return [string]$state.ImageState
}

function Get-RecoveryOobeFlag {
    # Observed on a real recovery welcome screen in our disposable VM.
    # This is an extra stop signal, never permission to advance a phase.
    $oobe = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\OOBE' -ErrorAction SilentlyContinue
    return $oobe.RecoveryOOBEEnabled -eq 1
}

function Assert-NoRecoveryOobe {
    param($Context)
    if ($Context.Evidence -eq 'Recovery OOBE') {
        throw 'Windows is in recovery OOBE. Do not hand off, delete accounts or clean rollback. Connect AC and a network and follow the Windows recovery screen. If it loops, keep the logs for your lead.'
    }
}

function Get-WelcomeEvidence {
    param($Setup, [string[]]$Hosts, $ApiComplete, [bool]$Audit, [string]$DesktopSid, [string]$TempSid, [string]$TokenSid, [bool]$Recovery=$false)
    if ($Recovery -and $Setup.OOBEInProgress -eq 1 -and ($Hosts -contains 'msoobe' -or $Hosts -contains 'oobeldr')) {
        return 'Recovery OOBE'
    }
    if ($Audit) { return 'Audit' }
    if ($Setup.OOBEInProgress -eq 1) { return 'Setup flag' }
    if ($Hosts -contains 'msoobe') { return 'Windows Welcome' }
    $factory = $TempSid -and $DesktopSid -eq $TempSid
    $hosted = @($Hosts | Where-Object { $_ -in 'CloudExperienceHost','CloudExperienceHostBroker',
        'OOBENetworkConnectionFlow','OOBEUserBroker','OOBEHost','OOBEShellHost','OOBEExperienceHost' }).Count -gt 0
    if ($hosted -and ($Setup.SystemSetupInProgress -eq 1 -or $factory)) { return 'Welcome host' }
    if ($ApiComplete -is [bool] -and !$ApiComplete -and ($factory -or $TokenSid -eq 'S-1-5-18')) { return 'OOBE API' }
    # A temporary desktop or UserOOBEBroker alone also occurs after Setup.
    if ($factory) { return 'Temporary desktop' }
    return 'Unknown'
}

function Get-FeatureHold {
    $base = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags'
    $target = Get-ItemProperty -LiteralPath "$base\TargetVersionUpgradeExperienceIndicators\GE26H2" -ErrorAction SilentlyContinue
    $general = Get-ItemProperty -LiteralPath "$base\Appraiser\GWX" -ErrorAction SilentlyContinue
    if ($target.UpgEx -eq 'Red' -or [string]$target.GStatus -eq '0' -or [string]$general.GStatus -eq '0') {
        return 'Windows reports a compatibility hold. Use Windows Update when the hold clears.'
    }
    return ''
}
