#requires -Version 5.1
# Offline regression tests. No Windows Update request, reboot or DISM action.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\POST_UPDATES\Update-Windows.ps1"
function Initialize-UpdateHistory {}
function Get-WindowsContext { [pscustomobject]@{Unit='1111111111111111'} }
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
    $lab = @{ Choice=''; Confirm=''; Busy=$false; Installed=0; Downloaded=0; Rc=2; DownloadRc=2; Query=''; Searched=0; Reboot=$false; Batches=@() }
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
        if ($lab.Rounds -and $lab.Rounds.Count) { return [pscustomobject]@{ResultCode=2;Updates=$lab.Rounds.Dequeue()} }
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
        $lab.Batches += $this.Updates.Count
        $r = [pscustomobject]@{ ResultCode=$lab.Rc; RebootRequired=$lab.Reboot }
        $r | Add-Member ScriptMethod GetUpdateResult { return [pscustomobject]@{ResultCode=$lab.Rc; HResult=0} }
        return $r
    }
    $session = [pscustomobject]@{}
    $session | Add-Member ScriptMethod CreateUpdateSearcher { return $searcher }
    $session | Add-Member ScriptMethod CreateUpdateDownloader { return $downloader }
    $session | Add-Member ScriptMethod CreateUpdateInstaller { return $installer }
    function New-UpdateSession { $session }
    function New-UpdateCollection { New-FakeCollection }
    function Read-Host { param($Prompt) if ($Prompt -like '*accept the applicable terms*') {return $lab.Confirm}; return $lab.Choice }
    function Assert-UpdateIdle { if ($lab.Busy) { throw 'restart pending' } }
    function Test-RestartNeeded { return $false }
    function Invoke-DailyRefresh { throw 'Unexpected daily refresh' }
    function Get-PostContext { throw 'Unexpected online launcher action' }
    function Show-RestartInstructions { throw 'Unexpected restart action' }

    Invoke-UpdateMenu
    Check (!$lab.Searched -and !$lab.Installed) 'Enter skips the entire optional tool'
    Invoke-OnlineUpdates
    Check ($lab.Query -match "Type='Software'.*BrowseOnly=0" -and !$lab.Downloaded) 'Software scan excludes optional offers. Enter skips download'
    Check (!$script:Run.FullScan) 'Declined software offers do not clear the laptop for handoff'
    $items.Item(0).Title = 'BIOS'
    $items.Item(1).Title = 'Preview update'
    Invoke-OnlineUpdates
    Check ($script:Run.FullScan) 'A clean software scan with no eligible items permits the handoff reminder'
    $items.Item(0).Title = 'Display driver'
    $items.Item(1).Title = 'Network driver'
    $lab.Choice = '1,2'
    Invoke-OnlineUpdates -Drivers
    Check ($lab.Query -match "Type='Driver'" -and !$lab.Installed -and !$lab.Downloaded) 'A selection without Y has no effect'
    $lab.Confirm = 'y'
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
    Invoke-OnlineUpdates -Drivers
    Check $script:Run.Failed 'Per-item results surface partial installation'
    $script:Run = New-UpdateRun
    $lab.Rc = 2
    $lab.Batches = @()
    $items.Item(0).InstallationBehavior.Impact = 2
    Invoke-OnlineUpdates -Drivers
    Check (($lab.Batches -join ',') -eq '1,1') 'Exclusive installs get a separate WUA collection'
    $lab.Batches = @()
    $lab.Reboot = $true
    Invoke-OnlineUpdates -Drivers
    Check ($lab.Batches.Count -eq 1 -and $script:Run.Reboot) 'A required reboot defers the exclusive offer'
    $script:Run = New-UpdateRun
    $lab.Batches = @()
    $lab.Reboot = $false
    $installer.RebootRequiredBeforeInstallation = $true
    Invoke-OnlineUpdates -Drivers
    Check (!$lab.Batches.Count -and $script:Run.Reboot) 'The WUA pre-install restart flag is honored'
    $installer.RebootRequiredBeforeInstallation = $false
    $script:Run = New-UpdateRun
    $lab.DownloadRc = 4
    Invoke-OnlineUpdates -Recommended
    Check ($lab.Batches.Count -eq 1 -and $lab.Batches[0] -eq 1 -and $script:Run.Failed) 'A failed recommended download leaves the ready software usable'
    $script:Run = New-UpdateRun
    $lab.DownloadRc = 2
    $lab.Batches = @()
    $items.Item(1).Title = 'Security Intelligence Update (KB2267602)'
    $items.Item(1).InstallationBehavior | Add-Member NoteProperty RebootBehavior 0
    Invoke-OnlineUpdates -Recommended -Companions
    Check ($lab.Batches.Count -eq 1 -and $lab.Batches[0] -eq 1 -and $script:Run.Companions) 'Only independent security tools are batched ahead of a pending Windows USB fix'
    $items.Item(1).InstallationBehavior.RebootBehavior = 2
    Check (!(Test-CompanionUpdate $items.Item(1))) 'Security tools with potential restarts wait for full scan'
    $script:Run = New-UpdateRun
    $lab.Batches = @()
    Invoke-OnlineUpdates -Recommended -Companions
    Check (!$lab.Batches.Count -and !$script:Run.FullScan -and $script:Run.Companions -eq (Get-Date).ToString('yyyy-MM-dd')) 'A clean companion scan is remembered without suppressing the full scan'
    Expect-Error { Invoke-OnlineUpdates -Recommended -Drivers } 'individually'

    function Start-TestOffers {
        param([string[]]$Ids)
        $lab.Batches=@()
        $lab.Searched=0
        $script:Run=New-UpdateRun
        $lab.Rounds=[Collections.Queue]::new()
        foreach ($id in $Ids) {
            $listed=New-FakeCollection
            if ($id) {
                $listed.Add([pscustomobject]@{
                    Title="Security platform KB5007651 ($id)"
                    Identity=[pscustomobject]@{UpdateID=$id}
                    IsDownloaded=$true; EulaAccepted=$true
                    InstallationBehavior=[pscustomobject]@{CanRequestUserInput=$false;Impact=0;RebootBehavior=0}
                })
            }
            $lab.Rounds.Enqueue($listed)
        }
    }
    Start-TestOffers 'first','second',''
    Invoke-OnlineUpdates -Recommended
    Check ($lab.Searched -eq 3 -and $lab.Batches.Count -eq 2 -and $script:Run.FullScan) 'New versions of the same KB install and a clean rescan ends the pass'
    Start-TestOffers 'same','same'
    Invoke-OnlineUpdates -Recommended
    Check ($lab.Searched -eq 2 -and $lab.Batches.Count -eq 1 -and !$script:Run.FullScan) 'Repeated offer neither reinstalls nor reports all clear'
    Start-TestOffers 'first','second','third','fourth'
    Invoke-OnlineUpdates -Recommended
    Check ($lab.Batches.Count -eq 3 -and $lab.Rounds.Count -eq 1 -and !$script:Run.FullScan) 'Changing results stop at three batches'
    Start-TestOffers 'first','second'
    $lab.Reboot=$true
    Invoke-OnlineUpdates -Recommended
    Check ($lab.Searched -eq 1 -and $script:Run.Reboot) 'No rescan past a restart boundary'
    $lab.Reboot=$false
    Start-TestOffers 'first','second'
    $lab.Rc=4
    Invoke-OnlineUpdates -Recommended
    Check ($lab.Searched -eq 1 -and $script:Run.Failed) 'No automatic retry after an installation error'
    $lab.Rc=2
    Start-TestOffers 'first','second'
    $lab.Choice='Y'; $lab.Confirm='n'
    Invoke-OnlineUpdates
    Check ($lab.Batches.Count -eq 1 -and $lab.Searched -eq 1) 'An explicit software Y is limited to the listed offers'
    Start-TestOffers 'first','second'
    $lab.Choice='1'
    Invoke-OnlineUpdates
    Check (!$lab.Batches.Count -and $lab.Searched -eq 1) 'Numbered choices still require confirmation'
    Start-TestOffers 'first','second'
    $lab.Rounds.Peek().Item(0).EulaAccepted=$false
    Invoke-OnlineUpdates -Recommended
    Check (!$lab.Batches.Count -and $lab.Searched -eq 1) 'Declining new license terms stops downloads and rescans'
}

