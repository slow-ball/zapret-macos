#!/bin/bash
# The updater is sourced from the tag and its sync callbacks are mocked below.
# shellcheck disable=SC1090,SC1091,SC2329
# Exercise the old updater and the new runtime sync without sudo, network or launchd.
set -eo pipefail
cd "$(dirname "$0")/.."
base=$(mktemp -d)
trap 'rm -r "$base"' EXIT
mkdir "$base/project" "$base/rt" "$base/new"
from=${1:-1.0.6}
git archive "v$from" src lists | tar -xf - -C "$base/project"
cp -R src lists "$base/new/"
tar -czf "$base/build.tar.gz" -C "$base" new
export ZAPRET_LIB_ONLY=1 ZAPRET_TEST_RT="$base/rt" ZAPRET_PROJECT="$base/project"
. "$base/project/src/zapret.sh"
test "$RT" = "$base/rt" && test "$PROJECT" = "$base/project" || exit 1
test "$VERSION" = "$from"
need_root() { :; }
log() { :; }
as_user() { "$@"; }
curl() {
	case "$*" in
		*src/VERSION) cat "$base/new/src/VERSION" ;;
		*.tar.gz) cp "$base/build.tar.gz" "$3" ;;
		*) return 1 ;;
	esac
}
finish_update() (
	. "$1"
	test "$RT" = "$base/rt" || exit 1
	install_sudoers() { :; }
	chown() { :; }
	engine_files_own() { :; }
	sync_runtime
)
echo "$VERSION" > "$RT/VERSION"
echo 'nfqws general (ALT14)' > "$CURRENT"
echo smart > "$RT/scope"
echo udp > "$RT/game"
echo example.org > "$PROJECT/lists/list-user.txt"
echo example.net > "$PROJECT/lists/list-exclude-user.txt"
ZAPRET_UPDATE_REF=fixture cmd_update
cmp "$base/new/src/VERSION" "$RT/VERSION"
cmp "$base/new/src/zapret.sh" "$PROJECT/src/zapret.sh"
grep -Fxq "$from" "$RT/previous"
grep -Fxq 'nfqws general (ALT14)' "$CURRENT"
grep -qx smart "$RT/scope"
grep -qx udp "$RT/game"
grep -Fxq example.org "$PROJECT/lists/list-user.txt"
grep -Fxq example.net "$PROJECT/lists/list-exclude-user.txt"
echo "Upgrade $from -> $(cat "$RT/VERSION") OK"
