# The default check is read-only. System writes are opt-in on fresh hosted VMs.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$AppDir,
    [switch]$ExerciseInstall
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if (![Environment]::Is64BitProcess -or !$IsWindows) { throw 'Run in x64 PowerShell 7 on Windows.' }
$camera = Join-Path $PSScriptRoot '../../EasyLink-Drivers/windows/camera'
$package = Join-Path $PSScriptRoot '../dist/EasyLinkCameraSetup.exe'
$component = Join-Path $AppDir 'EasyLinkCameraSetup.exe'
$programs = [Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFiles)
$destination = Join-Path $programs 'EasyLink\Camera'
$uninstaller = Join-Path $destination 'unins000.exe'
$clsid = 'HKLM:\SOFTWARE\Classes\CLSID\{EDB2BB1A-6B42-4EAB-9F85-2A89C8B2E38F}'
$server = "$clsid\InprocServer32"
$record = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\EasyLinkLabs.EasyLinkCamera_is1'
$dllName = 'EasyLinkCameraSource.dll'
$controlName = 'EasyLinkCameraControl.exe'
$dll = Join-Path $destination $dllName

function Assert-SameFile([string]$Expected, [string]$Actual) {
    if ((Get-FileHash -LiteralPath $Expected).Hash -ne (Get-FileHash -LiteralPath $Actual).Hash) {
        throw "File mismatch at $Actual"
    }
}

function Assert-NoComponent {
    foreach ($path in $destination, $clsid, $record) {
        if (Test-Path -LiteralPath $path) { throw "Unexpected component state at $path" }
    }
}

Assert-SameFile $package $component
$digest = (Get-FileHash -LiteralPath $component).Hash.ToLowerInvariant()
$clientPath = Join-Path $AppDir 'easylink.exe'
$client = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($clientPath))
if (!$client.Contains($digest)) { throw 'Installed client has no matching camera installer SHA-256.' }
foreach ($name in $dllName, $controlName) {
    if (Test-Path -LiteralPath (Join-Path $AppDir $name)) { throw "Unexpected $name in user directory" }
}
Assert-NoComponent
Write-Output 'Per-user installation contains the original package and no active component.'
if (!$ExerciseInstall) { return }

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($identity)
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or [Environment]::OSVersion.Version.Build -lt 26100 -or
    !$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Install tests are restricted to disposable Windows 2025 hosted runners with admin rights.'
}

function Invoke-CameraPackage([string]$Path, [string]$Extra = '', [switch]$Reject) {
    $arguments = "/VERYSILENT /SUPPRESSMSGBOXES /SP- /NORESTART $Extra"
    $process = Start-Process -FilePath $Path -ArgumentList $arguments -Wait -PassThru
    if (($process.ExitCode -eq 0) -eq [bool]$Reject) {
        throw "Unexpected result from $Path, exit code $($process.ExitCode)"
    }
}

function Assert-Installed {
    foreach ($name in $dllName, $controlName) {
        Assert-SameFile (Join-Path $camera "build/Release/$name") (Join-Path $destination $name)
    }
    foreach ($name in 'LICENSE.Windows-Camera', 'LICENSE.WIL', '../../LICENSE') {
        Assert-SameFile (Join-Path $camera $name) (Join-Path $destination (Split-Path $name -Leaf))
    }
    $key = Get-Item -LiteralPath $server
    if ($key.GetValue('') -ne $dll -or $key.GetValue('ThreadingModel') -ne 'Both' -or
        (Get-ItemPropertyValue -LiteralPath $clsid -Name EasyLinkOwner) -ne 'EasyLinkLabs.EasyLinkCamera') {
        throw 'Wrong x64 COM server or threading model.'
    }
    $location = (Get-ItemPropertyValue -LiteralPath $record -Name InstallLocation).TrimEnd('\')
    if ($location -ne $destination -or !(Test-Path -LiteralPath $uninstaller -PathType Leaf) -or
        (Test-Path -LiteralPath (Join-Path $destination 'unins001.exe'))) {
        throw 'Unexpected uninstall record or filename.'
    }
}

# Execute only the original artifact. Never elevate a copy from the user app.
$alternate = Join-Path $env:RUNNER_TEMP ([guid]::NewGuid().ToString('N'))
Invoke-CameraPackage $package "/DIR=`"$alternate`"" -Reject
if (Test-Path -LiteralPath $alternate) { throw 'Custom install path was not rejected.' }
Assert-NoComponent
Invoke-CameraPackage $package '/LANG=zhCN'
Assert-Installed
# A meeting app may still be reading the DLL. Refuse an in-place update
# until the handle is released, without loading or activating the component.
$reader = [IO.File]::Open($dll, 'Open', 'Read', 'Read')
try {
    Invoke-CameraPackage $package -Reject
} finally {
    $reader.Dispose()
}
Assert-Installed
Invoke-CameraPackage $package '/LANG=en'
Assert-Installed
# Exercise the same repair path offered for a registered but missing host.
Remove-Item -LiteralPath (Join-Path $destination $controlName)
Invoke-CameraPackage $package '/LANG=zhCN'
Assert-Installed
# Simulate a different COM registration in the disposable VM. Restore only
# this test's own value and never load the DLL or activate any camera.
$other = Join-Path $destination 'NotEasyLink.dll'
try {
    [Microsoft.Win32.Registry]::SetValue($server.Replace('HKLM:', 'HKEY_LOCAL_MACHINE'), '', $other)
    Invoke-CameraPackage $package -Reject
    if ((Get-Item -LiteralPath $server).GetValue('') -ne $other) { throw 'Foreign server overwritten.' }
} finally {
    if ((Get-Item -LiteralPath $server).GetValue('') -eq $other) {
        [Microsoft.Win32.Registry]::SetValue($server.Replace('HKLM:', 'HKEY_LOCAL_MACHINE'), '', $dll)
    }
}
Assert-Installed
Invoke-CameraPackage $uninstaller
Assert-NoComponent
Assert-SameFile $package $component
Write-Output 'Camera install, busy check, update, repair, path and CLSID guards, and independent uninstall passed.'
