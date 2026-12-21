# Downloads use a sibling directory per KB. DISM sees only the files named
# by the active inventory. Only an explicit repair can replace the fixed
# preparation set, and only with the exact same approved files.
function Get-KitFreeBytes {
    param([string]$Root)
    $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($Root))
    if ($drive.DriveFormat -eq 'FAT32') { throw 'Use exFAT or NTFS for large Windows updates.' }
    return $drive.AvailableFreeSpace
}

function Get-StagingBytes {
    param([string]$Root, $Active, $Next)
    $bytes = 0L
    foreach ($name in 'Cumulative','DotNet','Baseline') {
        $set = $Next.$name
        if ($set.Directory -eq $Active.$name.Directory) { continue }
        $dir = Join-Path $Root $set.Directory
        Assert-KitPath $dir
        foreach ($file in $set.Files) {
            $path = Join-Path $dir $file.File
            $existing = 0L
            foreach ($candidate in $path,"$path.part") {
                Assert-KitPath $candidate
                if ([IO.File]::Exists($candidate)) {
                    $existing = [math]::Max($existing,[IO.FileInfo]::new($candidate).Length)
                }
            }
            $bytes += [math]::Max(0L, [long]$file.SizeBytes - $existing)
        }
    }
    return $bytes
}

function Remove-RetiredSets {
    param([string]$Root, $Retired, $Active, $Keep, [switch]$Partial)
    Assert-KitInventory $Retired
    Assert-KitInventory $Active
    foreach ($name in 'Cumulative','DotNet','Baseline') {
        $set = $Retired.$name
        if ($set.Directory -eq $Active.$name.Directory) { continue }
        $sameStage = $Keep -and $set.Directory -eq $Keep.$name.Directory
        # Never remove the original unversioned folders as abandoned staging.
        if ($Partial -and $set.Directory -eq $name) { continue }
        $dir = Join-Path $Root $set.Directory
        Assert-KitPath $dir
        if (![IO.Directory]::Exists($dir)) { continue }
        foreach ($file in $set.Files) {
            if ($sameStage -and $file.File -in $Keep.$name.Files.File) { continue }
            $paths = @(Join-Path $dir $file.File)
            if ($Partial) { $paths += $paths[0] + '.part' }
            foreach ($path in $paths) {
                Assert-KitPath $path
                if ([IO.File]::Exists($path)) {
                    [IO.File]::Delete($path)
                    Write-UpdateLog "Retired $($set.Directory) / $([IO.Path]::GetFileName($path))"
                }
            }
        }
        # Unrelated service notes and any unrecognized files stay in place.
        if (!(Get-ChildItem -LiteralPath $dir -Force | Select-Object -First 1)) {
            [IO.Directory]::Delete($dir,$false)
        }
    }
}

function Repair-KitCommit {
    param([string]$Root)
    Assert-KitPath $Root
    $active = Join-Path $Root 'Packages.json'
    $previous = Join-Path $Root 'Packages.previous.json'
    Assert-KitPath $active
    Assert-KitPath $previous
    if (![IO.File]::Exists($previous)) { return }
    $old = Read-KitInventoryFile $previous
    if (![IO.File]::Exists($active)) {
        [IO.File]::Move($previous,$active)
        Write-UpdateLog 'Recovered the prior package list after an interrupted switch.'
        return
    }
    # If power was lost after switching but before cleanup, recheck the new
    # sets before freeing any old files. Leave both copies on a read error.
    $current = Get-KitInventory $Root
    foreach ($name in 'Cumulative','DotNet','Baseline') {
        if ($current.$name.Directory -ne $old.$name.Directory) {
            $null = Test-PackageSet $Root $name $current
        }
    }
    Remove-RetiredSets $Root $old $current
    [IO.File]::Delete($previous)
    Write-UpdateLog 'Finished cleanup after an interrupted refresh.'
}

