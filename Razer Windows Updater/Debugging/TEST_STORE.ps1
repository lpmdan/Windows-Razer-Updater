#requires -Version 5.1
# Offline integration test. Use the production inventory, hashing and commit
# functions with tiny, synthetic payloads in a project-local throwaway kit.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\POST_UPDATES\Progress.ps1"
. "$PSScriptRoot\..\POST_UPDATES\Inventory.ps1"
. "$PSScriptRoot\..\MAINTENANCE\Store.ps1"

$script:lab = @{
    Checks=0; Free=1GB; Interrupt=''; Corrupt=''; Requests=0
    Reused=@(); Resumed=@(); Written=@(); Log=@()
}
function Check {
    param([bool]$Condition, [string]$Name)
    if (!$Condition) { throw "FAIL  $Name" }
    $script:lab.Checks++
    Write-Host "  PASS  $Name" -ForegroundColor Green
}
function Expect-StoreStop {
    param([scriptblock]$Run, [string]$Match)
    $reason = ''
    try { & $Run } catch { $reason = $_.Exception.Message }
    Check ($reason -match $Match) "Expected $Match | $reason"
}

# Keep only external I/O and the UI behind test doubles.
function Write-KitField {}
function Write-KitHint {}
function Write-UpdateLog { param($Text) $script:lab.Log += $Text }
function Get-KitFreeBytes { param($Root) return $script:lab.Free }
function Test-NewRelease { param($Offer, $Inventory) return $true }
function Get-CatalogPackages { param($Candidate) return $Candidate.Files }
function Get-SavedCatalogFiles { param($Name,$Set) return $Set.Files }
function Get-FixtureBytes { param($KB) return ,([Text.Encoding]::ASCII.GetBytes("test payload $KB")) }
function Receive-KitPackage {
    param($Package, [string]$Destination)
    $script:lab.Requests++
    if (![IO.Path]::GetFullPath($Destination).StartsWith("$fixture\",[StringComparison]::OrdinalIgnoreCase)) {
        throw 'Test double blocked a write outside the temporary kit.'
    }
    if ([IO.File]::Exists($Destination) -and (Get-FileHash -LiteralPath $Destination).Hash -eq $Package.SHA256) {
        $script:lab.Reused += $Package.KB
        return
    }
    $bytes = Get-FixtureBytes $Package.KB
    $partial = "$Destination.part"
    if ($Package.KB -eq $script:lab.Interrupt) {
        [IO.File]::WriteAllBytes($partial,$bytes[0..3])
        throw 'Simulated interruption.'
    }
    if ([IO.File]::Exists($partial)) {
        $script:lab.Resumed += $Package.KB
        [IO.File]::Delete($partial)
    }
    if ($Package.KB -eq $script:lab.Corrupt) { $bytes[0] = 0 }
    [IO.File]::WriteAllBytes($Destination,$bytes)
    $script:lab.Written += $Package.KB
}

function New-FixtureFile {
    param([string]$KB, [switch]$Net)
    $bytes = Get-FixtureBytes $KB
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $digest = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','') }
    finally { $sha.Dispose() }
    $suffix = if ($Net) { '-ndp481' } else { '' }
    $file = 'windows11.0-{0}-x64{1}_{2}.msu' -f $KB.ToLowerInvariant(),$suffix,$digest.Substring(0,40).ToLowerInvariant()
    return [pscustomobject]@{
        File=$file; KB=$KB; SHA256=$digest; SizeBytes=$bytes.Length
        Url="https://catalog.sf.dl.delivery.mp.microsoft.com/$file"
    }
}
function New-FixtureOffer {
    param([string]$KB, [int]$Revision)
    $kind = if ($Revision) { 'Windows' } else { 'DotNet' }
    $files = @(New-FixtureFile $KB -Net:(!$Revision))
    if ($Revision) { $files += $checkpoint }
    return [pscustomobject]@{Kind=$kind; KB=$KB; Revision=$Revision; Files=$files; Date='2026-04-01'}
}
function Save-FixtureList {
    param([string]$Path, $Inventory)
    [IO.File]::WriteAllText($Path,($Inventory | ConvertTo-Json -Depth 8))
}
function Install-FixtureFiles {
    param($Set)
    $dir = Join-Path $fixture $Set.Directory
    $null = [IO.Directory]::CreateDirectory($dir)
    foreach ($file in $Set.Files) {
        [IO.File]::WriteAllBytes((Join-Path $dir $file.File),(Get-FixtureBytes $file.KB))
    }
}

$fixture = Join-Path $PSScriptRoot ('Store-test-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($fixture)
try {
    $list = Join-Path $fixture 'Packages.json'
    $backup = Join-Path $fixture 'Packages.previous.json'
    $pending = Join-Path $fixture 'Packages.pending.json'
    $checkpoint = New-FixtureFile 'KB1000000'
    $seed = [pscustomobject]@{
        Format=1; Build=26300
        Baseline=[pscustomobject]@{Directory='Baseline'; KB='KB1000001'; Date='2026-01-01'; Revision=100
            Files=@((New-FixtureFile 'KB1000001'),$checkpoint)}
        Cumulative=[pscustomobject]@{Directory='Cumulative'; KB='KB1000002'; Date='2026-02-01'; Revision=200
            Files=@((New-FixtureFile 'KB1000002'),$checkpoint)}
        DotNet=[pscustomobject]@{Directory='DotNet'; KB='KB1000003'; Date='2026-02-01'; Revision=$null
            Files=@(New-FixtureFile 'KB1000003' -Net)}
    }
    foreach ($set in $seed.Baseline,$seed.Cumulative,$seed.DotNet) { Install-FixtureFiles $set }
    Save-FixtureList $list $seed
    $originalHash = (Get-FileHash -LiteralPath $list).Hash
    $current = Get-KitInventory $fixture
    $baselinePath = Test-PackageSet $fixture 'Baseline' $current
    $baselineStamp = [IO.File]::GetLastWriteTimeUtc($baselinePath)
    $oldWindows = Test-PackageSet $fixture 'Cumulative' $current
    $oldNet = Test-PackageSet $fixture 'DotNet' $current
    Check ([IO.File]::Exists($oldWindows) -and [IO.File]::Exists($oldNet)) 'Production validation accepts the synthetic kit'
    $windows = New-FixtureOffer 'KB1000004' 300
    $net = New-FixtureOffer 'KB1000005'
    $offers = @($windows,$net)
    $windowsDir = Join-Path $fixture "Cumulative-$($windows.KB)"
    $netDir = Join-Path $fixture "DotNet-$($net.KB)"
    $target = Join-Path $windowsDir $windows.Files[0].File
    $prerequisite = Join-Path $windowsDir $checkpoint.File
    $netTarget = Join-Path $netDir $net.Files[0].File

    Sync-KitPackages -Root $fixture -Current $current -Changes @()
    Check (!$script:lab.Requests -and ![IO.File]::Exists($pending)) 'A current kit needs no staging or downloads'
    $bad = Get-KitInventory $fixture
    $bad.Cumulative.Directory = '..\Baseline'
    Save-FixtureList $backup $bad
    Expect-StoreStop { Repair-KitCommit $fixture } 'Invalid package identity'
    Check ([IO.File]::Exists($oldWindows) -and [IO.File]::Exists($baselinePath)) 'A modified cleanup path cannot redirect deletion'
    [IO.File]::Delete($backup)
    $bad = Get-KitInventory $fixture
    $bad.DotNet.Files[0].File = '..\Packages.json'
    Save-FixtureList $pending $bad
    Expect-StoreStop { Sync-KitPackages $fixture $current $offers } 'Invalid or duplicate'
    Check (!$script:lab.Requests -and (Get-FileHash -LiteralPath $list).Hash -eq $originalHash) 'Modified pending filename rejected before transfer or switch'
    [IO.File]::Delete($pending)

    $script:lab.Free = 128MB
    Expect-StoreStop { Sync-KitPackages $fixture $current $offers } 'free'
    Check (!$script:lab.Requests -and ![IO.Directory]::Exists($windowsDir)) 'Insufficient space stops before any payload transfer'
    Check ((Get-FileHash -LiteralPath $list).Hash -eq $originalHash -and [IO.File]::Exists($oldNet)) 'Low space keeps the active list and files'
    $script:lab.Free = 1GB
    $script:lab.Interrupt = $net.KB
    Expect-StoreStop { Sync-KitPackages $fixture $current $offers } 'Simulated interruption'
    Check ([IO.File]::Exists($target) -and [IO.File]::Exists("$netTarget.part") -and ![IO.File]::Exists($netTarget)) 'Mid-transfer interruption keeps staged and partial files'
    Check ((Get-FileHash -LiteralPath $prerequisite).Hash -eq $checkpoint.SHA256 -and $script:lab.Reused -contains $checkpoint.KB) 'Windows checkpoint reused from the existing kit'
    Check ((Get-FileHash -LiteralPath $list).Hash -eq $originalHash -and [IO.File]::Exists($oldWindows) -and [IO.File]::Exists($oldNet)) 'A partial refresh never switches the active packages'
    $next = Read-KitInventoryFile $pending
    Check ((Get-StagingBytes $fixture $current $next) -eq ($net.Files[0].SizeBytes - 4)) 'Space estimate counts only the remaining bytes'

    # Simulate unplugging during the gap between the two inventory renames.
    [IO.File]::Move($list,$backup)
    Check ((Get-KitInventory $fixture).Cumulative.KB -eq $seed.Cumulative.KB) 'Installer can use the previous inventory during the switch'
    Repair-KitCommit -Root $fixture
    Check ((Get-FileHash -LiteralPath $list).Hash -eq $originalHash -and ![IO.File]::Exists($backup)) 'Recovery restores the previous list before a retry'
    $script:lab.Interrupt = ''
    $script:lab.Corrupt = $net.KB
    Expect-StoreStop { Sync-KitPackages $fixture $current $offers } 'damaged or incomplete'
    Check ($script:lab.Resumed -contains $net.KB -and $script:lab.Reused -contains $windows.KB) 'Retry reuses Windows and resumes the interrupted .NET file'
    Check ((Get-FileHash -LiteralPath $list).Hash -eq $originalHash -and [IO.File]::Exists($oldWindows) -and [IO.File]::Exists($oldNet)) 'Even same-size corruption fails rehash before activation'

    $script:lab.Corrupt = ''
    $note = Join-Path $fixture 'Cumulative\service-note.txt'
    [IO.File]::WriteAllText($note,'Keep this note')
    Sync-KitPackages -Root $fixture -Current $current -Changes $offers
    $current = Get-KitInventory $fixture
    Check ($current.Cumulative.KB -eq $windows.KB -and $current.DotNet.KB -eq $net.KB) 'Windows and .NET activate together'
    Check ((Test-PackageSet $fixture 'Cumulative' $current) -eq $target -and (Test-PackageSet $fixture 'DotNet' $current) -eq $netTarget) 'The installer resolves both replacement packages'
    Check (![IO.File]::Exists($oldWindows) -and ![IO.File]::Exists($oldNet) -and ![IO.Directory]::Exists((Join-Path $fixture 'DotNet'))) 'Only superseded files and empty old folders are retired'
    Check ([IO.File]::ReadAllText($note) -ceq 'Keep this note') 'Unrelated service notes survive cleanup'
    Check (![IO.File]::Exists($backup) -and ![IO.File]::Exists($pending)) 'Successful commit clears its transaction files'

    # A new release can replace an interrupted one. Keep partial downloads
    # shared with the new plan, and retire only abandoned staging files.
    $abandoned = New-FixtureOffer 'KB1000006' 400
    $latest = New-FixtureOffer 'KB1000007' 500
    $newNet = New-FixtureOffer 'KB1000008'
    $script:lab.Interrupt = $newNet.KB
    Expect-StoreStop { Sync-KitPackages $fixture $current @($abandoned,$newNet) } 'Simulated interruption'
    $discard = Join-Path $fixture "Cumulative-$($abandoned.KB)"
    Check ([IO.Directory]::Exists($discard)) 'A newer release has its own staging folder'
    $script:lab.Interrupt = ''
    Sync-KitPackages $fixture $current @($latest,$newNet)
    Check (![IO.Directory]::Exists($discard) -and $script:lab.Resumed -contains $newNet.KB) 'A superseded staging set is removed while shared partials survive'
    Check (![IO.Directory]::Exists($windowsDir) -and ![IO.Directory]::Exists($netDir)) 'Later updates remove the superseded versioned folders'

    # Power loss after activation but before cleanup leaves both lists. A
    # damaged replacement must never cause retirement of the working copy.
    $current = Get-KitInventory $fixture
    $workingWindows = Test-PackageSet $fixture 'Cumulative' $current
    $workingNet = Test-PackageSet $fixture 'DotNet' $current
    $next = Get-KitInventory $fixture
    $next.Cumulative = [pscustomobject]@{Directory='Cumulative-KB1000009'; KB='KB1000009'; Date='2026-05-01'; Revision=600
        Files=@((New-FixtureFile 'KB1000009'),$checkpoint)}
    Install-FixtureFiles $next.Cumulative
    $replacement = Test-PackageSet $fixture 'Cumulative' $next
    [IO.File]::Move($list,$backup)
    Save-FixtureList $list $next
    [IO.File]::WriteAllText($replacement,'bad')
    Expect-StoreStop { Repair-KitCommit $fixture } 'damaged or incomplete'
    Check ([IO.File]::Exists($backup) -and [IO.File]::Exists($workingWindows)) 'Interrupted cleanup preserves old files when replacement verification fails'
    Install-FixtureFiles $next.Cumulative
    Repair-KitCommit $fixture
    Repair-KitCommit $fixture
    Check (![IO.File]::Exists($workingWindows) -and ![IO.File]::Exists($backup) -and [IO.File]::Exists($replacement)) 'Recovery finishes once and can be run again safely'
    Check ((Test-PackageSet $fixture 'DotNet') -eq $workingNet) 'Windows-only recovery keeps the active .NET package'

    # A replaced Catalog binary can keep the same KB. Retry into the same
    # directories with revised filenames and a different prerequisite list.
    $current = Get-KitInventory $fixture
    $initial = New-FixtureOffer 'KB1000010' 700
    $initialNet = New-FixtureOffer 'KB1000011'
    $script:lab.Interrupt = $initialNet.KB
    Expect-StoreStop { Sync-KitPackages $fixture $current @($initial,$initialNet) } 'Simulated interruption'
    $staleWindows = Join-Path $fixture "Cumulative-$($initial.KB)\$($initial.Files[0].File)"
    $staleCheckpoint = Join-Path $fixture "Cumulative-$($initial.KB)\$($checkpoint.File)"
    $stalePartial = Join-Path $fixture "DotNet-$($initialNet.KB)\$($initialNet.Files[0].File).part"
    Check ([IO.File]::Exists($staleWindows) -and [IO.File]::Exists($staleCheckpoint) -and [IO.File]::Exists($stalePartial)) 'Both full and partial files are present from the earlier Catalog listing'
    $revised = New-FixtureOffer $initial.KB 700
    $revisedNet = New-FixtureOffer $initialNet.KB
    foreach ($offer in $revised,$revisedNet) {
        $offer.Files[0].File = $offer.Files[0].File -replace '[a-f0-9]{40}\.msu$',(('f' * 40) + '.msu')
        $offer.Files[0].Url = "https://catalog.sf.dl.delivery.mp.microsoft.com/$($offer.Files[0].File)"
    }
    $revised.Files = @($revised.Files[0])
    $script:lab.Interrupt = ''
    Sync-KitPackages $fixture $current @($revised,$revisedNet)
    Check (![IO.File]::Exists($staleWindows) -and ![IO.File]::Exists($staleCheckpoint) -and ![IO.File]::Exists($stalePartial)) 'Retry removes only the obsolete pending names even when their KBs are unchanged'
    Check ([IO.Path]::GetFileName((Test-PackageSet $fixture 'Cumulative')) -eq $revised.Files[0].File -and
        [IO.Path]::GetFileName((Test-PackageSet $fixture 'DotNet')) -eq $revisedNet.Files[0].File) 'Reissued packages activate without stale files beside them'
    Check ((Test-PackageSet $fixture 'Baseline') -eq $baselinePath -and [IO.File]::GetLastWriteTimeUtc($baselinePath) -eq $baselineStamp) 'Preparation files remain verified and untouched across all refreshes'
    Check ([IO.File]::Exists($note) -and [bool]($script:lab.Log -match 'Retired ')) 'Retired packages are logged and unrelated files still survive'

    # Exercise same-version recovery on an already versioned kit.
    $current = Get-KitInventory $fixture
    $before = (Get-FileHash -LiteralPath $list).Hash
    $healthy = Test-PackageSet $fixture 'Cumulative'
    $missing = Test-PackageSet $fixture 'DotNet'
    [IO.File]::Delete($missing)
    $script:lab.Interrupt = $current.DotNet.KB
    Expect-StoreStop { Restore-KitPackages $fixture $current @('Cumulative','DotNet') } 'Simulated interruption'
    $planned = Read-KitInventoryFile $pending
    Check ($planned.Cumulative.Directory -eq "$($current.Cumulative.Directory)-Repair" -and
        (Get-FileHash -LiteralPath $list).Hash -eq $before -and [IO.File]::Exists($healthy)) 'Redownload uses separate storage and cannot retire a healthy file during an interruption'
    $script:lab.Interrupt = ''
    $script:lab.Corrupt = $current.DotNet.KB
    Expect-StoreStop { Restore-KitPackages $fixture $current @('Cumulative','DotNet') } 'damaged or incomplete'
    Check ([IO.File]::Exists($healthy) -and (Get-FileHash -LiteralPath $list).Hash -eq $before) 'Bad downloaded data leaves the same-version inventory active'
    $script:lab.Corrupt = ''
    Restore-KitPackages $fixture $current @('Cumulative','DotNet')
    $recovered = Get-KitInventory $fixture
    Check ($recovered.Cumulative.KB -eq $current.Cumulative.KB -and $recovered.DotNet.KB -eq $current.DotNet.KB -and
        (Test-PackageSet $fixture 'DotNet') -ne $missing -and ![IO.File]::Exists($healthy)) 'Missing .NET restored together with Windows without advancing either release'
    $keepNet = Test-PackageSet $fixture 'DotNet'
    $script:lab.Written = @()
    Restore-KitPackages $fixture $recovered @('Cumulative')
    Check ((Test-PackageSet $fixture 'Cumulative') -eq $healthy -and (Test-PackageSet $fixture 'DotNet') -eq $keepNet -and
        $script:lab.Written.Count -eq 1 -and $script:lab.Written[0] -eq $current.Cumulative.KB) 'A second explicit redownload replaces only the selected release'
    [IO.File]::WriteAllText($baselinePath,'damaged')
    $script:lab.Written = @()
    Restore-KitPackages $fixture (Get-KitInventory $fixture) @('Baseline')
    Check ((Test-PackageSet $fixture 'Baseline') -ne $baselinePath -and (Test-PackageSet $fixture 'Cumulative') -eq $healthy -and
        $script:lab.Written.Count -eq 2 -and $checkpoint.KB -in $script:lab.Written) 'Baseline repair fetches the damaged preparation set and its own checkpoint without touching Windows'
    $bad = Get-KitInventory $fixture
    $bad.Baseline.Directory += '-Repair\..'
    Expect-StoreStop { Assert-KitInventory $bad } 'Invalid package identity'
    $bad = Get-KitInventory $fixture
    $bad.Cumulative.KB = 'KB1000020'
    Expect-StoreStop { Restore-KitPackages $fixture $bad @('Cumulative') } 'package list changed'
} finally {
    $resolved = (Resolve-Path -LiteralPath $fixture -ErrorAction Stop).ProviderPath
    if ($resolved -ne $fixture -or [IO.Path]::GetDirectoryName($resolved) -ne $PSScriptRoot -or
        [IO.Path]::GetFileName($resolved) -notmatch '^Store-test-[a-f0-9]{32}$' -or
        ((Get-Item -LiteralPath $resolved).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Unexpected test location. No cleanup attempted.'
    }
    [IO.Directory]::Delete($resolved,$true)
}
Write-Host "  $($script:lab.Checks) store checks passed. No network or servicing actions performed." -ForegroundColor Cyan
