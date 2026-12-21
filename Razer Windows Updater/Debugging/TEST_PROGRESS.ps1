#requires -Version 5.1
# Only a short-lived test shell is started. No Windows tool, live window,
# keyboard input or console setting is needed for these checks.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\ENGINE\Console.ps1"
. "$PSScriptRoot\..\ENGINE\Processes.ps1"
. "$PSScriptRoot\..\ENGINE\Cleanup.ps1"
. "$PSScriptRoot\..\POST_UPDATES\Progress.ps1"

$script:Checks = 0
function Check {
    param([bool]$Ok,[string]$Label)
    if (!$Ok) { throw "FAIL  $Label" }
    $script:Checks++
    Write-Host "  PASS  $Label" -ForegroundColor Green
}

function Get-TestBar {
    param([int]$Tick,[int]$Width=74)
    $line = Format-KitMeter $Tick ([timespan]::Zero) 'Setup' $null $Width
    if ($line.Length -gt $Width -or $line -notmatch '\[([.~sS:>]+)\]') { throw "Invalid frame $Tick at $Width" }
    return $Matches[1]
}

Check ((Get-TestBar 0) -ceq ('>' + '.' * 27)) 'Head enters the left edge'
Check ((Get-TestBar 12) -ceq ('~sSsSsSsSsS:>' + '.' * 15)) 'Full snake travels to the right'
Check ((Get-TestBar 39) -ceq ('.' * 27 + '~')) 'Tail exits the right edge'
Check ((Get-TestBar 40) -ceq ('.' * 28) -and (Get-TestBar 41) -ceq (Get-TestBar 0)) 'One empty frame then re-entry'
foreach ($width in 48..74) {
    $previous = Get-TestBar 0 $width
    foreach ($i in 1..85) {
        $next = Get-TestBar $i $width
        if ($next.Length -ne $previous.Length -or $next.Substring(1) -cne $previous.Substring(0,$previous.Length-1)) {
            throw "Non-forward movement at width $width, tick $i"
        }
        $previous = $next
    }
}
Check $true 'Every frame advances one cell, including narrow bars and wraparound'
Check ((Format-KitMeter 0 ([timespan]::Zero) 'Setup' 50 74) -match '#{14}\.{14}.*50%') 'Real progress remains a fill bar'

# The native helper rejects zero before it enumerates windows.
Check ((Request-CleanupRedraw 0) -eq 0) 'Native refresh compiles and ignores an invalid process ID'
$worker = [PowerShell]::Create()
try {
    $params = @{
        FilePath="$PSHOME\powershell.exe"
        ArgumentList='-NoProfile -NonInteractive -Command "Start-Sleep -Milliseconds 700; exit 42"'
        Wait=$true; PassThru=$true; WindowStyle='Hidden'; ErrorAction='Stop'
    }
    $null = $worker.AddCommand('Microsoft.PowerShell.Management\Start-Process').AddParameters($params)
    $watch = Watch-CleanupProcess $worker
    $task = $worker.BeginInvoke()
    $live = $false
    while (!$task.AsyncWaitHandle.WaitOne(20)) {
        if ($watch.Process -and !$watch.Process.HasExited) { $live = $true; break }
    }
    $result = $worker.EndInvoke($task)
    Check ($live -and $watch.Process.Id -eq $result[0].Id) 'Observer sees the launched child before the wait ends'
    Check ($result.Count -eq 1 -and $result[0].ExitCode -eq 42) 'Observer preserves the wait result and nonzero exit code'
} finally { $worker.Dispose() }

$lab = @{ Calls=@(); Fail=$false; Messages=@(); Restored=0 }
function Write-Trace { param($Message) $lab.Messages += $Message }
function Request-CleanupRedraw {
    param($ProcessId)
    $lab.Calls += $ProcessId
    if ($lab.Fail) { throw 'Mock failure' }
    return 1
}
$watch.Process = [pscustomobject]@{ Id=45; ProcessName='cleanmgr'; HasExited=$false }
foreach ($ms in 0,29999,30000,30001,59999,60000) { Update-CleanupDisplay $watch $ms }
Check (($lab.Calls -join ',') -eq '45,45') 'Only the tracked cleanup receives a refresh every 30 seconds'
$watch.Process.HasExited = $true
Update-CleanupDisplay $watch 90000
$watch.Process.HasExited = $false
$watch.Process.ProcessName = 'dism'
Update-CleanupDisplay $watch 120000
$watch.Process = $null
Update-CleanupDisplay $watch 150000
Check ($lab.Calls.Count -eq 2) 'Exited, unrelated and missing processes are skipped'
$lab.Fail = $true
$watch.Process = [pscustomobject]@{ Id=45; ProcessName='cleanmgr'; HasExited=$false }
Update-CleanupDisplay $watch 180000
Check ($lab.Messages[-1] -match 'refresh unavailable.*Mock failure' -and $watch.NextMs -eq 210000) 'Failed refresh remains advisory and rate limited'

function Suspend-KitQuickEdit { return 'saved' }
function Restore-KitQuickEdit { param($Saved) if ($Saved -eq 'saved') { $lab.Restored++ } }
function Invoke-BenchProcess { return 9 }
$reason = ''
try { Invoke-DiskCleanup '/mock' } catch { $reason = $_.Exception.Message }
Check ($lab.Restored -eq 1 -and $reason -match 'Disk Cleanup returned 0x00000009') 'Restore input mode and report a real cleanup failure'

function Write-UpdateLog { param($Message) $lab.Messages += $Message }
function Get-ServicingLogActivity { 'CBS.log sample'; 'dism.log sample' }
$meter = New-UpdateMeter 'Unpacking'
$meter.Timer = [pscustomobject]@{ ElapsedMilliseconds=541000; Elapsed=[timespan]::FromSeconds(541) }
$meter.Servicing = $true
$meter.Percent = 100
$meter.ReadingMs = 296000
$meter.Disabled = $true
Add-ServicingText $meter '[== 100.0% ==]'
Check ((Format-UpdateMeter $meter 74) -match 'DISM wait 04:05.*BUSY.*00:09:01') 'VM scenario distinguishes time since extraction from total elapsed time'
Check ($lab.Messages[-1] -match 'last Unpacking 100%.*CBS.log sample.*dism.log sample') 'Heartbeat preserves the last phase and servicing log metadata'
Check $meter.WaitAdvised 'A quiet installer explains why to wait'
Add-ServicingText $meter '[== 1.0% ==]'
Check ((Format-UpdateMeter $meter 74) -match 'Installing.*1%' -and $meter.ReadingMs -eq 541000) 'New progress resets the wait timer'
$meter.Servicing = $false
$meter.ReadingMs = 0
$meter.Percent = 100
Check ((Format-UpdateMeter $meter 74) -match '100%') 'Non-servicing meters never imply a DISM wait'
Write-Host "  $script:Checks progress checks passed. No machine changes." -ForegroundColor Cyan