function Write-PendingInventory {
    param([string]$Root, $Current, $Next)
    $pending = Join-Path $Root 'Packages.pending.json'
    $writing = Join-Path $Root 'Packages.writing.json'
    Assert-KitPath $pending
    Assert-KitPath $writing
    if ([IO.File]::Exists($pending)) {
        $abandoned = Read-KitInventoryFile $pending
        Remove-RetiredSets $Root $abandoned $Current $Next -Partial
    }
    $bytes = [Text.Encoding]::UTF8.GetBytes(($Next | ConvertTo-Json -Depth 8))
    [IO.File]::Delete($writing)
    $stream = [IO.File]::Open($writing,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try { $stream.Write($bytes,0,$bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
    $null = Read-KitInventoryFile $writing
    [IO.File]::Delete($pending)
    [IO.File]::Move($writing,$pending)
}

function Publish-KitInventory {
    param([string]$Root, $Current)
    $active = Join-Path $Root 'Packages.json'
    $previous = Join-Path $Root 'Packages.previous.json'
    $pending = Join-Path $Root 'Packages.pending.json'
    $next = Read-KitInventoryFile $pending
    foreach ($name in 'Cumulative','DotNet','Baseline') {
        if ($next.$name.Directory -ne $Current.$name.Directory) {
            $null = Test-PackageSet $Root $name $next
        }
    }
    # Use same-volume renames on both NTFS and exFAT. Readers can still
    # resolve the previous list if unplugged between these two operations.
    [IO.File]::Move($active,$previous)
    try { [IO.File]::Move($pending,$active) }
    catch {
        if (![IO.File]::Exists($active)) { [IO.File]::Move($previous,$active) }
        throw
    }
    Write-UpdateLog "Activated Windows $($next.Cumulative.KB) and .NET $($next.DotNet.KB)."
    try {
        Remove-RetiredSets $Root $Current $next
        [IO.File]::Delete($previous)
    } catch {
        throw "New updates are active. Rerun maintenance to finish removing the old files. $($_.Exception.Message)"
    }
}

function Copy-SharedCheckpoint {
    param([string]$Root, $Current, $File, [string]$Destination)
    if ([IO.File]::Exists($Destination) -or [IO.File]::Exists("$Destination.part")) { return }
    foreach ($name in 'Cumulative','Baseline') {
        $match = $Current.$name.Files | Where-Object { $_.File -eq $File.File -and $_.SHA256 -eq $File.SHA256 }
        if (!$match) { continue }
        $dir = Join-Path $Root $Current.$name.Directory
        $source = Join-Path $dir $match.File
        Assert-KitPath $dir
        Assert-KitPath $source
        if ([IO.File]::Exists($source)) {
            Write-UpdateLog "Reusing local prerequisite $($match.KB)."
            # Receive-KitPackage checks the new copy and replaces it if damaged.
            [IO.File]::Copy($source,$Destination,$false)
            return
        }
    }
}

function Sync-KitPackages {
    param([string]$Root, $Current, $Changes)
    if (!$Changes) { return }
    $next = Get-KitInventory $Root
    foreach ($offer in $Changes) {
        $name = if ($offer.Kind -eq 'Windows') { 'Cumulative' } else { 'DotNet' }
        if (!(Test-NewRelease $offer $next)) { throw 'The USB package list changed. Check again.' }
        Write-KitField 'Package list' "$($offer.KB)   /   checking prerequisites"
        $files = @(Get-CatalogPackages -Candidate $offer)
        $next.$name = [pscustomobject]@{
            Directory="$name-$($offer.KB)"; KB=$offer.KB; Date=$offer.Date
            Revision=$offer.Revision; Month=$offer.Month; Files=$files
        }
    }
    Invoke-KitStaging $Root $Current $next
}

function Restore-KitPackages {
    param([string]$Root, $Current, [ValidateSet('Cumulative','DotNet','Baseline')][string[]]$Names)
    if (!$Names) { return }
    $next = Get-KitInventory $Root
    foreach ($name in $Names) {
        $set = $next.$name
        if ($set.KB -ne $Current.$name.KB -or $set.Directory -ne $Current.$name.Directory) {
            throw 'The USB package list changed. Reopen maintenance.'
        }
        Write-KitField 'Rechecking Catalog' $set.KB
        $set.Files = @(Get-SavedCatalogFiles $name $set)
        if ($name -eq 'DotNet') { $set.Revision = $null }
        $folder = "$name-$($set.KB)"
        if ($folder -eq $set.Directory) { $folder += '-Repair' }
        $set.Directory = $folder
    }
    Invoke-KitStaging $Root $Current $next -Redownload
}

function Invoke-KitStaging {
    param([string]$Root, $Current, $Next, [switch]$Redownload)
    Assert-KitInventory $next
    Write-PendingInventory $Root $Current $next
    $need = Get-StagingBytes $Root $Current $next
    $free = Get-KitFreeBytes $Root
    Write-UpdateLog "Staging $need bytes with $free bytes free."
    if ($free -lt ($need + 128MB)) {
        throw ('Keep {0:N2} GiB free for this refresh. Active files were kept.' -f (($need + 128MB)/1GB))
    }
    foreach ($name in 'Cumulative','DotNet','Baseline') {
        $set = $next.$name
        if ($set.Directory -eq $Current.$name.Directory) { continue }
        $dir = Join-Path $Root $set.Directory
        Assert-KitPath $dir
        $null = [IO.Directory]::CreateDirectory($dir)
        foreach ($file in $set.Files) {
            Write-KitField 'Preparing' ('{0}   /   {1:N0} MiB' -f $file.KB,($file.SizeBytes/1MB))
            $destination = Join-Path $dir $file.File
            if (!$Redownload -and $file.KB -ne $set.KB) { Copy-SharedCheckpoint $Root $Current $file $destination }
            Receive-KitPackage -Package $file -Destination $destination
        }
    }
    Write-KitHint 'Checking the new files before switching the kit.'
    Publish-KitInventory $Root $Current
}
