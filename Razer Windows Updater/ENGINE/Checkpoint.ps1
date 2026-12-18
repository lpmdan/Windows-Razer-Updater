# Keep one record per installation on the USB. A new F9 image normally has a
# new local machine SID. The UUID also distinguishes cloned VM installations.
function Read-Checkpoint {
    param($Context)
    $script:StatePath = Join-Path $script:Root ("STATE\{0}.json" -f $Context.Unit)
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
    $phases = 'SetupRunning','SetupFailed','Desktop','Audit','SysprepFailed','Oobe','Complete'
    if ($state -isnot [pscustomobject] -or $state.Schema -ne 2 -or $state.Unit -cne $Context.Unit -or
        $state.Phase -isnot [string] -or $state.Phase -cnotin $phases -or $state.Removed -isnot [bool] -or
        $state.Boot -isnot [long] -or $state.Boot -le 0 -or $state.OldSid -isnot [string] -or
        $state.ProfileName -isnot [string] -or ($state.ProfileName -and $state.ProfileName -notmatch '^defaultuser0(\.[a-z0-9_-]+)*\z') -or
        ($state.Preset -isnot [int] -and $state.Preset -isnot [long]) -or
        ($state.Preset -and ($state.Phase -ne 'Oobe' -or $state.Preset -lt 1001 -or $state.Preset -gt 9999))) {
        throw 'Invalid or mismatched checkpoint. Preserve the STATE file for review.'
    }
    if ($state.Phase -in 'Audit','Oobe','Complete','SysprepFailed') {
        $prefix = [regex]::Escape(($Context.AdminSid -replace '-500$',''))
        if ($state.OldSid -notmatch "^$prefix-[1-9][0-9]{3,}$") { throw 'Invalid old account SID in checkpoint.' }
    }
    if ($state.Phase -ne 'SysprepFailed' -and $state.Removed -ne ($state.Phase -in 'Oobe','Complete')) {
        throw 'Account removal and checkpoint disagree. Stop for review.'
    }
}

function Save-Checkpoint {
    param($State, [string]$Phase, $Context)
    # Updating details within the current checkpoint must not require a reboot.
    if ($State.Phase -ne $Phase) { $State.Boot = $Context.Boot }
    if ($Phase -ne 'Audit') { $State.PSObject.Properties.Remove('StartedInAudit') }
    $State.Phase = $Phase
    $State.Updated = [datetime]::UtcNow.ToString('o')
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
