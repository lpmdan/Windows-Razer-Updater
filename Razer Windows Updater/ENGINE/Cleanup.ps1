# Let Windows handle protected files, hard links and rollback metadata.
# Never take ownership of an OS tree or recurse through directory junctions.
$script:CacheKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'

function Clear-EmptyUpgradeFolder {
    param([IO.DirectoryInfo]$Folder)
    if ($Folder.Name -notin 'Windows.old','$WINDOWS.~BT','$WINDOWS.~WS' -or
        ($Folder.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Unexpected folder during cleanup.'
    }
    if (!(Get-ChildItem -LiteralPath $Folder.FullName -Force -ErrorAction Stop | Select-Object -First 1)) {
        # A non-recursive delete also refuses a file created after enumeration.
        [IO.Directory]::Delete($Folder.FullName, $false)
    }
}

function Get-UpgradeLeftovers {
    param([switch]$PruneEmpty)
    foreach ($name in 'Windows.old','$WINDOWS.~BT','$WINDOWS.~WS') {
        $path = Join-Path $env:SystemDrive $name
        if (Test-Path -LiteralPath $path) {
            $folder = Get-Item -LiteralPath $path -Force -ErrorAction Stop
            if (!$folder.PSIsContainer -or ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw "Unexpected upgrade path: $path. No further cleanup."
            }
            if ($PruneEmpty) { Clear-EmptyUpgradeFolder $folder }
            if (Test-Path -LiteralPath $path) { $name }
        }
    }
}

function Invoke-DiskCleanup {
    param([string]$Options)
    $code = Invoke-BenchProcess "$env:SystemRoot\System32\cleanmgr.exe" $Options 'Disk Cleanup'
    if ($code -ne 0) { throw ('Disk Cleanup returned 0x{0:X8}. Check the remaining files and retry at final OOBE.' -f $code) }
}

function Get-CleanupDrives {
    [IO.DriveInfo]::GetDrives()
}

function Get-PresetEntries {
    param([string]$Flag)
    foreach ($key in Get-ChildItem -LiteralPath $script:CacheKey) {
        if ($key.Property -contains $Flag) {
            if ($key.PSChildName -notin 'Temporary Setup Files','Previous Installations' -or $key.GetValue($Flag) -ne 2) {
                throw "Disk Cleanup preset $Flag changed externally. Inspect it before continuing."
            }
            $key.PSPath
        }
    }
}

function Clear-TemporaryPreset {
    param($Context, $State)
    if (!$State.Preset) { return }
    Remove-CleanupPreset $State.Preset
    $State.Preset = 0
    Save-Checkpoint $State 'Oobe' $Context
}

function Remove-CleanupPreset {
    param([int]$Id)
    $flag = "StateFlags$Id"
    $entries = @(Get-PresetEntries $flag)
    foreach ($key in $entries) {
        Remove-ItemProperty -LiteralPath $key -Name $flag -ErrorAction Stop
    }
    if (@(Get-PresetEntries $flag).Count) { throw "Disk Cleanup preset $flag still exists. Retry at final OOBE." }
}

function Invoke-PreviousInstallCleanup {
    param([string[]]$Left, $Context, $State)
    # /sagerun enumerates all drives. Do not use it if another drive has
    # matching directories. Do not enable the broad ESD/download handler.
    $categories = @()
    if ($Left -contains 'Windows.old') { $categories += 'Previous Installations' }
    if ($Left -contains '$WINDOWS.~BT') { $categories += 'Temporary Setup Files' }
    if (!$categories.Count) { return }
    foreach ($drive in Get-CleanupDrives) {
        if (!$drive.IsReady -or $drive.Name -eq ($env:SystemDrive + '\') -or $drive.DriveType -notin 'Fixed','Removable') { continue }
        foreach ($name in 'Windows.old','$WINDOWS.~BT') {
            if (Test-Path -LiteralPath (Join-Path $drive.Name $name)) {
                throw "Another drive has $name. Disconnect that drive before retrying Disk Cleanup."
            }
        }
    }

    $used = (Get-ChildItem -LiteralPath $script:CacheKey).Property
    $id = 9999
    while ($id -gt 1000 -and $used -contains "StateFlags$id") { $id-- }
    if ($id -eq 1000) { throw 'No unused Disk Cleanup preset available.' }
    $flag = "StateFlags$id"
    # The USB remembers this unused preset so a power loss or closed window
    # can be recovered even when Disk Cleanup already removed every folder.
    if ($State) {
        $State.Preset = $id
        Save-Checkpoint $State 'Oobe' $Context
    }
    try {
        foreach ($category in $categories) {
            $key = Join-Path $script:CacheKey $category
            New-ItemProperty -LiteralPath $key -Name $flag -Value 2 -PropertyType DWord -ErrorAction Stop | Out-Null
        }
        Write-Note ("Disk Cleanup preset {0}  /  {1}" -f $id, ($categories -join ', '))
        Invoke-DiskCleanup "/sagerun:$id"
    } finally {
        if ($State) { Clear-TemporaryPreset $Context $State }
        else { Remove-CleanupPreset $id }
    }
}

function Clear-UpgradeFiles {
    param($Context, $State, [switch]$AllowMissingOobe)
    if ($State.Phase -ne 'Oobe') { throw 'Cleanup is only available at the final checkpoint.' }
    Assert-Screen $Context $State -AllowMissingOobe:$AllowMissingOobe
    Assert-UpdateIdle
    Assert-OldUserGone $State.OldSid
    Clear-TemporaryPreset $Context $State
    Invoke-UpgradeCleanup $Context $State
}

function Invoke-UpgradeCleanup {
    param($Context, $State)
    $left = @(Get-UpgradeLeftovers)
    if (!$left.Count) { Write-Note 'Upgrade folders are already gone.'; return }
    Write-Note ("Cleaning {0} on {1}" -f ($left -join ', '),$env:SystemDrive)
    Invoke-DiskCleanup "/d $env:SystemDrive /autoclean"
    $left = @(Get-UpgradeLeftovers)
    if ($left.Count) { Invoke-PreviousInstallCleanup $left $Context $State }
    $left = @(Get-UpgradeLeftovers -PruneEmpty)
    if ($left.Count) {
        throw "Windows retained $($left -join ', '). Leave the unit at final OOBE. Wait for file locks to clear and retry."
    }
    Write-Note 'Verified Windows.old and Setup staging folders are gone.' Green
}
