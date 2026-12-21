# Append and flush BEFORE starting an installer. This survives retirement of
# the restart receipt and never supplies a path or permission to install.
$script:AttemptBook = $null

function Initialize-UpdateHistory {
    param($Context)
    $script:AttemptBook = $null
    if ($Context.Unit -notmatch '^[0-9a-f]{16}\z') { throw 'Unknown installation for update history.' }
    $dir = Join-Path $script:Root 'STATE'
    $path = Join-Path $dir ($Context.Unit + '.history.jsonl')
    Assert-KitPath $dir
    Assert-KitPath $path
    $latest = @{}
    $damaged = $false
    # Earlier kits only logged the batch at launch. Treat those entries as
    # warnings, never as proof. This also covers an interrupted older run.
    $logs = Join-Path $script:Root 'LOGS'
    $unitDir = Join-Path $logs $Context.Unit
    if ([IO.Directory]::Exists($unitDir)) {
        Assert-KitPath $logs
        Assert-KitPath $unitDir
        $files = Get-ChildItem -LiteralPath $unitDir -Filter "$($Context.Unit)_*_updates.log" -File |
            Sort-Object Name -Descending | Select-Object -First 8
        foreach ($file in $files) {
            if ($file.Length -gt 4MB -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
            foreach ($line in [IO.File]::ReadLines($file.FullName)) {
                if ($line -notmatch '^\[\d\d:\d\d:\d\d\] Installing (KB\d{7,8}(?: \+ KB\d{7,8})*)$') { continue }
                foreach ($kb in ($Matches[1] -split ' \+ ')) {
                    if (!$latest.ContainsKey("USB/$kb")) {
                        $latest["USB/$kb"] = [pscustomobject]@{ Key="USB/$kb"; Status='Started'; Label="$kb (log only)"
                            Utc=$file.LastWriteTimeUtc.ToString('yyyy-MM-ddTHH:mm:ssZ') }
                    }
                }
            }
        }
    }
    if ([IO.File]::Exists($path)) {
        foreach ($line in [IO.File]::ReadLines($path)) {
            if (!$line.Trim()) { continue }
            try {
                $row = $line | ConvertFrom-Json -ErrorAction Stop
                if ($row -isnot [pscustomobject] -or $row.Unit -cne $Context.Unit -or
                    $row.Key -isnot [string] -or $row.Key -notmatch '^(USB|WUA|Activation)/[^\x00-\x1f]{1,512}\z' -or
                    $row.Label -isnot [string] -or $row.Label -match '[\x00-\x1f]' -or
                    $row.Utc -notmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\z' -or
                    $row.Boot -isnot [long] -or $row.Status -notin 'Started','Failed','Restart','Verified','Accepted') {
                    throw 'Invalid history entry.'
                }
                $latest[$row.Key] = $row
            } catch { $damaged = $true }
        }
    }
    $script:AttemptBook = @{ Path=$path; Unit=$Context.Unit; Boot=$Context.Boot; Latest=$latest; Damaged=$damaged }
}

function Get-UpdateAttempt {
    param([string]$Key)
    if ($script:AttemptBook) { return $script:AttemptBook.Latest[$Key] }
}

function Save-UpdateAttempt {
    param([string]$Key,[string]$Label,
        [ValidateSet('Started','Failed','Restart','Verified','Accepted')][string]$Status,
        [string]$Kind='', [string]$Target='')
    $book = $script:AttemptBook
    if (!$book) { return }
    if ($Key -notmatch '^(USB|WUA|Activation)/[^\x00-\x1f]{1,512}\z') { throw 'Invalid update history key.' }
    $row = [pscustomobject]@{
        Unit=$book.Unit; Boot=$book.Boot; Utc=[datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        Key=$Key; Label=($Label -replace '[\x00-\x1f]',' '); Status=$Status; Kind=$Kind; Target=$Target
    }
    $dir = Split-Path -Parent $book.Path
    try {
        Assert-KitPath $dir
        Assert-KitPath $book.Path
        $null = [IO.Directory]::CreateDirectory($dir)
        # Start on a new line even after a power loss truncated the last one.
        $bytes = [Text.Encoding]::UTF8.GetBytes([Environment]::NewLine + ($row | ConvertTo-Json -Compress))
        $out = [IO.File]::Open($book.Path,'Append','Write','Read')
        try { $out.Write($bytes,0,$bytes.Length); $out.Flush($true) } finally { $out.Dispose() }
        $book.Latest[$Key] = $row
    } catch {
        if ($Status -eq 'Started') { throw "Cannot save the attempt before installation. Check the writable USB. $($_.Exception.Message)" }
        Write-Note "Could not record $Label result. Check the installed version and keep the log." Yellow
    }
}

function Show-UpdateHistory {
    $book = $script:AttemptBook
    if (!$book) { return }
    if ($book.Damaged) { Write-Note 'INCOMPLETE HISTORY   A record is damaged. Check the unit log before retrying.' Yellow }
    $names = @{ Started='ATTEMPTED, verify'; Failed='FAILED'; Restart='Restart requested, verify'
        Accepted='Installer succeeded, verify'; Verified='TARGET CONFIRMED' }
    $recent = @($book.Latest.Values | Sort-Object Utc -Descending)
    foreach ($item in @($recent | Where-Object Key -like 'USB/*' | Select-Object -First 5) +
            @($recent | Where-Object Key -like 'WUA/*' | Select-Object -First 3)) {
        $color = if ($item.Status -eq 'Verified') { 'Green' } elseif ($item.Status -eq 'Accepted') { 'Gray' } else { 'Yellow' }
        $label = $names[$item.Status]
        if ($item.Status -eq 'Restart' -and [math]::Abs($item.Boot - $book.Boot) -ge 5) { $label = 'Restart seen, verify target' }
        Write-Note "$label   $($item.Label)   $($item.Utc)" $color
    }
}

function Confirm-UsbRetry {
    param([string]$KB,[switch]$Reapply,[switch]$Recovery)
    $prior = Get-UpdateAttempt "USB/$KB"
    if (!$prior -and $script:AttemptBook) {
        $prior = $script:AttemptBook.Latest.Values | Where-Object {
            $_.Key -like 'WUA/*' -and $_.Label -match "\b$KB\b"
        } | Sort-Object Utc -Descending | Select-Object -First 1
    }
    if ($Reapply) {
        Write-Note "CONFIRMED INSTALLED   $KB target version is already present." Yellow
        Write-Note 'Windows may skip an installed package. No removal or forced downgrade.' Yellow
        return Read-KitYes "Are you sure you want to reinstall $KB and accept the terms?"
    }
    if ($prior) { Write-Note "PREVIOUS ATTEMPT   $KB   $($prior.Status)   $($prior.Utc)" Yellow }
    if ($prior -or $Recovery) {
        Write-Note 'The target is missing. Review the previous log and any restart first.' Yellow
        return Read-KitYes "Retry $KB on this laptop and accept the terms?"
    }
    return $true
}

function Sync-UsbHistory {
    param($Os,$Inventory)
    if (!$script:AttemptBook -or (Test-RestartNeeded)) { return }
    foreach ($item in @($script:AttemptBook.Latest.Values)) {
        if ($item.Key -notmatch '^USB/KB\d{7,8}\z' -or $item.Status -eq 'Verified') { continue }
        $kind = $item.Kind
        $target = $item.Target
        $kb = $item.Key.Substring(4)
        if (!$kind -and $Inventory) {
            if ($kb -eq 'KB5135565') { $kind='Stack'; $target='26100.10248.1.15' }
            foreach ($set in $Inventory.Baseline,$Inventory.Cumulative) {
                if ($kb -eq $set.KB) { $kind='Windows'; $target=$set.Revision }
            }
        }
        try {
          $met = switch ($kind) {
            'Windows' { $target -match '^\d{4,6}\z' -and $Os.Build -eq 26300 -and $Os.Revision -ge [int]$target }
            'Enablement' { $target -eq '26300' -and $Os.Build -eq 26300 -and $Os.Release -eq '26H2' }
            'Stack'   { $target -match '^26100\.\d+\.\d+\.\d+\z' -and (Get-InstalledPackageVersion Stack) -ge [version]$target }
            'DotNet'  { $target -match '^10\.0\.\d+\.\d+\z' -and (Get-InstalledPackageVersion DotNet) -ge [version]$target }
          }
        } catch {
            Write-Note "Could not verify $kb from installed versions. Check the unit log." Yellow
            continue
        }
        if ($met) {
            $label = if ($item.Status -eq 'Failed') { "$kb (previous attempt failed)" } else { $kb }
            Save-UpdateAttempt $item.Key $label Verified $kind $target
            Write-Note "VERIFIED   $label target or newer is installed." Green
        }
    }
}
