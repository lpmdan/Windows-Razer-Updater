#requires -Version 5.1
# Exercise the real downloader, hashing and same-volume publication with a
# six-byte fixture. The HTTP boundary and all operator input are simulated.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\POST_UPDATES\Progress.ps1"
. "$PSScriptRoot\..\POST_UPDATES\Inventory.ps1"
. "$PSScriptRoot\..\MAINTENANCE\Transfer.ps1"
. "$PSScriptRoot\..\MAINTENANCE\Iso.ps1"
$script:Checks = 0
function Check {
    param([bool]$Ok,[string]$Label)
    if (!$Ok) { throw "FAIL  $Label" }
    $script:Checks++
    Write-Host "  PASS  $Label" -ForegroundColor Green
}
function Expect-IsoStop {
    param([scriptblock]$Action,[string]$Pattern)
    $message = ''
    try { & $Action } catch { $message = $_.Exception.Message }
    if ($message -notmatch $Pattern) { throw "Expected '$Pattern'. Got '$message'." }
    Check $true "Guard  $Pattern"
}
function New-IsoResponse {
    param([int]$Code,[string]$Body='',[string]$Range='',[string]$Location='',[int]$Length=-1)
    if ($Length -lt 0) { $Length = $Body.Length }
    $response = [pscustomobject]@{
        StatusCode=$Code; ContentLength=$Length; Closed=$false
        Headers=@{ 'Content-Range'=$Range; Location=$Location }
        Data=[Text.Encoding]::ASCII.GetBytes($Body)
    }
    $response | Add-Member ScriptMethod GetResponseStream { return [IO.MemoryStream]::new($this.Data) }
    $response | Add-Member ScriptMethod Close { $this.Closed=$true }
    return $response
}

$spec = Get-ApprovedIso
Check ($spec.Name -match '^[a-z0-9_]+\.iso$' -and $spec.Size -gt 4GB -and $spec.SHA256 -match '^[0-9a-f]{64}$') 'Production media has a filename, 64-bit length and SHA-256 pin'
$root = Join-Path ([IO.Path]::GetTempPath()) ('BenchISO-' + [guid]::NewGuid().ToString('N'))
$folder = Join-Path $root 'ISO'
$active = Join-Path $folder 'test.iso'
$staged = "$active.part"
$extra = Join-Path $folder 'custom.iso'
$url = 'https://software.download.prss.microsoft.com/db/Win11.iso?token=PRIVATE_FIXTURE'
$lab = @{ Inputs=[Collections.Queue]::new(); Responses=[Collections.Queue]::new(); Requests=@()
    Prompts=@(); Messages=@(); Free=100MB; Content='abcdef' }
function Get-ApprovedIso {
    # SHA-256 of ASCII "abcdef", independent of the kit's streaming hash.
    return @{ Name='test.iso'; Size=6L; SHA256='BEF57EC7F53A6D40BEB640A780A639C83BC29AC8A9816F1FC6C5C6DCD93C4721' }
}
function Get-KitFreeBytes { return $lab.Free }
function Write-UpdateLog { param($Text) $lab.Messages += $Text }
function Write-KitField { param($Label,$Value) $lab.Messages += "$Label $Value" }
function Write-KitHint { param($Text) $lab.Messages += $Text }
function Read-Host {
    param($Prompt)
    $lab.Prompts += $Prompt
    if (!$lab.Inputs.Count) { throw "Unexpected prompt $Prompt" }
    return $lab.Inputs.Dequeue()
}
function Invoke-KitDownloadRequest {
    param([uri]$Uri,[long]$Offset)
    $lab.Requests += [pscustomobject]@{ Host=$Uri.IdnHost; Offset=$Offset }
    if (!$lab.Responses.Count) { throw 'Mock connection failed PRIVATE_FIXTURE' }
    return $lab.Responses.Dequeue()
}
function Answer-Iso {
    if ($lab.Inputs.Count) { throw 'Earlier answers unused.' }
    foreach ($answer in $args) { $lab.Inputs.Enqueue($answer) }
}

