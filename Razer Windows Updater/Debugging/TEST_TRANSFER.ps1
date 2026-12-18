#requires -Version 5.1
# Offline by default. -Live also downloads and resumes a real .NET MSU.
# All test writes stay inside a new, disposable folder beside this script.
param([switch]$Live)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\POST_UPDATES\Progress.ps1"
. "$PSScriptRoot\..\MAINTENANCE\Transfer.ps1"
$script:checks = 0
$script:events = [Collections.Generic.List[string]]::new()
function Write-UpdateLog { param($Text) $script:events.Add($Text) }
function Check {
    param([bool]$Condition, [string]$Name)
    if (!$Condition) { throw "FAIL  $Name" }
    $script:checks++
    Write-Host "  PASS  $Name" -ForegroundColor Green
}
function Expect-TransferStop {
    param([scriptblock]$Test, [string]$Reason)
    $message = ''
    try { & $Test } catch { $message = $_.Exception.Message }
    Check ($message -match $Reason) "Expected $Reason | $message"
}

function New-TransferResponse {
    param([int]$Code, [string]$Text='', [string]$Range='', [string]$Location='', [int]$Length=-1)
    if ($Length -lt 0) { $Length = $Text.Length }
    $result = [pscustomobject]@{
        StatusCode=$Code; ContentLength=$Length; Headers=@{'Content-Range'=$Range; Location=$Location}
        Data=[Text.Encoding]::ASCII.GetBytes($Text); Closed=$false
    }
    $result | Add-Member ScriptMethod GetResponseStream { return [IO.MemoryStream]::new($this.Data) }
    $result | Add-Member ScriptMethod Close { $this.Closed = $true }
    return $result
}

function Test-OfflineTransfer {
    param([string]$Directory)
    $queue = [Collections.Queue]::new()
    $offsets = [Collections.Generic.List[long]]::new()
    function Invoke-KitDownloadRequest {
        param([uri]$Uri, [long]$Offset)
        $offsets.Add($Offset)
        if (!$queue.Count) { throw 'Unexpected download request.' }
        return $queue.Dequeue()
    }
    function Start-Sleep { param($Seconds) }

    $content = 'abcdef'
    $hasher = [Security.Cryptography.SHA256]::Create()
    try { $digest = [BitConverter]::ToString($hasher.ComputeHash([Text.Encoding]::ASCII.GetBytes($content))).Replace('-','') }
    finally { $hasher.Dispose() }
    $name = 'windows11.0-kb1234567-x64_' + ('b' * 40) + '.msu'
    $dest = Join-Path $Directory $name
    $part = $dest + '.part'
    $item = [pscustomobject]@{KB='KB1234567'; File=$name; Url="https://catalog.sf.dl.delivery.mp.microsoft.com/$name"; SHA256=$digest; SizeBytes=6L}
    try {
        foreach ($bad in 'http://download.microsoft.com','https://download.microsoft.com.example.org',
            'https://evildownload.microsoft.com','https://localhost','https://user@download.microsoft.com',
            'https://download.microsoft.com:8443','file:///C:/Windows','https://example.com/download.microsoft.com') {
            Expect-TransferStop { Assert-KitDownloadUri $bad } 'Download blocked'
        }
        Assert-KitDownloadUri 'https://download.microsoft.com'
        Assert-KitDownloadUri 'https://catalog.s.download.windowsupdate.com'
        Assert-KitDownloadUri $item.Url
        Check ($offsets.Count -eq 0) 'Valid Microsoft URLs accepted without a download'
        Expect-TransferStop { Receive-KitPackage $item "$dest.old" } 'Invalid package'
        $item.SHA256 = 'untrusted'
        Expect-TransferStop { Receive-KitPackage $item $dest } 'Invalid package'
        $item.SHA256 = $digest
        Check (!$offsets.Count) 'Invalid staging names and malformed digests rejected before transfer'

        $redirect = New-TransferResponse 302 -Location 'https://outside.example/file'
        $queue.Enqueue($redirect)
        Expect-TransferStop { Receive-KitPackage $item $dest } 'Download blocked'
        Check ($redirect.Closed -and $offsets.Count -eq 1) 'Redirect response closed before unapproved destination is contacted'
        $queue.Enqueue((New-TransferResponse 307 -Location '/relative'))
        $queue.Enqueue((New-TransferResponse 200 $content))
        $result = Receive-KitPackage -Package $item -Destination $dest
        Check (!$result -and [IO.File]::ReadAllText($dest) -eq $content -and ![IO.File]::Exists($part)) 'Only verified files promoted after Microsoft redirects'
        [IO.File]::WriteAllText($part,'ab')
        Receive-KitPackage $item $dest
        Check (![IO.File]::Exists($part) -and $offsets.Count -eq 3) 'Verified staging file reused without another network request'

        [IO.File]::WriteAllText($dest,'BROKEN')
        $queue.Enqueue((New-TransferResponse 200 'ab' -Length 6))
        $queue.Enqueue((New-TransferResponse 206 'cdef' 'bytes 2-5/6'))
        Receive-KitPackage $item $dest
        Check ($offsets[-1] -eq 2 -and [IO.File]::ReadAllText($dest) -ceq $content) 'Corrupt staged copy healed, interrupted body resumed at correct offset'
        [IO.File]::Delete($dest)
        [IO.File]::WriteAllText($part,'ab')
        $queue.Enqueue((New-TransferResponse 206 'bcdef' 'bytes 1-5/6'))
        Expect-TransferStop { Receive-KitPackage $item $dest } 'wrong download range'
        Check ([IO.File]::ReadAllText($part) -ceq 'ab' -and ![IO.File]::Exists($dest)) 'Bad range leaves partial bytes unchanged and no final MSU'
        $queue.Enqueue((New-TransferResponse 200 $content))
        Receive-KitPackage $item $dest
        Check ([IO.File]::ReadAllText($dest) -ceq $content) 'Server ignoring Range restarts cleanly at byte zero'

        [IO.File]::Delete($dest)
        [IO.File]::WriteAllText($part,'zz')
        $queue.Enqueue((New-TransferResponse 206 'cdef' 'bytes 2-5/6'))
        $queue.Enqueue((New-TransferResponse 200 $content))
        Receive-KitPackage $item $dest
        Check ($offsets[-1] -eq 0 -and [IO.File]::ReadAllText($dest) -ceq $content) 'Damaged prefix discarded before clean retry'
        [IO.File]::Move($dest,$part)
        Receive-KitPackage $item $dest
        Check ([IO.File]::Exists($dest)) 'A complete partial file is verified without downloading again'
        [IO.File]::Move($dest,$part)
        $item.SizeBytes = 0
        $queue.Enqueue((New-TransferResponse 416 '' 'bytes */6'))
        Receive-KitPackage $item $dest
        Check ([IO.File]::Exists($dest)) 'HTTP 416 permits verification of a complete partial file'
        [IO.File]::Delete($dest)
        $item.SizeBytes = 6
        $queue.Enqueue((New-TransferResponse 200 'ABCDEF'))
        Expect-TransferStop { Receive-KitPackage $item $dest } 'failed verification'
        Check (![IO.File]::Exists($dest) -and ![IO.File]::Exists($part)) 'Bad digest leaves no staged payload'
        $queue.Enqueue((New-TransferResponse 200 'ab'))
        Expect-TransferStop { Receive-KitPackage $item $dest } 'download size'
        [IO.File]::WriteAllText($part,'abc')
        foreach ($code in 503,429,408) { $queue.Enqueue((New-TransferResponse $code)) }
        Expect-TransferStop { Receive-KitPackage $item $dest } 'again to resume'
        Check (!$queue.Count -and [IO.File]::ReadAllText($part) -ceq 'abc') 'Transient failures stop after three requests and preserve partial download'
        $queue.Enqueue((New-TransferResponse 404))
        Expect-TransferStop { Receive-KitPackage $item $dest } 'HTTP 404'
        Check (![IO.File]::Exists($dest)) 'Permanent error cannot activate anything'
    } finally {
        [IO.File]::Delete($dest)
        [IO.File]::Delete($part)
    }
}

