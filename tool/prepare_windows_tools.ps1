# Install into this runner's temp directory. Verify the upstream release assets
# before starting setup or adding the tools to the build PATH.
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:RUNNER_TEMP 'easylink-build-tools'
New-Item -ItemType Directory -Path $root -Force | Out-Null

function Get-CheckedRelease([string]$Url, [string]$Sha256) {
    $file = Join-Path $root ([IO.Path]::GetFileName(([uri]$Url).AbsolutePath))
    Invoke-WebRequest -Uri $Url -OutFile $file -MaximumRetryCount 3
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash -ne $Sha256) {
        throw "Release digest mismatch for $Url"
    }
    return $file
}

$archive = Get-CheckedRelease 'https://github.com/Kitware/CMake/releases/download/v4.5.2/cmake-4.5.2-windows-x86_64.zip' '146cb18047db605762c0ac1297fc52236d6d03ac0b866a40bbd680534d96d01d'
Expand-Archive -LiteralPath $archive -DestinationPath $root
$bin = Join-Path $root 'cmake-4.5.2-windows-x86_64/bin'
& "$bin/cmake.exe" --version
if ($LASTEXITCODE) { throw 'CMake was not installed' }
$bin >> $env:GITHUB_PATH

$setup = Get-CheckedRelease 'https://github.com/jrsoftware/issrc/releases/download/is-7_1_1/innosetup-7.1.1-x64.exe' '8a5a6711c3766a6e5fb74f280ba0e3551e719ce94538d901fdbd1f8f9920b3f0'
$inno = Join-Path $root 'Inno'
$argsList = @('/VERYSILENT', '/SP-', '/SUPPRESSMSGBOXES', '/NORESTART', '/CURRENTUSER', '/NOICONS', "/DIR=`"$inno`"")
$process = Start-Process -FilePath $setup -ArgumentList $argsList -Wait -PassThru
if ($process.ExitCode -ne 0 -or !(Test-Path "$inno/ISCC.exe")) {
    throw "Inno Setup installation failed ($($process.ExitCode))"
}
"ISCC_PATH=$inno/ISCC.exe" >> $env:GITHUB_ENV
