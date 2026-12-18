# Windows PowerShell 5.1. Write only to the caller's staging directory.
# Keep interrupted downloads separate from files DISM can discover.

function Assert-KitDownloadUri {
    param([uri]$Uri)
    if (!$Uri -or !$Uri.IsAbsoluteUri -or $Uri.Scheme -ne 'https' -or $Uri.Port -ne 443 -or
        $Uri.UserInfo -or $Uri.Fragment -or $Uri.HostNameType -ne 'Dns' -or
        $Uri.IdnHost -notmatch '^(?:[a-z0-9-]+\.)*(?:delivery\.mp\.microsoft\.com|download\.windowsupdate\.com|download\.microsoft\.com)$') {
        throw 'Download blocked. The file must come from an approved Microsoft HTTPS server.'
    }
}

function Invoke-KitDownloadRequest {
    param([uri]$Uri, [long]$Offset)
    $request = [Net.HttpWebRequest]::CreateHttp($Uri)
    $request.AllowAutoRedirect = $false
    $request.Timeout = 25000
    $request.ReadWriteTimeout = 60000
    $request.UserAgent = 'RazerUSB/1.0'
    if ($Offset -gt 0) { $request.AddRange($Offset) }  # 64-bit offsets for large MSUs
    try {
        return $request.GetResponse()
    } catch [Net.WebException] {
        if ($_.Exception.Response) { return $_.Exception.Response }
        throw
    }
}

function Open-KitDownload {
    param([uri]$Uri, [long]$Offset)
    for ($hop=0; $hop -le 5; $hop++) {
        Assert-KitDownloadUri $Uri
        $response = Invoke-KitDownloadRequest $Uri $Offset
        if ([int]$response.StatusCode -notin 301,302,303,307,308) { return $response }
        try {
            $location = $response.Headers['Location']
            if (!$location) { throw 'Microsoft returned an empty redirect.' }
            $Uri = [uri]::new($Uri, $location)
        } finally { $response.Close() }
    }
    throw 'Too many redirects from the Microsoft download service.'
}

function Save-KitResponse {
    param($Response, [string]$Partial, [long]$Offset, [long]$Expected)
    $status = [int]$Response.StatusCode
    $length = [long]$Response.ContentLength
    $range = $Response.Headers['Content-Range']
    switch ($status) {
        200 {
            # A server can ignore Range. Start this response at byte zero.
            $Offset = 0
            $total = $length
        }
        206 {
            if ($range -notmatch '^bytes (\d+)-(\d+)/(\d+)$') { throw 'Invalid Microsoft download range.' }
            $total = [long]$Matches[3]
            if ([long]$Matches[1] -ne $Offset -or [long]$Matches[2] -ne ($total - 1) -or
                $length -ne ($total - $Offset)) { throw 'Microsoft returned the wrong download range.' }
        }
        416 {
            # A previous launch may have finished writing the file just before an interruption.
            if ($Offset -gt 0 -and $range -eq "bytes */$Offset" -and (!$Expected -or $Expected -eq $Offset)) { return }
            if (!$Offset) { throw 'The Microsoft server rejected the download.' }
            [IO.File]::Delete($Partial)
            throw [Net.WebException]::new('Resume position rejected. Starting a fresh download.')
        }
        default {
            if ($status -in 408,429,500,502,503,504) { throw [Net.WebException]::new("Microsoft returned HTTP $status.") }
            throw "Microsoft returned HTTP $status. Check the network and refresh the update list."
        }
    }
    if ($length -le 0 -or ($Expected -and $Expected -ne $total)) {
        throw 'The download size differs from the Microsoft file information. Refresh the update list.'
    }
    Write-UpdateLog "Microsoft HTTP $status | starting at byte $Offset of $total"
    $meter = New-UpdateMeter 'Downloading'
    $source = $null
    $target = $null
    try {
        $source = $Response.GetResponseStream()
        if (!$Offset) { [IO.File]::Delete($Partial) }
        $mode = if ($Offset) { [IO.FileMode]::Append } else { [IO.FileMode]::CreateNew }
        $target = [IO.FileStream]::new($Partial,$mode,[IO.FileAccess]::Write,[IO.FileShare]::None,1MB)
        if ($target.Position -ne $Offset) { throw 'The partial download changed. Close other maintenance windows.' }
        $buffer = New-Object byte[] (1MB)
        $nextDraw = 0
        while ($true) {
            try { $n = $source.Read($buffer,0,$buffer.Length) }
            catch [IO.IOException] { throw [Net.WebException]::new('The download connection closed early.', $_.Exception) }
            if (!$n) { break }
            if ($target.Position + $n -gt $total) { throw 'Download exceeded its advertised file length.' }
            $target.Write($buffer,0,$n)
            if ($meter.Timer.ElapsedMilliseconds -ge $nextDraw -or $target.Position -eq $total) {
                $meter.Percent = [int][math]::Floor(100.0 * $target.Position / $total)
                Show-UpdateMeter $meter
                $nextDraw = $meter.Timer.ElapsedMilliseconds + 150
            }
        }
        if ($target.Position -ne $total) { throw [Net.WebException]::new('The download ended early.') }
        $target.Flush($true)
    } finally {
        if ($target) { $target.Dispose() }
        if ($source) { $source.Dispose() }
        Close-UpdateMeter $meter
    }
}

