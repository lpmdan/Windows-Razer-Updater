#requires -Version 5.1
# Offline fixtures by default. -Live also requests public Microsoft metadata
# and HTTP headers. Neither mode downloads installers or changes the kit.
[CmdletBinding()]
param([switch]$Live)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
. "$PSScriptRoot\..\MAINTENANCE\Catalog.ps1"
$script:checks = 0

function Confirm-Case {
    param([bool]$Pass, [string]$Label)
    if (!$Pass) { throw "Failed check $Label" }
    Write-Host "  PASS  $Label" -ForegroundColor Green
    $script:checks++
}

function Confirm-Rejected {
    param([scriptblock]$Run, [string]$Pattern)
    $errorText = ''
    try { $null = & $Run } catch { $errorText = $_.Exception.Message }
    if ($errorText -notmatch $Pattern) { throw "Expected '$Pattern', got '$errorText'." }
    Confirm-Case $true "Reject $Pattern"
}

function New-SearchRow {
    param([string]$Title, [string]$Date, [long]$Size = 5303057360)
    $id = [guid]::NewGuid().ToString()
    return @"
<tr id="$($id)_R3">
  <td class="cell" id="$($id)_C1_R3"><a>$Title</a></td>
  <td id="$($id)_C2_R3">Windows 11</td>
  <td id="$($id)_C3_R3">Security Updates</td>
  <td id="$($id)_C4_R3"> $Date </td>
  <td id="$($id)_C6_R3"><span id="$($id)_originalSize">$Size</span></td>
</tr>
"@
}

function New-DialogFile {
    param([int]$Index, [string]$File)
    $head = "downloadInformation[0].files[$Index]"
    return @"
$head = new Object();
$head.url = 'https://catalog.sf.dl.delivery.mp.microsoft.com/files/$File';
$head.fileName = '$File';
$head.sha256 = 'ni6nT5j/nCZ4jZzzE/fxZm66pZs0ELC69fe/ogMbEv8=';
"@
}

