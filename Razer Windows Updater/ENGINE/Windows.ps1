# Windows PowerShell 5.1, native architecture. Only read the installed build
# for the console/log. No image enumeration, build ordering or edition gate.
function Get-DesktopSid {
    # An elevated console can have a different token from the interactive user.
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $shells = Get-CimInstance -ClassName Win32_Process -Filter "Name='explorer.exe' AND SessionId=$session"
    foreach ($shell in $shells) {
        $owner = Invoke-CimMethod -InputObject $shell -MethodName GetOwnerSid -ErrorAction SilentlyContinue
        if ($owner -and $owner.ReturnValue -eq 0) { return [string]$owner.Sid }
    }
    return ''
}

function Get-OldWindowsPath {
    Join-Path $env:SystemDrive 'Windows.old'
}

function Get-WindowsContext {
    $version = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $setup = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\Setup'
    $status = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\Setup\Status' -ErrorAction SilentlyContinue
    $image = Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Setup\State' -Name ImageState -ErrorAction SilentlyContinue
    $audit = ($status.AuditBoot -eq 1 -or $setup.AuditInProgress -eq 1 -or $image -match '_RESEAL_TO_AUDIT$')
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $hosts = @(Get-Process -Name msoobe,CloudExperienceHost,CloudExperienceHostBroker,OOBENetworkConnectionFlow -ErrorAction SilentlyContinue |
        Where-Object { $_.SessionId -eq $session } | Select-Object -ExpandProperty ProcessName -Unique)
    # UserOOBEBroker and SystemSetupInProgress alone are not OOBE evidence.
    $oobe = $setup.OOBEInProgress -eq 1 -or $hosts -contains 'msoobe' -or
        ($setup.SystemSetupInProgress -eq 1 -and $hosts.Count -gt 0)
    $users = @(Get-LocalUser -ErrorAction Stop)
    $admin = @($users | Where-Object { $_.SID.Value -match '-500$' })
    if ($admin.Count -ne 1) { throw 'Cannot identify the local built-in Administrator.' }
    $temp = $users | Where-Object Name -EQ 'defaultuser0'
    $uuid = (Get-CimInstance -ClassName Win32_ComputerSystemProduct).UUID
    $boot = (Get-CimInstance -ClassName Win32_OperatingSystem).LastBootUpTime
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    [pscustomobject]@{
        Unit = Get-UnitKey $admin[0].SID.AccountDomainSid.Value $uuid
        AdminSid = $admin[0].SID.Value
        TempSid = [string]$temp.SID.Value
        DesktopSid = Get-DesktopSid
        TokenSid = $identity.User.Value
        Elevated = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        Boot = [long][math]::Floor($boot.ToUniversalTime().Ticks / [TimeSpan]::TicksPerSecond)
        Build = '{0}  {1}.{2}  {3}' -f $version.DisplayVersion,$version.CurrentBuildNumber,$version.UBR,$version.EditionID
        Audit = $audit
        Oobe = $oobe
        Flags = 'AuditBoot={0} AuditInProgress={1} OOBEInProgress={2} SystemSetup={3} {4} {5}' -f
            $status.AuditBoot,$setup.AuditInProgress,$setup.OOBEInProgress,$setup.SystemSetupInProgress,$image,($hosts -join ',')
        OldWindows = Test-Path -LiteralPath (Get-OldWindowsPath)
        FreeGB = [math]::Round([IO.DriveInfo]::new($env:SystemDrive).AvailableFreeSpace / 1GB,1)
    }
}

function Show-Context {
    param($Context, $State)
    $desktop = 'other / no Explorer'
    if ($Context.DesktopSid -eq $Context.AdminSid) { $desktop = 'built-in Administrator' }
    if ($Context.TempSid -and $Context.DesktopSid -eq $Context.TempSid) { $desktop = 'defaultuser0' }
    Write-Note ("UNIT   {0}    {1}    {2} GB free" -f $Context.Unit, $Context.Build, $Context.FreeGB) White
    Write-Note ("STATE  {0}    OOBE {1}    Audit {2}    Elevated {3}" -f $State.Phase,$Context.Oobe,$Context.Audit,$Context.Elevated)
    Write-Note ("SHELL  {0}    Windows.old {1}" -f $desktop, $Context.OldWindows)
    Write-Trace $Context.Flags
}

