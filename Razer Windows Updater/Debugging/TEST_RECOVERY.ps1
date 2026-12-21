#requires -Version 5.1
# Exercise both entry modes against the same temporary USB history. No Windows
# servicing, activation, restarts, log rotation or real package access.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\POST_UPDATES\Update-Windows.ps1"
$script:Checks = 0
function Check {
    param([bool]$Condition,[string]$Name)
    if (!$Condition) { throw "FAIL  $Name" }
    $script:Checks++
    Write-Host "  PASS  $Name" -ForegroundColor Green
}
$kit = $script:Root
$inv = Get-KitInventory (Join-Path $kit 'POST_UPDATES')
$cu = $inv.Cumulative
$baseline = $inv.Baseline
$net = $inv.DotNet
$script:Root = Join-Path ([IO.Path]::GetTempPath()) ('BenchRecovery-' + [guid]::NewGuid().ToString('N'))
$script:KitRoot = $script:Root
$ctx = [pscustomobject]@{Unit='AAAABBBBCCCC1234'; Boot=63900000000L; BuildNumber=26300; Revision=9457; Elevated=$true; Audit=$false}
$lab = @{Calls=@(); Messages=@(); Prompts=@(); Input=[Collections.Queue]::new(); Network=$false
    Code=3010; Net=[version]'10.0.9347.1'; Stack=[version]'26100.10248.1.15'; Busy=$false; Pending=$false}