function Test-CatalogFixtures {
    $title = '2026-12 Cumulative Update for Windows 11, version 26H2 for x64-based Systems (KB5143899) (26300.10253)'
    $runtime = '2026-12 Cumulative Update for .NET Framework 3.5 and 4.8.1 for Windows 11, version 26H2 for x64 (KB5137299)'
    $current = (New-SearchRow $title '12/11/2026').Replace('Security Updates','Updates')
    $older = New-SearchRow ($title.Replace('10253','10251').Replace('5143899','5143579')) '12/15/2026'
    $excluded = (New-SearchRow ($title.Replace('Update for','Update Preview for').Replace('10253','10999')) '12/18/2026') +
        (New-SearchRow ($title.Replace('26H2','25H2')) '12/18/2026') +
        (New-SearchRow ($title.Replace('26300','26200')) '12/18/2026') +
        (New-SearchRow ($title.Replace('x64','arm64')) '12/18/2026') +
        (New-SearchRow ($title.Replace('Cumulative','Setup Dynamic')) '12/18/2026') +
        (New-SearchRow ($runtime.Replace('Update for','Update Preview for')) '12/18/2026')
    $net = New-SearchRow $runtime '12/8/2026' 106604901
    $previous = New-SearchRow ($runtime.Replace('2026-12','2026-10').Replace('5137299','5127694')) '12/15/2026'
    $all = $excluded + $older + $current + $previous + $net
    $win = ConvertFrom-CatalogSearch $all Windows
    $dot = ConvertFrom-CatalogSearch $all DotNet
    Confirm-Case ($win.KB -eq 'KB5143899' -and $win.Revision -eq 10253 -and $win.Build -eq 26300) 'Pick the highest stable Windows build over later edits to older builds'
    Confirm-Case ($win.Security.KB -eq 'KB5143579' -and $win.Security.Revision -eq 10251) 'A later non-security cumulative build keeps the latest security release visible'
    $base = New-SearchRow '2026-09 Cumulative Update Preview for Windows 11, version 26H2 for x64-based Systems (KB5124010) (26300.9550)' '9/29/2026'
    Confirm-Case ($null -eq (ConvertFrom-CatalogSearch $base Windows) -and
        (ConvertFrom-CatalogSearch $base Baseline).KB -eq 'KB5124010' -and
        $null -eq (ConvertFrom-CatalogSearch ($base.Replace('9550','9551')) Baseline)) 'Only the exact preparation preview can be recovered outside monthly discovery'
    Confirm-Case ($win.Date -eq '2026-12-11' -and $win.SizeBytes -eq 5303057360) 'Exact Windows day and total above 4 GiB'
    Confirm-Case ($dot.KB -eq 'KB5137299' -and $dot.Date -eq '2026-12-08' -and $null -eq $dot.Revision) 'Pick newer .NET release month and parse single-digit US day'
    Confirm-Case ($null -eq ($dot | ConvertTo-Json | ConvertFrom-Json).Revision) 'Framework revision remains null after writing and reading a kit'
    Confirm-Case ($null -eq (ConvertFrom-CatalogSearch $excluded Windows)) 'Exclude previews, wrong OS, CPU, and Dynamic Updates'
    Confirm-Case ($null -eq (ConvertFrom-CatalogSearch $excluded DotNet)) 'Exclude .NET previews'
    Confirm-Case ($null -eq (ConvertFrom-CatalogSearch '<span id="ctl00_catalogBody_noResultText">' Windows)) 'Recognize an explicit empty search'
    Confirm-Rejected { ConvertFrom-CatalogSearch '<h1>Sign in to Wi-Fi</h1>' Windows } 'Cannot read Microsoft Catalog'
    Confirm-Rejected { ConvertFrom-CatalogSearch ($current.Replace('originalSize','other')) Windows } 'omitted the size'
    Confirm-Rejected { ConvertFrom-CatalogSearch ($current.Replace('>Updates<','>Drivers<')) Windows } 'classification'

    $main = 'windows11.0-kb5143899-x64_d866c29a70d6675bcaee067dc5e21d20e05c889e.msu'
    $checkpoint = 'windows11.0-kb5043080-x64_953449672073f8fb99badb4cc6d5d7849b9c83e8.msu'
    $header = "downloadInformation[0].updateID ='$($win.Id)'; downloadInformation[0].enTitle ='$title';"
    $dialog = $header + (New-DialogFile 0 $checkpoint) + (New-DialogFile 1 $main)
    $records = @(ConvertFrom-CatalogDialog $dialog $win)
    Confirm-Case ($records.Count -eq 2 -and $records[0].KB -eq $win.KB -and $records[1].KB -eq 'KB5043080') 'Keep checkpoints even when Microsoft lists the target last'
    Confirm-Case ($records[0].SHA256 -eq '9E2EA74F98FF9C26788D9CF313F7F1666EBAA59B3410B0BAF5F7BFA2031B12FF') 'Decode the Microsoft SHA-256'
    Confirm-Rejected { ConvertFrom-CatalogDialog ($dialog.Replace($win.Id,'other')) $win } 'download record'
    Confirm-Rejected { ConvertFrom-CatalogDialog ($dialog.Replace($title,'other')) $win } 'title changed'
    Confirm-Rejected { ConvertFrom-CatalogDialog ($dialog.Replace('mp.microsoft.com','mp.microsoft.com.invalid')) $win } 'download link'
    Confirm-Rejected { ConvertFrom-CatalogDialog ($dialog.Replace('https:','http:')) $win } 'download link'
    Confirm-Rejected { ConvertFrom-CatalogDialog ($dialog.Replace('/files/','/files/wrong')) $win } 'download link'
    Confirm-Rejected { ConvertFrom-CatalogDialog ($dialog.Replace('sha256','sha1')) $win } 'SHA-256'
    Confirm-Rejected { ConvertFrom-CatalogDialog ($dialog.Replace('x64_', 'arm64_')) $win } 'package name'
    Confirm-Rejected { ConvertFrom-CatalogDialog ($header + (New-DialogFile 0 $checkpoint)) $win } 'Missing requested package'
    $netFile = 'windows11.0-kb5137299-x64-ndp481_39076c826f79cf5f914c7765254f17ee244de294.msu'
    $netDialog = $header.Replace($win.Id,$dot.Id).Replace($title,$runtime) + (New-DialogFile 0 $netFile)
    Confirm-Case ((ConvertFrom-CatalogDialog $netDialog $dot).KB -eq $dot.KB) 'Accept the Framework installer naming convention'
    Confirm-Rejected { ConvertFrom-CatalogDialog ($netDialog.Replace('-ndp481','')) $dot } 'package type'

    # Local mocks cover the composition of search and download requests.
    function Get-CatalogPage {
        param($Query, $UpdateId, $TimeoutSec)
        if ($TimeoutSec -ne 4) { throw 'Unexpected timeout' }
        if ($UpdateId -eq $dot.Id) { return $netDialog }
        if ($UpdateId) { return $dialog }
        return $all
    }
    function Get-CatalogFileLength {
        param($Url, $TimeoutSec)
        if ($TimeoutSec -ne 4) { throw 'Unexpected timeout' }
        if ($Url -like "*$main") { return 4769295620L }
        if ($Url -like "*$netFile") { return 106604901L }
        return 533761740L
    }
    $legacy = [pscustomobject]@{KB=$dot.KB; Revision=[pscustomobject]@{}; Files=@(Get-CatalogPackages $dot -TimeoutSec 4)}
    Confirm-Case ((Get-SavedCatalogFiles DotNet $legacy -TimeoutSec 4).KB -eq $dot.KB) 'Earlier .NET inventory with an empty object can be repaired'
    $found = Get-CatalogCandidate Windows -TimeoutSec 4
    $files = @(Get-CatalogPackages $found -TimeoutSec 4)
    Confirm-Case ($files.Count -eq 2 -and $files[0].SizeBytes -eq 4769295620L) 'Pass through short timeouts and per-file byte counts'
    $set = [pscustomobject]@{KB=$win.KB; Revision=$win.Revision; Files=$files}
    $set.Files[0].Url = 'https://untrusted.invalid/other'
    $replacement = @(Get-SavedCatalogFiles Cumulative $set -TimeoutSec 4)
    Confirm-Case ($replacement.Count -eq 2 -and $replacement[0].Url -like 'https://catalog.sf.dl.delivery.mp.microsoft.com/*') 'Same-version replacement gets every link from the fresh Catalog'
    $set.Revision--
    Confirm-Rejected { Get-SavedCatalogFiles Cumulative $set -TimeoutSec 4 } 'expected KB5143899'
    $set.Revision++
    $set.Files[1].SHA256 = 'a' * 64
    Confirm-Rejected { Get-SavedCatalogFiles Cumulative $set -TimeoutSec 4 } 'file list changed'
    $set.Files = @($set.Files[0])
    Confirm-Rejected { Get-SavedCatalogFiles Cumulative $set -TimeoutSec 4 } 'file list changed'
    $dialog = $header + (New-DialogFile 0 $main)
    Confirm-Rejected { Get-CatalogPackages $win -TimeoutSec 4 } 'sizes do not add up'
}

Test-CatalogFixtures
if ($Live) {
    foreach ($kind in 'Windows','DotNet') {
        $candidate = Get-CatalogCandidate $kind
        $files = @(Get-CatalogPackages $candidate)
        Confirm-Case ($candidate.KB -eq $files[0].KB) "$kind live Catalog, downloads and byte counts"
        Write-Host "  $($candidate.Title)"
        foreach ($file in $files) { Write-Host "    $($file.KB)  $($file.SizeBytes) bytes  $($file.SHA256)" }
    }
}
Write-Host "  $script:checks Catalog checks passed. No packages downloaded or installed." -ForegroundColor Cyan