function Test-Cache {
    $lab = @{ Calls=@(); Code=3010; Pending=$false; Installed=[version]'10.0.9000.0'; Stack=[version]'26100.10248.0.1'; Damage='' }
    $script:Run = New-UpdateRun
    function Get-UpdateOs { return $os }
    function Test-RestartNeeded { return $lab.Pending }
    function Test-UpdateBusy { return $false }
    function Test-PackageSet { param($Root,$Folder) if ($lab.Damage -eq $Folder) { throw 'Test damage' }; return "$Folder.msu" }
    function Test-PlatformFile { return 'ssu.cab' }
    function Get-DotNetTargetVersion { [version]'10.0.10011.1' }
    function Get-InstalledPackageVersion { param($kind) if ($kind -eq 'Stack') {return $lab.Stack}; return $lab.Installed }
    function Read-Host { throw 'Unexpected additional package picker' }
    function Install-CachedPackage {
        param([string[]]$File)
        $lab.Calls += ($File -join '+')
        if ($File[0] -eq 'ssu.cab') {
            if ($lab.StackCode) { return $lab.StackCode }
            $lab.Stack = [version]'26100.10248.0.1'
            return 0
        }
        return $lab.Code
    }
    $os = [pscustomobject]@{Build=26300; Revision=9457; Architecture='AMD64'; Release='Dev'; Type='Client'}
    Invoke-CachedUpdates $os
    Check (!$lab.Calls.Count) 'A matching Insider build number cannot authorize the 26H2 batch'
    $os.Release = '26H2'
    $os.Type = 'Server'
    Invoke-CachedUpdates $os
    Check (!$lab.Calls.Count) 'Server installs are outside the USB batch'
    $os.Type = 'Client'
    $lab.Pending=$true
    Expect-Error { Invoke-CachedUpdates $os } 'pending restart'
    Check (!$lab.Calls.Count) 'Pending restart prevents another install'
    $lab.Pending=$false
    Invoke-CachedUpdates $os
    Check ($lab.Calls.Count -eq 1 -and $lab.Calls[0] -eq 'Baseline.msu+DotNet.msu') 'The first build gets the baseline and Framework together'
    Check ($script:Run.Reboot -and $script:Run.Revision -eq 9550 -and $script:Run.DotNet -eq '10.0.10011.1') 'DISM 3010 records both targets'
    $script:Run = New-UpdateRun
    $os.Revision=$inventory.Baseline.Revision
    $lab.Stack = [version]'26100.9550.0.1'
    $lab.Installed = [version]'10.0.10011.1'
    Invoke-CachedUpdates $os
    Check (($lab.Calls[-2..-1] -join ',') -eq 'ssu.cab,Cumulative.msu') 'Old servicing stack is prepared before the monthly target'
    $script:Run = New-UpdateRun
    $lab.Stack = [version]'26100.9550.0.1'
    $lab.StackCode=3010
    Invoke-CachedUpdates $os
    Check ($lab.Calls[-1] -eq 'ssu.cab' -and $script:Run.Reboot -and !$script:Run.Revision) 'An SSU requesting restart is a hard stop'
    $script:Run = New-UpdateRun
    $lab.Stack = [version]'26100.10248.1.15'
    $lab.StackCode=0
    $lab.Installed = [version]'10.0.9347.1'
    Invoke-CachedUpdates $os
    Check ($lab.Calls[-1] -eq 'Cumulative.msu+DotNet.msu') 'Both current monthly targets share one DISM call'
    $script:Run = New-UpdateRun
    $lab.Damage='Cumulative'
    Invoke-CachedUpdates $os
    Check ($lab.Calls[-1] -eq 'DotNet.msu' -and $script:Run.Failed) 'A damaged OS package never blocks a verified independent Framework package'
    $lab.Damage='DotNet'
    $script:Run = New-UpdateRun
    Invoke-CachedUpdates $os
    Check ($lab.Calls[-1] -eq 'Cumulative.msu' -and $script:Run.Failed) 'A damaged Framework package stays out of Windows servicing'
    $lab.Damage=''
    $script:Run = New-UpdateRun
    $os.Revision=$inventory.Cumulative.Revision
    $lab.Installed = [version]'10.0.10112.1'
    $lab.Calls = @()
    Invoke-CachedUpdates $os
    Check (!$lab.Calls.Count) 'A superseding Framework rollup cannot be downgraded'
    $lab.Installed = [version]'10.0.9347.1'
    Invoke-CachedUpdates $os -DotNet
    Check ($lab.Calls[-1] -eq 'DotNet.msu') 'The independent .NET option is preserved'
    $script:Run = New-UpdateRun
    $os.Revision=$inventory.Baseline.Revision
    $lab.Code=0x800F081F
    Expect-Error { Invoke-CachedUpdates $os } 'source files'
    $lab.Code=0x800F081E
    Expect-Error { Invoke-CachedUpdates $os } 'not applicable'
    $lab.Code=87
    Expect-Error { Invoke-CachedUpdates $os } 'installation failed.*0x00000057'
}

