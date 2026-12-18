#requires -Version 5.1
# Offline regression tests. No Windows Update request, reboot or DISM action.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\POST_UPDATES\Update-Windows.ps1"
$script:Count = 0

function Check {
    param([bool]$Ok, [string]$Name)
    if (!$Ok) { throw "FAIL: $Name" }
    $script:Count++
    Write-Host "  PASS  $Name" -ForegroundColor Green
}

function Expect-Error {
    param([scriptblock]$Test, [string]$Expected)
    $message = ''
    try { & $Test } catch { $message = $_.Exception.Message }
    Check ($message -match $Expected) "Expected '$Expected', received '$message'"
}

function New-FakeCollection {
    $collection = [pscustomobject]@{ Values=@(); Count=0 }
    $collection | Add-Member ScriptMethod Add { param($item) $this.Values += $item; $this.Count++ }
    $collection | Add-Member ScriptMethod Item { param($index) return $this.Values[$index] }
    return $collection
}

function Test-Online {
    $lab = @{ Choice=''; Confirm=''; Busy=$false; Installed=0; Downloaded=0; Rc=2; DownloadRc=2; Query=''; Searched=0 }
    $items = New-FakeCollection
    foreach ($name in 'Display driver','Network driver','Firmware','Preview') {
        $items.Add([pscustomobject]@{Title=$name; IsDownloaded=($name -eq 'Network driver'); EulaAccepted=$true
            MaxDownloadSize=1MB; InstallationBehavior=[pscustomobject]@{CanRequestUserInput=$false;Impact=0} })
    }
    $searcher = [pscustomobject]@{ Online=$false }
    $searcher | Add-Member ScriptMethod Search {
        param($q)
        $lab.Query = $q
        $lab.Searched++
        return [pscustomobject]@{ ResultCode=2; Updates=$items }
    }
    $downloader = [pscustomobject]@{ Updates=$null }
    $downloader | Add-Member ScriptMethod Download {
        $lab.Downloaded += $this.Updates.Count
        $d = [pscustomobject]@{ ResultCode=$lab.DownloadRc }
        $d | Add-Member ScriptMethod GetUpdateResult { return [pscustomobject]@{ ResultCode=$lab.DownloadRc; HResult=0 } }
        return $d
    }
    $installer = [pscustomobject]@{ Updates=$null; IsBusy=$false; RebootRequiredBeforeInstallation=$false; AllowSourcePrompts=$true; ForceQuiet=$false }
    $installer | Add-Member ScriptMethod Install {
        $lab.Installed += $this.Updates.Count
        $r = [pscustomobject]@{ ResultCode=$lab.Rc; RebootRequired=$true }
        $r | Add-Member ScriptMethod GetUpdateResult { return [pscustomobject]@{ResultCode=$lab.Rc; HResult=0} }
        return $r
    }
    $session = [pscustomobject]@{}
    $session | Add-Member ScriptMethod CreateUpdateSearcher { return $searcher }
    $session | Add-Member ScriptMethod CreateUpdateDownloader { return $downloader }
    $session | Add-Member ScriptMethod CreateUpdateInstaller { return $installer }
    function New-UpdateSession { $session }
    function New-UpdateCollection { New-FakeCollection }
    function Read-Host { param($Prompt) if ($Prompt -like '*INSTALL to proceed*') {return $lab.Confirm}; return $lab.Choice }
    function Assert-UpdateIdle { if ($lab.Busy) { throw 'restart pending' } }

    Invoke-UpdateMenu
    Check (!$lab.Searched -and !$lab.Installed) 'Enter skips the entire optional tool'
    Invoke-OnlineUpdates
    Check ($lab.Query -match "Type='Software'.*BrowseOnly=0" -and !$lab.Downloaded) 'Software scan excludes optional offers. Enter skips download'
    $lab.Choice = '1,2'
    Invoke-OnlineUpdates -Drivers
    Check ($lab.Query -match "Type='Driver'" -and !$lab.Installed -and !$lab.Downloaded) 'A selection without INSTALL has no effect'
    $lab.Confirm = 'INSTALL'
    $lab.Busy = $true
    Expect-Error { Invoke-OnlineUpdates -Drivers } 'restart pending'
    $lab.Busy = $false
    Invoke-OnlineUpdates -Drivers
    Check ($lab.Installed -eq 2 -and $lab.Downloaded -eq 1) 'Only selected drivers installed and previously downloaded items reused'
    Check ($installer.ForceQuiet -and !$installer.AllowSourcePrompts) 'No interactive source prompts requested'
    $lab.DownloadRc = 4
    Expect-Error { Invoke-OnlineUpdates -Drivers } 'Download incomplete'
    Check ($lab.Installed -eq 2) 'No partial installation after failed download'
    $lab.DownloadRc = 2
    $lab.Rc = 3
    Expect-Error { Invoke-OnlineUpdates -Drivers } 'did not succeed'
    $items.Item(0).InstallationBehavior.Impact = 2
    Expect-Error { Invoke-OnlineUpdates -Drivers } 'by itself'
}

