#requires -Version 5.1
[CmdletBinding()]
param([switch]$Verify, [switch]$Demo)

$ErrorActionPreference = 'Stop'
$script:UpdateLog = $null
$script:KitRoot = Split-Path -Parent $PSScriptRoot
. "$PSScriptRoot\Progress.ps1"
. "$PSScriptRoot\Cache.ps1"
. "$PSScriptRoot\Online.ps1"

function Write-UpdateMessage {
    param([string]$Text, [ConsoleColor]$Color = 'Gray')
    Write-Host "  $Text" -ForegroundColor $Color
    Write-UpdateLog $Text
}

function Write-UpdateLog {
    param([string]$Text)
    if ($script:UpdateLog) {
        try {
            [IO.File]::AppendAllText($script:UpdateLog, ('[{0:HH:mm:ss}] {1}' -f (Get-Date),$Text) + [Environment]::NewLine)
        } catch {
            $script:UpdateLog = $null
            Write-Host '  USB log unavailable. Keep this console open.' -ForegroundColor Yellow
        }
    }
}

function Confirm-UpdateInstall {
    param([string]$Label)
    Write-UpdateMessage "Install $Label and accept the applicable license terms?" Yellow
    return (([string](Read-Host '  Type INSTALL to proceed or press Enter to cancel')).Trim() -ieq 'INSTALL')
}

function Test-RestartNeeded {
    return ((Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
        (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'))
}

function Show-RestartInstructions {
    param([string]$NextStep)
    Write-UpdateMessage 'RESTART NEEDED   Leave the USB and power connected.' Yellow
    Write-UpdateMessage 'Close this tool. At the command prompt, run shutdown /r /t 0'
    Write-UpdateMessage "Back at the welcome screen, press Shift+F10. $NextStep" Cyan
}

function Test-UpdateBusy {
    return [bool](Get-Process -Name SetupHost,SetupPrep,SetupPlatform,Sysprep,cleanmgr,dism -ErrorAction SilentlyContinue)
}

function Assert-UpdateIdle {
    if (Test-UpdateBusy) {
        throw 'Windows Setup, Sysprep or servicing is active. Finish the workflow first.'
    }
    if (Test-RestartNeeded) {
        Show-RestartInstructions 'Run POST_UPDATES.cmd again.'
        throw 'Finish the pending restart before installing another update.'
    }
}

function Get-UpdateOs {
    $v = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    [pscustomobject]@{ Build=[int]$v.CurrentBuildNumber; Revision=[int]$v.UBR; Architecture=$env:PROCESSOR_ARCHITECTURE }
}

function Get-UpdateAdvice {
    param($Os)
    if (Test-UpdateBusy) {
        return 'Windows is still working. Wait for it to finish before continuing.'
    }
    if (Test-RestartNeeded) { return 'Restart first. Exit this tool and run shutdown /r /t 0 at the prompt. Reopen this tool after restart.' }
    try { $windows = Get-CachedOptions $Os.Build $Os.Revision $Os.Architecture $true }
    catch { return 'USB package list unavailable. Choose 2 to check online.' }
    switch ($windows.Folder) {
        'Baseline'   { return 'Choose 1 to prepare Windows for the main update.' }
        'Cumulative' { return 'Choose 1 to install the main Windows update.' }
    }
    return 'Choose 2 to check online for anything still missing.'
}

function Invoke-UpdateMenu {
    Show-KitHeader 'LAPTOP UPDATES' 'AFTER STAGE 4'
    if ($Demo) { Show-UpdateDemo; return }
    if ($Verify) {
        foreach ($folder in 'Baseline','Cumulative','DotNet') { $null = Test-PackageSet $PSScriptRoot $folder }
        Write-UpdateMessage 'All USB update files verified. Nothing installed.' Green
        return
    }
    $os = Get-UpdateOs
    Write-KitField 'This laptop' "Windows $($os.Build).$($os.Revision)"
    try {
        $inventory = Get-KitInventory $PSScriptRoot
        Write-KitField 'Updates on USB' "Windows $($inventory.Cumulative.Date)   /   .NET $($inventory.DotNet.Date)"
    } catch { Write-KitField 'Updates on USB' 'Check the kit with UPDATE_USB.cmd' Yellow }
    Write-KitRule
    Write-KitChoice '1' 'Windows from USB' 'Automatically pick the next fix'
    Write-KitChoice '2' 'Check online' 'Find remaining Windows and .NET fixes'
    Write-KitChoice '3' 'Device drivers' 'For a device that needs attention'
    Write-KitChoice '4' 'Offline .NET fixes' 'Use when the laptop has no network'
    Write-KitRule
    Write-KitHint (Get-UpdateAdvice $os)
    Write-UpdateMessage 'No automatic restart. Nothing installs until you type INSTALL.'
    $choice = Read-Host '  Choose 1-4 or press Enter to skip'
    if ($choice -notin '1','2','3','4') { Write-UpdateMessage 'Skipped. No changes made.'; return }
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    if (![Environment]::Is64BitProcess -or !$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Run POST_UPDATES.cmd from Shift+F10 at OOBE or as administrator.'
    }
    # Only the logging helper is shared. Do not load or change workflow state.
    . "$script:KitRoot\ENGINE\KitLogs.ps1"
    $admin = Get-LocalUser | Where-Object { $_.SID.Value -match '-500$' }
    if (!$admin) { throw 'Cannot identify this unit for logging.' }
    $unit = Get-UnitKey $admin.SID.AccountDomainSid.Value (Get-CimInstance Win32_ComputerSystemProduct).UUID
    $script:UpdateLog = New-UnitLog $script:KitRoot $unit -Updates
    $os = Get-UpdateOs
    Write-UpdateLog "Unit $unit   Windows $($os.Build).$($os.Revision)   $($os.Architecture)   Option $choice"
    switch ($choice) {
        '1' { Invoke-CachedUpdates $os }
        '2' { Invoke-OnlineUpdates }
        '3' { Invoke-OnlineUpdates -Drivers }
        '4' { Invoke-CachedUpdates $os -DotNet }
    }
}

if ($MyInvocation.InvocationName -eq '.') { return }
$rc = 0
$owned = $false
$lock = $null
try {
    if (!$Demo) {
        # Share only the live operation lock with the USB launcher.
        $lock = [Threading.Mutex]::new($false,'Global\RazerUsbWindowsUpgrade')
        try { $owned = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owned = $true }
        if (!$owned) { throw 'Close the running upgrade or update console first.' }
    }
    Invoke-UpdateMenu
} catch {
    $rc = 1
    Write-UpdateMessage ("STOP   " + $_.Exception.Message) Red
    if ($script:UpdateLog) {
        Write-UpdateLog ('Exception 0x{0:X8} at {1}' -f $_.Exception.HResult,$_.InvocationInfo.ScriptLineNumber)
        Write-Host "  Keep this log for your lead technician: $script:UpdateLog" -ForegroundColor Yellow
    }
} finally {
    if ($owned) { $lock.ReleaseMutex() }
    if ($lock) { $lock.Dispose() }
}
exit $rc