function Get-BusyTools {
    Get-Process -Name SetupHost,SetupPrep,SetupPlatform,SetupCore,Sysprep,cleanmgr -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty ProcessName -Unique
}

function Assert-Idle {
    $busy = @(Get-BusyTools)
    if ($busy -contains 'sysprep') {
        throw 'Sysprep is open. In Audit Mode, cancel its idle welcome dialog. Let any active operation finish.'
    }
    if ($busy.Count) { throw "Wait for Windows to finish ($($busy -join ', ')). Do not start another copy." }
}

function Assert-Screen {
    param($Context, $State, [switch]$AllowMissingOobe)
    if (!$Context.Elevated) { throw 'Use Shift+F10 at OOBE, or Run as administrator on the desktop.' }
    Assert-Idle
    if ($State.Phase -in 'Desktop','Audit','Oobe' -and [math]::Abs($Context.Boot - $State.Boot) -lt 5 -and
        !($State.Phase -eq 'Audit' -and $State.StartedInAudit -eq $true)) {
        throw 'Still on the previous boot. Wait for the requested restart before continuing.'
    }
    if ($State.Phase -in 'Ready','SetupFailed','Oobe') {
        $manual = $AllowMissingOobe -and $State.Phase -eq 'Ready'
        # Some images report IMAGE_STATE_COMPLETE at both welcome screens.
        # Only a recorded handoff and the replacement user's shell qualify
        # for the final fallback. Never treat a normal desktop as OOBE.
        $replacementShell = $State.Phase -eq 'Oobe' -and $State.Removed -and $State.OldSid -and
            $Context.TempSid -and $Context.TempSid -ne $State.OldSid -and $Context.DesktopSid -eq $Context.TempSid
        if ($AllowMissingOobe -and $replacementShell) { $manual = $true }
        if ($Context.Audit -or (!$Context.Oobe -and !$manual) -or
            (!$replacementShell -and $Context.TokenSid -notin 'S-1-5-18',$Context.TempSid)) {
            throw 'Use Shift+F10 at the Windows OOBE screen. A normal desktop or Audit Mode is not valid here.'
        }
    }
    switch ($State.Phase) {
        { $_ -in 'Ready','SetupFailed' } {
            if ($Context.OldWindows) { throw 'Existing Windows.old with no matching upgrade checkpoint. Check the USB and reset history.' }
        }
        'Desktop' {
            if ($Context.Audit -or !$Context.TempSid -or $Context.DesktopSid -ne $Context.TempSid) {
                throw 'Wait for the defaultuser0 desktop after Setup. Launch there as administrator.'
            }
            if (!$Context.OldWindows) { throw 'No new Windows.old after Setup. Check for rollback in Panther before continuing.' }
        }
        'Audit' {
            if (!$Context.Audit -or $Context.DesktopSid -ne $Context.AdminSid) {
                throw 'Wait for the built-in Administrator desktop in Audit Mode.'
            }
            if ($Context.TempSid -and $Context.TempSid -ne $State.OldSid) {
                throw 'defaultuser0 now has a different SID. No account will be removed.'
            }
        }
        'Oobe' {
            if (!$State.Removed -or !$Context.TempSid -or $Context.TempSid -eq $State.OldSid) {
                throw 'Waiting for Windows to create a NEW defaultuser0 at OOBE. Keep rollback files.'
            }
        }
        'SetupRunning' { throw 'Setup was interrupted or is still running. Check Panther and staging status before taking action.' }
        'SysprepFailed' { throw 'Sysprep failed. Preserve the logs and restore the test snapshot or F9 image.' }
    }
}

