# Keep one record per installation on the USB. A new F9 image normally has a
# new local machine SID. The UUID also distinguishes cloned VM installations.
function Read-Checkpoint {
    param($Context)
    if ($Context.Unit -notmatch '^[0-9a-f]{16}\z') { throw 'Cannot identify this installation.' }
    $script:StatePath = Join-Path $script:Root ("STATE\{0}.json" -f $Context.Unit)
    foreach ($item in (Split-Path -Parent $script:StatePath),$script:StatePath) {
        if ((Test-Path -LiteralPath $item) -and ((Get-Item -LiteralPath $item -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Redirected STATE storage. Use a direct copy of the kit.'
        }
    }
    if (Test-Path -LiteralPath (Join-Path $script:Root 'workflow.json')) {
        throw 'Legacy workflow.json found. Finish the old job separately before using this kit on a fresh reset.'
    }
    if (Test-Path -LiteralPath ($script:StatePath + '.new')) {
        throw 'Interrupted USB checkpoint write. Preserve both files in STATE for review.'
    }
    if (!(Test-Path -LiteralPath $script:StatePath)) {
        return [pscustomobject]@{
            Schema = 2
            Unit = $Context.Unit
            Phase = 'Ready'
            Boot = 0
            OldSid = ''
            ProfileName = ''
            Removed = $false
            Preset = 0
            Updated = ''
        }
    }
    $state = Get-Content -LiteralPath $script:StatePath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    Assert-CheckpointData $state $Context
    return $state
}

function Assert-CheckpointData {
    param($State, $Context)
    $phases = 'SetupRunning','SetupFailed','Desktop','Audit','SysprepFailed','Oobe','Complete',
        'FeatureStack','FeaturePrep','FeatureSwitch','FeatureStopped','FeatureComplete'
    if ($state -isnot [pscustomobject] -or $state.Schema -isnot [int] -or $state.Schema -ne 2 -or
        $state.Unit -isnot [string] -or $state.Unit -cne $Context.Unit -or
        $state.Phase -isnot [string] -or $state.Phase -cnotin $phases -or $state.Removed -isnot [bool] -or
        $state.Boot -isnot [long] -or $state.Boot -le 0 -or $state.OldSid -isnot [string] -or
        $state.ProfileName -isnot [string] -or ($state.ProfileName -and $state.ProfileName -notmatch '^defaultuser0(\.[a-z0-9_-]+)*\z') -or
        ($state.Preset -isnot [int] -and $state.Preset -isnot [long]) -or
        ($state.Preset -and ($state.Phase -ne 'Oobe' -or $state.Preset -lt 1001 -or $state.Preset -gt 9999))) {
        throw 'Invalid or mismatched checkpoint. Preserve the STATE file for review.'
    }
    if ($State.PSObject.Properties['DesktopRestart'] -and
        ($State.Phase -ne 'Desktop' -or $State.DesktopRestart -isnot [bool] -or !$State.DesktopRestart)) {
        throw 'Invalid desktop restart checkpoint. Keep the STATE file for review.'
    }
    if ($state.Phase -like 'Feature*' -and (
        $state.SourceBuild -isnot [int] -or $state.SourceBuild -notin 26100,26200 -or
        $state.OldSid -or $state.ProfileName -or $state.Removed -or $state.Preset)) {
        throw 'Invalid feature update checkpoint. Do not run account or rollback cleanup.'
    }
    if ($state.Phase -in 'Audit','Oobe','Complete','SysprepFailed') {
        $prefix = [regex]::Escape(($Context.AdminSid -replace '-500$',''))
        if ($state.OldSid -notmatch "^$prefix-[1-9][0-9]{3,}\z") { throw 'Invalid old account SID in checkpoint.' }
    }
    if ($state.Phase -ne 'SysprepFailed' -and $state.Removed -ne ($state.Phase -in 'Oobe','Complete')) {
        throw 'Account removal and checkpoint disagree. Stop for review.'
    }
}

function Save-Checkpoint {
    param($State, [string]$Phase, $Context, [string]$Timestamp)
    # Updating details within the current checkpoint must not require a reboot.
    if ($State.Phase -ne $Phase) { $State.Boot = $Context.Boot }
    if ($Phase -ne 'Desktop') { $State.PSObject.Properties.Remove('DesktopRestart') }
    if ($Phase -ne 'Audit') { $State.PSObject.Properties.Remove('StartedInAudit') }
    $State.Phase = $Phase
    $State.Updated = if ($Timestamp) { $Timestamp } else { [datetime]::UtcNow.ToString('o') }
    Assert-CheckpointData $State $Context
    $temp = $script:StatePath + '.new'
    $bytes = [Text.Encoding]::UTF8.GetBytes(($State | ConvertTo-Json))
    # CreateNew keeps a partial write visible instead of silently restarting.
    $stream = [IO.File]::Open($temp, 'CreateNew', 'Write', 'None')
    try {
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
    } finally { $stream.Dispose() }
    Move-Item -LiteralPath $temp -Destination $script:StatePath -Force -ErrorAction Stop
    Write-Trace "Saved checkpoint: $Phase"
}

function Open-BenchLog {
    param($Context)
    $null = [IO.Directory]::CreateDirectory((Join-Path $script:Root 'STATE'))
    $script:LogPath = New-UnitLog $script:Root $Context.Unit
}
