# Shared by the offline installer and the USB maintenance tool. Only these
# three sibling package sets may be managed. DISM scans the target's folder.
function Assert-KitPath {
    param([string]$Path)
    if (Test-Path -LiteralPath $Path) {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Redirected path refused: $Path" }
    }
}

function Assert-KitSet {
    param([ValidateSet('Baseline','Cumulative','DotNet')][string]$Name, $Set)
    $kb = [string]$Set.KB
    # Re-downloading the exact same KB still requires an inactive folder.
    # Only these literal sibling names may ever be activated or retired.
    if ($kb -notmatch '^KB[0-9]{7}$' -or $Set.Directory -notin $Name,"$Name-$kb","$Name-$kb-Repair") {
        throw "Invalid package identity for $Name."
    }
    $null = [DateTime]::ParseExact($Set.Date,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture)
    if ($Name -ne 'DotNet' -and [int]$Set.Revision -le 0) { throw "Missing $Name build revision." }
    $seen = @{}
    foreach ($file in $Set.Files) {
        $id = [string]$file.KB
        $suffix = if ($Name -eq 'DotNet') { '-ndp481' } else { '' }
        if ($id -notmatch '^KB[0-9]{7}$' -or $seen.ContainsKey($id) -or
            $file.File -notmatch "^windows11\.0-$id-x64${suffix}_[0-9a-f]{40}\.msu$" -or
            $file.SHA256 -notmatch '^[0-9a-f]{64}$' -or [long]$file.SizeBytes -le 0) {
            throw "Invalid or duplicate file entry in $Name."
        }
        $seen[$id]=$true
    }
    if (!$seen.ContainsKey($kb)) { throw "Missing target in $Name." }
    if ($Name -eq 'DotNet' -and $seen.Count -ne 1) { throw 'Unexpected .NET package set.' }
}

function Assert-KitInventory {
    param($Inventory)
    if ($Inventory.Format -ne 1 -or $Inventory.Build -ne 26300) { throw 'Unknown package list or Windows servicing branch.' }
    foreach ($name in 'Baseline','Cumulative','DotNet') { Assert-KitSet $name $Inventory.$name }
    if ([int]$Inventory.Cumulative.Revision -le [int]$Inventory.Baseline.Revision) {
        throw 'The main Windows update must be newer than the preparation update.'
    }
}

function Read-KitInventoryFile {
    param([string]$Path)
    Assert-KitPath $Path
    $inventory = [IO.File]::ReadAllText($Path) | ConvertFrom-Json -ErrorAction Stop
    Assert-KitInventory $inventory
    return $inventory
}

function Get-KitInventory {
    param([string]$Root)
    Assert-KitPath $Root
    $path = Join-Path $Root 'Packages.json'
    # A loss of power between two same-volume renames leaves the previous
    # inventory usable. The next maintenance run finishes recovery.
    if (![IO.File]::Exists($path)) { $path = Join-Path $Root 'Packages.previous.json' }
    return Read-KitInventoryFile $path
}

function Test-PackageSet {
    param([string]$Root, [ValidateSet('Baseline','Cumulative','DotNet')][string]$Folder, $Inventory)
    if (!$Inventory) { $Inventory = Get-KitInventory $Root }
    $set = $Inventory.$Folder
    Assert-KitSet $Folder $set
    $directory = Join-Path $Root $set.Directory
    Assert-KitPath $directory
    $files = @(Get-ChildItem -LiteralPath $directory -Force -ErrorAction Stop)
    if ($files.Count -ne $set.Files.Count) { throw "Missing or unexpected files in $Folder. Check the USB." }
    $index = 0
    foreach ($entry in $set.Files) {
        $index++
        $match = @($files | Where-Object Name -EQ $entry.File)
        if ($match.Count -ne 1 -or $match[0].PSIsContainer -or ($match[0].Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Missing or redirected $($entry.KB) in $Folder."
        }
        $file = $match[0].FullName
        Write-UpdateLog "Checking $Folder / $($entry.KB) against the Microsoft Catalog SHA-256."
        if ($match[0].Length -ne [long]$entry.SizeBytes -or
            (Get-VerifiedFileHash $file "USB file $index of $($files.Count)") -ne $entry.SHA256) {
            throw "USB file $($entry.KB) is damaged or incomplete. Replace it before trying again."
        }
        Write-UpdateLog "Verified $($entry.KB)"
        if ($entry.KB -eq $set.KB) { $path = $file }
    }
    return $path
}
