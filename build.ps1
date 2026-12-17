#requires -Version 7
<#
.SYNOPSIS
  Builds Radiin. No Gradle, no CMake, no NDK compiler.
.EXAMPLE
  ./build.ps1              # test, then build build/radiin.apk
  ./build.ps1 test         # desktop tests only
  ./build.ps1 install      # test, build, install over adb
  ./build.ps1 install -Dev # adds the adb REPL (tools/eval.ps1)
#>
param(
    [ValidateSet('apk', 'test', 'install')] [string] $Target = 'apk',
    [switch] $Dev,
    [string] $Msys = 'C:\msys64\ucrt64'
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-Location $PSScriptRoot

$tc = "$PSScriptRoot\.toolchain"
$clang = "$Msys\bin\clang.exe"
$out = 'build'
$defs = '-DJANET_NO_EV', '-DJANET_NO_NET'
$strict = '-std=c99', '-Wall', '-Wextra', '-Wpedantic', '-Werror', '-O2', '-Inative', '-isystem', 'vendor/janet'
$core = 'rd_stick', 'rd_codec', 'rd_vm'
# msys2's clang finds its own DLLs through PATH
$env:PATH = "$Msys\bin;$env:PATH"

function Invoke-Compile([string] $Source, [string] $Object, [string[]] $Flags) {
    $inputs = @($Source, 'native/rd.h', 'vendor/janet/janet.h', 'build.ps1') | Get-Item
    if ((Test-Path $Object) -and -not ($inputs | Where-Object LastWriteTime -gt (Get-Item $Object).LastWriteTime)) { return }
    Write-Host "  cc $Source"
    & $clang @Flags @defs -c $Source -o $Object
}

function Invoke-Tests {
    $d = "$out/host"; New-Item -ItemType Directory -Force $d | Out-Null
    # Upstream Janet has a DWORD* mismatch on Windows when the event loop is off.
    Invoke-Compile vendor/janet/janet.c "$d/janet.o" @('-std=gnu99', '-O2', '-w', '-Wno-incompatible-pointer-types', '-Ivendor/janet')
    $objects = @("$d/janet.o")
    foreach ($m in $core + 'host_main') {
        Invoke-Compile "native/$m.c" "$d/$m.o" ($strict + '-D_DEFAULT_SOURCE')
        $objects += "$d/$m.o"
    }
    & $clang @objects -lws2_32 -lwsock32 -lpsapi -lpthread -o "$d/radiin.exe"

    $lisp = Get-ChildItem lisp/*.janet | Sort-Object Name | ForEach-Object FullName
    & "$d/radiin.exe" --budget 300000 @lisp test/test.janet

    $PSNativeCommandUseErrorActionPreference = $false
    $message = & "$d/radiin.exe" --budget 500 test/watchdog.janet 2>&1
    if ($LASTEXITCODE -eq 0 -or "$message" -notmatch 'interrupted') { throw "watchdog failed: $message" }
    Write-Host 'watchdog: PASS'
}

function Invoke-NativeBuild {
    $b = "$tc\bionic"; $d = "$out/arm64"; New-Item -ItemType Directory -Force $d, "$out/apk/lib/arm64-v8a" | Out-Null
    $cross = @('--target=aarch64-linux-android31', '-nostdlibinc', '-isystem', "$b\include\aarch64-linux-android",
        '-isystem', "$b\include", '-fPIC', '-fvisibility=hidden', '-fstack-protector-strong', '-D_FORTIFY_SOURCE=2',
        '-ffunction-sections', '-fdata-sections')
    Invoke-Compile vendor/janet/janet.c "$d/janet.o" ($cross + @('-std=gnu99', '-O2', '-w', '-Ivendor/janet'))
    $objects = @("$d/janet.o")
    foreach ($m in $core + 'rd_jni') {
        Invoke-Compile "native/$m.c" "$d/$m.o" ($cross + $strict)
        $objects += "$d/$m.o"
    }
    & "$Msys\bin\ld.lld.exe" -m aarch64linux -shared --hash-style=gnu --build-id --eh-frame-hdr --gc-sections `
        --strip-all --no-undefined --exclude-libs ALL -z relro -z now -z noexecstack -z max-page-size=16384 `
        -soname libradiin.so -o "$out/apk/lib/arm64-v8a/libradiin.so" `
        "$b\lib\crtbegin_so.o" @objects "$b\lib\libclang_rt.builtins.a" "-L$b\lib" -lc -lm -ldl -llog "$b\lib\crtend_so.o"
}

function Invoke-ApkBuild {
    $env:JAVA_HOME = "$tc\jdk"
    $bt = "$tc\build-tools"; $jar = "$tc\platform\android.jar"; $d = "$out/java"
    foreach ($p in $d, "$out/assets") { if (Test-Path $p) { Remove-Item -Recurse -Force $p } }
    New-Item -ItemType Directory -Force "$d/gen", "$d/classes", "$out/assets/lisp", '.keys' | Out-Null
    Copy-Item lisp/*.janet "$out/assets/lisp"

    $manifest = Get-Content -Raw android/AndroidManifest.xml
    if ($Dev) {
        $manifest = $manifest.Replace('<!--DEV-->', '<receiver android:name=".DevReceiver" android:exported="true" android:permission="android.permission.DUMP" />')
    }
    Set-Content "$d/AndroidManifest.xml" $manifest

    & "$bt\aapt2.exe" compile --dir android/res -o "$d/res.zip"
    & "$bt\aapt2.exe" link -I $jar --manifest "$d/AndroidManifest.xml" --java "$d/gen" -o "$d/base.apk" "$d/res.zip"

    $roots = @('android/java', "$d/gen"); if ($Dev) { $roots += 'android/dev' }
    $sources = Get-ChildItem $roots -Recurse -Filter *.java | ForEach-Object FullName
    & "$tc\jdk\bin\javac.exe" --release 11 -encoding UTF-8 -Xlint:-options -Xlint:-deprecation -nowarn -classpath $jar -d "$d/classes" @sources
    $classes = Get-ChildItem "$d/classes" -Recurse -Filter *.class | ForEach-Object FullName
    & "$bt\d8.bat" --release --min-api 31 --lib $jar --output $d @classes

    # Native libraries must be stored uncompressed to be mapped from the APK.
    & "$tc\jdk\bin\jar.exe" --update --file "$d/base.apk" -C $d classes.dex
    # Not aapt2 -A: on Windows it writes backslashes into zip entry names.
    Push-Location $out
    & "$tc\jdk\bin\jar.exe" --update --file "java/base.apk" assets/lisp
    Pop-Location
    & "$tc\jdk\bin\jar.exe" --update --no-compress --file "$d/base.apk" -C "$out/apk" lib/arm64-v8a/libradiin.so
    & "$bt\zipalign.exe" -f -P 16 4 "$d/base.apk" "$d/aligned.apk"

    # A local self-signed key. Keep it: updates must be signed by the same one.
    if (-not (Test-Path .keys/radiin.jks)) {
        & "$tc\jdk\bin\keytool.exe" -genkeypair -keystore .keys/radiin.jks -storepass radiin-local -alias radiin `
            -keyalg RSA -keysize 3072 -validity 10000 -dname 'CN=Radiin local build'
    }
    & "$bt\apksigner.bat" sign --ks .keys/radiin.jks --ks-pass pass:radiin-local --ks-key-alias radiin `
        --v4-signing-enabled false --out "$out/radiin.apk" "$d/aligned.apk"
    $size = [math]::Round((Get-Item "$out/radiin.apk").Length / 1KB)
    Write-Host "built $out/radiin.apk ($size KB$(if ($Dev) { ', dev' }))"
}

Invoke-Tests
if ($Target -eq 'test') { return }
Invoke-NativeBuild
Invoke-ApkBuild
if ($Target -eq 'install') { adb install -r "$out/radiin.apk" }
