#!/usr/bin/env bash
# Builds Radiin. No Gradle, no CMake.
#
#   ./build.sh                 test, then build build/radiin.apk
#   ./build.sh test            desktop tests only
#   ./build.sh install         test, build, install over adb
#   ./build.sh install --dev   adds the adb REPL (tools/eval.sh)
#   ./build.sh unsigned        test, then build build/radiin-unsigned.apk, for releases
#   ./build.sh compdb          only write compile_commands.json (every target does)
set -euo pipefail
# shellcheck source=tools/env.sh
source "$(PATH="/usr/bin:$PATH" dirname "$0")/tools/env.sh"

target=apk dev=''
for arg in "$@"; do
    case $arg in
    apk | test | install | unsigned | compdb) target=$arg ;;
    --dev) dev=1 ;;
    *)
        sed -n '2,/^set /{/^#/s/^# \{0,1\}//p;}' "$0" >&2
        exit 2
        ;;
    esac
done
if [[ $target == unsigned && -n $dev ]]; then
    echo "a release never contains the adb REPL" >&2
    exit 2
fi

out=build
defs=(-DJANET_NO_EV -DJANET_NO_NET)
strict=(-std=c99 -Wall -Wextra -Wpedantic -Werror -O2 -Inative -isystem vendor/janet "${defs[@]}")
# Upstream Janet has a DWORD* mismatch on Windows when the event loop is off.
janet=(-std=gnu99 -O2 -w -Wno-incompatible-pointer-types -Ivendor/janet "${defs[@]}")
host=(-D_DEFAULT_SOURCE)
cross=(--target=aarch64-linux-android31 -nostdlibinc
    -isystem "$bionic_include/aarch64-linux-android" -isystem "$bionic_include"
    -fPIC -fvisibility=hidden -fstack-protector-strong -D_FORTIFY_SOURCE=2
    -ffunction-sections -fdata-sections)
core=(rd_stick rd_codec rd_vm)

