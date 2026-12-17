#!/usr/bin/env bash
# vendor/janet/janet.c holds a generated boot image. This rebuilds it from upstream
# source, so nobody has to trust the copy in this repository.
#
#   tools/janet.sh           regenerate vendor/janet
#   tools/janet.sh --check   fail unless vendor/janet is exactly what the source gives
set -euo pipefail
# shellcheck source=tools/env.sh
source "$(PATH="/usr/bin:$PATH" dirname "$0")/env.sh"

case ${1:-} in
'' | --check) ;;
*)
    sed -n '2,6s/^# \{0,1\}//p' "$0" >&2
    exit 2
    ;;
esac

version=1.43.1
revision=b80a5a9
sha256=01e82762eac894af315db2e1e0cecdf3a935a27e2cde79ec1b8840a8a5ae0e85

work=build/janet
rm -rf "$work"
mkdir -p "$work"
curl --fail --location --silent --show-error --output "$work/src.tar.gz" \
    "https://github.com/janet-lang/janet/archive/refs/tags/v$version.tar.gz"
echo "$sha256 *$work/src.tar.gz" | sha256sum -c --quiet -
tar -xzf "$work/src.tar.gz" -C "$work"

(
    cd "$work/janet-$version"
    # Relative source paths: the boot image records them.
    "$cc" -DJANET_BOOTSTRAP "-DJANET_BUILD=\"$revision\"" -std=gnu99 -O0 -w -Wno-incompatible-pointer-types \
        -Isrc/include -Isrc/conf src/core/*.c src/boot/*.c "${host_libs[@]}" -o "boot$exe"
    # MSYS would rewrite the /usr/local argument as a Windows path, and it is baked in.
    MSYS2_ARG_CONV_EXCL='*' "./boot$exe" . JANET_PATH /usr/local/lib/janet 2>../boot.log | tr -d '\r' >../janet.c
    awk 'NR == FNR { conf = conf $0 "\n"; next }
         $0 == "#include \"janetconf.h\"" { print conf; next }
         { print }' src/conf/janetconf.h src/include/janet.h | tr -d '\r' >../janet.h
)

for f in janet.c janet.h; do
    if [[ ${1:-} == --check ]]; then
        same "$work/$f" "vendor/janet/$f" || {
            echo "vendor/janet/$f differs from what the source gives" >&2
            exit 1
        }
    else
        cp "$work/$f" "vendor/janet/$f"
    fi
done
echo "vendor/janet: ${1:-regenerated} Janet $version ($revision) from source"
