# Temporary desktop handoff for the ISO path only. Windows consumes RunOnce.
# The local bootstrap contains the expected SID and hashes, never credentials.
function Get-BenchCodeHash {
    param([string]$Base)
    if ((Get-Item -LiteralPath $Base -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Redirected kit.' }
    $list = [Collections.Generic.List[string]]::new()
    foreach ($folder in 'ENGINE','POST_UPDATES','MAINTENANCE') {
        $dir = Join-Path $Base $folder
        if ((Get-Item -LiteralPath $dir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Redirected kit.' }
        foreach ($file in Get-ChildItem -LiteralPath $dir -File -Force -Filter '*.ps1' | Sort-Object Name) {
            if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Redirected script.' }
            $list.Add(('{0}/{1}={2}' -f $folder,$file.Name,(Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash))
        }
    }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($list -join '|')))).Replace('-','') }
    finally { $sha.Dispose() }
}

function Find-BenchKit {
    param($Relative,$Unit,$Stamp,$Digest)
    $ready = $null
    foreach ($drive in [IO.DriveInfo]::GetDrives()) {
        if ($drive.DriveType -notin 'Removable','Fixed' -or !$drive.IsReady) { continue }
        try {
            $base = [IO.Path]::Combine($drive.Name,$Relative)
            $state = Join-Path $base ('STATE\{0}.json' -f $Unit)
            if (![IO.File]::Exists($state) -or [IO.File]::Exists($state + '.new')) { continue }
            if ((Get-FileHash -LiteralPath $state -Algorithm SHA256).Hash -ne $Stamp) { continue }
            if ((Get-BenchCodeHash $base) -ne $Digest) { continue }
            if ($ready) { return }
            $ready = $base
        } catch { continue }
    }
    return $ready
}

function Open-MatchedConsole {
    param($Sid,$Relative,$Unit,$Phase,$Stamp,$Digest,$Expires)
    $ErrorActionPreference = 'Stop'
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    if ($identity.User.Value -ne $Sid -or [datetime]::UtcNow.Ticks -gt [long]$Expires) { return }
    $expected = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) "RazerBench-$Unit.ps1"
    if ($PSCommandPath -ne $expected) { return }
    $admin = [Security.Principal.WindowsPrincipal]::new($identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $start = @{
        FilePath = "$PSHOME\powershell.exe"
        ArgumentList = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -InteractiveLaunch'
        WorkingDirectory = "$env:SystemRoot\System32"
    }
    # Return immediately to Windows so a waiting console cannot delay the shell.
    if (!$InteractiveLaunch) {
        Start-Process @start
        return
    }
    if ($ElevatedLaunch -and !$admin) { return }
    if ($admin) { Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction Stop }
    Write-Host '  ///  R A Z E R   /   Waiting for your desktop and the original USB...' -ForegroundColor Green
    Write-Host '  Finish personalization if prompted. This window will not approve any step.'
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    for ($attempt=0; $attempt -lt 300; $attempt++) {
        if ([datetime]::UtcNow.Ticks -gt [long]$Expires) { return }
        $shell = Get-Process explorer -ErrorAction SilentlyContinue | Where-Object SessionId -eq $session
        if ($shell) {
            $ready = Find-BenchKit $Relative $Unit $Stamp $Digest
            if ($ready) { break }
        }
        Start-Sleep -Seconds 2
    }
    if (!$ready) { return }
    if (!$admin) {
        Write-Host '  Approve the Windows PowerShell prompt to reopen the USB console.'
        $start.ArgumentList += ' -ElevatedLaunch'
        Start-Process @start -Verb RunAs
        return
    }
    $entry = Join-Path $ready 'ENGINE\Razer-4StepWorkflow.ps1'
    & $entry -ResumeUnit $Unit -ResumePhase $Phase
    $null = Read-Host '  Press Enter to close this reminder'
}

function Get-BenchReminder {
    param([string]$Unit)
    if ($Unit -cnotmatch '^[0-9A-F]{16}\z') { throw 'Invalid unit key.' }
    $parent = [Environment]::GetFolderPath('ProgramFiles')
    if ($parent -notmatch '^[A-Za-z]:\\' -or (Get-Item -LiteralPath $parent -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'Cannot confirm a protected Program Files directory.'
    }
    $file = Join-Path $parent "RazerBench-$Unit.ps1"
    $line = '"{0}\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "{1}"' -f $PSHOME,$file
    if ($line.Length -gt 260) { throw 'Sign-in command too long.' }
    return [pscustomobject]@{
        Key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
        Name = "RazerBench-$Unit"
        Header = "# Razer USB bench console for $Unit"
        File = $file
        Command = $line
    }
}

function New-ResumeText {
    param($Reminder,$Sid,$Base,$Unit,[ValidateSet('Desktop','Audit')]$Phase,$Stamp,$Expires)
    if ($Base -notmatch '^[A-Za-z]:\\' -or $Base -match '[%"\r\n]' -or
        $Unit -cnotmatch '^[0-9A-F]{16}\z' -or $Sid -notmatch '^S-1-5-21-\d+-\d+-\d+-\d+\z' -or
        $Stamp -notmatch '^[0-9A-F]{64}\z') { throw 'This path or account needs a manual launch.' }
    $digest = Get-BenchCodeHash $Base
    $values = @($Sid,$Base.Substring(3),$Unit,$Phase,$Stamp,$digest,$Expires) | ForEach-Object {
        "'" + ([string]$_).Replace("'","''") + "'"
    }
    $body = @(
        $Reminder.Header
        'param([switch]$InteractiveLaunch,[switch]$ElevatedLaunch)'
        foreach ($fn in 'Get-BenchCodeHash','Find-BenchKit','Open-MatchedConsole') {
            'function ' + $fn + ' {' + (Get-Command $fn -CommandType Function).Definition + '}'
        }
        'Open-MatchedConsole ' + ($values -join ' ')
    )
    return $body -join [Environment]::NewLine
}

function Clear-BenchResume {
    param([string]$Unit)
    $r = Get-BenchReminder $Unit
    $current = (Get-ItemProperty -LiteralPath $r.Key -Name $r.Name -ErrorAction SilentlyContinue).($r.Name)
    if ($null -ne $current -and $current -cne $r.Command) {
        throw 'Another sign-in command uses this name. Left it in place.'
    }
    $exists = Test-Path -LiteralPath $r.File
    if ($exists -and (((Get-Item -LiteralPath $r.File -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        (Get-Content -LiteralPath $r.File -TotalCount 1) -cne $r.Header)) {
        throw 'Unrecognized reminder file. Left it in place.'
    }
    if ($null -ne $current) { Remove-ItemProperty -LiteralPath $r.Key -Name $r.Name -ErrorAction Stop }
    if ($exists) { Remove-Item -LiteralPath $r.File -Force -ErrorAction Stop }
}

function Register-BenchReminder {
    param($Reminder,[string]$Text)
    # The only local copy lives directly in native Program Files. CreateNew
    # prevents overwriting a pre-existing file, including a redirected path.
    [byte[]]$bytes = [Text.Encoding]::UTF8.GetPreamble() + [Text.Encoding]::UTF8.GetBytes($Text)
    $stream = [IO.File]::Open($Reminder.File, 'CreateNew', 'Write', 'None')
    try {
        try {
            $stream.Write($bytes,0,$bytes.Length)
            $stream.Flush($true)
        } finally { $stream.Dispose() }
        $null = New-ItemProperty -LiteralPath $Reminder.Key -Name $Reminder.Name -PropertyType String -Value $Reminder.Command -ErrorAction Stop
    } catch {
        Remove-Item -LiteralPath $Reminder.File -ErrorAction SilentlyContinue
        throw
    }
}

function Request-BenchResume {
    param($Context,$State,[string]$Stamp)
    if ($script:Manual -or $script:Stage -or $State.Phase -notin 'Desktop','Audit') { return }
    $sid = if ($State.Phase -eq 'Audit') { $Context.AdminSid } else { $Context.TempSid }
    if (!$sid) { Write-Note 'Launch RUN_WORKFLOW.cmd manually on the next screen.' Yellow; return }
    try {
        if (!$Stamp) { $Stamp = (Get-FileHash -LiteralPath $script:StatePath -Algorithm SHA256).Hash }
        $r = Get-BenchReminder $Context.Unit
        $text = New-ResumeText $r $sid $script:Root $Context.Unit $State.Phase $Stamp ([datetime]::UtcNow.AddHours(8).Ticks)
        Clear-BenchResume $Context.Unit
        Register-BenchReminder $r $text
        if ($State.Phase -eq 'Audit') {
            Write-Note 'Audit desktop may reopen the console. If absent, run RUN_WORKFLOW.cmd as administrator.' Green
        } else {
            Write-Note 'After personalization, open RUN_WORKFLOW.cmd as administrator unless step 2 is already open.' Yellow
        }
    } catch {
        Write-Trace "Automatic console unavailable. $($_.Exception.Message)"
        Write-Note 'Open RUN_WORKFLOW.cmd manually at the next screen.' Yellow
    }
}
