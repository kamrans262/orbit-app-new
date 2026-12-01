# Build the pinned native Olm/Megolm library for all supported Android ABIs.
# This is a build operation only; it never changes the E2EE release gate.
$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
function Invoke-Checked { param([string]$Exe, [string[]]$Arguments) & $Exe @Arguments; if ($LASTEXITCODE -ne 0) { throw "$Exe failed ($LASTEXITCODE)" } }
if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) { throw 'Install Rust with rustup first.' }
if (-not (Get-Command cargo-ndk -ErrorAction SilentlyContinue)) { Invoke-Checked 'cargo' @('install','cargo-ndk','--locked') }
if (-not $env:ANDROID_NDK_HOME) {
    $Sdk = $env:ANDROID_SDK_ROOT
    if (-not $Sdk) { $Sdk = $env:ANDROID_HOME }
    if (-not $Sdk) { $Sdk = Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
    $Ndk = Get-ChildItem (Join-Path $Sdk 'ndk') -Directory | Sort-Object { [version]$_.Name } | Select-Object -Last 1
    if (-not $Ndk) { throw 'Install an Android NDK with Android Studio SDK Manager.' }
    $env:ANDROID_NDK_HOME = $Ndk.FullName
}
if (-not (Test-Path $env:ANDROID_NDK_HOME -PathType Container)) { throw 'ANDROID_NDK_HOME is invalid.' }
Push-Location (Join-Path $Root 'native/orbit_vodozemac')
try {
    Invoke-Checked 'rustup' @('target','add','aarch64-linux-android','armv7-linux-androideabi','x86_64-linux-android')
    Invoke-Checked 'cargo' @('test','--locked')
    $Out = Join-Path $Root 'android/app/src/main/jniLibs'
    Invoke-Checked 'cargo' @('ndk','-t','arm64-v8a','-t','armeabi-v7a','-t','x86_64','-o',$Out,'build','--release','--locked')
    foreach ($Abi in @('arm64-v8a','armeabi-v7a','x86_64')) {
        $Lib = Join-Path $Out "$Abi/liborbit_vodozemac.so"
        if (-not (Test-Path $Lib -PathType Leaf) -or (Get-Item $Lib).Length -eq 0) { throw "Missing native library for $Abi" }
    }
    Write-Host 'Native Android libraries built. Native online messaging enabled; independent certification pending.' -ForegroundColor Green
} finally { Pop-Location }
