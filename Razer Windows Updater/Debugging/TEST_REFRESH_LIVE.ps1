#requires -Version 5.1
# Explicit live integration test. Uses an isolated copy of the package list
# with older simulated releases. No installation, servicing or real kit swap.
[CmdletBinding()]
param([switch]$Live)
$ErrorActionPreference = 'Stop'
if (!$Live) { Write-Host 'Add -Live to test a full catalog refresh in a temporary folder. Allow 7 GiB free.'; return }
. "$PSScriptRoot\..\MAINTENANCE\Update-Usb.ps1"
. "$PSScriptRoot\..\POST_UPDATES\Cache.ps1"
$source = $script:PackageRoot
$original = Get-KitInventory $source
$fixture = Join-Path $PSScriptRoot ('Live-' + [guid]::NewGuid().ToString('N'))
$script:events = @()
function Write-UpdateLog { param($Text) $script:events += $Text }
function Confirm-Live {
    param([bool]$Result,[string]$Label)
    if (!$Result) { throw "FAIL  $Label" }
    Write-Host "  PASS  $Label" -ForegroundColor Green
}
if ((Get-KitFreeBytes $source) -lt 7GB) { throw 'Allow at least 7 GiB for the test copy.' }
$null = [IO.Directory]::CreateDirectory($fixture)
try {
    $offers = @(Get-LiveReleases)
    $changed = New-ReleaseReport $original $offers
    if ($changed.Changes.Count) { throw 'Refresh this kit first. This test only resumes copies of current files.' }
    $script:PackageRoot = $fixture
    $script:DailyFile = Join-Path $fixture 'LastCheck.json'
    $seed = Get-KitInventory $source
    foreach ($offer in $offers) {
        $name = if ($offer.Kind -eq 'Windows') { 'Cumulative' } else { 'DotNet' }
        $saved = $original.$name
        $wanted = @(Get-CatalogPackages $offer)
        if ($saved.KB -ne $offer.KB -or $wanted.Count -ne $saved.Files.Count) { throw "Unexpected release for $name." }
        $folder = Join-Path $fixture "$name-$($offer.KB)"
        $null = [IO.Directory]::CreateDirectory($folder)
        foreach ($file in $wanted) {
            $entry = $saved.Files | Where-Object { $_.File -eq $file.File -and $_.SHA256 -eq $file.SHA256 }
            if (!$entry) { throw 'The test only supports downloads already stored on this kit.' }
            $filePath = Join-Path (Join-Path $source $saved.Directory) $file.File
            $destination = Join-Path $folder $file.File
            if ($file.KB -eq $saved.KB) { $destination += '.part' }
            [IO.File]::Copy($filePath,$destination,$false)
            if ($destination.EndsWith('.part')) {
                $stream = [IO.File]::OpenWrite($destination)
                try { $stream.SetLength($stream.Length - 1MB) } finally { $stream.Dispose() }
            }
        }
        $fake = if ($name -eq 'Cumulative') { 'KB1000001' } else { 'KB1000002' }
        $prior = $seed.$name
        $prior.Directory = $name
        $prior.KB = $fake
        $prior.Date = '2000-01-01'
        $prior | Add-Member NoteProperty Month '2000-01' -Force
        if ($name -eq 'Cumulative') { $prior.Revision = $saved.Revision - 1 }
        $prior.Files = @($prior.Files[0])
        $prior.Files[0].File = $prior.Files[0].File.Replace($saved.KB.ToLowerInvariant(),$fake.ToLowerInvariant())
        $prior.Files[0].KB = $fake
        $oldFolder = Join-Path $fixture $name
        $null = [IO.Directory]::CreateDirectory($oldFolder)
        [IO.File]::WriteAllText((Join-Path $oldFolder $prior.Files[0].File),'obsolete test payload')
    }
    [IO.File]::WriteAllText((Join-Path $fixture 'Packages.json'),($seed | ConvertTo-Json -Depth 8))
    $scan = Get-ReleaseReport $seed $script:DailyFile
    Confirm-Live ($scan.Changes.Count -eq 2) 'Both live offers detected for the simulated older kit'
    Show-ReleaseReport $seed $scan
    Invoke-KitRefresh $scan
    $active = Get-KitInventory $fixture
    Confirm-Live ($active.Cumulative.KB -eq $original.Cumulative.KB -and $active.DotNet.KB -eq $original.DotNet.KB) 'Real metadata activated in the test kit'
    Confirm-Live (@($script:events -match 'HTTP 206').Count -eq 2) 'Resumed both Microsoft packages and verified the complete files'
    Confirm-Live (!(Test-Path -LiteralPath "$fixture\Cumulative") -and !(Test-Path -LiteralPath "$fixture\DotNet")) 'Superseded files and empty folders retired'
    $choices = @(Get-CachedOptions $active.Build $active.Baseline.Revision AMD64 $false $active)
    Confirm-Live ($choices[0].KB -eq $active.Cumulative.KB -and $choices[1].KB -eq $active.DotNet.KB) 'Post-upgrade installer reads both new targets'
    $status = Read-RecentCheck $script:DailyFile $active
    Confirm-Live ($status -and !$status.Changes.Count) 'Next post-update pass sees the updated daily status'
    # Exercise the explicit same-version path with the much smaller .NET
    # package. The active Windows bundle and the real kit stay untouched.
    $oldNet = Join-Path $fixture $active.DotNet.Directory
    $script:events = @()
    Restore-KitPackages $fixture $active @('DotNet')
    $refreshed = Get-KitInventory $fixture
    $net = Test-PackageSet $fixture DotNet $refreshed
    Confirm-Live ($refreshed.DotNet.KB -eq $original.DotNet.KB -and [IO.File]::Exists($net) -and
        [bool]($script:events -match 'Microsoft HTTP 200 \| starting at byte 0')) 'Same-version recovery fetched and verified a fresh Microsoft .NET file'
    Confirm-Live ($refreshed.Cumulative.Directory -eq $active.Cumulative.Directory -and
        ![IO.Directory]::Exists($oldNet)) 'Only the chosen versioned .NET folder was retired'
    Write-Host '  8 live refresh checks passed. No packages installed.'
} finally {
    $script:PackageRoot = $source
    $dir = Get-Item -LiteralPath $fixture -Force
    if ($dir.Parent.FullName -ne $PSScriptRoot -or $dir.Name -notmatch '^Live-[a-f0-9]{32}$' -or
        ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected test directory.' }
    Remove-Item -LiteralPath $dir.FullName -Force -Recurse
}
