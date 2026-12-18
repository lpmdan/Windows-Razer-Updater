# Shared by Setup, post-upgrade servicing and USB maintenance. Use native
# console colors and ASCII so the first Windows welcome screen needs no fonts,
# virtual terminal support or changes to the console's code page.
function Get-KitWidth {
    param([int]$Limit = 74)
    try {
        if (![Console]::IsOutputRedirected) {
            $width = [Console]::WindowWidth
            if ($width -gt 0) { return [math]::Min($Limit, $width - 1) }
        }
    } catch {}
    return $Limit
}

function Write-KitRule {
    $size = Get-KitWidth
    if ($size -lt 6) { return }
    Write-Host '  ---' -ForegroundColor Green -NoNewline
    Write-Host ('-' * ($size - 5)) -ForegroundColor DarkGray
}

function Show-KitHeader {
    param([string]$Title, [string]$Tag = '')
    $brand = '  ///  R A Z E R'
    $width = Get-KitWidth
    Write-Host ''
    Write-Host $brand -ForegroundColor Green -NoNewline
    $used = $brand.Length + 7 + $Title.Length
    if ($used -gt $width) {
        Write-Host ''
        Write-Host "  $Title" -ForegroundColor White -NoNewline
        $used = 2 + $Title.Length
    } else {
        Write-Host '   /   ' -ForegroundColor DarkGray -NoNewline
        Write-Host $Title -ForegroundColor White -NoNewline
    }
    if ($Tag -and $width - $used -ge $Tag.Length + 3) {
        Write-Host $Tag.PadLeft($width - $used) -ForegroundColor Gray
    } else {
        Write-Host ''
        if ($Tag) { Write-Host "  $Tag" -ForegroundColor Gray }
    }
    Write-KitRule
}

function Write-KitField {
    param([string]$Label, [string]$Value, [ConsoleColor]$Color = 'White')
    $key = $Label.PadRight(20)
    if ($key.Length + $Value.Length + 4 -gt (Get-KitWidth)) { $key = $Label }
    Write-Host "  $key  " -ForegroundColor Gray -NoNewline
    Write-Host $Value -ForegroundColor $Color
}

function Write-KitChoice {
    param([string]$Key, [string]$Title, [string]$Hint = '')
    Write-Host "  [$Key]  " -ForegroundColor Green -NoNewline
    if (!$Hint) { Write-Host $Title -ForegroundColor White; return }
    $label = $Title.PadRight(23)
    if ($label.Length + $Hint.Length + $Key.Length + 8 -le (Get-KitWidth)) {
        Write-Host "$label  " -ForegroundColor White -NoNewline
        Write-Host $Hint -ForegroundColor Gray
    } else {
        Write-Host $Title -ForegroundColor White
        Write-Host "       $Hint" -ForegroundColor Gray
    }
}

function Write-KitHint {
    param([string]$Text)
    Write-Host '  >>  ' -ForegroundColor Green -NoNewline
    Write-Host $Text -ForegroundColor White
}

function Format-KitMeter {
    param([int]$Tick, [TimeSpan]$Elapsed, [string]$Activity, $Percent, [int]$Width, [string]$Busy = 'LIVE')
    if ($Width -lt 1) { return '' }
    $label = $Activity -replace '[\x00-\x1f\x7f]', ' '
    $spin = '|/-\'[$Tick % 4]
    $clock = '{0:hh\:mm\:ss}' -f $Elapsed
    $size = [math]::Min(28, $Width - 41)
    $reading = if ($null -eq $Percent) { $Busy } else { '{0,3}%' -f $Percent }
    if ($size -ge 7 -and $label.Length -le 17) {
        if ($null -eq $Percent) {
            # Keep room to turn around, including in narrow OOBE consoles.
            $tail = [math]::Min(4,[math]::Floor(($size - 7) / 3))
            $right = '~' + ('sS' * ($tail + 1)) + ':>'
            $left = '<:' + ('Ss' * ($tail + 1)) + '~'
            $path = $size - $right.Length
            $step = $Tick % (2 * $path)
            $offset = $path - [math]::Abs($path - $step)
            $snake = if ($step -lt $path) { $right } else { $left }
            $bar = ('.' * $offset) + $snake + ('.' * ($path - $offset))
        } else {
            $done = [int][math]::Floor($size * [math]::Min(100.0, [math]::Max(0.0, [double]$Percent)) / 100)
            $bar = ('#' * $done) + ('.' * ($size - $done))
        }
        $line = '  {0}  {1,-17} [{2}]  {3}  {4}' -f $spin,$label,$bar,$reading,$clock
    } else {
        # Protect the real progress and time first in a narrow window.
        $line = "$reading  $clock  $spin  $label"
    }
    return $line.Substring(0, [math]::Min($Width, $line.Length))
}

function Write-KitMeterLine {
    param([string]$Line)
    # One carriage return per frame. Preserve the caller's color even if
    # the console is closed or resized while an external program is running.
    $previous = [Console]::ForegroundColor
    try {
        [Console]::ForegroundColor = [ConsoleColor]::Green
        [Console]::Write([char]13 + $Line)
    } finally { [Console]::ForegroundColor = $previous }
}

function Read-KitYes {
    param([string]$Question)
    $answer = [string](Read-Host "  $Question [y/N]")
    return ($answer.Trim() -in 'y','yes')
}

function Write-DriverReminder {
    Write-KitRule
    Write-KitHint 'Check Windows Update for hardware drivers and Razer for this model.'
    Write-Host '  Test Wi-Fi, audio, graphics and input. Review drivers individually.' -ForegroundColor Gray
    Write-Host '  Finish restarts. Verify a responsive welcome screen before handoff.' -ForegroundColor Gray
}
