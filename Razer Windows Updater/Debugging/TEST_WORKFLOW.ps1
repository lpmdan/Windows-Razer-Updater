#requires -Version 5.1
# No Pester installation required. All external workflow effects below are
# fakes. The only real child used to check exit-code handling is cmd /c exit.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\ENGINE\Razer-4StepWorkflow.ps1"
$script:Passed = 0
function Check {
    param([bool]$Condition, [string]$Label)
    if (!$Condition) { throw "FAIL: $Label" }
    $script:Passed++
    Write-Host "  PASS  $Label" -ForegroundColor Green
}
function Expect-Stop {
    param([scriptblock]$Action, [string]$Pattern)
    $why = ''
    try { & $Action } catch { $why = $_.Exception.Message }
    if ($why -notmatch $Pattern) { throw "Expected '$Pattern'. Got '$why'." }
    Check $true "Stopped: $Pattern"
}

function Test-Fixture {
    param([string]$Folder)
    # The production state and media files are never used by these tests.
    $script:Root = $Folder
    $empty = [IO.Directory]::CreateDirectory("$Folder\Windows.old")
    $sample = Join-Path $empty.FullName 'sample.txt'
    [IO.File]::WriteAllText($sample, 'keep')
    Clear-EmptyUpgradeFolder $empty
    Check ([IO.File]::Exists($sample)) 'Nonempty folders are never force-deleted'
    [IO.File]::Delete($sample)
    Clear-EmptyUpgradeFolder $empty
    Check (![IO.Directory]::Exists($empty.FullName)) 'Empty Windows.old can be removed after Disk Cleanup'
    Expect-Stop { Clear-EmptyUpgradeFolder ([IO.DirectoryInfo]$Folder) } 'Unexpected folder'
    $null = [IO.Directory]::CreateDirectory("$Folder\ISO")
    $null = [IO.Directory]::CreateDirectory("$Folder\DVD\sources")
    $null = New-PSDrive -Name LabDVD -Root "$Folder\DVD" -PSProvider FileSystem -Scope Local
    $machine = 'S-1-5-21-12345678-87654321-11223344'
    $old = "$machine-1001"
    $new = "$machine-1002"
    $ctx = [pscustomobject]@{
        Unit = Get-UnitKey $machine 'A'
        AdminSid = "$machine-500"
        Boot = [long]63900000000
        Build = 'Dev 22000.1 before Setup'
        BuildNumber = 22000
        Architecture = 'AMD64'
        Release = '21H2'
        InstallType = 'Client'
        Edition = 'Core'
        Revision = 1
        Hold = ''
        TokenSid = 'S-1-5-18'
        TempSid = $old
        DesktopSid = ''
        Oobe = $true
        Audit = $false
        Elevated = $true
        OldWindows = $false
    }
    $lab = @{
        Busy = @()
        Answer = ''
        Mounted = $false
        Ejects = 0
        SetupExit = 0
        Actions = @()
        LocalSid = $old
        Profile = [pscustomobject]@{ Loaded=$false; Special=$false; LocalPath="$Folder\defaultuser0.000"; SID=$old }
        Left = @('Windows.old','$WINDOWS.~BT')
        SysprepExit = 0
        CleanupExit = 0
        Flags = @()
        ForeignDrive = $false
        KeepFolders = $false
        FailProfile = $false
        SwitchUser = $false
        FinalAnswer = ''
        FinalPrompts = 0
    }

    # Shadow every write to Windows. The profile and disk fakes are data only.
    function Get-WindowsContext {
        if ($lab.SwitchUser) { return [pscustomobject]@{ Unit=$ctx.Unit; TempSid=$new } }
        return $ctx
    }
    function Get-BusyTools { $lab.Busy }
    function Test-UpdateBusy { [bool]$lab.Busy }
    function Test-RestartNeeded { [bool]$lab.Pending }
    function Test-ProfileRegistration { [bool]$lab.Registered }
    function Test-ProfileHive { [bool]$lab.Hive }
    function Request-BenchResume { param($Context,$State,$Stamp) $lab.Task = $State.Phase; $lab.Stamp = $Stamp }
    function Clear-BenchResume { $lab.Task = '' }
    function Install-CachedPackage { throw 'Unexpected servicing attempt' }
    function Offer-PostUpdates { $lab.Offered = $true }
    function Invoke-BenchActivation { $lab.Activations++ }
    function Read-Host {
        param($Prompt)
        if ($Prompt -like '*final Windows welcome*') {
            $lab.FinalPrompts++
            return $lab.FinalAnswer
        }
        return $lab.Answer
    }
    function Get-DiskImage { [pscustomobject]@{ Attached=$lab.Mounted } }
    function Mount-DiskImage { $lab.Mounted = $true; Get-DiskImage }
    function Get-Volume { [pscustomobject]@{ DriveLetter='LabDVD' } }
    function Dismount-DiskImage { $lab.Ejects++; $lab.Mounted = $false }
    function Start-FirstRestart { $lab.Actions += 'restart' }
    function Invoke-BenchProcess {
        param($Path,$Arguments,$Activity,[switch]$Setup)
        $lab.Actions += $Arguments
        if ($Setup) { return $lab.SetupExit }
        if ($Activity -eq 'Sysprep') { return $lab.SysprepExit }
        if ($Activity -eq 'Disk Cleanup') {
            if ($Arguments -like '/sagerun:*' -and !$lab.KeepFolders -and !$lab.CleanupExit) { $lab.Left = @() }
            return $lab.CleanupExit
        }
        throw 'Unexpected tool'
    }
    function Get-UserProfileRoot { $Folder }
    function Get-LocalUser {
        if ($lab.LocalSid) { [pscustomobject]@{ Name='defaultuser0'; SID=[pscustomobject]@{ Value=$lab.LocalSid } } }
    }
    function Get-OldProfile { param($Sid) if ($lab.Profile -and $lab.Profile.SID -eq $Sid) { $lab.Profile } }
    function Remove-CimInstance {
        param($InputObject)
        if ($InputObject.SID -ne $old) { throw 'Incorrect profile target' }
        if ($lab.FailProfile) { throw 'Profile removal error' }
        $lab.Actions += 'remove profile'
        $lab.Profile = $null
    }
    function Remove-LocalUser {
        param($SID)
        if ($SID -ne $old) { throw 'Incorrect account target' }
        $lab.Actions += 'remove user'
        $lab.LocalSid = $null
    }
    function Get-UpgradeLeftovers { $lab.Left }
    function Get-CleanupDrives {
        if ($lab.ForeignDrive) { [pscustomobject]@{ IsReady=$true; DriveType='Removable'; Name='LabDVD:\' } }
    }
    function New-ItemProperty {
        param($LiteralPath,$Name,$Value,$PropertyType)
        if ($Value -ne 2 -or $LiteralPath -notmatch '\\(Previous Installations|Temporary Setup Files)$') { throw 'Unexpected handler' }
        $lab.Flags += "$LiteralPath\$Name"
    }
    function Remove-ItemProperty {
        param($LiteralPath,$Name)
        $lab.Flags = @($lab.Flags | Where-Object { $_ -ne "$LiteralPath\$Name" })
    }
    function Get-PresetEntries {
        param($Flag)
        foreach ($item in $lab.Flags) {
            if ($item.EndsWith("\$Flag")) { $item.Substring(0, $item.Length - $Flag.Length - 1) }
        }
    }

    Open-BenchLog $ctx
    $s = Read-Checkpoint $ctx
    Check ($s.Phase -eq 'Ready') 'Fresh USB starts at the first screen'
    Check ($ctx.Unit -ne (Get-UnitKey $machine 'B')) 'Cloned SID on a different VM has independent state'
    $ctx.Elevated = $false
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'administrator'
    $ctx.Elevated = $true
    $ctx.Oobe = $false
    $ctx.TokenSid = "$machine-1020"
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'OOBE screen'
    $ctx.TokenSid = 'S-1-5-18'
    $ctx.Oobe = $true
    $ctx.Audit = $true
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'Audit Mode'
    $ctx.Audit = $false
    $ctx.OldWindows = $true
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'Existing Windows.old'
    $ctx.OldWindows = $false
    $lab.Busy = @('setuphost')
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'Wait for Windows'
    $lab.Busy = @()
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'Found 0'
    [IO.File]::WriteAllText("$Folder\ISO\A.iso",'mock')
    [IO.File]::WriteAllText("$Folder\ISO\B.iso",'mock')
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'Found 2'
    [IO.File]::Delete("$Folder\ISO\B.iso")
    Invoke-Checkpoint $ctx $s
    Check (!$lab.Mounted -and !(Test-Path -LiteralPath $script:StatePath)) 'Cancelled launch leaves no mount or state'
    $null = [IO.Directory]::CreateDirectory("$Folder\MAINTENANCE")
    $fakeCheck = "$Folder\MAINTENANCE\Update-Usb.ps1"
    [IO.File]::WriteAllText($fakeCheck,'param($Mode) $lab.CheckMode=$Mode; throw "Mock network unavailable"')
    Invoke-Checkpoint $ctx $s
    Check (!$lab.CheckMode -and !$lab.Actions.Count -and !(Test-Path -LiteralPath $script:StatePath)) 'Setup does not wait on the daily post-update check'
    $lab.Answer = 'y'
    $namedIso = Join-Path "$Folder\ISO" (Get-ApprovedIso).Name
    [IO.File]::Move("$Folder\ISO\A.iso",$namedIso)
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'ISO size or SHA-256 mismatch'
    Check (!$lab.Mounted -and !$lab.Actions.Count) 'A damaged approved ISO stops before Setup'
    [IO.File]::Move($namedIso,"$Folder\ISO\A.iso")
    [IO.File]::WriteAllText("$Folder\DVD\setup.exe",'mock only')
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'Missing sources'
    Check (!$lab.Mounted -and $lab.Ejects -eq 1) 'A broken ISO is unmounted'
    [IO.File]::WriteAllText("$Folder\DVD\sources\install.esd",'mock')
    # Reproduce the Dev 22000.1 log with an elevated defaultuser0 shell.
    $ctx.Oobe = $false
    $ctx.DesktopSid = $old
    foreach ($answer in 'N','','START') {
        $lab.Answer = $answer
        Invoke-Checkpoint $ctx $s
        Check (!$lab.Mounted -and !$lab.Actions.Count -and !(Test-Path -LiteralPath $script:StatePath)) "Manual OOBE rejects '$answer' without starting Setup"
    }
    $lab.Answer = 'y'
    $lab.Mounted = $true
    $lab.SetupExit = 0xC1900204
    Expect-Stop { Invoke-Checkpoint $ctx $s } '0xC1900204.*migration'
    $s = Read-Checkpoint $ctx
    Check ($s.Phase -eq 'SetupFailed' -and $lab.Actions -notcontains 'restart') 'Setup rejection cannot advance or reboot'
    Check (!$lab.Task) 'Failed Setup clears the temporary desktop reminder'
    Check ($lab.Actions.Count -eq 1) 'Y passes both missing OOBE checks and starts Setup once'
    [IO.File]::Delete($fakeCheck)
    $lab.Answer = 'n'
    Invoke-Checkpoint $ctx $s
    Check ($lab.Actions.Count -eq 1) 'Declined Setup retry stays stopped with manual OOBE'
    Expect-Stop { Confirm-Screen $ctx ([pscustomobject]@{Phase='Ready'}) -AllowMissingOobe } 'checkpoint appeared'
    $ctx.Oobe = $true
    $ctx.DesktopSid = ''
    $lab.Answer = 'y'
    Check ($lab.Mounted -and $lab.Ejects -eq 1) 'A pre-mounted DVD is left alone'
    $lab.SetupExit = 0
    Invoke-Checkpoint $ctx $s
    Check ((Read-Checkpoint $ctx).Phase -eq 'Desktop' -and $lab.Actions[-1] -eq 'restart') 'Normal zero exit also hands off to the next boot'
    Check ($lab.Task -eq 'Desktop' -and $lab.Stamp -and $lab.Stamp -eq (Get-FileHash -LiteralPath $script:StatePath).Hash) 'The projected Desktop hash matches the actual successful checkpoint'
    Save-Checkpoint $s 'SetupRunning' $ctx
    Expect-Stop { Invoke-Checkpoint $ctx (Read-Checkpoint $ctx) } 'interrupted'
    Save-Checkpoint $s 'SetupFailed' $ctx
    $lab.SetupExit = 3010
    $lab.Mounted = $false
    Invoke-Checkpoint $ctx $s
    $s = Read-Checkpoint $ctx
    Check ($s.Phase -eq 'Desktop' -and !$lab.Mounted -and $lab.Actions[-1] -eq 'restart') '3010 commits state before first restart'
    Check ($lab.Actions[-2] -eq '/auto upgrade /quiet /eula accept /dynamicupdate disable /diagnosticprompt enable /noreboot') 'In-place only, quiet and offline, with diagnostic prompt'
    [IO.File]::Delete("$Folder\ISO\A.iso")
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'previous boot'
    $ctx.Boot += 200
    $ctx.Oobe = $false
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'defaultuser0 desktop'
    $ctx.DesktopSid = $old
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'rollback'
    $ctx.OldWindows = $true
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'did not reach build'
    $ctx.BuildNumber = 26300
    $ctx.Release = 'Dev'
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'did not reach build'
    $ctx.Release = '26H2'
    $ctx.Revision = 9457
    $ctx.TokenSid = $old
    $lab.Answer = 'no'
    Invoke-Checkpoint $ctx $s
    Check ((Read-Checkpoint $ctx).Phase -eq 'Desktop') 'Cancelled Audit request does not advance'
    $lab.Pending = $true
    $before = $lab.Actions.Count
    Invoke-Checkpoint $ctx $s
    Check ($lab.Actions.Count -eq $before -and !(Read-Checkpoint $ctx).DesktopRestart) 'Declining pending desktop work preserves the step'
    $lab.Answer = 'y'
    Invoke-Checkpoint $ctx $s
    $s = Read-Checkpoint $ctx
    Check ($s.DesktopRestart -and $s.Phase -eq 'Desktop' -and !$s.OldSid -and !$s.Removed -and
        $lab.Actions.Count -eq $before+1 -and $lab.Actions[-1] -eq 'restart' -and $lab.Task -eq 'Desktop') 'One desktop restart can clear pending CBS work without resealing'
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'previous boot'
    $ctx.Boot += 200
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'pending restart after the desktop retry'
    $lab.Pending = $false
    $lab.SysprepExit = 7
    $saved = [IO.File]::ReadAllText($script:StatePath)
    Expect-Stop { Invoke-Checkpoint $ctx $s } '0x00000007'
    Check (!$lab.Task) 'Failed reseal cancels the Audit reminder'
    Expect-Stop { Invoke-Checkpoint $ctx (Read-Checkpoint $ctx) } 'Sysprep failed'
    [IO.File]::WriteAllText($script:StatePath,$saved)
    $lab.SysprepExit = 0
    Invoke-Checkpoint $ctx (Read-Checkpoint $ctx)
    $s = Read-Checkpoint $ctx
    Check (!$s.DesktopRestart) 'Desktop restart marker is retired on the next phase'
    Check ($s.Phase -eq 'Audit' -and $s.OldSid -eq $old -and $lab.Actions[-1] -eq '/audit /quiet /reboot') 'Captures the interactive account without needing the ISO'
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'previous boot'
    $ctx.Boot += 200
    $lab.Answer = 'y'
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'built-in Administrator'
    $ctx.Audit = $true
    $ctx.DesktopSid = $ctx.AdminSid
    $lab.Busy = @('sysprep')
    Expect-Stop { Wait-AuditDialog $ctx $s 0 } 'idle welcome dialog'
    $lab.Busy = @()
    $ctx.TempSid = $new
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'different SID'
    $ctx.TempSid = $old
    $lab.SwitchUser = $true
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'account changed'
    $lab.SwitchUser = $false
    $ctx.TokenSid = $old
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'active user'
    $ctx.TokenSid = "$machine-1012"
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'built-in Administrator on this Audit desktop'
    $ctx.TokenSid = $ctx.AdminSid
    $lab.Profile.Loaded = $true
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'loaded or protected'
    $lab.Profile.Loaded = $false
    $lab.Profile.Special = $true
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'loaded or protected'
    $lab.Profile.Special = $false
    $lab.Profile | Add-Member NoteProperty RefCount 1
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'loaded or protected'
    $lab.Profile.RefCount = 0
    $lab.Hive = $true
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'loaded or protected'
    $lab.Hive = $false
    $lab.Pending = $true
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'pending restart'
    $lab.Pending = $false
    $lab.Profile.LocalPath = "$Folder\Default"
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'Unexpected profile'
    $lab.Profile.LocalPath = "$Folder\defaultuser0.000"
    $lab.FailProfile = $true
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'Profile removal error'
    Check ($lab.LocalSid -eq $old -and (Read-Checkpoint $ctx).Phase -eq 'Audit') 'A failed profile removal preserves the account and checkpoint'
    $lab.FailProfile = $false
    $null = [IO.Directory]::CreateDirectory($lab.Profile.LocalPath)
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'remaining profile folder'
    $s = Read-Checkpoint $ctx
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'remaining profile folder'
    [IO.Directory]::Delete("$Folder\defaultuser0.000")
    Invoke-Checkpoint $ctx $s
    $s = Read-Checkpoint $ctx
    Check ($s.Phase -eq 'Oobe' -and $s.Removed -and ($lab.Actions[-3..-1] -join '|') -eq 'remove profile|remove user|/oobe /quiet /reboot') 'Removes the old profile and SID before requesting OOBE'
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'previous boot'
    $ctx.Boot += 200
    $lab.Answer = 'y'
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'OOBE screen'
    $ctx.TokenSid = 'S-1-5-18'
    $ctx.Oobe = $true
    $ctx.Audit = $false
    $ctx.DesktopSid = ''
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'NEW defaultuser0'
    $ctx.TempSid = $new
    $lab.LocalSid = $new
    $lab.Profile = [pscustomobject]@{ SID=$old }
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'registration remains'
    $lab.Profile = $null
    $ctx.Oobe = $false
    $ctx.DesktopSid = $ctx.AdminSid
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'OOBE screen'
    $ctx.DesktopSid = $new
    $before = $lab.Actions.Count
    foreach ($answer in 'N','','CLEAN') {
        $lab.FinalAnswer = $answer
        Invoke-Checkpoint $ctx $s
        Check ($lab.Actions.Count -eq $before -and (Read-Checkpoint $ctx).Phase -eq 'Oobe') "Fallback rejects '$answer' without cleanup"
    }
    $lab.FinalAnswer = 'y'
    $lab.Answer = 'no'
    $saved = [IO.File]::ReadAllText($script:StatePath)
    [IO.File]::Delete($script:StatePath)
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'checkpoint changed'
    [IO.File]::WriteAllText($script:StatePath,$saved)
    $lab.Pending = $true
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'pending restart'
    Check (!$lab.Flags.Count -and $lab.Actions.Count -eq $before) 'Pending servicing preserves rollback before cleanup'
    $lab.Pending = $false
    $lab.CleanupExit = 9
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'Disk Cleanup returned'
    Check ($lab.Actions.Count -eq ($before + 1)) 'VM log scenario enters cleanup after one explicit Y'
    $ctx.Oobe = $true
    $ctx.DesktopSid = ''
    $promptCount = $lab.FinalPrompts
    Expect-Stop { Invoke-PreviousInstallCleanup @('Windows.old') $ctx $s } 'Disk Cleanup returned'
    Check (!$lab.Flags.Count) 'Temporary Disk Cleanup preset removed even on errors'
    $lab.CleanupExit = 0
    $lab.ForeignDrive = $true
    $null = [IO.Directory]::CreateDirectory("$Folder\DVD\Windows.old")
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'Another drive'
    $lab.ForeignDrive = $false
    $lab.KeepFolders = $true
    Expect-Stop { Invoke-Checkpoint $ctx $s } 'Windows retained'
    Check ((Read-Checkpoint $ctx).Phase -eq 'Oobe') 'Cleanup can be retried at final OOBE'
    $s.Preset = 9300
    $lab.Flags = @('Previous Installations\StateFlags9300')
    Save-Checkpoint $s 'Oobe' $ctx
    $s = Read-Checkpoint $ctx
    $lab.Left = @()
    Clear-UpgradeFiles $ctx $s
    Check (!$lab.Flags.Count -and !(Read-Checkpoint $ctx).Preset) 'Interrupted cleanup removes its preset even when the folders are gone'
    $lab.Left = @('Windows.old','$WINDOWS.~BT')
    $lab.KeepFolders = $false
    Invoke-Checkpoint $ctx $s
    $s = Read-Checkpoint $ctx
    Check ($s.Phase -eq 'Complete' -and !$lab.Flags.Count -and $lab.LocalSid -eq $new) 'Cleanup verified, no temporary flags, replacement account intact'
    Check ($lab.Activations -eq 1) 'Activation follows successful cleanup only'
    Check ($lab.FinalPrompts -eq ($promptCount+3) -and $lab.Offered) 'One confirmation per cleanup attempt and an optional update offer on success'
    $before = $lab.Actions.Count
    Invoke-Checkpoint $ctx $s
    Check ($before -eq $lab.Actions.Count) 'Completed job cannot repeat'
    $ctx.OldWindows = $false
    $lab.Offered = $false
    Invoke-Checkpoint $ctx $s
    Check ($lab.Offered -and $before -eq $lab.Actions.Count) 'Completed launcher can resume post-updates without repeating cleanup'
    $lab.Offered = $false
    $ctx.DesktopSid = "$machine-1080"
    Invoke-Checkpoint $ctx $s
    Check (!$lab.Offered) 'Completed launcher never starts a handoff on another desktop'
    $ctx.DesktopSid = ''
    $s.Preset = 1234
    [IO.File]::WriteAllText($script:StatePath, ($s | ConvertTo-Json))
    Expect-Stop { Read-Checkpoint $ctx } 'Invalid'
    $s.Preset = 0
    $s.Schema = '2'
    Expect-Stop { Assert-CheckpointData $s $ctx } 'Invalid or mismatched'
    $s.Schema = 2
    $s.Unit = @($ctx.Unit)
    Expect-Stop { Assert-CheckpointData $s $ctx } 'Invalid or mismatched'
    $s.Unit = $ctx.Unit
    $s.OldSid = "$old`n"
    Expect-Stop { Assert-CheckpointData $s $ctx } 'Invalid old account'
    $s.OldSid = "$machine-500"
    [IO.File]::WriteAllText($script:StatePath, ($s | ConvertTo-Json))
    Expect-Stop { Read-Checkpoint $ctx } 'Invalid old account'
    $record = $script:StatePath
    $ctx.Unit = Get-UnitKey $machine 'B'
    Check ((Read-Checkpoint $ctx).Phase -eq 'Ready') 'Another unit starts independently on the same USB'
    [IO.File]::Copy($record,$script:StatePath)
    Expect-Stop { Read-Checkpoint $ctx } 'mismatched checkpoint'
    [IO.File]::WriteAllText($script:StatePath + '.new','partial')
    Expect-Stop { Read-Checkpoint $ctx } 'Interrupted USB'
    [IO.File]::Delete($script:StatePath + '.new')
    [IO.File]::WriteAllText($script:StatePath,'{}')
    Expect-Stop { Read-Checkpoint $ctx } 'Invalid'
    # Exercise the actual -Stage dispatch, including clean USB and corrupt records.
    & {
        function Read-Checkpoint { throw 'Debug attempted to read state' }
        function Save-Checkpoint { throw 'Debug attempted to persist state' }
        function Assert-Screen { throw 'Debug attempted production screen detection' }
        $ctx.Unit = Get-UnitKey $machine 'C'
        $path = Join-Path $Folder "STATE\$($ctx.Unit).json"
        $Stage = 4
        $lab.Left = @('Windows.old')
        $lab.Answer = 'y'
        $ctx.Oobe = $false
        $ctx.DesktopSid = $new
        Invoke-Runner
        Check (!$lab.Left.Count -and !$lab.Flags.Count -and $lab.LocalSid -eq $new) 'Exact failed Stage 4 scenario cleans up with no earlier log or state'
        Check (!(Test-Path -LiteralPath $path)) 'Standalone cleanup creates no checkpoint'
        Check ((Get-Content -LiteralPath $script:LogPath -Raw) -match 'Stage 4 complete') 'Debug success is recorded in the unit log'
        [IO.File]::WriteAllText($path,'broken')
        [IO.File]::WriteAllText(($path+'.new'),'partial')
        [IO.File]::WriteAllText("$Folder\workflow.json",'legacy')
        $Stage = 1
        $ctx.BuildNumber = 22000
        $ctx.Release = '21H2'
        $ctx.OldWindows = $false
        [IO.File]::WriteAllText("$Folder\ISO\A.iso",'mock')
        $lab.Answer = 'y'
        $lab.SetupExit = 0
        Invoke-Runner
        Check ($lab.Actions[-1] -eq 'restart' -and $lab.Actions[-2] -eq '/auto upgrade /quiet /eula accept /dynamicupdate disable /diagnosticprompt enable /noreboot') 'Stage 1 keeps the production Setup options while ignoring prior state'
        $Stage = 2
        $ctx.BuildNumber = 26300
        $ctx.Release = '26H2'
        $ctx.TokenSid = $new
        $lab.Answer = 'y'
        Invoke-Runner
        Check ($lab.Actions[-1] -eq '/audit /quiet /reboot') 'Debug stage 2 goes directly to Audit Mode'
        $Stage = 3
        $ctx.TokenSid = $ctx.AdminSid
        $ctx.DesktopSid = $ctx.AdminSid
        $ctx.Audit = $true
        $ctx.TempSid = $old
        $lab.LocalSid = $old
        $lab.Profile = [pscustomobject]@{ Loaded=$true; Special=$false; LocalPath="$Folder\defaultuser0"; SID=$old }
        $lab.Answer = 'y'
        Expect-Stop { Invoke-Runner } 'loaded or protected'
        $lab.Profile.Loaded = $false
        Invoke-Runner
        Check (($lab.Actions[-3..-1] -join '|') -eq 'remove profile|remove user|/oobe /quiet /reboot') 'Debug stage 3 uses the live SID and requests OOBE'
        $Stage = 4
        Expect-Stop { Invoke-Runner } 'final, working welcome'
        $ctx.Audit = $false
        $ctx.TempSid = $new
        $ctx.DesktopSid = $new
        $ctx.TokenSid = $new
        $lab.LocalSid = $new
        $lab.Left = @('Windows.old')
        $lab.Answer = ''
        Invoke-Runner
        Check ($lab.Left.Count -eq 1) 'Cancelling debug cleanup leaves Windows.old intact'
        $lab.Answer = 'y'
        Invoke-Runner
        Check (!$lab.Left.Count -and !$lab.Flags.Count) 'Debug cleanup removes its temporary preset even without a checkpoint'
        Check ([IO.File]::ReadAllText($path) -eq 'broken' -and [IO.File]::ReadAllText(($path+'.new')) -eq 'partial' -and
            [IO.File]::ReadAllText("$Folder\workflow.json") -eq 'legacy') 'Debug commands leave all existing state untouched'
    }
    [IO.File]::WriteAllText("$Folder\workflow.json",'{}')
    Expect-Stop { Read-Checkpoint $ctx } 'Legacy'
}

function Test-LogRotation {
    param([string]$Folder)
    $base = Join-Path $Folder 'LOGS'
    $null = [IO.Directory]::CreateDirectory($base)
    $legacy = '0000000000000001_20261215_145818_172.log'
    [IO.File]::WriteAllText((Join-Path $base $legacy),'Razer USB upgrade v2.0 | old')
    [IO.File]::WriteAllText((Join-Path $base 'notes.log'),'keep')
    $null = New-UnitLog $Folder '0000000000000001'
    Check (Test-Path -LiteralPath (Join-Path $base "0000000000000001\$legacy")) 'Flat v2 logs migrate under their unit'
    foreach ($i in 2..5) { $null = New-UnitLog $Folder ('{0:X16}' -f $i) }
    $null = New-UnitLog $Folder '0000000000000001' -Updates
    $null = New-UnitLog $Folder '0000000000000006'
    Check (@(Get-ChildItem -LiteralPath $base -Directory).Count -eq 5) 'Five most recently used log folders retained'
    Check (!(Test-Path -LiteralPath "$base\0000000000000002") -and (Test-Path -LiteralPath "$base\0000000000000001")) 'Revisiting a device refreshes its position'
    [IO.File]::WriteAllText("$base\0000000000000003\service.txt",'keep')
    $null = New-UnitLog $Folder '0000000000000007'
    Check ((Test-Path -LiteralPath "$base\0000000000000003\service.txt") -and
        (Test-Path -LiteralPath "$base\notes.log") -and @(Get-ChildItem -LiteralPath "$base\0000000000000003" -Filter '*.log').Count -eq 0) 'Only toolkit logs expire, unrelated files survive'
}

Write-Host '  SIMULATION   All workflow actions below use test data.' -ForegroundColor Cyan
Check ($null -eq (ConvertTo-SetupPercent $null)) 'No fake percentage when telemetry is missing'
Check ((ConvertTo-SetupPercent ([byte[]](40,0,0,0))) -eq 40) 'Binary Setup progress'
Check ((ConvertTo-SetupPercent ([byte[]](0))) -eq 0) 'Zero progress'
Check ((ConvertTo-SetupPercent 100) -eq 100) 'DWORD progress'
Check ($null -eq (ConvertTo-SetupPercent 101)) 'Invalid reading ignored'
Check ((Format-Meter 8 ([TimeSpan]::FromSeconds(80)) 'Test' $null) -match 'LIVE.*00:01:20') 'Indeterminate meter and elapsed time'
Check ((Format-Meter 8 ([TimeSpan]::Zero) 'Test' 50) -match '#{14}\.{14}.*50%') 'Progress meter matches the Windows reading'
Check ((Invoke-BenchProcess "$env:SystemRoot\System32\cmd.exe" '/d /c exit 42' 'Test exit') -eq 42) 'Real process runner preserves nonzero exit code'

$base = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$directory = Join-Path $base ('Razer workflow test ' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($directory)
try {
    Test-Fixture $directory
    Test-LogRotation (Join-Path $directory 'rotation')
} finally {
    $full = [IO.Path]::GetFullPath($directory)
    if ([IO.Path]::GetDirectoryName($full) -eq $base.TrimEnd('\') -and
        [IO.Path]::GetFileName($full) -match '^Razer workflow test [0-9a-f]{32}$') {
        Remove-Item -LiteralPath $full -Recurse -Force
    }
}
Write-Host "  $script:Passed checks passed. No Windows deployment actions performed." -ForegroundColor Cyan
