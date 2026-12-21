function Test-NewRelease {
    param($Offer, $Current)
    if (!$Offer -or $Offer.Build -ne $Current.Build -or $Offer.KB -notmatch '^KB[0-9]{7}$') {
        throw 'Microsoft did not return a matching package. Keep the current USB set.'
    }
    switch ($Offer.Kind) {
        'Windows' {
            return ($Offer.KB -ne $Current.Cumulative.KB -and [int]$Offer.Revision -gt [int]$Current.Cumulative.Revision)
        }
        'DotNet' {
            # Framework packages do not advance the OS revision. An edit to
            # an older month's Catalog row should never replace a newer one.
            $savedMonth = if ($Current.DotNet.Month) { $Current.DotNet.Month } else { $Current.DotNet.Date.Substring(0,7) }
            return ($Offer.KB -ne $Current.DotNet.KB -and ($Offer.Month -gt $savedMonth -or
                ($Offer.Month -eq $savedMonth -and $Offer.Date -gt $Current.DotNet.Date)))
        }
        default { throw 'Unexpected Microsoft update category.' }
    }
}

function Get-LiveReleases {
    param([int]$TimeoutSec = 20, [string]$Source = "$PSScriptRoot\Catalog.ps1")
    # Read both listings concurrently. Enforce a wall-clock budget at OOBE,
    # even when DNS or automatic proxy discovery ignores a request timeout.
    $tasks = @()
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $meter = New-UpdateMeter 'Checking online'
    try {
        foreach ($kind in 'Windows','DotNet') {
            $worker = [PowerShell]::Create()
            $null = $worker.AddScript({
                param($Source,$Kind,$Limit)
                $ErrorActionPreference = 'Stop'
                . $Source
                Get-CatalogCandidate -Kind $Kind -TimeoutSec $Limit
            }).AddArgument($Source).AddArgument($kind).AddArgument($TimeoutSec)
            $tasks += [pscustomobject]@{ Worker=$worker; Result=$worker.BeginInvoke(); Kind=$kind }
        }
        foreach ($task in $tasks) {
            while (!$task.Result.IsCompleted) {
                if ($clock.Elapsed.TotalSeconds -ge $TimeoutSec) { throw 'Microsoft Catalog did not respond in time.' }
                if ($clock.ElapsedMilliseconds -ge 500) { Show-UpdateMeter $meter }
                $null = $task.Result.AsyncWaitHandle.WaitOne(100)
            }
            $offers = @($task.Worker.EndInvoke($task.Result))
            if ($offers.Count -ne 1 -or $offers[0].Kind -ne $task.Kind) {
                throw "No matching $($task.Kind) release was found. Check the Catalog or try later."
            }
            $offers[0]
        }
    } finally {
        foreach ($task in $tasks) {
            if ($task.Result.IsCompleted) { $task.Worker.Dispose() }
            else { $null = $task.Worker.BeginStop($null,$null) }
        }
        if ($meter.Shown) { Close-UpdateMeter $meter } else { $meter.Timer.Stop() }
    }
}

function New-ReleaseReport {
    param($Current, $Offers)
    $updates = @($Offers | Where-Object { Test-NewRelease $_ $Current })
    $windows = $Offers | Where-Object Kind -eq 'Windows' | Select-Object -First 1
    return [pscustomobject]@{
        CheckedUtc=[DateTime]::UtcNow.Ticks
        CheckedDay=[DateTime]::Now.ToString('yyyy-MM-dd',[cultureinfo]::InvariantCulture)
        Prompted=$false
        Windows=$Current.Cumulative.KB; Framework=$Current.DotNet.KB
        Security=$windows.Security
        Changes=$updates
    }
}

function Read-RecentCheck {
    param([string]$Path,$Current)
    if (![IO.File]::Exists($Path)) { return }
    try {
        Assert-KitPath $Path
        if ([IO.FileInfo]::new($Path).Length -gt 64KB) { return }
        $report = [IO.File]::ReadAllText($Path) | ConvertFrom-Json -ErrorAction Stop
        $age = [DateTime]::UtcNow.Ticks - [long]$report.CheckedUtc
        if ($age -lt 0 -or $age -ge [TimeSpan]::FromHours(26).Ticks -or
            $report.CheckedDay -ne [datetime]::Now.ToString('yyyy-MM-dd',[cultureinfo]::InvariantCulture) -or
            $report.Prompted -isnot [bool] -or $report.Changes -isnot [array] -or
            $report.Windows -ne $Current.Cumulative.KB -or $report.Framework -ne $Current.DotNet.KB) { return }
        foreach ($change in $report.Changes) {
            if (!(Test-NewRelease $change $Current) -or $change.Date -notmatch '^\d{4}-\d\d-\d\d$' -or
                $change.Kind -notin 'Windows','DotNet' -or [long]$change.SizeBytes -le 0) { return }
        }
        return $report
    } catch { return }
}

function Save-ReleaseReport {
    param([string]$Path,$Report)
    try {
        Assert-KitPath $Path
        [IO.File]::WriteAllText($Path,($Report | ConvertTo-Json -Depth 5))
    } catch { Write-UpdateLog "Could not save the daily check. $($_.Exception.Message)" }
}

function Get-ReleaseReport {
    param($Current,[string]$Path,[switch]$Quick)
    if ($Quick) {
        $snapshot = Read-RecentCheck $Path $Current
        if ($snapshot) {
            Write-UpdateLog 'Using daily status. Downloads always use fresh Catalog data.'
            return $snapshot
        }
    }
    $budget = if ($Quick) { 6 } else { 20 }
    $offers = @(Get-LiveReleases -TimeoutSec $budget)
    $report = New-ReleaseReport $Current $offers
    Write-UpdateLog "Catalog Windows $($offers[0].KB), .NET $($offers[1].KB). New packages: $($report.Changes.Count)."
    if ($report.Security) { Write-UpdateLog "Latest Windows security row $($report.Security.KB) / 26300.$($report.Security.Revision)." }
    Save-ReleaseReport $Path $report
    return $report
}
