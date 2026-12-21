#requires -Version 5.1
# The real router and USB checkpoint code run on invented machine identities.
# No task, Windows installer, account operation, restart or network request.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\ENGINE\Razer-4StepWorkflow.ps1"
$script:Checks = 0
function Check {
    param([bool]$Ok,[string]$Label)
    if (!$Ok) { throw "FAIL  $Label" }
    $script:Checks++
    Write-Host "  PASS  $Label" -ForegroundColor Green
}
function Expect-Stop {
    param([scriptblock]$Action,[string]$Pattern)
    $why = ''
    try { & $Action } catch { $why = $_.Exception.Message }
    if ($why -notmatch $Pattern) { throw "Expected '$Pattern'. Got '$why'." }
    Check $true "Guard  $Pattern"
}
function New-Context {
    param([int]$Build,[int]$Revision,[string]$Version)
    $machine = 'S-1-5-21-11223344-44556677-88990011'
    [pscustomobject]@{
        BuildNumber=$Build; Revision=$Revision; Release=$Version; InstallType='Client'; Edition='Core'
        Unit=Get-UnitKey $machine ([guid]::NewGuid().ToString()); Architecture='AMD64'; Hold=''
        Boot=63900000000L; AdminSid="$machine-500"; TempSid="$machine-1000"
        DesktopSid="$machine-1000"; TokenSid="$machine-1000"
        Oobe=$true; Audit=$false; Elevated=$true; OldWindows=$false
    }
}

