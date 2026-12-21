#!/bin/bash
# Test the production state transitions without touching launchd, pf or a real interface.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sed -n '/^stop_worker()/,/^}/p; /^sample_worker()/,/^}/p; /^read_route()/,/^}/p; /^route_changed()/,/^}/p; /^recover_capture()/,/^}/p; /^handoff()/,/^}/p' src/nfqws/run.sh > "$work/functions"
# shellcheck disable=SC1091
. "$work/functions"
IFACE=en0 GATEWAY=10.0.0.1
route=$'    gateway: 10.0.0.1\n  interface: en0\n flags: x'
if route_changed "$route"; then exit 1; fi
route_changed ""
route_changed "${route/en0/en1}"
route_changed "${route/10.0.0.1/10.0.0.2}"
STATS=$work/status HANDOFF=$work/handoff ENGINE_PID=101 NEXT_PID=
capture_next=0 capture_delay=10 ZAPRET_SHARED_UTUN=1
# Simulate a child alive but stuck before its ready acknowledgement.
spawn_worker() { NEXT_PID=102; }
kill() { if [ "$1" = -0 ]; then [ "$2" != 102 ] || [ ! -e "$work/killed" ]; else echo "$1" >>"$work/killed"; fi; }
sleep() { :; }
echo '99 -1 0 0' >"$STATS"
recover_capture
test ! -e "$work/killed"
echo '101 -1 2 1' >"$STATS"
recover_capture
test "$(cat "$work/killed")" = 102
test "$ENGINE_PID" = 101
test "$capture_delay" = 20
recover_capture
test "$(cat "$work/killed")" = 102
capture_next=0
handoff() { test "$ZAPRET_REQUIRE_CAPTURE" = 1 && ENGINE_PID=103; }
recover_capture
test "$ENGINE_PID" = 103
test "$capture_delay" = 10
echo '103 1 0 0' >"$STATS"
capture_next=0
handoff() { exit 1; }
recover_capture
echo 'Route changes, unavailable capture, stuck worker, recovery OK'
kill() { echo "$1" >> "$work/signals"; }
stop_worker 999999
test "$(tail -1 "$work/signals")" = -KILL
RT=$work
sample_next=0
ps() { echo '1024 0.3'; }
echo 1 > "$work/measure-until"
sample_worker
test ! -e "$work/worker-samples"
sample_next=0
echo 4102444800 > "$work/measure-until"
sample_worker
sample_worker
test "$(wc -l < "$work/worker-samples")" -eq 1
echo 'Bounded shutdown and expiring measurements OK'
# Resume with no default route, then a different interface. No privileged operations.
sed -n '/^renet()/,/^}/p' src/nfqws/run.sh | sed 's@/var/run/@$work/@g;s@/sbin/pfctl@fake_pf@' > "$work/resume"
. "$work/resume"
ANCHOR=test ZAPRET_NO_V6=1 GATEWAY=fixture
fake_pf() { echo flush >> "$work/events"; }
stop_worker() { echo stop >> "$work/events"; }
tries=0
detect_net() {
	test -f "$work/zapret-macos.nfqws-waiting"
	test ! -e "$work/zapret-macos.nfqws-ready"
	tries=$((tries+1))
	[ "$tries" -ge 3 ] || return 1
	IFACE=en1
}
start_engine() { echo start >> "$work/events"; }
configure_network() { echo "$IFACE" >> "$work/events"; }
touch "$work/zapret-macos.nfqws-ready"
renet
test "$(cat "$work/events")" = $'flush\nstop\nstart\nen1'
test -f "$work/zapret-macos.nfqws-ready"
test ! -e "$work/zapret-macos.nfqws-waiting"
echo 'Resume without route and return on a new interface OK'
