# Microsoft Update Catalog exposes HTML and a download dialog. Parse their
# data only. Never run JavaScript returned by the site or follow a redirect.
# Each query names the target USB platform, independent of the bench PC.
function Get-CatalogPage {
    param([string]$Query, [string]$UpdateId, [int]$TimeoutSec)
    $ProgressPreference = 'SilentlyContinue'
    $options = @{
        UseBasicParsing = $true
        Headers = @{ 'Accept-Language' = 'en-US'; 'Cache-Control' = 'no-cache' }
        MaximumRedirection = 0
        TimeoutSec = $TimeoutSec
        ErrorAction = 'Stop'
    }
    $site = 'https://www.catalog.update.microsoft.com'
    if ($UpdateId) {
        $id = ([guid]::Parse($UpdateId)).ToString()
        $options.Uri = "$site/DownloadDialog.aspx"
        $options.Method = 'POST'
        $options.Body = @{ updateIDs = '[{"size":0,"languages":"","uidInfo":"' + $id + '","updateID":"' + $id + '"}]' }
    } else {
        $options.Uri = "$site/Search.aspx?q=" + [uri]::EscapeDataString($Query)
    }
    $page = Invoke-WebRequest @options
    if ($page.StatusCode -ne 200) { throw "Microsoft Catalog returned HTTP $($page.StatusCode)." }
    return $page.Content
}

function ConvertFrom-CatalogSearch {
    param([string]$Html, [ValidateSet('Windows','DotNet','Baseline')][string]$Kind)
    if ($Html -match 'id="ctl00_catalogBody_noResultText"') { return }
    $rows = [regex]::Matches($Html, '(?is)<tr\s+id="(?<id>[0-9a-f-]{36})_R\d+"[^>]*>(?<body>.*?)</tr>')
    if (!$rows.Count) { throw 'Cannot read Microsoft Catalog results. Check the network and try again.' }
    # An anchored title excludes previews, Dynamic Updates, other releases,
    # processors, and similarly named runtime or developer packages.
    $target = if ($Kind -eq 'Windows') {
        '^(\d{4}-\d{2}) Cumulative Update for Windows 11, version 26H2 for x64-based Systems \((KB\d{7})\) \(26300\.(\d+)\)$'
    } elseif ($Kind -eq 'Baseline') {
        # The kit's approved preparation MSU was a preview. Only allow its
        # exact identity during repair. Monthly discovery excludes previews.
        '^(2026-09) Cumulative Update Preview for Windows 11, version 26H2 for x64-based Systems \((KB5124010)\) \(26300\.(9550)\)$'
    } else {
        '^(\d{4}-\d{2}) Cumulative Update for \.NET Framework 3\.5 and 4\.8\.1 for Windows 11, version 26H2 for x64(?:-based Systems)? \((KB\d{7})\)$'
    }
    $offers = foreach ($row in $rows) {
        $id = [guid]::Parse($row.Groups['id'].Value).ToString()
        $body = $row.Groups['body'].Value
        $columns = @{}
        foreach ($cell in [regex]::Matches($body, "(?is)<td\b[^>]*\bid=""$($id)_C([1-4])_R\d+""[^>]*>(.*?)</td>")) {
            $plain = [Net.WebUtility]::HtmlDecode(($cell.Groups[2].Value -replace '<[^>]+>', ' '))
            $columns[$cell.Groups[1].Value] = ($plain -replace '\s+', ' ').Trim()
        }
        if (!$columns['1']) { throw 'Microsoft Catalog returned a result without a title.' }
        $title = $columns['1']
        if ($title -notmatch $target) { continue }
        $month = $Matches[1]
        $kb = $Matches[2].ToUpperInvariant()
        # A no-output expression becomes AutomationNull on PowerShell 5.1
        # and serializes as {}. Framework has no OS revision. Store JSON null.
        $revision = $null
        if ($Kind -ne 'DotNet') { $revision = [int]$Matches[3] }
        if ($columns['2'] -ne 'Windows 11' -or $columns['3'] -notin 'Updates','Security Updates','Critical Updates') {
            throw "Unexpected Microsoft Catalog classification for $kb."
        }
        $date = [datetime]::ParseExact($columns['4'], 'M/d/yyyy', [cultureinfo]::InvariantCulture)
        if ($body -notmatch "id=""$($id)_originalSize"">\s*(\d+)\s*</span>" -or [long]$Matches[1] -le 0) {
            throw "Microsoft Catalog omitted the size for $kb."
        }
        [pscustomobject]@{
            Kind = $Kind; KB = $kb; Build = 26300; Revision = $revision; Classification = $columns['3']
            Date = $date.ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture)
            Month = $month; Title = $title; Id = $id; SizeBytes = [long]$Matches[1]
        }
    }
    # Build number wins on Windows, even when an older build's listing was
    # edited later. .NET has no Windows build, so use release month and day.
    $sorted = @($offers | Sort-Object Revision,Month,Date -Descending)
    if (!$sorted.Count) { return }
    $latest = $sorted[0]
    if ($Kind -eq 'Windows') {
        # A newer cumulative release may be classified as Updates. Make the
        # security release visible without offering a downgrade alongside it.
        $security = $sorted | Where-Object Classification -eq 'Security Updates' | Select-Object -First 1
        if ($security) {
            $latest | Add-Member NoteProperty Security ([pscustomobject]@{KB=$security.KB; Revision=$security.Revision})
        }
    }
    return $latest
}

