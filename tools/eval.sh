#!/usr/bin/env bash
# Evaluates Lisp inside Radiin on the phone. Needs `./build.sh install --dev`.
#
#   tools/eval.sh '(toast "hello from the desk")'
#   tools/eval.sh -f scratch.janet
set -euo pipefail

case ${1:-} in
'')
    sed -n '2,5s/^# \{0,1\}//p' "$0" >&2
    exit 2
    ;;
-f) source_text=$(<"${2:?which file?}") ;;
*) source_text=$1 ;;
esac

# shellcheck source=tools/env.sh
source "$(PATH="/usr/bin:$PATH" dirname "$0")/env.sh"
find_adb

b64=$(printf '%s' "$source_text" | base64 | tr -d '\r\n')
reply=$("$adb" shell "am broadcast -n com.lukefaez.radiin/.DevReceiver --es b64 '$b64'" </dev/null | tr -d '\r')
pattern='data="(.*)"'
if [[ $reply =~ $pattern ]]; then
    echo "${BASH_REMATCH[1]}"
else
    echo "No reply (is this a --dev build?): $reply" >&2
    exit 1
fi
