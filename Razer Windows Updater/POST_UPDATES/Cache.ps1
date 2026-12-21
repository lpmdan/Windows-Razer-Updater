. "$PSScriptRoot\Inventory.ps1"

function Get-CachedOptions {
    param([int]$Build, [int]$Revision, [string]$Architecture, [bool]$HasDotNet, $Inventory)
    if (!$Inventory) { $Inventory = Get-KitInventory $PSScriptRoot }
    if ($Architecture -ne 'AMD64' -or $Build -ne $Inventory.Build) { return }
    if ($Revision -lt $Inventory.Baseline.Revision) {
        [pscustomobject]@{ KB=$Inventory.Baseline.KB; Folder='Baseline'; Label='Windows preparation update'; Target=$Inventory.Baseline.Revision }
    } elseif ($Revision -lt $Inventory.Cumulative.Revision) {
        [pscustomobject]@{ KB=$Inventory.Cumulative.KB; Folder='Cumulative'; Label='Main Windows update'; Target=$Inventory.Cumulative.Revision }
    }
    if (!$HasDotNet) {
        [pscustomobject]@{ KB=$Inventory.DotNet.KB; Folder='DotNet'; Label='App fixes for .NET Framework'; Target=$null }
    }
}

function Get-DotNetTargetVersion {
    param([string]$Path)
    # Called only after checking the entire package against its Catalog hash.
    # Read the actual identity so a newer rollup also satisfies this target.
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('RazerNet-' + [guid]::NewGuid().ToString('N'))
    $files = @()
    $null = [IO.Directory]::CreateDirectory($dir)
    try {
        $null = & "$env:SystemRoot\System32\expand.exe" '-F:*.xml' $Path $dir
        $files = @(Get-ChildItem -LiteralPath $dir -File -Filter '*.xml')
        if ($LASTEXITCODE -or $files.Count -ne 1) { throw 'Cannot identify the .NET package. Use the online check.' }
        $xml = [xml]::new()
        $xml.XmlResolver = $null
        $xml.Load($files[0].FullName)
        $identity = $xml.unattend.servicing.package.assemblyIdentity
        if (@($identity).Count -ne 1 -or $identity.name -ne 'Package_for_DotNetRollup_481' -or
            $identity.processorArchitecture -ne 'amd64' -or $identity.publicKeyToken -ne '31bf3856ad364e35' -or
            $identity.version -notmatch '^10\.0\.\d+\.\d+$') { throw 'Unexpected .NET identity. Use the online check.' }
        return [version]$identity.version
    } finally {
        foreach ($file in $files) { Remove-Item -LiteralPath $file.FullName -Force -ErrorAction SilentlyContinue }
        [IO.Directory]::Delete($dir,$false)
    }
}

function Test-MonthlyPlatform {
    param($Os,$Inventory)
    return ($Os.Type -eq 'Client' -and $Os.Architecture -eq 'AMD64' -and
        $Os.Release -eq '26H2' -and $Os.Build -eq 26300 -and $Os.Build -eq $Inventory.Build)
}

function Get-WindowsTarget {
    param($Os,$Inventory)
    if (!(Test-MonthlyPlatform $Os $Inventory)) { return }
    Get-CachedOptions $Os.Build $Os.Revision $Os.Architecture $true $Inventory
}

function Invoke-UsbBatch {
    param([string[]]$Paths,[string[]]$Labels,[string[]]$Kinds,[string[]]$Targets)
    Assert-UpdateIdle
    $banner = $Labels -join ' + '
    Write-UpdateMessage "Installing $banner" Green
    Write-UpdateMessage '100% unpacked is only one phase. Wait for the DISM result, even during long pauses.' Cyan
    for ($i=0; $i -lt $Labels.Count; $i++) {
        Save-UpdateAttempt "USB/$($Labels[$i])" $Labels[$i] Started $Kinds[$i] $Targets[$i]
    }
    $code = Install-CachedPackage -File $Paths
    Write-UpdateLog ('{0}   DISM exit 0x{1:X8}' -f $banner,$code)
    $result = if ($code -eq 3010) { 'Restart' } elseif ($code -eq 0) { 'Accepted' } else { 'Failed' }
    for ($i=0; $i -lt $Labels.Count; $i++) {
        Save-UpdateAttempt "USB/$($Labels[$i])" $Labels[$i] $result $Kinds[$i] $Targets[$i]
    }
    if ($code -notin 0,3010) {
        if ($code -eq 0x800F082F) { $script:Run.Reboot = $true }
        Write-UpdateLog "Review $env:SystemRoot\Logs\DISM\dism.log and $env:SystemRoot\Logs\CBS\CBS.log"
        throw (Get-ServicingFailure $code)
    }
    $script:Run.Work = $true
    $script:Run.FullScan = $false
    if ($code -eq 3010 -or (Test-RestartNeeded)) { $script:Run.Reboot = $true }
}

