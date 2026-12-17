#!/usr/bin/env bash
# Fetches the Windows toolchain into .toolchain/. Touches nothing global.
#
#   tools/setup.sh                 what build.sh needs
#   tools/setup.sh --android-cli   also Google's Android CLI (60 MB, optional)
#   tools/setup.sh --cache DIR     keep and reuse downloads
#
# Every download is pinned by hash. Downloading the Android components means
# accepting the Android SDK license: https://developer.android.com/studio/terms
# The NDK archive is a 694 MB download, of which 25 MB (headers and stubs) is kept.
set -euo pipefail
start=$PWD
# shellcheck source=tools/env.sh
source "$(PATH="/usr/bin:$PATH" dirname "$0")/env.sh"

if [[ -z $windows ]]; then
    echo "On Linux, set ANDROID_HOME and ANDROID_NDK_HOME instead" >&2
    exit 1
fi

tc=.toolchain work=.toolchain/.setup cache='' cli=''
while (($#)); do
    case $1 in
    --android-cli) cli=1 ;;
    --cache)
        cache=$(cd "$start" && mkdir -p "$2" && cd "$2" && pwd -W)
        shift
        ;;
    *)
        sed -n '2,7s/^# \{0,1\}//p' "$0" >&2
        exit 2
        ;;
    esac
    shift
done

for tool in "$cc" "$lld"; do
    [[ -f $tool ]] && continue
    echo "missing $tool. In MSYS2: pacman -S mingw-w64-ucrt-x86_64-clang mingw-w64-ucrt-x86_64-lld" >&2
    exit 1
done
bsdtar=$msys/usr/bin/bsdtar.exe # GNU tar cannot read zip
[[ -f $bsdtar ]] || { echo "missing $bsdtar. In MSYS2: pacman -S libarchive" >&2; exit 1; }

rm -rf "$work"
mkdir -p "$work/dl"
dl=${cache:-$work/dl}

pinned() { # name url sha1|sha256 hash
    local file=$dl/$1
    if [[ ! -f $file ]]; then
        echo "  fetch $2" >&2
        curl --fail --location --silent --show-error --output "$file.part" "$2"
        mv "$file.part" "$file"
    fi
    local actual
    actual=$("${3}sum" <"$file")
    actual=${actual%% *}
    if [[ ${actual,,} != "${4,,}" ]]; then
        echo "$file has $3 $actual, expected $4" >&2
        return 1
    fi
    echo "$file"
}

expand() { # zip name
    local x=$work/$2 inner
    mkdir -p "$x"
    "$bsdtar" -xf "$1" -C "$x"
    inner=("$x"/*/)
    ((${#inner[@]} == 1)) || { echo "unexpected layout in $1" >&2; return 1; }
    mv "${inner[0]%/}" "$tc/$2"
}

google=https://dl.google.com/android

if [[ ! -d $tc/jdk ]]; then
    echo "JDK 17 (Temurin)"
    zip=$(pinned jdk.zip \
        'https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.21.1+2/OpenJDK17U-jdk_x64_windows_hotspot_17.0.21.1_2.zip' \
        sha256 eafba0944f777abdc74d5aad16049c9b5a1275b6ce99e2939ba9f7f3e6f08c87)
    expand "$zip" jdk
fi
if [[ ! -d $tc/platform ]]; then
    echo "Android platform 36"
    zip=$(pinned platform.zip "$google/repository/platform-36_r02.zip" \
        sha1 2c1a80dd4d9f7d0e6dd336ec603d9b5c55a6f576)
    expand "$zip" platform
fi
if [[ ! -d $tc/build-tools ]]; then
    echo "Android build-tools 36.1"
    zip=$(pinned build-tools.zip "$google/repository/build-tools_r36.1_windows.zip" \
        sha1 95f048ae758dad90617975fe3f787f038b03338c)
    expand "$zip" build-tools
fi
if [[ ! -d $tc/bionic ]]; then
    echo "Bionic headers and stubs (from NDK r30)"
    zip=$(pinned ndk.zip "$google/repository/android-ndk-r30-windows.zip" \
        sha1 9bf167a1985fa7d4a036186b78f702eab9179408)
    x=$work/ndk b=$work/bionic
    pre=android-ndk-r30/toolchains/llvm/prebuilt/windows-x86_64
    mkdir -p "$x" "$b"
    "$bsdtar" -xf "$zip" -C "$x" \
        "$pre/sysroot/usr/include/*" "$pre/sysroot/usr/lib/aarch64-linux-android/30/*" \
        '*libclang_rt.builtins-aarch64-android.a' android-ndk-r30/NOTICE android-ndk-r30/source.properties
    mv "$x/$pre/sysroot/usr/include" "$b/include"
    mv "$x/$pre/sysroot/usr/lib/aarch64-linux-android/30" "$b/lib"
    find "$x" -name libclang_rt.builtins-aarch64-android.a -exec cp {} "$b/lib/libclang_rt.builtins.a" \;
    mv "$x/android-ndk-r30/NOTICE" "$x/android-ndk-r30/source.properties" "$b/"
    mv "$b" "$tc/bionic"
fi
if [[ -n $cli && ! -f $tc/android.exe ]]; then
    echo "Android CLI"
    file=$(pinned android-cli.exe "$google/cli/1.1.17205650/windows_x86_64/android-cli.exe" \
        sha256 9ee3c5314655b8b52b4f3599be63a46ba84f8d5aa0f11c768178415c052378f1)
    cp "$file" "$tc/android.exe"
fi

rm -rf "$work"
echo "Toolchain ready: ./build.sh"