$inventory = Get-KitInventory (Join-Path $script:Root 'POST_UPDATES')
$production = $script:Root
$script:Root = Join-Path ([IO.Path]::GetTempPath()) ('RazerFeature-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory((Join-Path $script:Root 'STATE'))
$lab = @{ Answer='Y'; Calls=@(); Reboots=0; Code=3010; StackCode=0; Stack=[version]'26100.9441.1.11'
    Offers=0; Isos=0; Busy=$false; Pending=$false; Fail=''; Hooks=@() }

function Write-Trace {}
function Write-Note {}
function Write-KitRule {}
function Get-WindowsContext { $ctx }
function Get-BusyTools { if ($lab.Busy) { 'dism' } }
function Test-UpdateBusy { $lab.Busy }
function Test-RestartNeeded { $lab.Pending }
function Get-InstalledPackageVersion { $lab.Stack }
function Get-KitInventory { $inventory }
function Test-PackageSet { param($Root,$Folder) if ($Folder -eq $lab.Fail) { throw 'Invalid set' }; return "$Folder.msu" }
function Test-PlatformFile { param($Kind) if ($Kind -eq $lab.Fail) { throw 'Failed platform hash' }; return "$Kind.test" }
function Read-Host { $lab.Answer }
function Request-BenchResume { param($Context,$State) $lab.Hooks += $State.Phase }
function Clear-BenchResume { throw 'Unexpected scheduler call' }
function Start-FirstRestart { $lab.Reboots++ }
function Install-CachedPackage {
    param($File)
    $lab.Calls += $File
    if ($File -eq 'Stack.test') {
        if (!$lab.StackCode) { $lab.Stack = [version]'26100.10248.1.1' }
        return $lab.StackCode
    }
    return $lab.Code
}
function Invoke-Upgrade { $lab.Isos++ }
function Offer-PostUpdates { $lab.Offers++ }
function Invoke-Handoff { throw 'Unexpected reseal' }
function Remove-TemporaryUser { throw 'Unexpected removal' }
function Invoke-ServicingProcess { throw 'Unexpected installer' }
function Clear-UpgradeFiles { throw 'Unexpected cleanup' }

try {
    foreach ($row in @(
        @(22000,1,'21H2','ISO'),@(22631,5510,'23H2','ISO'),@(26100,3476,'24H2','Prepare'),
        @(26100,9550,'24H2','Enable'),@(26200,9549,'25H2','Prepare'),@(26200,10253,'25H2','Enable'),
        @(26300,9457,'26H2','Current'),@(28000,1,'26H1','Unsupported'),@(26200,9000,'24H2','Unsupported'),
        @(26300,9457,'Dev','Unsupported'),@(26220,1,'25H2','Unsupported')
    )) {
        $ctx = New-Context $row[0] $row[1] $row[2]
        Check ((Get-UpgradeRoute $ctx) -eq $row[3]) "$($row[0]).$($row[1]) $($row[2]) chooses $($row[3])"
    }
    $ctx = New-Context 26100 3476 '24H2'
    $ctx.Hold = 'Test compatibility hold'
    Expect-Stop { Invoke-Checkpoint $ctx (Read-Checkpoint $ctx) } 'compatibility hold'
    $ctx.Hold = ''
    $ctx.Edition = 'EnterpriseS'
    Check ((Get-UpgradeRoute $ctx) -eq 'Unsupported') 'Do not enable LTSC'
    $ctx.Edition = 'Professional'
    $ctx.Architecture = 'ARM64'
    Check ((Get-UpgradeRoute $ctx) -eq 'Unsupported') 'No x64 package on ARM'
    $ctx.Architecture = 'AMD64'
    $ctx.InstallType = 'Server'
    Check ((Get-UpgradeRoute $ctx) -eq 'Unsupported') 'No client upgrade on Server'
    $ctx.InstallType = 'Client'
    $lab.Pending = $true
    Expect-Stop { Invoke-Checkpoint $ctx (Read-Checkpoint $ctx) } 'pending restart'
    $lab.Pending = $false
    foreach ($answer in 'n','no','','START','audit','delete','clean','install','YY','1') {
        $lab.Answer = $answer
        Invoke-Checkpoint $ctx (Read-Checkpoint $ctx)
        Check (!$lab.Calls.Count -and !$lab.Reboots -and !(Test-Path -LiteralPath $script:StatePath)) "No approval for '$answer'"
    }
    $lab.Answer = ' yes '
    Invoke-Checkpoint $ctx (Read-Checkpoint $ctx)
    $state = Read-Checkpoint $ctx
    Check ($lab.Calls[0] -eq 'Baseline.msu' -and $state.Phase -eq 'FeaturePrep' -and $state.SourceBuild -eq 26100) 'Blade 18 source build takes the conservative prerequisite'
    Check ($lab.Reboots -eq 1 -and !$lab.Hooks.Count) 'Restart into OOBE without adding a logon task'
    Expect-Stop { Invoke-Checkpoint $ctx $state } 'previous boot'
    $ctx.Boot += 200
    $ctx.Revision = 9550
    $lab.Answer = 'Y'
    Invoke-Checkpoint $ctx $state
    $state = Read-Checkpoint $ctx
    Check ($state.Phase -eq 'FeatureSwitch' -and $lab.Calls[-1] -eq 'Enablement.test') 'Installed prerequisite unlocks the small 26H2 switch'
    $ctx.Boot += 200
    $ctx.BuildNumber = 26300
    $ctx.Release = '26H2'
    Invoke-Checkpoint $ctx $state
    Check ((Read-Checkpoint $ctx).Phase -eq 'FeatureComplete' -and $lab.Offers -eq 1 -and !$lab.Isos) 'Only verified 26H2 offers post updates'
    Check (!$state.Removed -and !$state.OldSid -and !$state.Preset) 'Feature switch never records deletion or rollback cleanup'
    $state.SourceBuild = 26300
    Expect-Stop { Assert-CheckpointData $state $ctx } 'feature update checkpoint'

    $ctx = New-Context 26200 9550 '25H2'
    $lab.Calls = @()
    $lab.Code = 0
    Invoke-Checkpoint $ctx (Read-Checkpoint $ctx)
    Check ($lab.Calls.Count -eq 1 -and $lab.Calls[0] -eq 'Enablement.test' -and $lab.Reboots -eq 3) 'Ready 25H2 needs one step even on exit zero'
    $ctx.Boot += 200
    Invoke-Checkpoint $ctx (Read-Checkpoint $ctx)
    Check ($lab.Isos -eq 1 -and $lab.Calls.Count -eq 1) 'A rolled-back switch offers the ISO without repeating itself'
    $ctx = New-Context 26200 10000 '25H2'
    $lab.Fail = 'Enablement'
    Invoke-Checkpoint $ctx (Read-Checkpoint $ctx)
    Check ($lab.Isos -eq 2 -and $lab.Calls.Count -eq 1) 'Missing fast-path media offers full Setup'
    $lab.Fail = ''
    $lab.Code = 0x800F081E
    Expect-Stop { Invoke-Checkpoint $ctx (Read-Checkpoint $ctx) } 'not applicable'
    Check ((Read-Checkpoint $ctx).Phase -eq 'FeatureStopped' -and $lab.Reboots -eq 3) 'A failed switch cannot trigger a restart'
    $lab.Code = 3010
    $ctx = New-Context 26100 4349 '24H2'
    $unknown = $inventory | ConvertTo-Json -Depth 6 | ConvertFrom-Json
    $unknown.Cumulative.KB = 'KB1000123'
    Check ((Get-FeaturePreparation $ctx $unknown) -eq 'Baseline') 'A refreshed 26H2-only listing does not authorize cross-version use'
    if ($inventory.Cumulative.KB -eq 'KB5143899') {
        $lab.StackCode = 3010
        Invoke-Checkpoint $ctx (Read-Checkpoint $ctx)
        Check ((Read-Checkpoint $ctx).Phase -eq 'FeatureStack' -and $lab.Calls[-1] -eq 'Stack.test') 'Stack restart defers the shared cumulative update'
        $ctx.Boot += 200
        $lab.Stack = [version]'26100.10248.1.15'
        Invoke-Checkpoint $ctx (Read-Checkpoint $ctx)
        Check ((Read-Checkpoint $ctx).Phase -eq 'FeaturePrep' -and $lab.Calls[-1] -eq 'Cumulative.msu') 'Eligible 24H2 uses the documented shared monthly package'
        $lab.StackCode = 0
        $lab.Stack = [version]'26100.4000.1.1'
        $ctx = New-Context 26200 7070 '25H2'
        Invoke-Checkpoint $ctx (Read-Checkpoint $ctx)
        Check (($lab.Calls[-2..-1] -join ',') -eq 'Stack.test,Cumulative.msu') 'Shared 25H2 update proceeds only after the stack is installed'
    }
    $isoCount = $lab.Isos
    $ctx = New-Context 26100 3476 '24H2'
    Invoke-FeatureRoute $ctx (Read-Checkpoint $ctx) -UseIso
    Check ($lab.Isos -eq ($isoCount + 1)) 'Explicit ISO override stays available'
    $ctx = New-Context 26300 9457 '26H2'
    Invoke-Checkpoint $ctx (Read-Checkpoint $ctx)
    Check ($lab.Offers -eq 2 -and $lab.Isos -eq ($isoCount + 1)) 'A factory 26H2 laptop goes directly to the update offer'

    $zero = [pscustomobject]@{ OOBEInProgress=0; SystemSetupInProgress=0 }
    $temp = $ctx.TempSid
    & {
        function Get-ItemProperty { [pscustomobject]@{} }
        Check (!(Get-RecoveryOobeFlag)) 'Missing optional recovery value is normal'
        Check (!(Get-SetupImageState)) 'Missing optional ImageState still permits independent OOBE signals'
        function Get-ItemProperty { [pscustomobject]@{ ImageState='IMAGE_STATE_SPECIALIZE_RESEAL_TO_AUDIT' } }
        Check ((Get-SetupImageState) -match '_RESEAL_TO_AUDIT$') 'Reseal signal reaches the Audit check'
        function Get-ItemProperty { [pscustomobject]@{ RecoveryOOBEEnabled=1 } }
        Check (Get-RecoveryOobeFlag) 'Read active recovery marker'
    }
    $loading = [pscustomobject]@{ OOBEInProgress=1; SystemSetupInProgress=0 }
    $recovery = Get-WelcomeEvidence $loading @('msoobe','oobeldr') $false $false '' $temp 'S-1-5-18' $true
    Check ($recovery -eq 'Recovery OOBE') 'Recognize recovery even when the normal setup flag is set'
    Check ((Get-WelcomeEvidence $loading @('msoobe') $false $false '' $temp 'S-1-5-18') -eq 'Setup flag') 'A normal system welcome remains eligible'
    Check ((Get-WelcomeEvidence $zero @() $false $false $temp $temp $temp $true) -eq 'OOBE API') 'A dormant recovery flag alone cannot block the welcome screen'
    $bad = [pscustomobject]@{ Evidence=$recovery }
    Check ((Get-UpgradeRoute $bad) -eq 'Recovery') 'Status never suggests an install in recovery'
    Expect-Stop { Invoke-Checkpoint $bad ([pscustomobject]@{Phase='Complete'}) } 'recovery OOBE'
    Expect-Stop { Assert-Screen $bad ([pscustomobject]@{Phase='Oobe'}) -AllowMissingOobe } 'recovery OOBE'
    Check ((Get-WelcomeEvidence $zero @() $false $false $temp $temp $temp) -eq 'OOBE API') 'VM case with both flags clear still identifies Windows Welcome'
    Check ((Get-WelcomeEvidence $zero @('UserOOBEBroker') $true $false $temp $temp $temp) -eq 'Temporary desktop') 'UserOOBEBroker alone is not welcome evidence'
    Check ((Get-WelcomeEvidence $zero @('CloudExperienceHost') $null $false $temp $temp $temp) -eq 'Welcome host') 'Welcome host on factory shell'
    Check ((Get-WelcomeEvidence $zero @('msoobe') $false $true $temp $temp $temp) -eq 'Audit') 'Audit takes precedence over welcome hosts'
    Check ((Get-WelcomeEvidence $zero @() $false $false 'another' $temp 'another') -eq 'Unknown') 'A regular desktop is never accepted by the API alone'
    foreach ($width in 1..110) {
        foreach ($tick in 0,1,8,17,29,49) {
            $line = Format-KitMeter $tick ([timespan]::Zero) 'Setup' $null $width
            if ($line.Length -gt $width -or $line -match '[\r\n]') { throw "Meter wraps at width $width" }
        }
    }
    Check ((Format-KitMeter 12 ([timespan]::Zero) 'Setup' $null 74) -match '~sSsSsSsSsS:>') 'Longer snake fits narrow and normal windows'
} finally {
    $full = [IO.Path]::GetFullPath($script:Root)
    $script:Root = $production
    if ([IO.Path]::GetDirectoryName($full) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and
        [IO.Path]::GetFileName($full) -match '^RazerFeature-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $full -Recurse -Force
    }
}
Write-Host "  $script:Checks feature checks passed. No machine changes." -ForegroundColor Cyan
