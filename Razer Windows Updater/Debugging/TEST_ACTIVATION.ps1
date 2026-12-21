#requires -Version 5.1
# No network, WMI, licensing or Windows Update calls. Replace each boundary.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\..\POST_UPDATES\Platform.ps1"
. "$PSScriptRoot\..\ENGINE\Activation.ps1"
$script:Count=0
function Check {
    param([bool]$Pass,[string]$Name)
    if (!$Pass) { throw "FAIL  $Name" }
    $script:Count++
    Write-Host "  PASS  $Name" -ForegroundColor Green
}
$lab=@{ Network=$false; Profile='Internet'; IPv6='Disconnected'; Calls=@(); Notes=@(); States=@(1); Reads=0 }
function Test-UpdateNetwork { $lab.Network }
function Get-NetConnectionProfile {
    if ($lab.Profile -eq 'Unavailable') { throw 'NCSI unavailable' }
    [pscustomobject]@{IPv4Connectivity=$lab.Profile; IPv6Connectivity=$lab.IPv6}
}
function Get-CimInstance {
    param($ClassName,$Filter,$Property)
    $lab.Reads++
    $lab.Filter = $Filter
    if ($ClassName -ne 'SoftwareLicensingProduct' -or $Property -ne 'LicenseStatus') { throw 'Unexpected license request' }
    foreach ($state in $lab.States) { [pscustomobject]@{LicenseStatus=$state} }
}
function Invoke-LicenseCommand {
    param($Option)
    $lab.Calls += $Option
    if ($lab.Drop) { $lab.Network=$false }
    if ($Option -eq $lab.Failure) { throw 'Command unavailable' }
    return [pscustomobject]@{Code=$lab.Code; Text="response $Option"}
}
function Get-UpdateAttempt { $lab.Prior }
function Save-UpdateAttempt { param($Key,$Label,$Status) $lab.Saved=$Status }
function Write-Note { param($Text) $lab.Notes += $Text }
function Write-Trace {}
function Write-UpdateLog {}
Invoke-BenchActivation
Check (!$lab.Calls.Count -and !$lab.Reads -and [bool]($lab.Notes -match 'OFFLINE')) 'Offline skips both license commands and WMI'
$lab.Network=$true
foreach ($profile in 'LocalNetwork','Subnet','Unavailable') {
    $lab.Profile=$profile
    Invoke-BenchActivation
    Check (!$lab.Calls.Count -and !$lab.Reads) "$profile never triggers activation"
}
$lab.IPv6='Internet'
$lab.Profile='Disconnected'
$lab.Code=0
Invoke-BenchActivation
Check (($lab.Calls -join ',') -eq '/ato,/xpr' -and $lab.Saved -eq 'Verified') 'IPv6 Internet triggers activation then independent verification'
Check ([bool]($lab.Notes -match 'ACTIVATION .*response /ato') -and [bool]($lab.Notes -match 'LICENSE CHECK .*response /xpr')) 'Both command results reach the technician'
Check ($lab.Filter -match '55c92734' -and $lab.Filter -match 'LicenseIsAddon=FALSE') 'Only Windows primary licenses are queried'
$lab.Prior = @{Status='Verified'; Utc='2026-12-20T12:00:00Z'}
Invoke-BenchActivation
Check ($lab.Calls.Count -eq 2) 'Verified activation is not rerun with every post-update launch'
$lab.Prior=$null
$lab.States=@(0)
$lab.Calls=@()
$lab.Notes=@()
Invoke-BenchActivation
Check ($lab.Saved -eq 'Failed' -and [bool]($lab.Notes -match 'Unlicensed')) 'A zero script exit alone cannot prove activation'
$lab.States=@(1,0)
Check ((Get-WindowsLicenseState) -eq 'Unknown') 'Ambiguous licensing state cannot be reported as activated'
$lab.States=@(5)
$lab.Failure='/ato'
$lab.Notes=@()
Invoke-BenchActivation
Check ([bool]($lab.Notes -match '/ato failed') -and [bool]($lab.Notes -match 'response /xpr') -and
    [bool]($lab.Notes -match 'Notification')) 'A failed activation command still permits a separate status check'
$lab.Failure=''
$lab.Code=0xC004F074
$lab.Notes=@()
Invoke-BenchActivation
Check ([bool]($lab.Notes -match '0xC004F074')) 'Exit failures are printed in hexadecimal'
$lab.Drop=$true
$lab.Calls=@()
$before=$lab.Reads
Invoke-BenchActivation
Check (($lab.Calls -join ',') -eq '/ato' -and $lab.Reads -eq $before) 'Losing Internet before verification skips remaining checks'
function Get-Process {}
function New-Object {
    param($ComObject)
    if ($ComObject -ne 'Microsoft.Update.Session') { throw 'Wrong COM class' }
    $session=[pscustomobject]@{}
    $session | Add-Member ScriptMethod CreateUpdateInstaller { return @{IsBusy=$lab.Busy} }
    return $session
}
$lab.Busy=$true
Check (Test-UpdateBusy) 'Background Windows Update installation is detected even without DISM'
$lab.Busy=$false
Check (!(Test-UpdateBusy)) 'An idle Windows Update session leaves manual servicing available'
Write-Host "  $script:Count activation and network checks passed. No real licensing or Windows Update calls." -ForegroundColor Cyan