function Test-Cache {
    $lab = @{ Confirm=''; Called=0; Code=3010; Set=''; Prompts=0; RestartHint=''; Pending=$false }
    function Get-CimInstance { return $null }
    function Get-UpdateOs { return $os }
    function Test-RestartNeeded { return $lab.Pending }
    function Show-RestartInstructions { param($NextStep) $lab.RestartHint = $NextStep }
    function Get-Process { return $null }
    function Test-PackageSet { param($Root,$Folder) $lab.Set = $Folder; return 'fixture.msu' }
    function Read-Host {
        param($Prompt)
        if ($Prompt -notlike '*INSTALL to proceed*') { throw 'Unexpected additional package picker' }
        $lab.Prompts++
        return $lab.Confirm
    }
    function Install-CachedPackage { param($File) $lab.Called++; return $lab.Code }
    $os = [pscustomobject]@{Build=26300; Revision=9457; Architecture='AMD64'}
    Check ((Get-UpdateAdvice $os) -match 'Choose 1 to prepare') 'Original 26H2 build gets plain-language preparation advice'
    $lab.Pending=$true
    Check ((Get-UpdateAdvice $os) -match 'Restart first') 'Pending restart takes priority over package advice'
    Expect-Error { Invoke-CachedUpdates $os } 'pending restart'
    Check (!$lab.Prompts -and !$lab.Called) 'No install prompt when a restart is needed'
    $lab.Pending=$false
    Invoke-CachedUpdates $os
    Check (!$lab.Called) 'Cached install requires explicit confirmation'
    $lab.Confirm='INSTALL'
    Invoke-CachedUpdates $os
    Check ($lab.Set -eq 'Baseline' -and $lab.Called -eq 1) 'Initial ISO gets only the prerequisite in this pass'
    Check ($lab.Prompts -eq 2 -and $lab.RestartHint -match 'choose 1 again') 'Just one confirmation per pass, then guidance on what to run next'
    $os.Revision=$inventory.Baseline.Revision
    $lab.Code=0
    Invoke-CachedUpdates $os
    Check ($lab.Set -eq 'Cumulative' -and $lab.Called -eq 2) 'After prerequisite the Windows target becomes available'
    Check ((Get-UpdateAdvice $os) -match 'main Windows update') 'Second launch recommends the main Windows update'
    $os.Revision=$inventory.Cumulative.Revision
    Invoke-CachedUpdates $os
    Check ($lab.Called -eq 2 -and (Get-UpdateAdvice $os) -match 'Choose 2') 'Current Windows directs technicians online without silently installing .NET'
    Invoke-CachedUpdates $os -DotNet
    Check ($lab.Set -eq 'DotNet' -and $lab.Called -eq 3) 'Offline app fixes have a separate explicit choice'
    $os.Revision=$inventory.Baseline.Revision
    $lab.Code=0x800F081F
    Expect-Error { Invoke-CachedUpdates $os } 'source files'
    $lab.Code=0x800F081E
    Expect-Error { Invoke-CachedUpdates $os } 'not applicable'
    $lab.Code=87
    Expect-Error { Invoke-CachedUpdates $os } 'installation failed.*0x00000057'
}

