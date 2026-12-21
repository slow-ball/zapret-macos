#!/bin/bash
# Offline native checks. No system interface or installed binaries are modified.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
flags=(-g -O1 -fno-omit-frame-pointer -fsanitize=address,undefined -fno-sanitize-recover=all -Iengine/nfq)
run() {
    local name=$1
    shift
    xcrun clang "${flags[@]}" -o "$tmp/$name" "$@"
}
run checksum6 tests/checksum6.c engine/nfq/checksum.c
"$tmp/checksum6"
run tx tests/tx_policy.c
"$tmp/tx"
run filter tests/engine_filter.c -lpcap
"$tmp/filter" "$(tests/engine_filter.sh)"
run ladder tests/engine_ladder.c engine/nfq/ladder.c
"$tmp/ladder"
run fakes tests/engine_fakes.c engine/nfq/protocol.c engine/nfq/helpers.c engine/nfq/crypto/*.c
"$tmp/fakes" src/nfqws/bin/*.bin
run utunws -std=gnu99 engine/nfq/*.c engine/nfq/crypto/*.c -lz -lpcap
cp "${1:?expected built flowseal.dylib}" "$tmp/flowseal.dylib"
build/check-nfqws.sh "$tmp/utunws"