function Test-ServicingCommand {
    $lab = @{}
    function Invoke-ServicingProcess { param($Executable,$Arguments) $lab.Path=$Executable; $lab.Line=$Arguments; return 3010 }
    $result = Install-CachedPackage -File @('E:\test files\Baseline\os.msu','E:\test files\DotNet\net.msu')
    Check ($result -eq 3010 -and $lab.Path -like '*\System32\dism.exe') 'The real command builder uses system DISM'
    Check ($lab.Line -eq '/Online /English /Add-Package /PackagePath:"E:\test files\Baseline\os.msu" /PackagePath:"E:\test files\DotNet\net.msu" /NoRestart') 'Ordered quoted targets only, no folders or forced applicability'
    Expect-Error { Install-CachedPackage 'bad"argument.msu' } 'Invalid servicing path'
    Expect-Error { Install-CachedPackage 'D:\test.exe' } 'Invalid servicing path'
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
        $meter.Servicing = $true
        $meter.Percent = 100
        $meter.ReadingMs = -6000
        Check ((Format-UpdateMeter $meter 74) -match 'Windows working.*BUSY') 'A finished extraction cannot masquerade as a finished update'
        Add-ServicingText $meter ('[== 3% ==]' + [char]13)
        Check ((Format-UpdateMeter $meter 74) -match 'Installing.*3%') 'Progress resumes on the next Windows reading'
        Close-UpdateMeter $meter
        $output = [IO.File]::ReadAllText($tempLog)
        Check (([regex]::Matches($output,'Unpacking \| 37%')).Count -eq 2) 'A quiet installer still produces a heartbeat in the log'

        $calls = @{ Count=0 }
        $item = [pscustomobject]@{ ResultCode=2 }
        $returned = Invoke-OnlineOperation 'Waiting for WUA' {
            $calls.Count++
            Start-Sleep -Milliseconds 1500
            $item
        }
        $output = [IO.File]::ReadAllText($tempLog)
        Check ($output -match 'Waiting for WUA \| working' -and $output -match 'Waiting for WUA returned after') 'Synchronous WUA calls have an independent progress display and elapsed log'
        Check ($calls.Count -eq 1 -and [object]::ReferenceEquals($returned,$item)) 'Display preserves the original WUA result on the calling thread'
        Expect-Error { Invoke-OnlineOperation 'Error test' { $calls.Count++; throw 'Test scan failure' } } 'Test scan failure'
        Check ($calls.Count -eq 2) 'A failed WUA call is never replayed by the display'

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
Check (@(Get-UpdateNumbers 'yes' 3 $false).Count -eq 3) 'Yes selects all recommended software'
Expect-Error { Get-UpdateNumbers 'Y' 4 $true } 'listed update'
Check ((Get-OfferExclusion ([pscustomobject]@{Title='Windows 11, version 26H2'}) $false) -eq 'feature upgrade') 'Unadorned feature release excluded'
Check ((Get-OfferExclusion ([pscustomobject]@{Title='Firmware package'}) $false) -eq 'firmware') 'Software firmware payloads are excluded'
Test-ServicingCommand
Test-Cache
Test-Online
Test-ServicingMeter
Write-Host "  $script:Count update checks passed. No online scan or installation performed." -ForegroundColor Cyan
