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

function Install-CachedPackage {
    param([string]$File)
    # Pass only the target. DISM resolves the adjacent checkpoint when needed.
    $arguments = '/Online /English /Add-Package /PackagePath:"{0}" /NoRestart' -f $File
    return Invoke-ServicingProcess "$env:SystemRoot\System32\dism.exe" $arguments
}

function Invoke-CachedUpdates {
    param($Os, [switch]$DotNet)
    $inventory = Get-KitInventory $PSScriptRoot
    if ($Os.Build -ne $inventory.Build -or $Os.Architecture -ne 'AMD64') {
        Write-UpdateMessage 'These USB updates do not apply to this Windows build. Choose 2 for an online check.' Yellow
        return
    }
    Assert-UpdateIdle
    $installed = $false
    if ($DotNet) {
        $installed = [bool](Get-CimInstance -ClassName Win32_QuickFixEngineering -Filter "HotFixID='$($inventory.DotNet.KB)'" -ErrorAction SilentlyContinue)
    }
    $choice = Get-CachedOptions $Os.Build $Os.Revision $Os.Architecture $installed $inventory |
        Where-Object { ($_.Folder -eq 'DotNet') -eq $DotNet.IsPresent } | Select-Object -First 1
    if (!$choice) {
        Write-UpdateMessage 'No newer fix in this USB set. Reopen POST_UPDATES.cmd and choose 2 to check online.' Green
        return
    }

    $next = 'Run POST_UPDATES.cmd and choose 2 to check online.'
    switch ($choice.Folder) {
        'Baseline' {
            Write-UpdateMessage 'WINDOWS   Step 1 of 2   /   Prepare this version of Windows' Green
            Write-UpdateMessage 'This preparation package brings Windows up to the required starting point.'
            Write-UpdateMessage 'After this step, restart and choose 1 again. The tool will pick step 2.' Cyan
            $next = 'Run POST_UPDATES.cmd and choose 1 again.'
        }
        'Cumulative' {
            Write-UpdateMessage 'WINDOWS   Step 2 of 2   /   Install the main Windows fixes' Green
            Write-UpdateMessage 'After this step, check online for any newer fixes.'
        }
        'DotNet' {
            Write-UpdateMessage 'APPS   /   Update .NET Framework from this USB' Green
            Write-UpdateMessage 'This fixes a Windows component used by some apps. It does not change the Windows build.'
        }
    }
    Write-UpdateLog "Selected $($choice.KB) / $($choice.Folder) on $($Os.Build).$($Os.Revision)"
    if (!(Confirm-UpdateInstall $choice.Label)) {
        Write-UpdateMessage 'Cancelled. No installation started.'
        return
    }
    Assert-UpdateIdle
    Write-UpdateMessage 'Checking the files on the USB. Keep power and USB connected.'
    $path = Test-PackageSet $PSScriptRoot $choice.Folder
    Assert-UpdateIdle
    Write-UpdateMessage 'Installing. The percentage is for the current task and can pause or start over.' Cyan
    Write-UpdateLog "Starting DISM for $($choice.KB)"
    $code = Install-CachedPackage $path
    Write-UpdateLog ('{0} DISM exit 0x{1:X8}' -f $choice.KB,$code)
    switch ($code) {
        0 {
            $now = Get-UpdateOs
            Write-UpdateLog "After install $($now.Build).$($now.Revision)"
            if ((Test-RestartNeeded) -or ($choice.Target -and $now.Revision -lt $choice.Target)) {
                Show-RestartInstructions $next
            } else {
                Write-UpdateMessage "Windows finished installing. $next" Green
            }
        }
        3010 { Show-RestartInstructions $next }
        0x800F081E { throw 'Windows says this fix is not applicable. Choose 2 to check online.' }
        0x800F081F { throw 'Windows could not find required source files (0x800F081F). Save the USB log and try option 2. Do not force this update.' }
        default {
            $hex = '0x{0:X8}' -f $code
            Write-UpdateLog "See $env:SystemRoot\Logs\DISM\dism.log and $env:SystemRoot\Logs\CBS\CBS.log"
            throw "Windows installation failed ($hex). Keep the USB log for your lead technician."
        }
    }
}