function Test-LiveTransfer {
    param([string]$Directory)
    $inventory = Get-Content -LiteralPath "$PSScriptRoot\..\POST_UPDATES\Packages.json" -Raw | ConvertFrom-Json
    $item = $inventory.DotNet.Files[0]
    if ($item.File -notmatch '^windows11\.0-kb[0-9]{7,8}-x64-ndp481_[0-9a-f]{40}\.msu$') { throw 'Unexpected .NET filename.' }
    $dest = Join-Path $Directory $item.File
    $part = $dest + '.part'
    try {
        Receive-KitPackage $item $dest
        Check ((Get-FileHash -Algorithm SHA256 -LiteralPath $dest).Hash -eq $item.SHA256) 'Live Microsoft .NET download verified using independent SHA-256'
        [IO.File]::Move($dest,$part)
        $stream = [IO.File]::OpenWrite($part)
        try { $stream.SetLength($stream.Length - 1MB) } finally { $stream.Dispose() }
        Receive-KitPackage $item $dest
        Check ((Get-FileHash -Algorithm SHA256 -LiteralPath $dest).Hash -eq $item.SHA256) 'Live .NET recovery verified after truncating the last MiB'
        Check ([bool]($script:events -match "HTTP 206 \| starting at byte $($item.SizeBytes - 1MB) ")) 'Microsoft accepted a resumed request for the missing bytes'
        $windows = $inventory.Cumulative.Files[0]
        if ($windows.SizeBytes -gt 4GB) {
            $offset = $windows.SizeBytes - 128
            $response = Open-KitDownload $windows.Url $offset
            try {
                Check ([int]$response.StatusCode -eq 206 -and $response.ContentLength -eq 128 -and
                    $response.Headers['Content-Range'] -eq "bytes $offset-$($windows.SizeBytes - 1)/$($windows.SizeBytes)") 'Live 64-bit range beyond 4 GiB returns only the final 128 bytes'
            } finally { $response.Close() }
        }
    } finally {
        [IO.File]::Delete($dest)
        [IO.File]::Delete($part)
    }
}

$fixture = Join-Path $PSScriptRoot ('Transfer-test-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($fixture)
try {
    Test-OfflineTransfer $fixture
    if ($Live) { Test-LiveTransfer $fixture }
} finally { [IO.Directory]::Delete($fixture,$false) }
Write-Host "  $script:checks transfer checks passed. No packages installed." -ForegroundColor Cyan
