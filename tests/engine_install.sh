#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
RT=$work/runtime NQ_TAG=test
. src/lib/nfqws.sh
bin=$RT/nfqws/bin
mkdir -p "$bin" "$work/stage" "$work/in"
for f in utunws flowseal.dylib zapret-tg VERSION; do echo old >"$bin/$f"; done
if engine_stage "$work/in" "$work/stage"; then exit 1; fi
for f in utunws flowseal.dylib zapret-tg; do cp /usr/bin/true "$work/in/$f"; done
printf invalid >"$work/in/zapret-tg"
if engine_stage "$work/in" "$work/stage" 2>/dev/null; then exit 1; fi
cp /usr/bin/true "$work/in/zapret-tg"
engine_stage "$work/in" "$work/stage"
mv() {
	if [ "$2" = "$work/stage/zapret-tg" ]; then return 1; fi
	command mv "$@"
}
if engine_commit "$work/stage"; then exit 1; fi
for f in utunws flowseal.dylib zapret-tg VERSION; do test "$(cat "$bin/$f")" = old; done
unset -f mv
mkdir "$work/complete"
engine_stage "$work/in" "$work/complete"
engine_commit "$work/complete"
nfqws_installed
echo "Component verification and partial replacement recovery OK"
