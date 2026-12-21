# English (United States) x64 media from Microsoft's Download Windows 11
# verification table. Re-approve the size and digest together for new media.
function Get-ApprovedIso {
    return @{ Name='Windows11_26H2.iso'; Size=9047330816L
        SHA256='BD4307DF32BC8AF33B39CCECB1174AEB345386630F89A2B86C7A4E36B55EA650' }
}

function Get-IsoCachePath {
    param([string]$Root)
    $folder = Join-Path $Root 'ISO'
    Assert-KitPath $Root
    Assert-KitPath $folder
    $path = Join-Path $folder (Get-ApprovedIso).Name
    if ([IO.Directory]::Exists($folder)) {
        $other = @(Get-ChildItem -LiteralPath $folder -Filter '*.iso' -Force | Where-Object FullName -NE $path)
        if ($other.Count) { throw 'Different ISO present. Preserve it and check the approved master before refreshing.' }
    }
    foreach ($file in $path,"$path.part") {
        Assert-KitPath $file
        if ([IO.Directory]::Exists($file)) { throw 'Unexpected folder at the ISO or staging path.' }
    }
    return $path
}

function Show-IsoCache {
    param([string]$Root)
    try {
        $path = Get-IsoCachePath $Root
        if ([IO.File]::Exists($path)) {
            $file = [IO.FileInfo]::new($path)
            Write-KitField 'ISO already on USB' ('{0}   /   {1:N2} GiB   /   5 to verify' -f $file.Name,($file.Length/1GB))
        } else { Write-KitField 'ISO missing' 'Choose 5 for approved English x64 media' Yellow }
        if ([IO.File]::Exists("$path.part")) { Write-KitField 'ISO interrupted' 'Choose 5 to resume or restart' Yellow }
    } catch { Write-KitField 'ISO review' $_.Exception.Message Yellow }
}

function Open-IsoResponse {
    param([uri]$Uri,[long]$Offset)
    # The private link expires. Never store it or pass it to an external tool.
    for ($hop=0; $hop -le 5; $hop++) {
        if (!$Uri -or !$Uri.IsAbsoluteUri -or $Uri.Scheme -ne 'https' -or $Uri.Port -ne 443 -or
            $Uri.UserInfo -or $Uri.Fragment -or $Uri.IdnHost -notin 'software.download.prss.microsoft.com',
                'software-download.microsoft.com','download.microsoft.com' -or
            $Uri.AbsolutePath -notmatch '\.iso\z') {
            throw 'Use the direct Microsoft HTTPS link for the Windows 11 x64 ISO.'
        }
        try { $response = Invoke-KitDownloadRequest $Uri $Offset }
        catch { throw 'ISO connection failed. Check the network and get a fresh Microsoft link.' }
        if ([int]$response.StatusCode -notin 301,302,303,307,308) { return $response }
        try {
            $location = $response.Headers['Location']
            if (!$location) { throw 'Missing ISO download redirect.' }
            $Uri = [uri]::new($Uri,$location)
        } finally { $response.Close() }
    }
    throw 'Too many ISO redirects.'
}

function Test-ApprovedIso {
    param([string]$Path,$Media)
    return ([IO.File]::Exists($Path) -and [IO.FileInfo]::new($Path).Length -eq $Media.Size -and
        (Get-VerifiedFileHash $Path 'Verify ISO') -eq $Media.SHA256)
}

function Invoke-IsoRefresh {
    param([string]$Root)
    $media = Get-ApprovedIso
    $path = Get-IsoCachePath $Root
    $partial = "$path.part"
    Write-KitHint 'Approved Windows 11 26H2 English (United States) x64. This changes USB media only.'
    if (Test-ApprovedIso $path $media) {
        Write-KitField 'ALREADY DOWNLOADED' 'Approved ISO verified by SHA-256' Green
        $question = 'Re-download the same verified ISO and replace this USB copy?'
    } elseif ([IO.File]::Exists($path)) {
        Write-KitField 'ISO mismatch' 'Check the master and language first. Keep any custom media separately.' Yellow
        $question = 'Replace this different or damaged file with the approved English ISO?'
    } else { $question = 'Download the approved Windows 11 ISO to this USB?' }
    if (!(Read-KitYes $question)) { Write-KitHint 'ISO unchanged.'; return }
    $offset = 0L
    if ([IO.File]::Exists($partial)) {
        $offset = [IO.FileInfo]::new($partial).Length
        Write-KitField 'Prior ISO attempt' ('{0:N2} GiB staged' -f ($offset/1GB)) Yellow
        if ($offset -gt $media.Size -or !(Read-KitYes 'Reuse these staged bytes if possible? N starts a fresh transfer.')) { $offset = 0L }
    }
    if ($offset -ne $media.Size) {
        Write-KitHint 'Open https://www.microsoft.com/en-us/software-download/windows11'
        Write-KitHint 'Select the 26H2 x64 ISO and English (United States). Copy the 64-bit Download link (valid for 24 hours).'
        $link = ([string](Read-Host '  Paste the Microsoft ISO link or press Enter to cancel')).Trim()
        if (!$link) { Write-KitHint 'ISO unchanged.'; return }
        $uri = $null
        if (![uri]::TryCreate($link,[UriKind]::Absolute,[ref]$uri)) { throw 'Invalid ISO link.' }
        $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $path))
        if ((Get-KitFreeBytes $Root) -lt ($media.Size - $offset + 32MB)) { throw 'Insufficient USB space for the staged ISO.' }
        Write-UpdateLog "Approved ISO transfer from byte $offset."
        $response = Open-IsoResponse $uri $offset
        try { Save-KitResponse $response $partial $offset $media.Size }
        finally { $response.Close() }
    }
    if (!(Test-ApprovedIso $partial $media)) {
        throw 'ISO verification failed. Active media unchanged. Choose 5 again and decline reuse. Check for a newer Microsoft release.'
    }
    if ((Get-IsoCachePath $Root) -ne $path) { throw 'ISO path changed during download.' }
    if ([IO.File]::Exists($path)) {
        # Same-volume replacement keeps the current ISO available throughout transfer.
        [IO.File]::Replace($partial,$path,[System.Management.Automation.Language.NullString]::Value)
    } else { [IO.File]::Move($partial,$path) }
    Write-UpdateLog "Approved ISO verified and published. SHA-256 $($media.SHA256)"
    Write-KitHint 'Approved ISO downloaded and verified. No installation or unit checkpoint changed.'
}
