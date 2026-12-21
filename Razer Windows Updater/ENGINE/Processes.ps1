function Watch-CleanupProcess {
    param($Worker)
    # Capture the exact PassThru object as soon as Start-Process emits it.
    # Preserve its output and the original -Wait behavior for descendants.
    $watch = [hashtable]::Synchronized(@{ Process=$null; NextMs=30000L })
    $null = $Worker.AddScript('param($watch) process { $watch.Process = $_; $_ }').AddArgument($watch)
    return $watch
}

# Use Start-Process -Wait in a separate PowerShell runspace. It waits for
# descendants too, while the main runspace can keep updating the console.
function Invoke-BenchProcess {
    param([string]$Path, [string]$Arguments, [string]$Activity, [switch]$Setup)
    if (!(Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Missing Windows tool: $Path" }
    Write-Trace "Launch $Path $Arguments"
    $worker = [PowerShell]::Create()
    $clock = [Diagnostics.Stopwatch]::StartNew()
    try {
        $params = @{
            FilePath = $Path
            WorkingDirectory = [IO.Path]::GetDirectoryName($Path)
            ArgumentList = $Arguments
            WindowStyle = 'Hidden'
            Wait = $true
            PassThru = $true
            ErrorAction = 'Stop'
        }
        $null = $worker.AddCommand('Microsoft.PowerShell.Management\Start-Process').AddParameters($params)
        $cleanup = if ($Path -eq "$env:SystemRoot\System32\cleanmgr.exe") { Watch-CleanupProcess $worker }
        $task = $worker.BeginInvoke()
        $tick = 0
        $percent = $null
        $display = $true
        while (!$task.AsyncWaitHandle.WaitOne(200)) {
            if ($cleanup) { Update-CleanupDisplay $cleanup $clock.ElapsedMilliseconds }
            if ($Setup -and ($tick % 5 -eq 0)) { $percent = Get-SetupPercent }
            if ($display) {
                try { Show-Meter $tick $clock.Elapsed $Activity $percent }
                catch { $display = $false; Write-Trace 'Console unavailable. Still waiting for Windows.' }
            }
            if ($tick % 300 -eq 0) {
                Write-Trace ("{0} | {1:hh\:mm\:ss} | Windows progress='{2}'" -f $Activity, $clock.Elapsed, $percent)
            }
            $tick++
        }
        $result = $worker.EndInvoke($task)
        if ($worker.HadErrors) { throw $worker.Streams.Error[0] }
        if ($result.Count -ne 1 -or $null -eq $result[0].ExitCode) { throw "Missing $Activity exit code." }
        $code = [int]$result[0].ExitCode
        Write-Trace ('{0} returned 0x{1:X8} after {2:hh\:mm\:ss}' -f $Activity, $code, $clock.Elapsed)
        return $code
    } finally {
        $worker.Dispose()
        Write-Host ''
    }
}

function Get-SetupFailure {
    param([int]$Code)
    $hex = '0x{0:X8}' -f $Code
    $reason = switch ($hex) {
        '0xC1900101' { 'Setup rolled back. Inspect driver and device errors.' }
        '0xC190010E' { 'Windows requires acceptance of its license terms.' }
        '0xC1900200' { 'Windows reports a system requirements block.' }
        '0xC1900204' { 'In-place migration unavailable. Check system UI language and upgrade path.' }
        '0xC1900208' { 'Setup found a blocking app, driver or other compatibility issue.' }
        '0xC1900215' { 'Setup could not select one install image from this media.' }
        { $_ -in '0xC190020E','0x80070070' } { 'Windows needs more free disk space.' }
        default { 'Review Windows Setup logs before retrying.' }
    }
    "Windows Setup stopped ($hex). $reason"
}

function Get-MediaFile {
    $files = @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'ISO') -File -Filter '*.iso' -Force)
    if ($files.Count -ne 1) { throw "Expected one approved ISO in ISO\. Found $($files.Count)." }
    return $files[0]
}

function Open-SetupMedia {
    param([string]$Path)
    $disk = Get-DiskImage -ImagePath $Path -ErrorAction Stop
    if (!$disk.Attached) {
        $disk = Mount-DiskImage -ImagePath $Path -StorageType ISO -PassThru -ErrorAction Stop
        $script:MountedHere = $Path
    }
    # Windows can take a moment to publish the virtual DVD drive.
    for ($i = 0; $i -lt 30; $i++) {
        $volume = Get-Volume -DiskImage $disk -ErrorAction SilentlyContinue |
            Where-Object DriveLetter | Select-Object -First 1
        if ($volume) {
            $mount = '{0}:\' -f $volume.DriveLetter
            $setup = Join-Path $mount 'setup.exe'
            if (Test-Path -LiteralPath $setup -PathType Leaf) {
                foreach ($name in 'install.wim','install.esd','install.swm') {
                    if (Test-Path -LiteralPath (Join-Path $mount "sources\$name") -PathType Leaf) { return $setup }
                }
                throw 'Missing sources\install.wim, install.esd or install.swm on the ISO.'
            }
        }
        Start-Sleep -Milliseconds 500
    }
    throw 'The mounted ISO did not expose a drive with setup.exe within 15 seconds.'
}

function Close-SetupMedia {
    if ($script:MountedHere) {
        try {
            Dismount-DiskImage -ImagePath $script:MountedHere -ErrorAction Stop | Out-Null
            $script:MountedHere = $null
        } catch { Write-Note "Could not eject virtual DVD. $($_.Exception.Message)" Yellow }
    }
}

function Start-FirstRestart {
    Write-Note 'Staging succeeded. Restarting now. Leave the power and USB connected.' Green
    & "$env:SystemRoot\System32\shutdown.exe" /r /t 0
    if ($LASTEXITCODE -ne 0) { throw 'The job is staged. Restart Windows manually, then reopen RUN_WORKFLOW.cmd at the next screen.' }
}

function Assert-ResealReady {
    param($Context)
    if ($Context.TokenSid -eq 'S-1-5-18') {
        throw 'Use Run as administrator on the interactive desktop for Sysprep. Do not run it under SYSTEM.'
    }
    if (Test-RestartNeeded) { throw 'Windows servicing has a pending restart. Resolve it before resealing. Keep the old account.' }
    if (!(Test-Path -LiteralPath "$env:SystemRoot\System32\Sysprep\sysprep.exe" -PathType Leaf)) {
        throw 'The installed Sysprep tool is missing. No account changes made.'
    }
    Assert-Idle
    if (Test-UpdateBusy) { throw 'Windows is installing an update. Wait before resealing.' }
}

function Invoke-Reseal {
    param([ValidateSet('audit','oobe')][string]$Mode)
    $path = Join-Path $env:SystemRoot 'System32\Sysprep\sysprep.exe'
    Write-Note "Starting Sysprep /$Mode. Windows will restart." Cyan
    $code = Invoke-BenchProcess $path "/$Mode /quiet /reboot" 'Sysprep'
    if ($code -ne 0) { throw ('Sysprep /{0} failed (0x{1:X8}).' -f $Mode, $code) }
    Write-Note 'Sysprep accepted the request. Wait for the restart.' Green
}
