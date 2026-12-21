# Fixed prerequisites for this x64 servicing branch. The monthly inventory
# never replaces them. Each lives alone, away from DISM's checkpoint search.
function Get-PlatformPackage {
    param([ValidateSet('Enablement','Stack')][string]$Kind)
    if ($Kind -eq 'Enablement') {
        return [pscustomobject]@{
            KB='KB5121794'; File='Windows11.0-KB5121794-x64.msu'; SizeBytes=177535
            SHA256='BF43EB13B7EBDE920C2201473BFD5C531B45E0F46ACD8E0843F27F9744FB4B43'
        }
    }
    return [pscustomobject]@{
        KB='KB5135565'; File='SSU-26100.10248-x64.cab'; SizeBytes=21172017
        SHA256='860931640DD08438EF4BFFDBC4AD43EF99975BD172701A78BD09A03F7E8105FC'
    }
}

function Test-PlatformFile {
    param([ValidateSet('Enablement','Stack')][string]$Kind,[string]$Root=$PSScriptRoot)
    $package = Get-PlatformPackage $Kind
    $base = Join-Path $Root 'Platform'
    $folder = Join-Path $base $Kind
    $path = Join-Path $folder $package.File
    foreach ($item in $Root,$base,$folder,$path) { Assert-KitPath $item }
    $files = @(Get-ChildItem -LiteralPath $folder -Force -ErrorAction Stop)
    if ($files.Count -ne 1 -or $files[0].Name -ne $package.File -or $files[0].PSIsContainer -or
        $files[0].Length -ne $package.SizeBytes -or
        (Get-VerifiedFileHash $path "Check $($package.KB)") -ne $package.SHA256) {
        throw "Missing, extra or damaged files in Platform\$Kind. Restore this folder from the master."
    }
    Write-UpdateLog "Verified pinned Microsoft package $($package.KB) / $($package.File)"
    return $path
}

function Get-UpdateOs {
    $v = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    [pscustomobject]@{
        Build=[int]$v.CurrentBuildNumber; Revision=[int]$v.UBR; Architecture=$env:PROCESSOR_ARCHITECTURE
        Release=[string]$v.DisplayVersion; Edition=[string]$v.EditionID; Type=[string]$v.InstallationType
    }
}

function Test-UpdateNetwork {
    try { return [Net.NetworkInformation.NetworkInterface]::GetIsNetworkAvailable() }
    catch { return $false }
}

function Test-RestartNeeded {
    return ((Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
        (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'))
}

function Test-UpdateBusy {
    if (Get-Process -Name SetupHost,SetupPrep,SetupPlatform,SetupCore,Sysprep,cleanmgr,dism,wusa -ErrorAction SilentlyContinue) { return $true }
    # WUA also services machines without a visible DISM or WUSA process.
    # IsBusy is a point-in-time guard. It cannot reserve the installer.
    try {
        $session = New-Object -ComObject Microsoft.Update.Session -ErrorAction Stop
        return [bool]$session.CreateUpdateInstaller().IsBusy
    } catch {
        Write-UpdateLog 'Windows Update activity unavailable. Keep the bench offline for local servicing.'
        return $false
    }
}

function Assert-UpdateIdle {
    if (Test-UpdateBusy) {
        throw 'Setup, Sysprep, cleanup or Windows Update is active. Let it finish and reopen the launcher.'
    }
    if (Test-RestartNeeded) {
        throw 'Finish the pending restart first. Return to the welcome screen and reopen the launcher.'
    }
}

function Get-InstalledPackageVersion {
    param([ValidateSet('Stack','DotNet')][string]$Kind)
    # CBS records the full servicing package version, even for .NET rollups
    # omitted from Win32_QuickFixEngineering. Only installed packages count.
    $pattern = if ($Kind -eq 'Stack') {
        '^Package_for_ServicingStack_\d+~31bf3856ad364e35~amd64~~(26100\.\d+\.\d+\.\d+)$'
    } else {
        '^Package_for_DotNetRollup_481~31bf3856ad364e35~amd64~~(10\.0\.\d+\.\d+)$'
    }
    $packages = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\Packages')
    if (!$packages) { throw 'Cannot read the installed Windows packages. Use the online check.' }
    $latest = [version]'0.0.0.0'
    try {
        foreach ($name in $packages.GetSubKeyNames()) {
            if ($name -notmatch $pattern) { continue }
            $version = [version]$Matches[1]
            if ($version -le $latest) { continue }
            $entry = $packages.OpenSubKey($name)
            if (!$entry) { continue }
            try {
                if ($entry.GetValue('CurrentState') -eq 112) { $latest = $version }
            } finally { $entry.Dispose() }
        }
    } finally { $packages.Dispose() }
    return $latest
}

function Install-CachedPackage {
    param([Parameter(Mandatory)][string[]]$File)
    # List the targets, never whole folders. DISM resolves each Windows
    # target's own adjacent checkpoints. Do not use /IgnoreCheck.
    $paths = foreach ($path in $File) {
        if (!$path -or $path -match '["\r\n]' -or ![IO.Path]::IsPathRooted($path) -or
            [IO.Path]::GetExtension($path) -notin '.msu','.cab') { throw 'Invalid servicing path.' }
        '/PackagePath:"{0}"' -f $path
    }
    $arguments = '/Online /English /Add-Package ' + ($paths -join ' ') + ' /NoRestart'
    return Invoke-ServicingProcess "$env:SystemRoot\System32\dism.exe" $arguments
}

function Get-ServicingFailure {
    param([int]$Code)
    $hex = '0x{0:X8}' -f $Code
    $what = switch ($hex) {
        '0x800F081E' { 'This update is not applicable. Recheck the build, then use the online scan.' }
        '0x800F081F' { 'Required source files are missing. Try the online scan. Do not force this update.' }
        '0x800F0823' { 'The servicing stack is too old. Use the online scan for prerequisites.' }
        '0x800F082F' { 'A restart is needed before servicing can continue.' }
        '0x80070070' { 'Free more space on the Windows drive and retry.' }
        '0x800F0902' { 'Windows servicing is busy. Wait and reopen the launcher.' }
        default { 'Keep the log. Check Windows\Logs\DISM and Windows\Logs\CBS before retrying.' }
    }
    return "Windows installation failed ($hex). $what"
}
