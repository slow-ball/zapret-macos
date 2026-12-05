#!/bin/bash
# Build the packet-rule module. Its only entry points take packets and a sender from utunws.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
out=$(mkdir -p "$1" && cd "$1" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fetch() {
    git init -q "$2"
    git -C "$2" fetch -q --depth 1 "$1" "$3"
    git -C "$2" checkout -q --detach FETCH_HEAD
    test "$(git -C "$2" rev-parse HEAD)" = "$3"
}
fetch https://github.com/bol-van/zapret2 "$tmp/core" 4d635a68095c1828ce715d5a595ffcb4a1671ad7
fetch https://github.com/lua/lua "$tmp/lua" 6e22fedb74cf0c9b6656e9fce8b7331db847c605
git -C "$tmp/core" apply "$root/build/zapret2-darwin-thread.patch" "$root/build/zapret2-runtime.patch"
sources=()
for f in "$tmp"/lua/*.c; do
    case "${f##*/}" in lua.c|onelua.c|ltests.c) continue ;; esac
    sources+=("$f")
done
for arch in arm64 x86_64; do
    xcrun clang -Os -target "$arch-apple-macos14.0" -dynamiclib -fvisibility=hidden \
        -install_name @loader_path/flowseal.dylib -std=gnu99 -Dst_mtim=st_mtimespec -include sys/random.h \
        -I"$tmp/lua" -I"$root/engine/flowseal" "$tmp"/core/nfq2/*.c "$tmp"/core/nfq2/crypto/*.c \
        "${sources[@]}" -lz -o "$tmp/$arch.dylib"
done
lipo -create "$tmp"/{arm64,x86_64}.dylib -output "$out/flowseal.dylib"
codesign --force -s - "$out/flowseal.dylib"