function Invoke-CachedUpdates {
    param($Os,[switch]$DotNet,$Inventory,[switch]$Recovery)
    if (!$Inventory) { $Inventory = Get-KitInventory $PSScriptRoot }
    if (!(Test-MonthlyPlatform $Os $Inventory)) {
        Write-UpdateMessage 'Use RUN_WORKFLOW.cmd for the 26H2 upgrade, or choose 2 for online fixes.' Yellow
        return
    }
    Assert-UpdateIdle
    $paths = @()
    $labels = @()
    $kinds = @()
    $targets = @()
    $stack = $null
    $netTarget = $null
    $win = if (!$DotNet) { Get-WindowsTarget $Os $Inventory }
    if (!$DotNet -and !$win) {
        $cu = $Inventory.Cumulative
        if ($Recovery -and $Os.Revision -eq $cu.Revision) {
            $win = [pscustomobject]@{ KB=$cu.KB; Folder='Cumulative'; Target=$cu.Revision }
        } else {
            Write-UpdateMessage "$($cu.KB) target or newer already installed. Skipping Windows." Green
            if ($Recovery) { Write-UpdateMessage 'This laptop has a newer build. Downgrades are blocked.' Yellow; return }
        }
    }
    if ($win) {
        if ($win.Folder -eq 'Baseline') {
            Write-UpdateMessage "FIRST   $($win.KB) is required. After restart, continue with $($Inventory.Cumulative.KB)." Cyan
        } else {
            Write-UpdateMessage "Baseline $($Inventory.Baseline.KB) or newer confirmed. NEXT   $($win.KB)." Green
        }
        if ($win.KB -eq 'KB5143899') {
            Write-UpdateMessage 'KB5143899 includes the KB5143579 security fixes. Verify build 26300.10253 or newer after restart.' Cyan
        }
        if (!(Confirm-UsbRetry $win.KB -Reapply:($Os.Revision -eq $win.Target) -Recovery:$Recovery)) {
            Write-UpdateMessage 'Windows retry declined. No USB packages started.' Yellow
            return
        }
        try {
            # Newer releases require the September baseline and an installed
            # October-or-later servicing stack before the main package.
            if ($win.Folder -eq 'Cumulative' -and (Get-InstalledPackageVersion Stack) -lt [version]'26100.9971.0.0') {
                $stack = Test-PlatformFile Stack
            }
            $paths += Test-PackageSet $PSScriptRoot $win.Folder $Inventory
            $labels += $win.KB
            $kinds += 'Windows'
            $targets += [string]$win.Target
        } catch {
            Write-UpdateIssue "Windows USB check failed. $($_.Exception.Message)"
            $stack = $null
            $win = $null
        }
    }
    if (!$Recovery -or $DotNet) {
      try {
        $net = Test-PackageSet $PSScriptRoot 'DotNet' $Inventory
        $version = Get-DotNetTargetVersion $net
        $script:Run.CheckedNetVersion = $version
        $installed = Get-InstalledPackageVersion DotNet
        Write-UpdateLog ".NET 4.8.1 installed $installed / USB $version"
        if ($installed -lt $version -or ($Recovery -and $installed -eq $version)) {
            if (!(Confirm-UsbRetry $Inventory.DotNet.KB -Reapply:($installed -eq $version) -Recovery:$Recovery)) {
                Write-UpdateMessage '.NET retry declined. No USB packages started.' Yellow
                return
            }
            $netTarget = $version
            $paths += $net
            $labels += $Inventory.DotNet.KB
            $kinds += 'DotNet'
            $targets += [string]$version
        } else {
            $prior = Get-UpdateAttempt "USB/$($Inventory.DotNet.KB)"
            if ($prior -and !$prior.Kind) {
                Save-UpdateAttempt $prior.Key $Inventory.DotNet.KB Verified DotNet $version
            }
            Write-UpdateMessage "$($Inventory.DotNet.KB) target or newer confirmed (.NET $installed). Skipping .NET." Green
        }
      } catch { Write-UpdateIssue ".NET USB check failed. $($_.Exception.Message)" }
    }
    if (!$paths.Count) {
        if (!$script:Run.Failed) { Write-UpdateMessage 'No newer applicable fixes in this USB selection.' Green }
        return
    }
    $now = Get-UpdateOs
    if (!(Test-MonthlyPlatform $now $Inventory) -or $now.Revision -ne $Os.Revision) { throw 'Windows changed during checks. Reopen POST_UPDATES.cmd to recalculate.' }
    if ($stack) {
        if (!(Confirm-UsbRetry 'KB5135565')) { Write-UpdateMessage 'Stack retry declined. No USB packages started.' Yellow; return }
        Write-UpdateMessage 'Preparing the Windows servicing stack before the main update.' Cyan
        Invoke-UsbBatch @($stack) @('KB5135565') @('Stack') @('26100.10248.1.15')
        if ($script:Run.Reboot) { $script:Run.Stack = '26100.9971.0.0'; return }
        if ((Get-InstalledPackageVersion Stack) -lt [version]'26100.9971.0.0') {
            throw 'Windows has not registered the required servicing stack. Use the online scan.'
        }
        Sync-UsbHistory $now
    }
    $now = Get-UpdateOs
    if (!(Test-MonthlyPlatform $now $Inventory) -or $now.Revision -ne $Os.Revision -or
        ($netTarget -and (Get-InstalledPackageVersion DotNet) -ne $installed)) {
        throw 'Installed versions changed. Reopen POST_UPDATES.cmd before continuing.'
    }
    Invoke-UsbBatch $paths $labels $kinds $targets
    if ($win) { $script:Run.Revision = [int]$win.Target }
    if ($netTarget) { $script:Run.DotNet = [string]$netTarget }
    if (!$script:Run.Reboot) {
        if (($win -and (Get-UpdateOs).Revision -lt $win.Target) -or
            ($netTarget -and (Get-InstalledPackageVersion DotNet) -lt $netTarget)) {
            $script:Run.Reboot = $true
        } else {
            Sync-UsbHistory (Get-UpdateOs)
            Write-UpdateMessage 'USB target versions verified. Windows may retain an already installed package.' Green
        }
    }
}
