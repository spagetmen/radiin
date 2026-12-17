#requires -Version 7
<#
.SYNOPSIS
  Fetches the project-local toolchain into .toolchain/. Touches nothing global.
.DESCRIPTION
  Every download is pinned by hash. Downloading the Android components means
  accepting the Android SDK license: https://developer.android.com/studio/terms
  The NDK archive is a 694 MB download, of which 25 MB (headers and stubs) is kept.
.EXAMPLE
  ./tools/setup.ps1                 # what build.ps1 needs
  ./tools/setup.ps1 -AndroidCli     # also Google's Android CLI (60 MB, optional)
  ./tools/setup.ps1 -Cache D:\dl    # keep and reuse downloads
#>
param(
    [string] $Cache,
    [switch] $AndroidCli,
    [string] $Msys = 'C:\msys64\ucrt64'
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

$root = Split-Path $PSScriptRoot
$tc = "$root\.toolchain"
$tar = "$env:SystemRoot\System32\tar.exe" # bsdtar reads zip; MSYS2's tar does not
$work = "$tc\.setup"
$dl = if ($Cache) { $Cache } else { "$work\dl" }
$google = 'https://dl.google.com/android'

function Get-Pinned([string] $Name, [string] $Url, [string] $Algorithm, [string] $Hash) {
    $file = Join-Path $dl $Name
    if (-not (Test-Path $file)) {
        Write-Host "  fetch $Url"
        & "$env:SystemRoot\System32\curl.exe" --fail --location --silent --show-error --output $file $Url
    }
    $actual = (Get-FileHash $file -Algorithm $Algorithm).Hash
    if ($actual -ne $Hash) { throw "$file has $Algorithm $actual, expected $Hash" }
    return $file
}

function Expand-Into([string] $Zip, [string] $Name) {
    $x = "$work\$Name"
    New-Item -ItemType Directory -Force $x | Out-Null
    & $tar -xf $Zip -C $x
    $inner = @(Get-ChildItem $x -Directory)
    if ($inner.Count -ne 1) { throw "unexpected layout in $Zip" }
    Move-Item $inner[0].FullName "$tc\$Name"
}

foreach ($exe in 'clang.exe', 'ld.lld.exe') {
    if (-not (Test-Path "$Msys\bin\$exe")) {
        throw "$exe is missing from $Msys. In MSYS2: pacman -S mingw-w64-ucrt-x86_64-clang mingw-w64-ucrt-x86_64-lld"
    }
}
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force $work, $dl | Out-Null

if (-not (Test-Path "$tc\jdk")) {
    Write-Host 'JDK 17 (Temurin)'
    Expand-Into (Get-Pinned 'jdk.zip' `
            'https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.21.1+2/OpenJDK17U-jdk_x64_windows_hotspot_17.0.21.1_2.zip' `
            SHA256 EAFBA0944F777ABDC74D5AAD16049C9B5A1275B6CE99E2939BA9F7F3E6F08C87) jdk
}
if (-not (Test-Path "$tc\platform")) {
    Write-Host 'Android platform 36'
    Expand-Into (Get-Pinned 'platform.zip' "$google/repository/platform-36_r02.zip" `
            SHA1 2c1a80dd4d9f7d0e6dd336ec603d9b5c55a6f576) platform
}
if (-not (Test-Path "$tc\build-tools")) {
    Write-Host 'Android build-tools 36.1'
    Expand-Into (Get-Pinned 'build-tools.zip' "$google/repository/build-tools_r36.1_windows.zip" `
            SHA1 95f048ae758dad90617975fe3f787f038b03338c) build-tools
}
if (-not (Test-Path "$tc\bionic")) {
    Write-Host 'Bionic headers and stubs (from NDK r30)'
    $zip = Get-Pinned 'ndk.zip' "$google/repository/android-ndk-r30-windows.zip" `
        SHA1 9bf167a1985fa7d4a036186b78f702eab9179408
    $x = "$work\ndk"; $out = "$work\bionic"
    New-Item -ItemType Directory -Force $x, $out | Out-Null
    $pre = 'android-ndk-r30/toolchains/llvm/prebuilt/windows-x86_64'
    & $tar -xf $zip -C $x "$pre/sysroot/usr/include/*" "$pre/sysroot/usr/lib/aarch64-linux-android/30/*" `
        '*libclang_rt.builtins-aarch64-android.a' 'android-ndk-r30/NOTICE' 'android-ndk-r30/source.properties'
    Move-Item "$x/$pre/sysroot/usr/include" "$out/include"
    Move-Item "$x/$pre/sysroot/usr/lib/aarch64-linux-android/30" "$out/lib"
    $builtins = Get-ChildItem $x -Recurse -Filter 'libclang_rt.builtins-aarch64-android.a' | Select-Object -First 1
    Move-Item $builtins.FullName "$out/lib/libclang_rt.builtins.a"
    Move-Item "$x/android-ndk-r30/NOTICE", "$x/android-ndk-r30/source.properties" $out
    Move-Item $out "$tc\bionic"
}
if ($AndroidCli -and -not (Test-Path "$tc\android.exe")) {
    Write-Host 'Android CLI'
    Copy-Item (Get-Pinned 'android-cli.exe' "$google/cli/1.1.17205650/windows_x86_64/android-cli.exe" `
            SHA256 9ee3c5314655b8b52b4f3599be63a46ba84f8d5aa0f11c768178415c052378f1) "$tc\android.exe"
}

Remove-Item -Recurse -Force $work
Write-Host 'Toolchain ready: ./build.ps1'
