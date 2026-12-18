#requires -Version 5.1
# Sandbox restart receipts, same-thread handoff and one-time desktop handoff.
# Every mutating OS entry point is replaced. No sign-in keys or machine files.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\POST_UPDATES\Update-Windows.ps1"
. "$PSScriptRoot\..\ENGINE\Resume.ps1"
$script:Checks = 0
function Check {
    param([bool]$Pass,[string]$Label)
    if (!$Pass) { throw "FAIL  $Label" }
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
function Write-UpdateMessage {}
function Write-UpdateLog {}
function Write-KitHint {}
function Write-KitField {}
function Write-KitChoice {}
function Write-KitRule {}
function Show-KitHeader {}
function Write-DriverReminder { $lab.Reminders++ }
function Read-Host { if (!$lab.Input.Count) { throw 'Unexpected technician prompt' }; return $lab.Input.Dequeue() }
function Get-WindowsContext { $ctx }
function Get-InstalledPackageVersion { param($Kind) if ($Kind -eq 'Stack') { return $lab.Stack }; return $lab.Net }
function Test-UpdateBusy { return $lab.Busy }
function Test-RestartNeeded { return $lab.Pending }
function Test-UpdateNetwork { return $lab.Connected }
function Get-UpdateOs { return [pscustomobject]@{ Build=26300; Revision=$ctx.Revision; Architecture='AMD64'; Release='26H2'; Type='Client' } }
$script:MakeReminder = (Get-Command Get-BenchReminder).ScriptBlock
function Get-BenchReminder {
    param($Unit)
    $r = & $script:MakeReminder $Unit
    $r.File = Join-Path $script:Root "RazerBench-$Unit.ps1"
    $r.Key = 'Mock:\RunOnce'
    return $r
}
function Get-ItemProperty {
    param($LiteralPath,$Name)
    if ($LiteralPath -eq 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\OOBE') { return }
    if ($LiteralPath -ne 'Mock:\RunOnce') { throw "Unexpected registry read $LiteralPath" }
    if ($null -ne $lab.Existing) { return [pscustomobject]@{$Name=$lab.Existing} }
}
function Remove-ItemProperty {
    param($LiteralPath,$Name)
    if ($LiteralPath -ne 'Mock:\RunOnce' -or $Name -ne ('RazerBench-'+$ctx.Unit)) { throw 'Unexpected removal' }
    $lab.Removed++
    $lab.Existing=$null
}
function New-ItemProperty {
    param($LiteralPath,$Name,$PropertyType,$Value)
    if ($LiteralPath -ne 'Mock:\RunOnce' -or $Name -ne ('RazerBench-'+$ctx.Unit) -or $PropertyType -ne 'String') { throw 'Unexpected write' }
    if ($lab.Block) { throw 'Registration blocked' }
    $lab.Registered++
    $lab.Existing=$Value
}
function New-UnitLog { $lab.Logged++; return $null }
function Invoke-DailyRefresh { $lab.Daily++ }
function Invoke-OnlineUpdates { param([switch]$Recommended,[switch]$Companions,[switch]$Drivers)
    $lab.Online++
    $lab.Early = $Companions.IsPresent
    $lab.Driver = $Drivers.IsPresent
    if ($lab.OnlineError) { throw 'Simulated network error' }
    if ($lab.WuaReboot) { $script:Run.Reboot = $true }
}
function Invoke-CachedUpdates { param($Os,[switch]$DotNet,$Inventory) $lab.USB++; $lab.Framework = $DotNet.IsPresent }
function Install-CachedPackage { throw 'Unexpected DISM attempt' }
function Invoke-ServicingProcess { throw 'Unexpected process launch' }
function New-UpdateSession { throw 'Unexpected Windows Update request' }
$lab = @{ Net=[version]'10.0.10011.1'; Stack=[version]'26100.10248.1.1'; Input=[Collections.Queue]::new()
    Logged=0; Daily=0; Online=0; USB=0; Reminders=0; Pending=$false; Busy=$false; Connected=$false
    Registered=0; Removed=0; Existing=$null }
$ctx = [pscustomobject]@{ Unit='1234567890ABCDEF'; Boot=63900000000L; BuildNumber=26300; Revision=9457
    TempSid='S-1-5-21-111-222-333-1000'; AdminSid='S-1-5-21-111-222-333-500'
    DesktopSid='S-1-5-21-111-222-333-1000'; Oobe=$true; Audit=$false; Elevated=$true }
$script:Root = Join-Path ([IO.Path]::GetTempPath()) ('RazerSession-' + [guid]::NewGuid().ToString('N'))
$script:KitRoot = $script:Root
$null = [IO.Directory]::CreateDirectory($script:Root)
try {
    $script:Run = New-UpdateRun
    Read-UpdateReceipt $ctx
    $script:Run.Revision=9550
    $script:Run.DotNet='10.0.10011.1'
    $script:Run.Companions=(Get-Date).ToString('yyyy-MM-dd')
    Save-UpdateReceipt $ctx
    Check ($script:Run.PendingSaved -and (Test-Path -LiteralPath $script:StatePath)) 'Receipt stored separately from workflow checkpoint'
    $script:Run = New-UpdateRun
    Read-UpdateReceipt $ctx
    Check ($script:Run.Reboot -and $script:Run.Revision -eq 9550) 'Same boot after DISM 3010 is never a free second pass'
    $ctx.Boot += 300
    $script:Run = New-UpdateRun
    Read-UpdateReceipt $ctx
    Check ($script:Run.Blocked -and !$script:Run.Reboot) 'A rolled-back Windows update prevents repeat installation'
    $ctx.Revision=9550
    $lab.Net=[version]'10.0.9300.0'
    $script:Run = New-UpdateRun
    Read-UpdateReceipt $ctx
    Check $script:Run.Blocked 'A partial batch is detected even when Windows reached its revision'
    $lab.Net=[version]'10.0.10011.1'
    $script:Run = New-UpdateRun
    Read-UpdateReceipt $ctx
    Check (!$script:Run.Blocked -and $script:Run.Companions -and !(Test-Path -LiteralPath $script:StatePath)) 'Both targets verified and receipt retired'
    [IO.File]::WriteAllText($script:StatePath,'{incomplete')
    Read-UpdateReceipt $ctx
    Check $script:Run.Blocked 'Truncated receipt never counts as success'
    Save-UpdateReceipt $ctx
    Check ([IO.File]::ReadAllText($script:StatePath) -eq '{incomplete') 'A failed read can never overwrite the evidence'
    [IO.File]::Delete($script:StatePath)
    $script:Run = New-UpdateRun
    [IO.File]::WriteAllText(($script:StatePath + '.new'),'interrupted')
    Read-UpdateReceipt $ctx
    Check ($script:Run.Blocked -and $script:Run.PreserveReceipt) 'Interrupted restart record blocks repeat USB service'
    [IO.File]::Delete($script:StatePath + '.new')
    $script:Run = New-UpdateRun
    $ctx | Add-Member NoteProperty Evidence 'Recovery OOBE' -Force
    Expect-Stop { Get-PostContext } 'recovery OOBE'
    $ctx.Evidence = 'OOBE API'
    $ExpectedUnit = '0000000000000000'
    Expect-Stop { Get-PostContext } 'different installation'
    $ExpectedUnit = ''
    $ctx.Audit = $true
    Expect-Stop { Get-PostContext } 'Finish setup'
    $ctx.Audit = $false
    $lab.Input.Enqueue('N')
    Invoke-UpdateMenu
    Check (!$lab.Logged -and !$lab.Daily -and !$lab.USB -and !$lab.Online -and $lab.Reminders -eq 1) 'N leaves both laptop and kit unchanged'
    $lab.Input.Enqueue('Y')
    Invoke-UpdateMenu
    Check ($lab.Daily -eq 1 -and $lab.USB -eq 1 -and !$lab.Online) 'Recommended offline pass uses one answer and keeps moving'
    $lab.Input.Enqueue('1'); $lab.Input.Enqueue('')
    Invoke-UpdateMenu
    Check ($lab.USB -eq 1) 'Enter cancels the explicit USB selection'
    $lab.Connected = $true
    $FromWorkflow = $true
    $ExpectedUnit = $ctx.Unit
    Invoke-UpdateMenu
    Check ($lab.USB -eq 2 -and $lab.Online -eq 1 -and $lab.Early) 'Approved workflow handoff starts directly without a second menu'
    $lab.WuaReboot = $true
    & {
        function Show-RestartInstructions { $lab.RestartOffered = $true }
        Invoke-UpdateMenu
    }
    Check ($lab.RestartOffered -and $lab.USB -eq 2) 'Online restart requirement defers the USB batch'
    $lab.WuaReboot = $false
    $lab.OnlineError = $true
    Invoke-UpdateMenu
    Check ($script:Run.Failed -and $lab.USB -eq 3) 'Unreachable online service leaves offline fixes usable'
    $lab.OnlineError = $false
    $ctx.Revision = 99999
    Invoke-UpdateMenu
    Check (!$lab.Early -and $lab.Online -eq 4) 'When Windows is current the full online check runs'
    $FromWorkflow = $false
    $lab.Pending = $true
    $daily = $lab.Daily
    & {
        function Show-RestartInstructions { $lab.RestartOffered = 'pending' }
        Invoke-UpdateMenu
    }
    Check ($lab.RestartOffered -eq 'pending' -and $lab.Daily -eq $daily -and !$lab.Input.Count) 'Pending restart bypasses update selection and network work'
    $lab.Pending = $false

    foreach ($dir in 'ENGINE','MAINTENANCE','POST_UPDATES') {
        $path=Join-Path $script:Root $dir
        $null=[IO.Directory]::CreateDirectory($path)
        [IO.File]::WriteAllText((Join-Path $path 'test.ps1'),'# Content input only')
    }
    $script:StatePath = Join-Path $script:Root "STATE\$($ctx.Unit).json"
    [IO.File]::WriteAllText($script:StatePath,'test')
    $digest = Get-BenchCodeHash $script:Root
    $r = Get-BenchReminder $ctx.Unit
    $stamp = (Get-FileHash -LiteralPath $script:StatePath).Hash
    $script:Manual=$true
    Request-BenchResume $ctx ([pscustomobject]@{Phase='Desktop'})
    Check (!$lab.Registered) 'Manual mode never writes a sign-in reminder'
    $script:Manual=$false
    $script:Stage=3
    Request-BenchResume $ctx ([pscustomobject]@{Phase='Audit'})
    Check (!$lab.Registered) 'Stage debugging never schedules itself'
    $script:Stage=0
    foreach ($phase in 'Oobe','Updates','FeatureStack','FeaturePrep','FeatureSwitch') {
        Request-BenchResume $ctx ([pscustomobject]@{Phase=$phase})
    }
    Check (!$lab.Registered) 'No reminders at the Windows welcome screen'
    Request-BenchResume $ctx ([pscustomobject]@{Phase='Desktop'})
    Check ($lab.Registered -eq 1 -and $lab.Existing -ceq $r.Command -and $lab.Existing.Length -le 260) 'One bounded command in the sandbox RunOnce key'
    Check ($r.Command.StartsWith(('"{0}\powershell.exe"' -f $PSHOME)) -and $r.Command.EndsWith(('"{0}\RazerBench-{1}.ps1"' -f [Environment]::GetFolderPath('ProgramFiles'),$ctx.Unit))) 'Native PowerShell points only to a local Program Files helper'
    $body=[IO.File]::ReadAllText($r.File)
    $null = [scriptblock]::Create($body)
    Check ($body.Contains($ctx.TempSid) -and $body.Contains($digest) -and $body.Contains($stamp) -and $body.Contains("'Desktop'")) 'Generated desktop reminder parses and pins SID, scripts and checkpoint'
    $end = [datetime]::new([long]([regex]::Match($body,"'(\d{18})'\s*$").Groups[1].Value))
    Check ($end -gt [datetime]::UtcNow -and $end -lt [datetime]::UtcNow.AddHours(9)) 'The reminder expires within eight hours plus test margin'
    Check ($body -notmatch '-EncodedCommand|Register-ScheduledTask|shutdown\.exe|Remove-LocalUser|New-ItemProperty') 'The temporary helper cannot install, delete an account or register itself'
    $relative=$script:Root.Substring(3)
    Check ((Find-BenchKit $relative $ctx.Unit $stamp $digest) -eq $script:Root) 'Removable or fixed media with the right state and code is located'
    Check (!(Find-BenchKit $relative $ctx.Unit ('0'*64) $digest)) 'A changed checkpoint is rejected'
    [IO.File]::WriteAllText($script:StatePath+'.new','partial')
    Check (!(Find-BenchKit $relative $ctx.Unit $stamp $digest)) 'A partial checkpoint is rejected'
    Remove-Item -LiteralPath ($script:StatePath+'.new')
    [IO.File]::AppendAllText((Join-Path $script:Root 'ENGINE\test.ps1'),'# changed')
    Check (!(Find-BenchKit $relative $ctx.Unit $stamp $digest)) 'A changed script invalidates the original fingerprint'
    Request-BenchResume $ctx ([pscustomobject]@{Phase='Audit'})
    $body=[IO.File]::ReadAllText($r.File)
    Check ($body.Contains($ctx.AdminSid) -and $body.Contains("'Audit'") -and !$body.Contains($ctx.TempSid)) 'Audit reminder targets only the built-in Administrator'
    $lab.Existing='Unrelated command'
    $registered = $lab.Registered
    Request-BenchResume $ctx ([pscustomobject]@{Phase='Audit'})
    Check ($registered -eq $lab.Registered -and $lab.Existing -eq 'Unrelated command') 'An unrelated sign-in command cannot be overwritten'
    $lab.Existing=$r.Command
    Clear-BenchResume $ctx.Unit
    Check ($null -eq $lab.Existing -and !(Test-Path $r.File)) 'Recognized reminder and helper removed'
    [IO.File]::WriteAllText($r.File,'unrelated')
    Expect-Stop { Clear-BenchResume $ctx.Unit } 'Unrecognized reminder'
    Check ([IO.File]::ReadAllText($r.File) -eq 'unrelated') 'Unrelated file left intact'
    Remove-Item -LiteralPath $r.File
    $lab.Block=$true
    Request-BenchResume $ctx ([pscustomobject]@{Phase='Audit'})
    Check ($null -eq $lab.Existing -and !(Test-Path $r.File)) 'Blocked registration removes the helper and leaves manual launch available'
} finally {
    $full = [IO.Path]::GetFullPath($script:Root)
    if ([IO.Path]::GetDirectoryName($full) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and
        [IO.Path]::GetFileName($full) -match '^RazerSession-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $full -Recurse -Force
    }
}
Write-Host "  $script:Checks session checks passed. No machine changes." -ForegroundColor Cyan
