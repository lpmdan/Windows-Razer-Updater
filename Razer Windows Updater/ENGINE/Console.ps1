# Plain ASCII, including the animation, works in the first OOBE console.
. "$PSScriptRoot\Theme.ps1"

function Write-Trace {
    param([string]$Text)
    if (!$script:LogPath) { return }
    try {
        $line = '[{0:HH:mm:ss}] {1}' -f (Get-Date), $Text
        [IO.File]::AppendAllText($script:LogPath, $line + [Environment]::NewLine)
    } catch {
        Write-Host '  USB log unavailable. Keep this window open and check the drive.' -ForegroundColor Yellow
        $script:LogPath = $null
    }
}

function Write-Note {
    param([string]$Text, [ConsoleColor]$Color = 'Gray')
    Write-Host "  $Text" -ForegroundColor $Color
    Write-Trace $Text
}

function Show-Banner {
    Show-KitHeader 'WINDOWS UPGRADE' 'USB TOOLKIT'
}

function Show-Stage {
    param([int]$Number, [string]$Title, [string]$Next)
    $labels = 'SETUP','DESKTOP','AUDIT','OOBE'
    Write-Host ''
    if ((Get-KitWidth) -ge 58) {
        for ($i = 1; $i -le 4; $i++) {
            $color = 'DarkGray'
            $marker = " $i "
            if ($i -lt $Number) { $color = 'Gray'; $marker = '[+]' }
            if ($i -eq $Number) { $color = 'Green'; $marker = "[$i]" }
            if ($i -gt 1) { Write-Host '  /' -NoNewline -ForegroundColor DarkGray }
            Write-Host "  $marker $($labels[$i-1])" -NoNewline -ForegroundColor $color
        }
        Write-Host ''
        Write-Host ''
    }
    Write-Note ("{0:00} / 04   {1}" -f $Number, $Title) White
    Write-KitHint "Next   $Next"
    Write-Trace "NEXT   $Next"
    Write-Host ''
}

function Confirm-Step {
    param([string]$Question)
    if (Read-KitYes $Question) { Write-Trace "YES    $Question"; return $true }
    Write-Note 'Cancelled. Checkpoint unchanged.' Yellow
    return $false
}

function ConvertTo-SetupPercent {
    param($Value)
    if ($null -eq $Value) { return }
    if ($Value -is [byte[]]) {
        if ($Value.Length -eq 4) { $Value = [BitConverter]::ToUInt32($Value,0) }
        elseif ($Value.Length -eq 1) { $Value = $Value[0] }
        else { return }
    }
    if ([string]$Value -match '^(100|[1-9]?[0-9])$') { return [int]$Value }
}

function Get-SetupPercent {
    # This key is transient. A missing reading must never mean zero or failure.
    $key = 'HKEY_LOCAL_MACHINE\SYSTEM\Setup\MoSetup\Volatile'
    try { ConvertTo-SetupPercent ([Microsoft.Win32.Registry]::GetValue($key, 'SetupProgress', $null)) } catch {}
}

function Format-Meter {
    param([int]$Tick, [TimeSpan]$Elapsed, [string]$Activity, $Percent)
    Format-KitMeter $Tick $Elapsed $Activity $Percent (Get-KitWidth)
}

function Show-Meter {
    param([int]$Tick, [TimeSpan]$Elapsed, [string]$Activity, $Percent)
    $line = Format-Meter $Tick $Elapsed $Activity $Percent
    if ([Console]::IsOutputRedirected) {
        if ($Tick % 100 -eq 0) { Write-Host $line }
    } else {
        Write-KitMeterLine $line
    }
}

function Show-Demo {
    Show-Banner
    Write-Host '  PREVIEW   Simulated readings only. No Windows actions or USB writes.' -ForegroundColor Yellow
    Show-Stage 1 'In-place upgrade  /  quiet setup' 'Wait through all restarts for the defaultuser0 desktop.'
    $timer = [Diagnostics.Stopwatch]::StartNew()
    # Show a complete pass, including the tail leaving the right edge.
    for ($i = 0; $i -lt 62; $i++) {
        $percent = if ($i -ge 41) { ($i - 41) * 5 }
        Show-Meter $i $timer.Elapsed 'Setup demo' $percent
        Start-Sleep -Milliseconds 90
    }
    Write-Host ''
    Write-Host '  Preview finished. During Setup, Windows owns the screen after reboot.' -ForegroundColor Cyan
}