function Get-SavedCatalogFiles {
    param([ValidateSet('Cumulative','DotNet','Baseline')][string]$Name, $Set, [int]$TimeoutSec=15)
    $kind = if ($Name -eq 'Cumulative') { 'Windows' } else { $Name }
    $html = Get-CatalogPage -Query $Set.KB -TimeoutSec $TimeoutSec
    $candidate = ConvertFrom-CatalogSearch -Html $html -Kind $kind
    # Older refreshes may have saved {} for the unused .NET revision.
    # Always compare the actual files, sizes and hashes below.
    if (!$candidate -or $candidate.KB -ne $Set.KB -or
        ($Name -ne 'DotNet' -and $candidate.Revision -ne $Set.Revision)) {
        throw "Microsoft no longer lists the expected $($Set.KB) release. Use option 1 or a verified master."
    }
    $files = @(Get-CatalogPackages -Candidate $candidate -TimeoutSec $TimeoutSec)
    # Never let the on-disk cache supply the URL. The live Catalog and
    # approved inventory must independently identify the exact same set.
    foreach ($file in $files) {
        $saved = @($Set.Files | Where-Object KB -eq $file.KB)
        if ($files.Count -ne $Set.Files.Count -or $saved.Count -ne 1 -or
            $saved[0].File -ne $file.File -or $saved[0].SizeBytes -ne $file.SizeBytes -or
            $saved[0].SHA256 -ne $file.SHA256) {
            throw "The Microsoft file list changed for $($Set.KB). Keep this kit and check the master."
        }
    }
    return $files
}

function Get-CatalogCandidate {
    param(
        [Parameter(Mandatory)][ValidateSet('Windows','DotNet')][string]$Kind,
        [ValidateRange(1,120)][int]$TimeoutSec = 15
    )
    $query = if ($Kind -eq 'Windows') { 'Windows 11 26H2 x64 Cumulative Update' } else { 'Windows 11 26H2 x64 .NET Framework' }
    $html = Get-CatalogPage -Query $query -TimeoutSec $TimeoutSec
    ConvertFrom-CatalogSearch -Html $html -Kind $Kind
}