function Receive-KitPackage {
    param([Parameter(Mandatory)]$Package, [Parameter(Mandatory)][string]$Destination)
    $uri = [uri]$Package.Url
    Assert-KitDownloadUri $uri
    $name = [string]$Package.File
    $kb = [string]$Package.KB
    if ($kb -notmatch '^KB[0-9]{7,8}$' -or $name -notmatch "^windows11\.0-$kb-x64(-ndp481)?_[0-9a-f]{40}\.msu$" -or
        $Package.SHA256 -notmatch '^[0-9a-f]{64}$' -or [IO.Path]::GetFileName($uri.AbsolutePath) -ne $name -or
        ![IO.Path]::IsPathRooted($Destination) -or [IO.Path]::GetFileName($Destination) -ne $name) {
        throw 'Invalid package name, download path or SHA-256 in the update list.'
    }
    $expected = 0L
    foreach ($key in 'SizeBytes','Size') {
        if ($Package.PSObject.Properties[$key] -and $Package.$key) { $expected = [long]$Package.$key; break }
    }
    if ($expected -lt 0) { throw 'Invalid update size.' }
    $partial = $Destination + '.part'
    $directory = [IO.Directory]::GetParent($Destination)
    while ($directory) {
        if (!$directory.Exists -or ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'The download folder is missing or redirected.'
        }
        $directory = $directory.Parent
    }
    foreach ($path in $Destination,$partial) {
        if (Test-Path -LiteralPath $path) {
            $item = Get-Item -LiteralPath $path -Force -ErrorAction Stop
            if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw "The staging file for $kb is a folder or a link."
            }
        }
    }
    Write-UpdateLog "Preparing $kb from $($uri.IdnHost)"
    # Only staged files are eligible for replacement. Never touch the active set.
    if ([IO.File]::Exists($Destination)) {
        $size = [IO.FileInfo]::new($Destination).Length
        if ($size -and (!$expected -or $size -eq $expected) -and
            (Get-VerifiedFileHash $Destination 'Verify staged') -eq $Package.SHA256) {
            Write-UpdateLog "Reusing verified $kb"
            [IO.File]::Delete($partial)
            return
        }
        Write-UpdateLog "Replacing damaged staging file for $kb"
        [IO.File]::Delete($Destination)
    }
    for ($attempt=1; $attempt -le 3; $attempt++) {
        $offset = 0L
        if ([IO.File]::Exists($partial)) { $offset = [IO.FileInfo]::new($partial).Length }
        if ($expected -and $offset -gt $expected) { [IO.File]::Delete($partial); $offset = 0L }
        if (!$expected -or $offset -ne $expected) {
            try {
                $response = Open-KitDownload $uri $offset
                try { Save-KitResponse $response $partial $offset $expected }
                finally { $response.Close() }
            } catch [Net.WebException] {
                Write-UpdateLog "Transfer $attempt for $kb interrupted. $($_.Exception.Message)"
                if ($attempt -eq 3) { throw "Download interrupted for $kb. Run maintenance again to resume." }
                Start-Sleep -Seconds (2 * $attempt)
                continue
            }
        }
        if ((Get-VerifiedFileHash $partial 'Verify download') -eq $Package.SHA256) {
            [IO.File]::Move($partial,$Destination)
            Write-UpdateLog "Verified $kb SHA-256 and file length"
            return
        }
        [IO.File]::Delete($partial)
        Write-UpdateLog "Discarded $kb after failed SHA-256 check."
        if (!$offset -or $attempt -eq 3) { throw "Downloaded $kb failed verification. The active package was kept." }
        # A damaged prefix cannot be resumed. Retry once from scratch.
    }
}
