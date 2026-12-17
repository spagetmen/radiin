# shellcheck shell=bash disable=SC2034
# Sourced by the scripts: finds the tools on Windows (MSYS2, Git Bash) and Linux.
# Started from PowerShell, bash would find Windows' find, sort and tar first.
case $OSTYPE in msys* | cygwin*) export PATH="/usr/bin:$PATH" ;; esac
export LC_ALL=C # same sort order, so same APK, everywhere

cd "$(dirname "${BASH_SOURCE[0]}")/.."

same() { # cmp needs diffutils, which MSYS2 does not install by default
    [[ -f $1 && -f $2 && $(sha256sum <"$1") == "$(sha256sum <"$2")" ]]
}

find_adb() {
    adb=${ADB:-$(command -v adb || true)}
    [[ -n $adb ]] || { echo "adb is not on PATH (or set ADB)" >&2; return 1; }
}

case $(uname -s) in
MINGW* | MSYS* | CYGWIN*)
    windows=1 exe=.exe
    msys=$(cygpath -m "${MSYS_ROOT:-C:/msys64}")
    PATH="$(cygpath -u "$msys/ucrt64/bin"):$PATH"
    root=$(pwd -W)
    cc=${CC:-$msys/ucrt64/bin/clang.exe}
    host_libs=(-lws2_32 -lwsock32 -lpsapi -lmswsock -lpthread)
    ndk_cc=$msys/ucrt64/bin/clang.exe
    lld=$msys/ucrt64/bin/ld.lld.exe
    # Filled by tools/setup.sh
    jdk_bin=.toolchain/jdk/bin/
    build_tools=.toolchain/build-tools
    android_jar=.toolchain/platform/android.jar
    bionic_include=.toolchain/bionic/include
    bionic_lib=.toolchain/bionic/lib
    builtins=$bionic_lib/libclang_rt.builtins.a
    ;;
*)
    windows='' exe=''
    root=$(pwd -P)
    # clang, not cc: gcc numbers lines inside Janet's macros differently, which
    # changes the boot image that tools/janet.sh generates.
    cc=${CC:-clang}
    host_libs=(-lm -ldl -lrt -pthread)
    sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
    ndk=${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-${ANDROID_NDK:-}}}
    jdk_bin=${JAVA_HOME:+$JAVA_HOME/bin/}
    build_tools=$sdk/build-tools/36.1.0
    android_jar=$sdk/platforms/android-36/android.jar
    llvm=$ndk/toolchains/llvm/prebuilt/linux-x86_64
    ndk_cc=$llvm/bin/clang
    lld=$llvm/bin/ld.lld
    bionic_include=$llvm/sysroot/usr/include
    bionic_lib=$llvm/sysroot/usr/lib/aarch64-linux-android/30
    for builtins in "$llvm"/lib/clang/*/lib/linux/libclang_rt.builtins-aarch64-android.a; do :; done
    ;;
esac

need_android() {
    local path
    for path in "$android_jar" "$build_tools/lib/d8.jar" "$bionic_include/jni.h" "$builtins"; do
        [[ -f $path ]] && continue
        echo "missing $path" >&2
        if [[ -n $windows ]]; then
            echo "run tools/setup.sh" >&2
        else
            echo "set ANDROID_HOME (platforms;android-36, build-tools;36.1.0) and ANDROID_NDK_HOME (r30)" >&2
        fi
        return 1
    done
}