function Confirm-Screen {
    param($Context, $State, [switch]$AllowMissingOobe)
    # A technician may have left a confirmation prompt open for a long time.
    $now = Get-WindowsContext
    if ($now.Unit -ne $Context.Unit -or $now.TempSid -ne $Context.TempSid) {
        throw 'The unit or temporary account changed. Close this window and check status.'
    }
    Assert-Screen $now $State -AllowMissingOobe:$AllowMissingOobe
    if ($AllowMissingOobe) {
        $saved = Read-Checkpoint $now
        if ($State.Phase -eq 'Ready' -and $saved.Phase -ne 'Ready') {
            throw 'A checkpoint appeared during confirmation. Check status before continuing.'
        }
        if ($State.Phase -eq 'Oobe' -and ($saved.Phase -ne 'Oobe' -or !$saved.Removed -or
            $saved.OldSid -ne $State.OldSid -or $saved.Boot -ne $State.Boot -or $saved.Updated -ne $State.Updated)) {
            throw 'The final OOBE checkpoint changed. No cleanup started.'
        }
    }
    return $now
}

function Get-OldProfile {
    param([string]$Sid)
    Get-CimInstance -ClassName Win32_UserProfile -Filter "SID='$Sid'" -ErrorAction Stop
}

function Get-UserProfileRoot {
    $profiles = Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' -Name ProfilesDirectory
    return [Environment]::ExpandEnvironmentVariables($profiles).TrimEnd('\')
}

function Assert-OldUserGone {
    param([string]$Sid)
    $account = Get-LocalUser -ErrorAction Stop | Where-Object { $_.SID.Value -eq $Sid }
    $key = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$Sid"
    if ($account -or (Get-OldProfile $Sid) -or (Test-Path -LiteralPath $key) -or (Test-Path -LiteralPath "$key.bak")) {
        throw 'The previous account or profile registration remains. Keep rollback files and inspect the old SID.'
    }
}

function Remove-AuditUser {
    param($Context, $State)
    if ($State.Phase -ne 'Audit') { throw 'Account removal is only available at the Audit checkpoint.' }
    Assert-Screen $Context $State
    Remove-TemporaryUser $Context $State.OldSid $State
}

function Remove-TemporaryUser {
    param($Context, [string]$Sid, $Record)
    if (!$sid -or $sid -eq $Context.TokenSid -or $sid -eq $Context.DesktopSid) { throw 'Refusing to remove an active user.' }
    $local = Get-LocalUser -ErrorAction Stop | Where-Object { $_.Name -eq 'defaultuser0' -or $_.SID.Value -eq $sid }
    foreach ($user in $local) {
        if ($user.Name -ne 'defaultuser0' -or $user.SID.Value -ne $sid) { throw 'The local account has changed. Stop for review.' }
    }
    $profileName = if ($Record) { $Record.ProfileName }
    $profile = Get-OldProfile $sid
    if ($profile) {
        if ($profile.Loaded -or $profile.Special -or (Test-Path -LiteralPath "Registry::HKEY_USERS\$sid")) {
            throw 'The old profile is loaded or protected. Leave it intact. Check Audit Mode and signed-in sessions.'
        }
        $path = $profile.LocalPath
        $parent = Get-UserProfileRoot
        if ([IO.Path]::GetDirectoryName($path) -ne $parent -or
            [IO.Path]::GetFileName($path) -notmatch '^defaultuser0(\.[a-z0-9_-]+)*$') {
            throw 'Unexpected profile location. No profile was removed.'
        }
        if ((Test-Path -LiteralPath $path) -and ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Refusing to remove a redirected profile.'
        }
        $profileName = [IO.Path]::GetFileName($path)
        if ($Record) {
            $Record.ProfileName = $profileName
            Save-Checkpoint $Record 'Audit' $Context
        }
        Write-Note 'Removing the old, unloaded defaultuser0 profile via Windows...'
        Remove-CimInstance -InputObject $profile -ErrorAction Stop
    }
    # The provider can unregister a profile but fail to remove its files.
    # Retain this check across retries, without guessing by folder name alone.
    if ((Get-OldProfile $sid) -or ($profileName -and (Test-Path -LiteralPath (Join-Path (Get-UserProfileRoot) $profileName)))) {
        throw 'Windows did not fully remove the old profile. Inspect the remaining profile folder.'
    }
    if ($local) {
        Write-Note 'Removing the recorded local defaultuser0 account...'
        Remove-LocalUser -SID $sid -ErrorAction Stop
    }
    Assert-OldUserGone $sid
    Write-Note 'Verified the old account and profile registration are gone.' Green
    Write-Trace "Removed SID $sid"
}