function Test-ServicingMeter {
    $script:UpdateLog = [IO.Path]::GetTempFileName()
    $tempLog = $script:UpdateLog
    try {
        $meter = New-UpdateMeter 'Preparing'
        Add-ServicingText $meter ('Processing 1 of 1 - Expand' + [char]13 + '[===== 1')
        Add-ServicingText $meter ('8.7% =====]' + [char]13)
        Check ($meter.Label -eq 'Unpacking' -and $meter.Percent -eq 18) 'Detects Expand and parses a percentage split over two buffers'
        Add-ServicingText $meter ('[== 25,5% ==]' + [char]8 + '[== 37.3% ==]' + [Environment]::NewLine)
        Check ($meter.Percent -eq 37) 'Carriage returns, decimals, backspaces and line endings update the same meter'
        $line = Format-UpdateMeter $meter 40
        Check ($line.Length -le 40 -and $line -notmatch '[\r\n]') 'Narrow console meter never wraps'
        $meter.LastLog = -40000
        Show-UpdateMeter $meter
        Add-ServicingText $meter ('Adding package' + [char]13 + '[== 2.0% ==]' + [char]13)
        Check ($meter.Label -eq 'Installing' -and $meter.Percent -eq 2) 'A fresh installation phase can report a lower percentage'
        Close-UpdateMeter $meter
        $output = [IO.File]::ReadAllText($tempLog)
        Check (([regex]::Matches($output,'Unpacking \| 37%')).Count -eq 2) 'A quiet installer still produces a heartbeat in the log'

        # Test actual asynchronous pipes with a harmless child that mimics DISM.
        $argsText = '-NoProfile -NonInteractive -Command "[Console]::Write(''Processing 1 of 1 - Expand''+[char]13+''[== 71.5% ==]''+[char]13); [Console]::Error.WriteLine(''test stderr''); [Console]::Write(''end of test''); exit 3010"'
        $code = Invoke-ServicingProcess "$PSHOME\powershell.exe" $argsText
        $output = [IO.File]::ReadAllText($tempLog)
        Check ($code -eq 3010 -and $output -match '0x00000BC2') 'Real child process returns and logs reboot-required exit code'
        Check ($output -match '71%' -and $output -match 'end of test' -and $output -match 'test stderr') 'Both pipes drain including an unterminated final line'
        $script:UpdateLog = $null
        $digest = Get-VerifiedFileHash $tempLog 'Check file'
        Check ($digest -eq (Get-FileHash -LiteralPath $tempLog -Algorithm SHA256).Hash) 'Streaming verification produces the standard SHA-256 digest'
    } finally {
        $script:UpdateLog = $null
        [IO.File]::Delete($tempLog)
    }
}

Check (@(Get-CachedOptions 26300 9457 ARM64 $false).Count -eq 0) 'x64 packages excluded on ARM64'
Check (@(Get-CachedOptions 22000 1 AMD64 $false).Count -eq 0) 'No 26H2 packages before upgrade'
$inventory = Get-KitInventory (Join-Path $PSScriptRoot '..\POST_UPDATES')
$latest = $inventory.Cumulative.Revision
Check (@(Get-CachedOptions 26300 $latest AMD64 $true).Count -eq 0) 'Already current build and .NET skipped'
Check (@(Get-CachedOptions 26300 ($latest+1) AMD64 $true).Count -eq 0) 'Newer Windows revision never downgraded'
Check (@(Get-CachedOptions 26300 ($latest+1) AMD64 $false)[0].KB -eq $inventory.DotNet.KB) 'Independent .NET option on newer Windows builds'
Check ((@(Get-UpdateNumbers '3,1,3' 4 $true) -join ',') -eq '3,1') 'Driver selections are deduplicated'
Expect-Error { Get-UpdateNumbers 'all' 4 $true } 'listed update'
Expect-Error { Get-UpdateNumbers '5' 4 $false } 'not listed'
Check (@(Get-UpdateNumbers 'All' 4 $false).Count -eq 4) 'Optional bulk selection for software'
Check ((Get-OfferExclusion ([pscustomobject]@{DriverClass='Firmware'; Title='Vendor update'}) $true) -eq 'firmware') 'Driver firmware class is excluded'
Check ((Get-OfferExclusion ([pscustomobject]@{Title='Feature update to Windows 11'}) $false) -eq 'feature upgrade') 'Feature upgrades excluded'
Test-Cache
Test-Online
Test-ServicingMeter
Write-Host "  $script:Count update checks passed. No online scan or installation performed." -ForegroundColor Cyan
