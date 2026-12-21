#requires -Version 5.1
# Daily status and menu tests with local fake releases. Never call Setup.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\MAINTENANCE\Update-Usb.ps1"
$script:checks = 0
function Check {
    param([bool]$Pass,[string]$Message)
    if (!$Pass) { throw "FAIL  $Message" }
    $script:checks++
    Write-Host "  PASS  $Message" -ForegroundColor Green
}
$kit = Get-KitInventory $script:PackageRoot
$fixture = Join-Path $PSScriptRoot ('Check-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($fixture)
$script:DailyFile = Join-Path $fixture 'daily.json'
$mock = Join-Path $fixture 'local.ps1'
$trialPath = Join-Path $fixture 'trial'
$filePath = Join-Path $trialPath 'file.msu'
try {
    $win = [pscustomobject]@{Kind='Windows'; KB='KB1000001'; Date='2040-01-01'; Month='2040-01'; Build=$kit.Build
        Revision=($kit.Cumulative.Revision+1); SizeBytes=5GB; Security=[pscustomobject]@{KB='KB5143579'; Revision=10251}}
    $dot = [pscustomobject]@{Kind='DotNet'; KB='KB1000002'; Date='2040-01-01'; Month='2040-01'; Build=$kit.Build
        Revision=$null; SizeBytes=100MB}
    Check ((New-ReleaseReport $kit @($win,$dot)).Changes.Count -eq 2) 'New Windows and Framework releases offered together'
    $win.Revision=$kit.Cumulative.Revision
    Check (!(Test-NewRelease $win $kit)) 'Different KB with the same Windows revision is skipped'
    $win.Revision--
    Check (!(Test-NewRelease $win $kit)) 'Revised older Windows listing cannot downgrade the USB'
    $win.Revision+=2
    $dot.Month='2020-01'
    Check (!(Test-NewRelease $dot $kit)) 'Editing an old Framework listing does not make it a newer release'
    $dot.Month='2040-01'
    $dot.KB=$kit.DotNet.KB
    Check (!(Test-NewRelease $dot $kit)) 'A republished .NET listing with the same KB is skipped'
    $dot.KB='KB1000002'
    $win.Build=1
    $why=''
    try { Test-NewRelease $win $kit } catch { $why=$_.Exception.Message }
    Check ($why -match 'matching package') 'Other Windows branches cannot enter the refresh'
    $win.Build=$kit.Build
    $report = New-ReleaseReport $kit @($win,$dot)
    $file = $script:DailyFile
    Save-ReleaseReport $file $report
    Check ((Read-RecentCheck $file $kit).Changes.Count -eq 2) 'A successful check is reusable for a day'
    Check ((Read-RecentCheck $file $kit).Security.KB -eq 'KB5143579') 'Security release remains visible in the daily report'
    $report.CheckedDay=[datetime]::Now.AddDays(-1).ToString('yyyy-MM-dd')
    Save-ReleaseReport $file $report
    Check (!(Read-RecentCheck $file $kit)) 'Crossing local midnight triggers another check even minutes later'
    $report.CheckedDay=[datetime]::Now.ToString('yyyy-MM-dd')
    $report.CheckedUtc=[datetime]::UtcNow.AddHours(-27).Ticks
    Save-ReleaseReport $file $report
    Check (!(Read-RecentCheck $file $kit)) 'Expired cache forces a new check'
    $report.CheckedUtc=[datetime]::UtcNow.AddHours(1).Ticks
    Save-ReleaseReport $file $report
    Check (!(Read-RecentCheck $file $kit)) 'Clock differences do not pin a future status'
    $report.CheckedUtc=[datetime]::UtcNow.Ticks
    $report.Windows='KB0000000'
    Save-ReleaseReport $file $report
    Check (!(Read-RecentCheck $file $kit)) 'Cache invalidated when active releases change'
    [IO.File]::WriteAllText($file,'{broken')
    Check (!(Read-RecentCheck $file $kit)) 'A truncated status record can be replaced'

    # The production workers must run concurrently and stop waiting on an
    # unavailable network. The fixture script supplies no network functions.
    [IO.File]::WriteAllText($mock,'function Get-CatalogCandidate { param($Kind,$TimeoutSec) [pscustomobject]@{Kind=$Kind} }')
    $results = @(Get-LiveReleases -Source $mock -TimeoutSec 4)
    Check ($results.Count -eq 2 -and $results[1].Kind -eq 'DotNet') 'Worker results preserve both categories'
    [IO.File]::WriteAllText($mock,'function Get-CatalogCandidate { Start-Sleep 8 }')
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $why=''
    try { Get-LiveReleases -Source $mock -TimeoutSec 1 } catch { $why=$_.Exception.Message }
    Check ($why -match 'in time' -and $clock.Elapsed.TotalSeconds -lt 3) 'An unresponsive check respects the shared timeout'
    [IO.File]::WriteAllText($mock,'function Get-CatalogCandidate { param($Kind) if ($Kind -eq "Windows") { [pscustomobject]@{Kind=$Kind} } }')
    $why=''
    try { $null=Get-LiveReleases -Source $mock -TimeoutSec 4 } catch { $why=$_.Exception.Message }
    Check ($why -match 'No matching') 'A partial scan never produces an all-current report'

    $lab=@{Calls=0; Responses=[Collections.Queue]::new(); Reloaded=0; Fail=$false}
    function Get-LiveReleases {
        param($TimeoutSec)
        $lab.Calls++
        if ($lab.Fail) { throw 'Mock offline' }
        $win; $dot
    }
    function Read-Host { if (!$lab.Responses.Count) { throw 'Unexpected prompt' }; return $lab.Responses.Dequeue() }
    function Invoke-KitRefresh { param($Report) if ($Report) { throw 'Unsafe use of cached download data' }; $lab.Reloaded++ }
    function Write-KitField {}
    function Write-KitChoice {}
    function Write-KitRule {}
    function Test-UpdateNetwork { return !$lab.Offline }
    function Read-RefreshChoice {
        if (!$lab.Responses.Count) { throw 'Unexpected refresh prompt' }
        return $lab.Responses.Dequeue()
    }
    $lab.Offline = $true
    Invoke-DailyCheck $kit
    Check (!$lab.Calls -and !$lab.Reloaded) 'A disconnected bench defers the daily check without a network request'
    $lab.Offline = $false
    $lab.Responses.Enqueue($false)
    Invoke-DailyCheck $kit
    Check ($lab.Calls -eq 1 -and !$lab.Reloaded) 'Ignored refresh keeps the current kit'
    Invoke-DailyCheck $kit
    Check ($lab.Calls -eq 1 -and !$lab.Reloaded -and !$lab.Responses.Count) 'Later prompts are suppressed today'
    Check ((Read-RecentCheck $file $kit).Prompted) 'The same USB carries the notice between laptops'
    $fresh = New-ReleaseReport $kit @($win)
    Save-ReleaseReport $file $fresh
    $lab.Responses.Enqueue($true)
    Invoke-DailyCheck $kit
    Check ($lab.Reloaded -eq 1) 'Refresh performs a fresh Catalog lookup without trusting cached links'
    $null = Get-ReleaseReport $kit $file
    Check ($lab.Calls -eq 2) 'Standalone check bypasses daily status'
    [IO.File]::Delete($file)
    $lab.Fail=$true
    $why=''
    try { $null=Get-ReleaseReport $kit $file -Quick } catch { $why=$_.Exception.Message }
    Check ($why -eq 'Mock offline' -and ![IO.File]::Exists($file)) 'A failed request cannot suppress the next network check'
    Save-ReleaseReport $file (New-ReleaseReport $kit @())
    Invoke-DailyCheck $kit
    Check ($lab.Calls -eq 3 -and $lab.Reloaded -eq 1) 'A current kit shows status without a prompt or extra query'

    # Test operator prompts and file presence without writing to the working kit.
    $source = $script:PackageRoot
    $script:PackageRoot = $fixture
    $trial = [pscustomobject]@{Directory='trial'; Files=@([pscustomobject]@{File='file.msu'; SizeBytes=3})}
    Check ((Get-KitCacheState $trial) -eq 'MISSING') 'Missing folder is never shown as a current download'
    $null=[IO.Directory]::CreateDirectory($trialPath)
    [IO.File]::WriteAllText($filePath,'x')
    Check ((Get-KitCacheState $trial) -eq 'INCOMPLETE') 'Truncated transfer is flagged before hash verification'
    [IO.File]::WriteAllText($filePath,'abc')
    Check ((Get-KitCacheState $trial) -eq 'PRESENT') 'File sizes indicate presence only'
    [IO.File]::Delete($filePath)
    [IO.Directory]::Delete($trialPath,$false)
    $script:PackageRoot = $source
    $lab.Restored = @()
    $lab.Labels = @()
    function Get-KitCacheState { return 'PRESENT' }
    function Write-KitField { param($Label,$Value) $lab.Labels += "$Label $Value" }
    function Repair-KitCommit { $lab.Repairs++ }
    function Restore-KitPackages { param($Root,$Current,$Names) $lab.Restored += $Names }
    foreach ($answer in '','N','maybe') {
        $lab.Responses.Enqueue('3')
        $lab.Responses.Enqueue($answer)
        Invoke-KitRedownload $kit
    }
    Check (!$lab.Repairs -and !$lab.Restored.Count) 'Enter, N or an unrecognized answer keeps every existing download'
    Check ([bool]($lab.Labels -match "$($kit.Cumulative.KB) ALREADY ON USB")) 'A present KB is identified explicitly before the approval prompt'
    $lab.Responses.Enqueue('3')
    $lab.Responses.Enqueue('Y')
    Invoke-KitRedownload $kit
    Check ($lab.Repairs -eq 1 -and ($lab.Restored -join ',') -eq 'Cumulative,DotNet') 'Approval of both monthly sets excludes preparation and platform files'
    $lab.Responses.Enqueue('4')
    $lab.Responses.Enqueue('yes')
    Invoke-KitRedownload $kit
    Check ($lab.Repairs -eq 2 -and $lab.Restored[-1] -eq 'Baseline') 'The fixed preparation set requires a separate explicit approval'

    function Show-IsoCache { param($Root) $lab.DisplayedRoot=$Root }
    function Invoke-IsoRefresh { param($Root) $lab.RequestedRoot=$Root }
    $Mode='Menu'
    $lab.Responses.Enqueue('5')
    Invoke-Maintenance
    Check ($lab.DisplayedRoot -eq (Split-Path -Parent $source) -and $lab.RequestedRoot -eq $lab.DisplayedRoot) 'Offline menu still offers ISO recovery on the same kit'
    $lab.Responses.Enqueue('4')
    $lab.Responses.Enqueue('2')
    $lab.Responses.Enqueue('y')
    Invoke-Maintenance
    Check ($lab.Restored[-1] -eq 'DotNet' -and $lab.Repairs -eq 3) 'Menu 4 can retry a saved .NET release after a failed general lookup'
} finally {
    if ($filePath -and [IO.File]::Exists($filePath)) { [IO.File]::Delete($filePath) }
    if ($trialPath -and [IO.Directory]::Exists($trialPath)) { [IO.Directory]::Delete($trialPath,$false) }
    [IO.File]::Delete($mock)
    [IO.File]::Delete($script:DailyFile)
    [IO.Directory]::Delete($fixture,$false)
}
Write-Host "  $script:checks maintenance checks passed. No network or servicing actions performed." -ForegroundColor Cyan