function Get-WindowsContext { $ctx }
function Get-InstalledPackageVersion { param($Kind) if ($Kind -eq 'Stack') { $lab.Stack } else { $lab.Net } }
function Get-UpdateOs { [pscustomobject]@{Type='Client'; Build=26300; Release='26H2'; Architecture='AMD64'; Revision=$ctx.Revision} }
function Get-RecoveryOobeFlag { $false }
function Test-UpdateBusy { $lab.Busy }
function Test-RestartNeeded { $lab.Pending }
function Test-UpdateNetwork { $lab.Network }
function Test-PackageSet { param($Root,$Folder) if ($lab.Bad -eq $Folder) { throw 'Bad hash' }; return "$Folder.msu" }
function Get-DotNetTargetVersion { [version]'10.0.10011.1' }
function Test-PlatformFile { 'Stack.cab' }
function Write-UpdateMessage { param($Text) $lab.Messages += $Text }
function Write-UpdateLog {}
function Write-KitHint {}
function Write-KitField {}
function Write-KitChoice {}
function Write-KitRule {}
function Show-KitHeader {}
function Write-DriverReminder {}
function New-UnitLog {}
function Invoke-DailyRefresh {}
function Invoke-BenchActivation { throw 'Unexpected activation' }
function Invoke-OnlineUpdates {
    if ($lab.Clean) { $script:Run.FullScan=$true; return }
    $script:Run.OnlineBusy=$true
    throw 'Windows Update in progress'
}
function Invoke-ServicingProcess { throw 'Real DISM forbidden' }
function Show-RestartInstructions { param($Context) $lab.Restarts++; Save-UpdateReceipt $Context }
function Read-Host {
    param($Prompt)
    $lab.Prompts += $Prompt
    if (!$lab.Input.Count) { throw "Unexpected prompt $Prompt" }
    return $lab.Input.Dequeue()
}
function Install-CachedPackage {
    param([string[]]$File)
    $lab.Calls += $File -join '+'
    $lab.AtLaunch = [IO.File]::ReadAllText($script:AttemptBook.Path)
    if ($lab.Interrupted) { throw 'Simulated power loss' }
    if ($File[0] -eq 'Stack.cab') { $lab.Stack = [version]'26100.10248.1.15'; return 0 }
    return $lab.Code
}
function Invoke-TestMenu {
    $lab.Prompts = @()
    $lab.Messages = @()
    foreach ($answer in $args) { $lab.Input.Enqueue($answer) }
    Invoke-UpdateMenu
    if ($lab.Input.Count) { throw "Unused scripted replies after $($lab.Prompts -join ', ')" }
}
try {
    $null = [IO.Directory]::CreateDirectory($script:Root)
    $FromWorkflow = $true
    $ExpectedUnit = $ctx.Unit
    Invoke-TestMenu
    Check ($lab.Calls.Count -eq 1 -and $lab.Calls[0] -eq 'Baseline.msu+DotNet.msu') 'Main launcher starts the prerequisite and .NET once'
    Check (([regex]::Matches($lab.AtLaunch,'"Status":"Started"')).Count -eq 2) 'Both attempts reach disk before DISM'
    Check ($script:Run.PendingSaved -and (Get-UpdateAttempt "USB/$($net.KB)").Status -eq 'Restart') 'Both a restart receipt and the independent history survive'
    $FromWorkflow = $false
    $ExpectedUnit = ''
    Invoke-TestMenu 'y'
    Check ($lab.Calls.Count -eq 1 -and $script:Run.Reboot) 'Standalone same-boot approval cannot repeat a staged package'
    $ctx.Boot += 180
    $ctx.Revision = $baseline.Revision
    $lab.Net = [version]'10.0.10011.1'
    $lab.Interrupted = $true
    Invoke-TestMenu 'y'
    Check ($lab.Calls.Count -eq 2 -and $lab.Calls[-1] -eq 'Cumulative.msu') 'After reboot the next package differs from the baseline'
    Check ((Get-UpdateAttempt "USB/$($baseline.KB)").Status -eq 'Verified' -and
        (Get-UpdateAttempt "USB/$($net.KB)").Status -eq 'Verified') 'Retiring a receipt leaves both verified results'
    Check ($script:Run.Failed -and (Get-UpdateAttempt "USB/$($cu.KB)").Status -eq 'Started') 'Power loss has no false success result'
    $ctx.Boot += 180
    $lab.Interrupted = $false
    Invoke-TestMenu 'y' ''
    Check ($lab.Calls.Count -eq 2 -and $lab.Prompts[-1] -like "*Retry $($cu.KB)*") 'Default No skips the interrupted package on a recommended pass'
    Invoke-TestMenu '5' 'W' 'Y'
    Check ($lab.Calls.Count -eq 3 -and $lab.Calls[-1] -eq 'Cumulative.msu') 'Recovery explicitly retries only the selected Windows target'
    $ctx.Boot += 180
    Invoke-TestMenu 'y'
    Check ($script:Run.Blocked -and $lab.Calls.Count -eq 3) 'Rollback blocks the automatic path'
    $lab.Clean=$true
    Invoke-TestMenu '2'
    Check ([bool]($lab.Messages -match '^HOLD') -and !($lab.Messages -match 'Scan finished. Leave')) 'Clean online scan cannot override a missing USB target'
    $lab.Clean=$false
    $lab.Code = 0x800F081F
    Invoke-TestMenu '5' 'W' 'Y'
    Check ($lab.Calls.Count -eq 4 -and (Get-UpdateAttempt "USB/$($cu.KB)").Status -eq 'Failed') 'Confirmed recovery can retry a missing target and records a failure'
    $ctx.Revision = $cu.Revision
    $lab.Code = 0
    Invoke-TestMenu 'y'
    Check ($lab.Calls.Count -eq 4 -and (Get-UpdateAttempt "USB/$($cu.KB)").Status -eq 'Verified') 'Installed target wins after external repair'
    Invoke-TestMenu '5' 'W' ''
    Check ($lab.Calls.Count -eq 4 -and $lab.Prompts[-1] -match 'sure.*reinstall' -and
        [bool]($lab.Messages -match 'CONFIRMED INSTALLED')) 'Confirmed Windows target gets a separate default-No warning'
    Invoke-TestMenu '5' 'W' 'y'
    Check ($lab.Calls.Count -eq 5 -and $lab.Calls[-1] -eq 'Cumulative.msu') 'Explicit reinstall submits only the verified current MSU'
    Invoke-TestMenu '5' 'D' 'n'
    Check ($lab.Calls.Count -eq 5 -and $lab.Prompts[-1] -match 'sure.*reinstall') '.NET has its own independent approval'
    Invoke-TestMenu '5' 'D' 'Y'
    Check ($lab.Calls.Count -eq 6 -and $lab.Calls[-1] -eq 'DotNet.msu') 'Confirmed .NET retry cannot repeat Windows'
    $ctx.Revision++
    $lab.Net = [version]'10.0.99999.1'
    Invoke-TestMenu '5' 'W'
    Invoke-TestMenu '5' 'D'
    Check ($lab.Calls.Count -eq 6) 'Recovery never downgrades either target'
    $ctx.Revision = $cu.Revision
    $lab.Bad='Cumulative'
    Invoke-TestMenu '5' 'W' 'Y'
    Check ($lab.Calls.Count -eq 6 -and $script:Run.Failed) 'A damaged reinstall payload cannot reach DISM'
    $lab.Bad=''
    $lab.Busy=$true
    Invoke-TestMenu '5'
    Check ($lab.Calls.Count -eq 6 -and $script:Run.Failed) 'A busy Windows installer blocks recovery before approval'
    $lab.Busy=$false
    $ctx.Unit='AAAABBBBCCCC5678'
    $ctx.Revision=$baseline.Revision
    Initialize-UpdateHistory $ctx
    Check (!(Get-UpdateAttempt "USB/$($cu.KB)")) 'Another unit cannot inherit earlier attempts'
    $lab.Clean=$true
    Invoke-TestMenu '2'
    Check ([bool]($lab.Messages -match "USB target $($cu.KB) is still due")) 'A clean online scan cannot hide an optional cumulative target'
    $ctx.Revision = $cu.Revision
    $lab.Net = [version]'10.0.9300.1'
    Invoke-TestMenu '2'
    Check ([bool]($lab.Messages -match "USB target $($net.KB) is still due")) 'A clean online scan still checks the .NET version'
    $lab.Net = [version]'10.0.10011.1'
    Invoke-TestMenu '2'
    Check ([bool]($lab.Messages -match 'No remaining eligible software')) 'A clear scan and both local targets finish the software review'
    $ctx.Revision=$baseline.Revision
    $lab.Clean=$false
    $lab.Network=$true
    Invoke-TestMenu 'y'
    Check ($lab.Calls.Count -eq 6 -and $script:Run.OnlineBusy) 'An online installer collision defers USB work'
    $lab.Network=$false
    Save-UpdateAttempt 'WUA/example/3' "Install Windows ($($cu.KB))" Started
    Invoke-TestMenu 'y' 'N'
    Check ($lab.Calls.Count -eq 6 -and $lab.Prompts[-1] -like '*Retry*') 'An interrupted online attempt protects the same local KB'
    [IO.File]::AppendAllText($script:AttemptBook.Path,[Environment]::NewLine + '{"torn":')
    Invoke-TestMenu 'y' ''
    Check ($lab.Calls.Count -eq 6 -and $script:AttemptBook.Damaged) 'Damaged history requires a decision and preserves earlier lines'
    $logdir = Join-Path $script:Root 'LOGS\FEEDFEED12345678'
    $null = [IO.Directory]::CreateDirectory($logdir)
    $ctx.Unit='FEEDFEED12345678'
    [IO.File]::WriteAllText("$logdir\FEEDFEED12345678_123_updates.log","[17:35:45] Installing $($cu.KB)" + [Environment]::NewLine + '[17:44:47] Unpacking | 100%')
    Invoke-TestMenu 'y' 'N'
    Check ($lab.Calls.Count -eq 6 -and (Get-UpdateAttempt "USB/$($cu.KB)").Status -eq 'Started') 'Older logs trigger a retry warning, never proof from unpacking'
    $ctx.Revision=$cu.Revision
    Invoke-TestMenu 'y'
    Check ((Get-UpdateAttempt "USB/$($cu.KB)").Status -eq 'Verified') 'Live installed build can reconcile a log-only cumulative update'
} finally {
    $path = [IO.Path]::GetFullPath($script:Root)
    if ([IO.Path]::GetDirectoryName($path) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and
        [IO.Path]::GetFileName($path) -match '^BenchRecovery-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $path -Recurse -Force
    }
}
Write-Host "  $script:Checks recovery checks passed. Temporary unit records only." -ForegroundColor Cyan