$null = [IO.Directory]::CreateDirectory($root)
try {
    foreach ($bad in 'http://download.microsoft.com/test.iso','https://download.microsoft.com.invalid/test.iso',
        'https://download.microsoft.com:8443/test.iso','https://name@download.microsoft.com/test.iso',
        'https://download.microsoft.com/test.iso#extra','https://download.microsoft.com/test.exe?file=test.iso',
        'file:///C:/test.iso','https://elsewhere.example/Win11.iso') {
        Expect-IsoStop { Open-IsoResponse $bad 0 } 'Microsoft HTTPS link'
    }
    Check (!$lab.Requests.Count) 'Invalid URLs never reach the network boundary'
    $blocked = New-IsoResponse 302 -Location 'https://outside.example/test.iso'
    $lab.Responses.Enqueue($blocked)
    Expect-IsoStop { Open-IsoResponse $url 0 } 'Microsoft HTTPS link'
    Check ($blocked.Closed -and $lab.Requests.Count -eq 1) 'Unapproved redirect blocked before the second request'
    Show-IsoCache $root
    Answer-Iso ''
    Invoke-IsoRefresh $root
    Check (($lab.Messages -match 'ISO missing') -and ![IO.Directory]::Exists($folder)) 'Enter cancels an initial download without creating the ISO folder'
    Answer-Iso 'Y' ''
    Invoke-IsoRefresh $root
    Check ($lab.Requests.Count -eq 1 -and ![IO.File]::Exists($active)) 'Blank download link cancels without requesting bytes'

    $redirect = New-IsoResponse 307 -Location 'https://software-download.microsoft.com/en-us/Win11.ISO'
    $download = New-IsoResponse 200 $lab.Content
    $lab.Responses.Enqueue($redirect)
    $lab.Responses.Enqueue($download)
    Answer-Iso 'Y' $url
    Invoke-IsoRefresh $root
    Check ($redirect.Closed -and $download.Closed -and $lab.Requests[-1].Host -eq 'software-download.microsoft.com') 'Microsoft redirect accepted and both responses closed'
    Check ([IO.File]::ReadAllText($active) -ceq $lab.Content -and ![IO.File]::Exists($staged)) 'First publication moves only verified media into place'
    Check (Test-ApprovedIso $active (Get-ApprovedIso)) 'Published ISO passes independent length and hash check'
    $before = $lab.Requests.Count
    Answer-Iso 'n'
    Invoke-IsoRefresh $root
    Check (($lab.Messages -match 'ALREADY DOWNLOADED') -and $lab.Prompts[-1] -match 'same verified ISO' -and
        $lab.Requests.Count -eq $before) 'Confirmed existing ISO is clearly identified and decline skips download'
    Answer-Iso 'Y' $url
    $lab.Responses.Enqueue((New-IsoResponse 200 $lab.Content))
    Invoke-IsoRefresh $root
    Check ($lab.Requests.Count -eq $before+1 -and [IO.File]::ReadAllText($active) -ceq $lab.Content -and
        ![IO.File]::Exists($staged)) 'Explicit repeat downloads and replaces the verified copy'

    $lab.Free = 0
    Answer-Iso 'Y' $url
    Expect-IsoStop { Invoke-IsoRefresh $root } 'Insufficient USB space'
    $lab.Free = 100MB
    Check ($lab.Requests.Count -eq $before+1 -and [IO.File]::ReadAllText($active) -ceq $lab.Content) 'Low space preserves active media without a request'
    Answer-Iso 'Y' $url
    Expect-IsoStop { Invoke-IsoRefresh $root } '^ISO connection failed[^?]*link\.$'
    $interrupted = New-IsoResponse 200 'ab' -Length 6
    $lab.Responses.Enqueue($interrupted)
    Answer-Iso 'Y' $url
    Expect-IsoStop { Invoke-IsoRefresh $root } 'download ended early'
    Show-IsoCache $root
    Check ($interrupted.Closed -and ($lab.Messages -match 'ISO interrupted') -and [IO.File]::ReadAllText($staged) -ceq 'ab' -and
        [IO.File]::ReadAllText($active) -ceq $lab.Content) 'Interrupted transfer leaves the prior ISO and a resumable prefix'
    Answer-Iso 'Y' 'Y' $url
    $lab.Responses.Enqueue((New-IsoResponse 206 'cdef' 'bytes 2-5/6'))
    Invoke-IsoRefresh $root
    Check ($lab.Requests[-1].Offset -eq 2 -and ![IO.File]::Exists($staged) -and
        [IO.File]::ReadAllText($active) -ceq $lab.Content) 'Explicit resume requests the correct byte range and verifies the whole ISO'

    $lab.Responses.Enqueue((New-IsoResponse 200 'BADISO'))
    Answer-Iso 'Y' $url
    Expect-IsoStop { Invoke-IsoRefresh $root } 'ISO verification failed'
    Check ([IO.File]::ReadAllText($active) -ceq $lab.Content) 'A same-length bad hash never overwrites active media'
    Answer-Iso 'Y' 'N' $url
    $lab.Responses.Enqueue((New-IsoResponse 200 $lab.Content))
    Invoke-IsoRefresh $root
    Check ($lab.Requests[-1].Offset -eq 0 -and ![IO.File]::Exists($staged)) 'Declining reuse replaces staged bytes from zero'
    [IO.File]::WriteAllText($active,'BROKEN')
    [IO.File]::WriteAllText($staged,$lab.Content)
    $before = $lab.Requests.Count
    Answer-Iso ''
    Invoke-IsoRefresh $root
    Check ($lab.Prompts[-1] -match 'different or damaged' -and [IO.File]::ReadAllText($active) -ceq 'BROKEN') 'Unapproved media requires separate consent'
    Answer-Iso 'Y' 'Y'
    Invoke-IsoRefresh $root
    Check ($lab.Requests.Count -eq $before -and [IO.File]::ReadAllText($active) -ceq $lab.Content -and
        ![IO.File]::Exists($staged)) 'A complete staged file repairs the active ISO after verification without another request'

    [IO.File]::WriteAllText($extra,'keep')
    Expect-IsoStop { Invoke-IsoRefresh $root } 'Different ISO present'
    Check ([IO.File]::ReadAllText($extra) -ceq 'keep' -and $lab.Requests.Count -eq $before) 'Unrelated ISO is preserved'
    Check (!($lab.Messages -match 'PRIVATE_FIXTURE') -and !$lab.Inputs.Count -and !$lab.Responses.Count) 'Private URL omitted from output and logs, all scripted answers consumed'
} finally {
    # Only the fixture's three known files. Never recursively delete a path.
    foreach ($file in $extra,$active,$staged) {
        if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) }
    }
    if ([IO.Directory]::Exists($folder)) { [IO.Directory]::Delete($folder,$false) }
    [IO.Directory]::Delete($root,$false)
}
Write-Host "  $script:Checks ISO checks passed. No network or kit writes." -ForegroundColor Cyan
