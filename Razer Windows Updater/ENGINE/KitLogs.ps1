# Shared USB logging only. No setup, account or Windows servicing actions.
function Get-UnitKey {
    param([string]$MachineSid, [string]$Uuid)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes("$MachineSid|$Uuid")
        return ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-','').Substring(0,16)
    } finally { $sha.Dispose() }
}

function Get-KitLogDirectory {
    param([string]$Base, [ValidatePattern('^[0-9A-F]{16}$')][string]$Unit)
    $folder = Join-Path $Base $Unit
    $dir = [IO.Directory]::CreateDirectory($folder)
    if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'The unit log directory is redirected.' }
    $marker = Join-Path $folder '.kit-log'
    if (Test-Path -LiteralPath $marker) {
        $file = Get-Item -LiteralPath $marker -Force
        if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            [IO.File]::ReadAllText($marker) -notmatch '^RazerUSB [0-9]{1,18}$') { throw "Unexpected log marker in $folder" }
    } else { [IO.File]::WriteAllText($marker, 'RazerUSB 0') }
    return $folder
}

function Import-FlatKitLogs {
    param([string]$Base)
    # Only group legacy kit files. Never overwrite a same-named import.
    foreach ($file in Get-ChildItem -LiteralPath $Base -Filter '*.log' -File | Sort-Object Name) {
        if (($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            $file.Name -notmatch '^([0-9A-F]{16})_\d{8}_\d{6}_\d{3}\.log$') { continue }
        $unit = $Matches[1]
        if ((Get-Content -LiteralPath $file.FullName -TotalCount 1) -notlike 'Razer USB upgrade v*') { continue }
        $folder = Get-KitLogDirectory $Base $unit
        $dest = Join-Path $folder $file.Name
        if (!(Test-Path -LiteralPath $dest)) { Move-Item -LiteralPath $file.FullName -Destination $dest }
    }
}

function Update-KitLogRetention {
    param([string]$Base, [string]$Current)
    # The USB sequence survives clock differences between laptops.
    $folders = @(foreach ($dir in Get-ChildItem -LiteralPath $Base -Directory -Force) {
        if ($dir.Name -notmatch '^[0-9A-F]{16}$' -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        $marker = Join-Path $dir.FullName '.kit-log'
        if (!(Test-Path -LiteralPath $marker -PathType Leaf) -or
            ((Get-Item -LiteralPath $marker -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        if ([IO.File]::ReadAllText($marker) -match '^RazerUSB ([0-9]{1,18})$') {
            [pscustomobject]@{ Folder=$dir; Marker=$marker; Order=[long]$Matches[1]; Time=$dir.LastWriteTimeUtc }
        }
    })
    $sorted = @($folders | Sort-Object Order,Time -Descending)
    if ($Current) {
        $next = 1L + $sorted[0].Order
        [IO.File]::WriteAllText((Join-Path $Base "$Current\.kit-log"),"RazerUSB $next")
    }
    $retain = if ($Current) { 4 } else { 5 }
    foreach ($entry in $sorted | Where-Object { $_.Folder.Name -ne $Current } | Select-Object -Skip $retain) {
        $dir = $entry.Folder
        $pattern = '^' + $dir.Name + '_\d{8}_\d{6}_\d{3}(_updates)?\.log$'
        foreach ($file in Get-ChildItem -LiteralPath $dir.FullName -File -Force) {
            if ($file.Name -match $pattern -and !($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                Remove-Item -LiteralPath $file.FullName -Force
            }
        }
        Remove-Item -LiteralPath $entry.Marker -Force
        # Never recurse, even in a kit folder. Preserve service notes and subfolders.
        if (!(Get-ChildItem -LiteralPath $dir.FullName -Force | Select-Object -First 1)) {
            [IO.Directory]::Delete($dir.FullName, $false)
        }
    }
}

function New-UnitLog {
    param([string]$Root, [string]$Unit, [switch]$Updates)
    $base = Join-Path $Root 'LOGS'
    $dir = [IO.Directory]::CreateDirectory($base)
    if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'The LOGS directory is redirected.' }
    Import-FlatKitLogs $base
    $folder = Get-KitLogDirectory $base $Unit
    $suffix = if ($Updates) { '_updates' } else { '' }
    $title = if ($Updates) { 'Post-upgrade updates' } else { 'Razer USB upgrade v3.0' }
    do {
        $name = '{0}_{1:yyyyMMdd_HHmmss_fff}{2}.log' -f $Unit, (Get-Date), $suffix
        $path = Join-Path $folder $name
        if (!(Test-Path -LiteralPath $path)) { break }
        Start-Sleep -Milliseconds 20
    } while ($true)
    [IO.File]::WriteAllText($path, "$title | $([datetime]::Now.ToString('s'))" + [Environment]::NewLine)
    Update-KitLogRetention $base $Unit
    Write-Host "  LOG    LOGS\$Unit\$name" -ForegroundColor DarkGray
    return $path
}
