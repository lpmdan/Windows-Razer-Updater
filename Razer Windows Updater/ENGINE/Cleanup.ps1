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
    $savedInput = Suspend-KitQuickEdit
    try {
        $code = Invoke-BenchProcess "$env:SystemRoot\System32\cleanmgr.exe" $Options 'Disk Cleanup'
    } finally { Restore-KitQuickEdit $savedInput }
    if ($code -ne 0) { throw ('Disk Cleanup returned 0x{0:X8}. Check the remaining files and retry at final OOBE.' -f $code) }
}

function Request-CleanupRedraw {
    param([int]$ProcessId)
    # cleanmgr may have a hidden or owned progress dialog, so MainWindowHandle
    # can be zero. Queue a no-op and invalidate only its own windows. No
    # synchronous send, focus change, simulated input or dialog acceptance.
    if (!('Bench.CleanupDisplay' -as [type])) {
        Add-Type -Namespace Bench -Name CleanupDisplay -MemberDefinition @'
private delegate bool WindowCallback(IntPtr window, IntPtr context);
[System.Runtime.InteropServices.DllImport("user32.dll")]
private static extern bool EnumWindows(WindowCallback callback, IntPtr context);
[System.Runtime.InteropServices.DllImport("user32.dll")]
private static extern uint GetWindowThreadProcessId(IntPtr window, out int processId);
[System.Runtime.InteropServices.DllImport("user32.dll")]
private static extern bool PostMessageW(IntPtr window, uint message, IntPtr wParam, IntPtr lParam);
[System.Runtime.InteropServices.DllImport("user32.dll")]
private static extern bool RedrawWindow(IntPtr window, IntPtr rect, IntPtr region, uint flags);
public static int Refresh(int processId) {
    int count = 0;
    if (processId <= 0) return 0;
    EnumWindows(delegate(IntPtr window, IntPtr unused) {
        int owner;
        if (GetWindowThreadProcessId(window, out owner) != 0 && owner == processId) {
            PostMessageW(window, 0, IntPtr.Zero, IntPtr.Zero); // WM_NULL
            // RDW_INVALIDATE | RDW_ALLCHILDREN, without RDW_UPDATENOW.
            if (RedrawWindow(window, IntPtr.Zero, IntPtr.Zero, 0x81)) count++;
        }
        return true;
    }, IntPtr.Zero);
    return count;
}
'@ -ErrorAction Stop
    }
    return [Bench.CleanupDisplay]::Refresh($ProcessId)
}

function Update-CleanupDisplay {
    param($Watch, [long]$ElapsedMs)
    if ($ElapsedMs -lt $Watch.NextMs) { return }
    $Watch.NextMs = $ElapsedMs + 30000
    try {
        $child = $Watch.Process
        if (!$child -or $child.HasExited -or $child.ProcessName -ne 'cleanmgr') {
            Write-Trace 'Disk Cleanup refresh skipped. Still waiting for the process tree.'
            return
        }
        $count = Request-CleanupRedraw $child.Id
        Write-Trace "Disk Cleanup refresh requested for $count window(s) of PID $($child.Id). Waiting for Windows."
    } catch {
        Write-Trace "Disk Cleanup refresh unavailable. Still waiting for Windows. $($_.Exception.Message)"
    }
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
    Write-Note 'Disk Cleanup refreshes every 30 seconds when possible. Even at 100%, wait for folder verification.' Cyan
    Invoke-DiskCleanup "/d $env:SystemDrive /autoclean"
    $left = @(Get-UpgradeLeftovers)
    if ($left.Count) { Invoke-PreviousInstallCleanup $left $Context $State }
    $left = @(Get-UpgradeLeftovers -PruneEmpty)
    if ($left.Count) {
        throw "Windows retained $($left -join ', '). Leave the unit at final OOBE. Wait for file locks to clear and retry."
    }
    Write-Note 'Verified Windows.old and Setup staging folders are gone.' Green
}
