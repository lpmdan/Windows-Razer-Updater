# A single console row. Log phase changes, ten-percent milestones, and a
# heartbeat even during long pauses when the Windows servicing tool is quiet.
. "$PSScriptRoot\..\ENGINE\Theme.ps1"

function Add-UpdateLogLine {
    param([string]$File,[string]$Text)
    [IO.File]::AppendAllText($File, ('[{0:HH:mm:ss}] {1}' -f (Get-Date),$Text) + [Environment]::NewLine)
}

function New-UpdateMeter {
    param([string]$Label)
    return @{
        Label=$Label; Percent=$null; Timer=[Diagnostics.Stopwatch]::StartNew()
        LastDraw=-1000; LastLog=-30000; Milestone=-2; Partial=''; Shown=$false
        LastWidth=0; Disabled=$false; Servicing=$false; ReadingMs=0; WaitAdvised=$false
    }
}

function Format-UpdateMeter {
    param($Meter, [int]$Width)
    $tick = [int][math]::Floor($Meter.Timer.ElapsedMilliseconds / 200)
    # DISM can spend minutes between a completed extraction and its next
    # progress reading. Do not display a stationary 100% as job completion.
    $quietMs = $Meter.Timer.ElapsedMilliseconds - $Meter.ReadingMs
    if ($Meter.Servicing -and $quietMs -ge 30000) {
        $quiet = [timespan]::FromMilliseconds($quietMs)
        $label = 'DISM wait {0:00}:{1:00}' -f [math]::Floor($quiet.TotalMinutes),$quiet.Seconds
        return Format-KitMeter $tick $Meter.Timer.Elapsed $label $null $Width 'BUSY'
    }
    if ($Meter.Servicing -and $Meter.Percent -eq 100 -and $quietMs -ge 5000) {
        return Format-KitMeter $tick $Meter.Timer.Elapsed 'Windows working' $null $Width 'BUSY'
    }
    Format-KitMeter $tick $Meter.Timer.Elapsed $Meter.Label $Meter.Percent $Width 'BUSY'
}

function Get-ServicingLogActivity {
    # Metadata can help distinguish a quiet console from ongoing servicing.
    # Other work can write to these logs, so never use this as proof of success.
    foreach ($name in 'CBS\CBS.log','DISM\dism.log') {
        try {
            $file = Get-Item -LiteralPath "$env:SystemRoot\Logs\$name" -ErrorAction Stop
            '{0} {1:HH:mm:ss} ({2} bytes)' -f $file.Name,$file.LastWriteTime,$file.Length
        } catch { "$name unavailable" }
    }
}

function Show-UpdateMeter {
    param($Meter, [switch]$Force)
    $elapsed = $Meter.Timer.ElapsedMilliseconds
    $bucket = if ($null -eq $Meter.Percent) { -1 } else { [math]::Floor($Meter.Percent / 10) }
    if ($bucket -ne $Meter.Milestone -or $elapsed - $Meter.LastLog -ge 30000) {
        $reading = if ($null -eq $Meter.Percent) { 'working' } else { "$($Meter.Percent)%" }
        $quietMs = $elapsed - $Meter.ReadingMs
        if ($Meter.Servicing -and $quietMs -ge 30000) {
            $activity = (Get-ServicingLogActivity) -join ' / '
            Write-UpdateLog ('DISM wait {0:hh\:mm\:ss} | last {1} {2} | elapsed {3:hh\:mm\:ss} | {4}' -f
                [timespan]::FromMilliseconds($quietMs),$Meter.Label,$reading,$Meter.Timer.Elapsed,$activity)
            if (!$Force -and !$Meter.WaitAdvised) {
                $Meter.WaitAdvised = $true
                try {
                    if ($Meter.Shown) { [Console]::WriteLine() }
                    Write-Host '  DISM wait shows time since the last progress change.' -ForegroundColor Yellow
                    Write-Host '  Even at 100% unpacked, Windows may need several minutes to install.' -ForegroundColor Yellow
                    Write-Host '  Keep power connected. Do not restart. Check the USB log for activity.' -ForegroundColor Yellow
                } catch {}
            }
        } else {
            Write-UpdateLog ('{0} | {1} | elapsed {2:hh\:mm\:ss}' -f $Meter.Label,$reading,$Meter.Timer.Elapsed)
        }
        $Meter.LastLog = $elapsed
        $Meter.Milestone = $bucket
    }
    if ($Meter.Disabled -or (!$Force -and $elapsed - $Meter.LastDraw -lt 120)) { return }
    $Meter.LastDraw = $elapsed
    try {
        if ([Console]::IsOutputRedirected) { $Meter.Disabled=$true; return }
        $width = Get-KitWidth
        $line = Format-UpdateMeter $Meter $width
        $length = [math]::Min($width,[math]::Max($line.Length,$Meter.LastWidth))
        Write-KitMeterLine $line.PadRight($length)
        $Meter.LastWidth = $length
        $Meter.Shown = $true
    } catch {
        # A closed/resized terminal must never interrupt servicing.
        $Meter.Disabled = $true
    }
}

function Close-UpdateMeter {
    param($Meter)
    Show-UpdateMeter $Meter -Force
    if ($Meter.Shown) { try { [Console]::WriteLine() } catch {} }
    $Meter.Timer.Stop()
}

