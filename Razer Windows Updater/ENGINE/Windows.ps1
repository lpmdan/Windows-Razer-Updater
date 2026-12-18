. "$PSScriptRoot\Detection.ps1"
function Get-DesktopSid {
    # An elevated console can have a different token from the interactive user.
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $shells = Get-CimInstance -ClassName Win32_Process -Filter "Name='explorer.exe' AND SessionId=$session"
    $sids = @(foreach ($shell in $shells) {
        $owner = Invoke-CimMethod -InputObject $shell -MethodName GetOwnerSid -ErrorAction SilentlyContinue
        if ($owner -and $owner.ReturnValue -eq 0) { [string]$owner.Sid }
    })
    $sids = @($sids | Select-Object -Unique)
    if ($sids.Count -gt 1) { throw 'Multiple desktop owners in this session. Check the active user before continuing.' }
    if ($sids.Count) { return $sids[0] }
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
    $audit = ($status.AuditBoot -in 1,8 -or $setup.AuditInProgress -eq 1 -or $image -match '_RESEAL_TO_AUDIT$')
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $hosts = @(Get-Process -Name msoobe,CloudExperienceHost,CloudExperienceHostBroker,OOBE*,UserOOBEBroker -ErrorAction SilentlyContinue |
        Where-Object { $_.SessionId -eq $session } | Select-Object -ExpandProperty ProcessName -Unique)
    $users = @(Get-LocalUser -ErrorAction Stop)
    $admin = @($users | Where-Object { $_.SID.Value -match '-500$' })
    if ($admin.Count -ne 1) { throw 'Cannot identify the local built-in Administrator.' }
    $temp = $users | Where-Object Name -EQ 'defaultuser0'
    $uuid = (Get-CimInstance -ClassName Win32_ComputerSystemProduct).UUID
    $boot = (Get-CimInstance -ClassName Win32_OperatingSystem).LastBootUpTime
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    $desktop = Get-DesktopSid
    $api = Get-OobeComplete
    $evidence = Get-WelcomeEvidence $setup $hosts $api $audit $desktop $temp.SID.Value $identity.User.Value (Get-RecoveryOobeFlag)
    [pscustomobject]@{
        Unit = Get-UnitKey $admin[0].SID.AccountDomainSid.Value $uuid
        AdminSid = $admin[0].SID.Value
        TempSid = [string]$temp.SID.Value
        DesktopSid = $desktop
        TokenSid = $identity.User.Value
        Elevated = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        Boot = [long][math]::Floor($boot.ToUniversalTime().Ticks / [TimeSpan]::TicksPerSecond)
        Build = '{0}  {1}.{2}  {3}' -f $version.DisplayVersion,$version.CurrentBuildNumber,$version.UBR,$version.EditionID
        BuildNumber = [int]$version.CurrentBuildNumber
        Revision = [int]$version.UBR
        Release = [string]$version.DisplayVersion
        Edition = [string]$version.EditionID
        InstallType = [string]$version.InstallationType
        Architecture = $env:PROCESSOR_ARCHITECTURE
        Hold = Get-FeatureHold
        Audit = $audit
        Oobe = $evidence -in 'Setup flag','Windows Welcome','Welcome host','OOBE API'
        Evidence = $evidence
        Flags = 'AuditBoot={0} AuditInProgress={1} OOBEInProgress={2} SystemSetup={3} {4} APIComplete={5} Evidence={6} Hosts={7}' -f
            $status.AuditBoot,$setup.AuditInProgress,$setup.OOBEInProgress,$setup.SystemSetupInProgress,$image,$api,$evidence,($hosts -join ',')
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
    $welcome = if ($Context.Evidence -eq 'Recovery OOBE') { 'Recovery' }
        elseif ($State.Phase -eq 'Desktop' -and $Context.Evidence -eq 'OOBE API') { 'Pending' }
        else { $Context.Oobe }
    Write-Note ("STATE  {0}    OOBE {1}    Audit {2}    Elevated {3}" -f $State.Phase,$welcome,$Context.Audit,$Context.Elevated)
    Write-Note ("SHELL  {0}    Windows.old {1}" -f $desktop, $Context.OldWindows)
    if ($Context.Evidence) { Write-Note "MODE   $($Context.Evidence)" }
    Write-Trace $Context.Flags
}

function Get-BusyTools {
    Get-Process -Name SetupHost,SetupPrep,SetupPlatform,SetupCore,Sysprep,cleanmgr,dism,wusa -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty ProcessName -Unique
}

function Assert-Idle {
    $busy = @(Get-BusyTools)
    if ($busy -contains 'sysprep') {
        throw 'Sysprep is open. In Audit Mode, cancel its idle welcome dialog. Let any active operation finish.'
    }
    if ($busy.Count) { throw "Wait for Windows to finish ($($busy -join ', ')). Do not start another copy." }
}

function Wait-AuditDialog {
    param($Context, $State, [int]$TimeoutSeconds = 120)
    if ($State.Phase -ne 'Audit' -or !$Context.Audit -or $Context.DesktopSid -ne $Context.AdminSid -or
        @(Get-BusyTools) -notcontains 'sysprep') { return }
    Write-Note 'AUDIT   Cancel the idle System Preparation Tool dialog. Do not click OK.' Yellow
    Write-Note 'If Sysprep is working, let it finish. This window waits up to two minutes.'
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $tick = 0
    while (@(Get-BusyTools) -contains 'sysprep' -and $timer.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
        Show-Meter $tick $timer.Elapsed 'Waiting for Audit' $null
        $tick++
        Start-Sleep -Milliseconds 350
    }
    Write-Host ''
    Assert-Idle
}

function Assert-Screen {
    param($Context, $State, [switch]$AllowMissingOobe)
    Assert-NoRecoveryOobe $Context
    if (!$Context.Elevated) { throw 'Use Shift+F10 at OOBE, or Run as administrator on the desktop.' }
    Assert-Idle
    if ($State.Phase -in 'Desktop','Audit','Oobe','FeatureStack','FeaturePrep','FeatureSwitch' -and
        [math]::Abs($Context.Boot - $State.Boot) -lt 5) {
        throw 'Still on the previous boot. Wait for the requested restart before continuing.'
    }
    if ($State.Phase -in 'Ready','SetupFailed','Oobe','FeatureStack','FeaturePrep','FeatureSwitch','FeatureStopped','FeatureComplete') {
        $factoryShell = $Context.TempSid -and $Context.DesktopSid -eq $Context.TempSid
        $factoryToken = $Context.TokenSid -eq 'S-1-5-18' -or ($Context.TempSid -and $Context.TokenSid -eq $Context.TempSid)
        $replacementShell = $State.Phase -eq 'Oobe' -and $State.Removed -and $State.OldSid -and
            $factoryShell -and $Context.TempSid -ne $State.OldSid
        $manual = $AllowMissingOobe -and $(if ($State.Phase -eq 'Oobe') { $replacementShell }
            else { $factoryShell -or (!$Context.DesktopSid -and $Context.TokenSid -eq 'S-1-5-18') })
        if ($Context.Audit -or (!$Context.Oobe -and !$manual) -or (!$factoryToken -and !$replacementShell) -or
            ($Context.DesktopSid -and !$factoryShell)) {
            throw 'Use Shift+F10 at the Windows OOBE screen. A normal desktop or Audit Mode is not valid here.'
        }
    }
    switch ($State.Phase) {
        { $_ -in 'Ready','SetupFailed','FeatureStack','FeaturePrep','FeatureSwitch','FeatureStopped','FeatureComplete' } {
            if ($Context.OldWindows) { throw 'Existing Windows.old with no matching ISO upgrade checkpoint. Check the USB and reset history.' }
            if ($State.Phase -like 'Feature*' -and $Context.BuildNumber -notin $State.SourceBuild,26300) {
                throw 'The Windows build changed unexpectedly during enablement. Check the unit and logs.'
            }
        }
        'Desktop' {
            if ($Context.Audit -or !$Context.TempSid -or $Context.DesktopSid -ne $Context.TempSid) {
                throw 'Wait for the defaultuser0 desktop after Setup. Launch there as administrator.'
            }
            if (!$Context.OldWindows) { throw 'No new Windows.old after Setup. Check for rollback in Panther before continuing.' }
            if ((Get-UpgradeRoute $Context) -ne 'Current') { throw 'Setup did not reach build 26300. Check SetupDiag and Panther. Keep rollback and accounts intact.' }
        }
        'Audit' {
            if (!$Context.Audit -or $Context.DesktopSid -ne $Context.AdminSid) {
                throw 'Wait for the built-in Administrator desktop in Audit Mode.'
            }
            if ((Get-UpgradeRoute $Context) -ne 'Current') { throw 'Unexpected Audit build. Do not remove the temporary account.' }
            if ($Context.TempSid -and $Context.TempSid -ne $State.OldSid) {
                throw 'defaultuser0 now has a different SID. No account will be removed.'
            }
        }
        'Oobe' {
            if (!$State.Removed -or !$Context.TempSid -or $Context.TempSid -eq $State.OldSid) {
                throw 'Waiting for Windows to create a NEW defaultuser0 at OOBE. Keep rollback files.'
            }
            if ((Get-UpgradeRoute $Context) -ne 'Current') { throw 'Unexpected Windows build at final OOBE. Preserve rollback files.' }
        }
        'SetupRunning' { throw 'Setup was interrupted or is still running. Check Panther and staging status before taking action.' }
        'SysprepFailed' { throw 'Sysprep failed. Do not retry the reseal. Keep the log and check Sysprep\Panther.' }
    }
}

function Confirm-Screen {
    param($Context, $State, [switch]$AllowMissingOobe)
    # Do not trust the state of the machine or the USB after a long prompt.
    $now = Get-WindowsContext
    if ($now.Unit -ne $Context.Unit -or $now.TempSid -ne $Context.TempSid -or $now.Boot -ne $Context.Boot -or
        $now.TokenSid -ne $Context.TokenSid -or $now.DesktopSid -ne $Context.DesktopSid -or
        $now.BuildNumber -ne $Context.BuildNumber -or $now.Revision -ne $Context.Revision) {
        throw 'The unit or temporary account changed, or Windows restarted. Reopen the launcher.'
    }
    Assert-Screen $now $State -AllowMissingOobe:$AllowMissingOobe
    $saved = Read-Checkpoint $now
    if ($State.Phase -eq 'Ready' -and $saved.Phase -ne 'Ready') {
        throw 'A checkpoint appeared during confirmation. Check status before continuing.'
    }
    if ($State.Phase -ne 'Ready') {
        foreach ($property in 'Phase','Unit','Boot','Removed','OldSid','ProfileName','Preset','Updated','SourceBuild','DesktopRestart') {
            if ($saved.$property -ne $State.$property) { throw 'The USB checkpoint changed. Reopen the launcher before continuing.' }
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

function Test-ProfileRegistration {
    param([string]$Sid)
    $base = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$Sid"
    return ((Test-Path -LiteralPath $base) -or (Test-Path -LiteralPath "$base.bak") -or (Test-ProfileHive $Sid))
}

function Test-ProfileHive {
    param([string]$Sid)
    return ((Test-Path -LiteralPath "Registry::HKEY_USERS\$Sid") -or
        (Test-Path -LiteralPath ("Registry::HKEY_USERS\{0}_Classes" -f $Sid)))
}

function Assert-OldUserGone {
    param([string]$Sid)
    $account = Get-LocalUser -ErrorAction Stop | Where-Object { $_.SID.Value -eq $Sid }
    if ($account -or (Get-OldProfile $Sid) -or (Test-ProfileRegistration $Sid)) {
        throw 'The previous account or profile registration remains. Keep rollback files and inspect the old SID.'
    }
}

function Get-TemporaryProfileName {
    param($Profile, [string]$Sid)
    $path = [string]$Profile.LocalPath
    if ($Profile.SID -ne $Sid -or !$path -or [IO.Path]::GetDirectoryName($path) -ne (Get-UserProfileRoot) -or
        [IO.Path]::GetFileName($path) -notmatch '^defaultuser0(\.[a-z0-9_-]+)*\z') {
        throw 'Unexpected profile location or owner. No profile was removed.'
    }
    if ((Test-Path -LiteralPath $path) -and ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Refusing to remove a redirected profile.'
    }
    return [IO.Path]::GetFileName($path)
}

function Get-TemporaryAccount {
    param([string]$Sid)
    $local = @(Get-LocalUser -ErrorAction Stop | Where-Object { $_.Name -eq 'defaultuser0' -or $_.SID.Value -eq $Sid })
    if ($local.Count -gt 1 -or ($local.Count -and ($local[0].Name -ne 'defaultuser0' -or $local[0].SID.Value -ne $Sid))) {
        throw 'The local account has changed. No further removal. Check the SID.'
    }
    if ($local.Count) { return $local[0] }
}

function Remove-AuditUser {
    param($Context, $State)
    if ($State.Phase -ne 'Audit') { throw 'Account removal is only available at the Audit checkpoint.' }
    Assert-Screen $Context $State
    Remove-TemporaryUser $Context $State.OldSid $State
}

function Remove-TemporaryUser {
    param($Context, [string]$Sid, $Record)
    if (!$Context.Audit -or $Context.DesktopSid -ne $Context.AdminSid -or !$Context.Elevated) {
        throw 'Account removal requires the built-in Administrator desktop in Audit Mode.'
    }
    $prefix = [regex]::Escape(($Context.AdminSid -replace '-500$',''))
    if ($Sid -notmatch "^$prefix-[1-9][0-9]{3,}\z" -or $Sid -in $Context.TokenSid,$Context.DesktopSid) {
        throw 'Refusing to remove an active user or an unexpected account.'
    }
    if ($Context.TokenSid -ne $Context.AdminSid) {
        throw 'Reopen the launcher as the built-in Administrator on this Audit desktop.'
    }
    if (Test-RestartNeeded) { throw 'Windows needs a restart. Finish servicing in Audit Mode before removing the account.' }
    $null = Get-TemporaryAccount $Sid
    $profileName = if ($Record) { $Record.ProfileName }
    $profile = Get-OldProfile $Sid
    if ((Test-ProfileHive $Sid) -or ($profile -and ($profile.Loaded -or $profile.Special -or $profile.RefCount -gt 0))) {
        throw 'The old profile is loaded or protected. Leave it intact. Wait for sign-out and retry in Audit Mode.'
    }
    if ($profile) {
        $currentName = Get-TemporaryProfileName $profile $Sid
        if ($profileName -and $profileName -ne $currentName) { throw 'The recorded profile path changed. Check the old SID.' }
        $profileName = $currentName
        if ($Record) {
            $Record.ProfileName = $profileName
            Save-Checkpoint $Record 'Audit' $Context
        }
        Write-Note 'Removing the old, unloaded defaultuser0 profile via Windows...'
        Remove-CimInstance -InputObject $profile -ErrorAction Stop
    }
    # The provider can unregister a profile but fail to remove its files.
    # Remember the exact directory across retries. Never guess by user name.
    if ($profileName -and (Test-Path -LiteralPath (Join-Path (Get-UserProfileRoot) $profileName))) {
        throw 'Windows did not fully remove the old profile. Inspect the remaining profile folder.'
    }
    if ((Get-OldProfile $Sid) -or (Test-ProfileRegistration $Sid)) {
        throw 'The old profile registration remains. Wait and retry from Audit Mode. The account was left intact.'
    }
    if (Get-TemporaryAccount $Sid) {
        Write-Note 'Removing the recorded local defaultuser0 account...'
        Remove-LocalUser -SID $Sid -ErrorAction Stop
    }
    Assert-OldUserGone $Sid
    if (Get-TemporaryAccount $Sid) { throw 'The temporary account is still present. Do not reseal.' }
    Write-Note 'Verified the old account, profile and registry entries are gone.' Green
    Write-Trace "Removed SID $Sid"
}
