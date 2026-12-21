#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed -n '/^v6_ok()/,/^}/p' src/nfqws/run.sh | sed 's@/usr/bin/curl@mock_curl@' > "$tmp/probe"
. "$tmp/probe"
mock_curl() {
    [[ "$*" == "-q -6 --noproxy * "* ]] || return 1
    printf '%s' "$code_fixture"
    return "$rc"
}
rc=0
code_fixture=204
v6_ok
for code_fixture in 200 302 403 500 000; do
    if v6_ok; then exit 1; fi
done
rc=28 code_fixture=204
if v6_ok; then exit 1; fi
echo 'IPv6 probe OK'