function Get-VerifiedFileHash {
    param([string]$File, [string]$Label)
    $meter = New-UpdateMeter $Label
    # PowerShell 5.1 defaults to managed SHA-256. CNG uses the native
    # Windows implementation and hardware acceleration when available.
    $sha = [Security.Cryptography.SHA256Cng]::new()
    $stream = $null
    try {
        $stream = [IO.FileStream]::new($File,'Open','Read','Read',1MB,'SequentialScan')
        if (!$stream.Length) { throw 'Empty update file on USB.' }
        $buffer = New-Object byte[] (4MB)
        while (($read = $stream.Read($buffer,0,$buffer.Length)) -gt 0) {
            $null = $sha.TransformBlock($buffer,0,$read,$null,0)
            $meter.Percent = [int][math]::Floor(100.0 * $stream.Position / $stream.Length)
            Show-UpdateMeter $meter
        }
        $null = $sha.TransformFinalBlock($buffer,0,0)
        return [BitConverter]::ToString($sha.Hash).Replace('-','')
    } finally {
        if ($stream) { $stream.Dispose() }
        $sha.Dispose()
        Close-UpdateMeter $meter
    }
}

function Add-ServicingText {
    param($Meter, [string]$Text, [switch]$Flush)
    # DISM uses carriage returns, backspaces, or whole lines depending on
    # the host. Keep the unfinished tail when a read splits a percentage.
    $parts = ($Meter.Partial + $Text) -split '[\r\n\x08]+'
    $last = $parts.Count - 1
    $Meter.Partial = ''
    if (!$Flush -and $parts[$last] -notmatch '%\s*=*\s*\]\s*$') {
        $Meter.Partial = $parts[$last]
        $last--
    }
    for ($i=0; $i -le $last; $i++) {
        $line = $parts[$i].Trim()
        if (!$line) { continue }
        $values = [regex]::Matches($line,'(?<![\d.,])(\d{1,3})(?:[.,]\d+)?\s*%')
        if ($values.Count) {
            $value = [int]$values[$values.Count - 1].Groups[1].Value
            if ($value -le 100) {
                if ($Meter.Percent -eq 100 -and $value -lt 100) {
                    $Meter.Label = 'Installing'
                    $Meter.Milestone = -2
                }
                if ($null -eq $Meter.Percent -or $Meter.Percent -ne $value) {
                    $Meter.ReadingMs = $Meter.Timer.ElapsedMilliseconds
                }
                $Meter.Percent = $value
                Show-UpdateMeter $Meter
            }
        } else {
            # OS hotpatch probes can emit dozens of lines per package.
            if ($line -match '^HOTPATCHUTIL ' -and $line -notmatch '(error|fail|0x[89A-F])') { continue }
            Write-UpdateLog "DISM  $line"
            if ($line -match '^(Processing|Adding package|Installing|Applying|Expanding)') {
                $Meter.Label = if ($line -match 'Expand') { 'Unpacking' } else { 'Installing' }
                $Meter.Percent = $null
                $Meter.ReadingMs = $Meter.Timer.ElapsedMilliseconds
                $Meter.Milestone = -2
            }
        }
    }
}

function Invoke-ServicingProcess {
    param([string]$Executable, [string]$Arguments)
    $process = [Diagnostics.Process]::new()
    $process.StartInfo.FileName = $Executable
    $process.StartInfo.Arguments = $Arguments
    $process.StartInfo.UseShellExecute = $false
    $process.StartInfo.CreateNoWindow = $true
    $process.StartInfo.RedirectStandardOutput = $true
    $process.StartInfo.RedirectStandardError = $true
    $meter = New-UpdateMeter 'Preparing'
    $meter.Servicing = $true
    $finished = $false
    $savedInput = Suspend-KitQuickEdit
    try {
        if (!$process.Start()) { throw 'Windows could not start the update installer.' }
        Write-UpdateLog "Installer process $($process.Id) started."
        # Drain both pipes concurrently. Nothing from the child writes to the console.
        $errors = $process.StandardError.ReadToEndAsync()
        $buffer = New-Object char[] 4096
        do {
            $pending = $process.StandardOutput.ReadAsync($buffer,0,$buffer.Length)
            while (!$pending.Wait(200)) { Show-UpdateMeter $meter }
            $count = $pending.Result
            if ($count) {
                Add-ServicingText $meter ([string]::new($buffer,0,$count))
                Show-UpdateMeter $meter
            }
        } while ($count -gt 0)
        Add-ServicingText $meter '' -Flush
        while (!$process.WaitForExit(200)) { Show-UpdateMeter $meter }
        $stderr = $errors.GetAwaiter().GetResult()
        if ($stderr) { Write-UpdateLog "Installer error output: $stderr" }
        $code = $process.ExitCode
        $finished = $true
        Write-UpdateLog ('Installer exited 0x{0:X8} after {1:hh\:mm\:ss}' -f $code,$meter.Timer.Elapsed)
        return $code
    } finally {
        Restore-KitQuickEdit $savedInput
        Close-UpdateMeter $meter
        if (!$finished) { Write-UpdateLog 'Installer exit was not observed. Check Windows servicing before retrying.' }
        $process.Dispose()
    }
}

function Show-UpdateDemo {
    Write-Host '  PREVIEW   Simulated progress. No files, updates or restarts.' -ForegroundColor Yellow
    $meter = New-UpdateMeter 'Preparing'
    try {
        for ($tick=0; $tick -lt 8; $tick++) {
            Show-UpdateMeter $meter
            Start-Sleep -Milliseconds 150
        }
        foreach ($phase in 'Expand','Install') {
            Add-ServicingText $meter ("Processing 1 of 1 - $phase" + [char]13)
            for ($value=0; $value -le 100; $value+=5) {
                Add-ServicingText $meter ("[===== $value.0% =====]" + [char]13)
                Start-Sleep -Milliseconds 135
            }
        }
    } finally { Close-UpdateMeter $meter }
    Write-Host '  Preview finished.' -ForegroundColor Green
}
