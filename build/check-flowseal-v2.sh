#!/bin/bash
# Verify Lua initialization on Darwin without changing networking or the installed service.
# Usage: build/check-flowseal-v2.sh <extracted Flowseal Windows release>
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
release=$(cd "${1:?expected extracted Flowseal release directory}" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
checkout() {
    git init -q "$2"
    git -C "$2" fetch -q --depth 1 "$1" "$3"
    git -C "$2" checkout -q --detach FETCH_HEAD
    test "$(git -C "$2" rev-parse HEAD)" = "$3"
}
checkout https://github.com/bol-van/zapret2 "$work/core" b2be05b5b98474181af719c6b1bffb2fabe987ae
checkout https://github.com/lua/lua "$work/lua" 6e22fedb74cf0c9b6656e9fce8b7331db847c605
git -C "$work/core" apply "$root/build/zapret2-darwin-thread.patch"
sources=()
for f in "$work"/lua/*.c; do
    case "${f##*/}" in lua.c|onelua.c|ltests.c) continue ;; esac
    sources+=("$f")
done
xcrun clang -O1 -DHAS_LUAPOSIX=0 -DHAS_LINENOISE=0 -std=gnu99 -Dst_mtim=st_mtimespec -include sys/random.h -I"$work/lua" \
    "$work"/core/nfq2/*.c "$work"/core/nfq2/crypto/*.c "${sources[@]}" -lz -o "$work/reference"
mkdir "$work/release"
cp -R "$release"/{bin,lua,lists} "$work/release/"
cp "$release"/general*.bat "$release/service.bat" "$work/release/"
for f in list-general-user list-exclude-user ipset-exclude-user; do
    touch "$work/release/lists/$f.txt"
done
python3 "$root/tests/flowseal_runtime.py" "$work/reference" "$work/release"
"$work/reference" --interpreter --lua-init=@"$root/src/nfqws/flowseal/zapret-lib.lua" \
    --lua-init=@"$root/src/nfqws/flowseal/wssize-fixer.lua" --lua-init=@"$root/tests/video_window.lua" </dev/null