function ConvertFrom-CatalogDialog {
    param([string]$Html, $Candidate)
    if ($Html -notmatch "downloadInformation\[0\]\.updateID\s*=\s*'([^']+)';" -or $Matches[1] -ne $Candidate.Id) {
        throw 'Microsoft Catalog returned a different or incomplete download record.'
    }
    if ($Html -notmatch "downloadInformation\[0\]\.enTitle\s*=\s*'([^']+)';" -or $Matches[1] -ne $Candidate.Title) {
        throw 'Microsoft Catalog title changed between the search and download. Check again.'
    }
    $entries = [regex]::Matches($Html, 'downloadInformation\[0\]\.files\[(\d+)\]\s*=\s*new Object\(\);')
    if (!$entries.Count -or $entries.Count -gt 32) { throw 'Unexpected number of files in the Microsoft Catalog download.' }
    $files = @{}
    foreach ($entry in $entries) {
        $index = $entry.Groups[1].Value
        $fields = @{}
        foreach ($field in [regex]::Matches($Html, "downloadInformation\[0\]\.files\[$index\]\.(url|fileName|sha256)\s*=\s*'([^']+)';")) {
            $fields.Add($field.Groups[1].Value, $field.Groups[2].Value)
        }
        $name = $fields['fileName']
        if (!$name -or $name -notmatch '^windows11\.0-(kb\d{7})-x64(-ndp481)?_[0-9a-f]{40}\.msu$') {
            throw 'Microsoft Catalog returned an unexpected package name.'
        }
        $kb = $Matches[1].ToUpperInvariant()
        if ([bool]$Matches[2] -ne ($Candidate.Kind -eq 'DotNet')) { throw "Unexpected package type for $kb." }
        $link = [uri]$fields['url']
        if (!$link -or !$link.IsAbsoluteUri -or $link.Scheme -ne 'https' -or !$link.IsDefaultPort -or
            $link.UserInfo -or $link.Query -or $link.Fragment -or $link.Segments[-1] -cne $name -or
            ($link.Host -ne 'download.microsoft.com' -and $link.Host -notlike '*.delivery.mp.microsoft.com' -and
             $link.Host -notlike '*.download.windowsupdate.com')) {
            throw "Unexpected Microsoft download link for $kb."
        }
        if ($fields['sha256'] -notmatch '^[a-zA-Z0-9+/]{43}=$') { throw "Missing Microsoft SHA-256 for $kb." }
        $digest = [Convert]::FromBase64String($fields['sha256'])
        $files.Add($kb, [pscustomobject]@{
            KB = $kb; File = $name; Url = $link.AbsoluteUri; SizeBytes = 0L
            SHA256 = [BitConverter]::ToString($digest).Replace('-','')
        })
    }
    if (!$files.ContainsKey($Candidate.KB)) { throw "Missing requested package $($Candidate.KB)." }
    if ($Candidate.Kind -eq 'DotNet' -and $files.Count -ne 1) { throw 'Unexpected .NET package dependencies.' }
    $files[$Candidate.KB]
    $files.Values | Where-Object KB -ne $Candidate.KB | Sort-Object KB
}

function Get-CatalogFileLength {
    param([string]$Url, [int]$TimeoutSec)
    $request = [Net.HttpWebRequest]::Create($Url)
    $request.Method = 'HEAD'
    $request.AllowAutoRedirect = $false
    $request.Timeout = 1000 * $TimeoutSec
    $response = $request.GetResponse()
    try {
        if ($response.StatusCode -ne 200 -or $response.ContentLength -le 0) {
            throw 'Microsoft did not return a valid package size.'
        }
        return $response.ContentLength
    } finally { $response.Dispose() }
}

function Get-CatalogPackages {
    param(
        [Parameter(Mandatory)]$Candidate,
        [ValidateRange(1,120)][int]$TimeoutSec = 15
    )
    $html = Get-CatalogPage -UpdateId $Candidate.Id -TimeoutSec $TimeoutSec
    $files = @(ConvertFrom-CatalogDialog -Html $html -Candidate $Candidate)
    $sum = 0L
    foreach ($file in $files) {
        $file.SizeBytes = Get-CatalogFileLength -Url $file.Url -TimeoutSec $TimeoutSec
        $sum += $file.SizeBytes
    }
    # The Catalog total includes every checkpoint. Reject a truncated
    # dialog, even if its target package and individual digests look valid.
    if ($sum -ne $Candidate.SizeBytes) { throw "Catalog file sizes do not add up for $($Candidate.KB)." }
    return $files
}