json() {
    local s=${1//\\/\\\\}
    printf '"%s"' "${s//\"/\\\"}"
}

entry() { # source compiler flags...
    local src=$1 arg
    shift
    printf '%s  {"directory": %s, "file": %s, "arguments": [' "$sep" "$(json "$root")" "$(json "$root/$src")"
    for arg in "$@" -c "$src"; do printf '%s, ' "$(json "$arg")"; done
    printf '"-o", "/dev/null"]}'
    sep=$',\n'
}

write_compdb() {
    local sep='' m triple db=compile_commands.json
    {
        echo '['
        # clangd takes one command per file: the phone's, except for the desktop runner.
        for m in "${core[@]}" rd_jni; do entry "native/$m.c" "$ndk_cc" "${cross[@]}" "${strict[@]}"; done
        # clangd would assume MSVC on Windows, so name the target.
        triple=$("$cc" -dumpmachine)
        entry native/host_main.c "$(command -v "$cc" || echo "$cc")" \
            ${windows:+"--target=$triple"} "${host[@]}" "${strict[@]}"
        entry vendor/janet/janet.c "$ndk_cc" "${cross[@]}" "${janet[@]}"
        printf '\n]\n'
    } >"$db.tmp"
    # An unchanged database keeps its timestamp, so clangd does not reindex.
    if same "$db.tmp" "$db"; then rm "$db.tmp"; else mv "$db.tmp" "$db"; fi
}

compile() { # source object compiler flags...
    local src=$1 obj=$2
    shift 2
    if [[ -f $obj && -f $obj.cmd && $(<"$obj.cmd") == "$*" &&
        $obj -nt $src && $obj -nt native/rd.h && $obj -nt vendor/janet/janet.h ]]; then return; fi
    echo "  cc $src"
    "$@" -c "$src" -o "$obj"
    echo "$*" >"$obj.cmd"
}

run_tests() {
    local d=$out/host m message
    mkdir -p "$d"
    compile vendor/janet/janet.c "$d/janet.o" "$cc" "${janet[@]}"
    local objects=("$d/janet.o")
    for m in "${core[@]}" host_main; do
        compile "native/$m.c" "$d/$m.o" "$cc" "${host[@]}" "${strict[@]}"
        objects+=("$d/$m.o")
    done
    "$cc" "${objects[@]}" "${host_libs[@]}" -o "$d/radiin$exe"
    "$d/radiin$exe" --budget 300000 lisp/*.janet test/test.janet
    if message=$("$d/radiin$exe" --budget 500 test/watchdog.janet 2>&1) || [[ $message != *interrupted* ]]; then
        echo "watchdog failed: $message" >&2
        exit 1
    fi
    echo "watchdog: PASS"
}

build_native() {
    local d=$out/arm64 m so=$out/stage/lib/arm64-v8a
    mkdir -p "$d" "$so"
    compile vendor/janet/janet.c "$d/janet.o" "$ndk_cc" "${cross[@]}" "${janet[@]}"
    local objects=("$d/janet.o")
    for m in "${core[@]}" rd_jni; do
        compile "native/$m.c" "$d/$m.o" "$ndk_cc" "${cross[@]}" "${strict[@]}"
        objects+=("$d/$m.o")
    done
    "$lld" -m aarch64linux -shared --hash-style=gnu --build-id=none --eh-frame-hdr --gc-sections \
        --strip-all --no-undefined --exclude-libs ALL -z relro -z now -z noexecstack -z max-page-size=16384 \
        -soname libradiin.so -o "$so/libradiin.so" \
        "$bionic_lib/crtbegin_so.o" "${objects[@]}" "$builtins" "-L$bionic_lib" \
        -lc -lm -ldl -llog "$bionic_lib/crtend_so.o"
}

build_apk() {
    local d=$out/java stage=$out/stage manifest=android/AndroidManifest.xml
    local roots=(android/java "$d/gen") sources classes
    rm -rf "$d"
    mkdir -p "$d/gen" "$d/classes" "$stage/assets/lisp" "$stage/assets/licenses"
    cp lisp/*.janet "$stage/assets/lisp/"
    cp LICENSE "$stage/assets/licenses/Radiin.txt"
    cp vendor/janet/LICENSE "$stage/assets/licenses/Janet.txt"

    if [[ -n $dev ]]; then
        roots+=(android/dev)
        sed 's|<!--DEV-->|<receiver android:name=".DevReceiver" android:exported="true" android:permission="android.permission.DUMP" />|' \
            "$manifest" >"$d/AndroidManifest.xml"
        manifest=$d/AndroidManifest.xml
    fi

    "$build_tools/aapt2$exe" compile --dir android/res -o "$d/res.zip"
    "$build_tools/aapt2$exe" link -I "$android_jar" --manifest "$manifest" --java "$d/gen" -o "$d/base.apk" "$d/res.zip"

    mapfile -t sources < <(find "${roots[@]}" -name '*.java' | sort)
    "${jdk_bin}javac$exe" --release 11 -encoding UTF-8 -Xlint:-options -Xlint:-deprecation -nowarn \
        -classpath "$android_jar" -d "$d/classes" "${sources[@]}"
    mapfile -t classes < <(find "$d/classes" -name '*.class' | sort)
    # The d8 and apksigner launchers only wrap these jars.
    "${jdk_bin}java$exe" -cp "$build_tools/lib/d8.jar" com.android.tools.r8.D8 \
        --release --min-api 31 --lib "$android_jar" --output "$stage" "${classes[@]}"

    "${jdk_bin}java$exe" tools/Pack.java "$d/packed.apk" "$d/base.apk" "$stage"
    "$build_tools/zipalign$exe" -f -P 16 4 "$d/packed.apk" "$out/radiin-unsigned.apk"
}

sign_apk() {
    # A local self-signed key. Keep it: updates must be signed by the same one.
    # It is not a release key: never publish an APK signed with it.
    # v1 off and alignment preserved keep the signature copyable onto a rebuild.
    if [[ ! -f .keys/radiin.jks ]]; then
        mkdir -p .keys
        "${jdk_bin}keytool$exe" -genkeypair -keystore .keys/radiin.jks -storepass radiin-local -alias radiin \
            -keyalg RSA -keysize 3072 -validity 10000 -dname 'CN=Radiin local build'
    fi
    "${jdk_bin}java$exe" -jar "$build_tools/lib/apksigner.jar" sign \
        --ks .keys/radiin.jks --ks-pass pass:radiin-local --ks-key-alias radiin \
        --v1-signing-enabled false --v4-signing-enabled false --alignment-preserved true \
        --out "$out/radiin.apk" "$out/radiin-unsigned.apk"
    echo "built $out/radiin.apk${dev:+ (dev)}"
}

write_compdb
[[ $target != compdb ]] || exit 0
run_tests
[[ $target != test ]] || exit 0
need_android
if [[ $target == install ]]; then find_adb; fi
rm -rf "$out/stage"
build_native
build_apk
if [[ $target == unsigned ]]; then
    echo "built $out/radiin-unsigned.apk"
    exit 0
fi
sign_apk
if [[ $target == install ]]; then "$adb" install -r "$out/radiin.apk"; fi
