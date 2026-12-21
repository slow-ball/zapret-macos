#!/bin/bash
# The engine's service. pf turns the traffic of users (not root) into utun50; utunws (engine/nfq, built by
# build/utunws.sh) applies the strategy and sends the packets itself over BPF to the physical interface.
# IPv4 and, where it works, IPv6. Started by launchd (com.zapret-macos.nfqws) or by the search of strategies.
# When the network changes it restarts the engine for the new one; with no network, or a VPN holding the
# route, it waits.
# Argument: the strategy file (/opt/zapret-macos/nfqws.conf by default).
# SIGHUP: read the strategy file again — only utunws restarts, the network setup and the pf rules stay.
# SIGUSR1: find the network again, as on a change (after sleep).

RT=/opt/zapret-macos
CONF=${1:-$RT/nfqws.conf}
# shellcheck source=src/lib/profiles.sh
. "$RT/lib/profiles.sh"
ENGINE=$RT/nfqws/bin/utunws
ANCHOR=com.apple/zapret-macos
TOKEN_FILE=/var/run/zapret-macos.pf-token
KEEPINIT_FILE=/var/db/zapret-macos.keepinit
ENGINE_PID=
NEXT_PID=
HANDOFF=/var/run/zapret-macos.handoff
GUARD_PID=
STATS=/var/run/zapret-macos.worker
GUARD_OWNER=/var/run/zapret-macos.guard

flush_pf()
{
	rm -f /var/run/zapret-macos.nfqws-ready /var/run/zapret-macos.nfqws-ipv6
	/sbin/pfctl -a "$ANCHOR" -F all >/dev/null 2>&1
	if [ -s "$TOKEN_FILE" ]; then
		/sbin/pfctl -X "$(cat "$TOKEN_FILE")" >/dev/null 2>&1
		rm -f "$TOKEN_FILE"
	fi
}

restore_keepinit()
{
	local old
	[ -s "$KEEPINIT_FILE" ] || return 0
	old=$(cat "$KEEPINIT_FILE")
	[[ $old =~ ^[0-9]+$ ]] || return 1
	# Leave a later manual change intact.
	if [ "$(/usr/sbin/sysctl -n net.inet.tcp.keepinit)" = 7000 ]; then
		/usr/sbin/sysctl -w net.inet.tcp.keepinit="$old" >/dev/null || return 1
	fi
	rm -f "$KEEPINIT_FILE"
}

# Bound shutdown even if a worker stops handling signals.
stop_worker()
{
	local pid=$1 i=0
	[ -n "$pid" ] && kill "$pid" 2>/dev/null || return 0
	while kill -0 "$pid" 2>/dev/null; do
		if [ "$i" -ge 50 ]; then kill -KILL "$pid" 2>/dev/null; break; fi
		sleep 0.02 7>&- 9>&-
		i=$((i + 1))
	done
	wait "$pid" 2>/dev/null || :
}

# shellcheck disable=SC2317,SC2329  # called by trap
cleanup()
{
	trap - EXIT INT TERM HUP
	stop_worker "$NEXT_PID"
	rm -f "$HANDOFF"
	flush_pf
	rm -f /var/run/zapret-macos.nfqws-game /var/run/zapret-macos.nfqws-waiting
	[ -n "$GUARD_PID" ] && kill "$GUARD_PID" 2>/dev/null
	rm -f "$GUARD_OWNER" "$STATS"
	restore_keepinit
	stop_worker "$ENGINE_PID"
}

# Only unexpected service exits count. A clean exit stops launchd KeepAlive.
service_exit()
{
	local rc=$1 now
	cleanup
	if [ "$rc" != 0 ] && [ "$rc" != 75 ] && [ "$CONF" = "$RT/nfqws.conf" ] && [ ! -f "$RT/stopped" ]; then
		now=$(date +%s)
		{ cat "$RT/engine-failures" 2>/dev/null; echo "$now"; } |
			awk -v now="$now" '$1 <= now && $1 > now-300' > "$RT/engine-failures.new"
		mv -f "$RT/engine-failures.new" "$RT/engine-failures"
		if [ "$(wc -l < "$RT/engine-failures")" -ge 3 ]; then
			touch "$RT/engine-paused"
			echo "Repeated engine exits; automatic restart paused" >&2
			exit 0
		fi
	fi
	exit "$rc"
}
# Keep the interface open in this service only, never in a temporary test.
# Older engines do not support this mode and still use the original path.
if [ -z "$ZAPRET_SHARED_UTUN" ] && [ "$CONF" = "$RT/nfqws.conf" ] &&
	[ "$ZAPRET_NO_V6" != 1 ] && [ ! -e "$RT/legacy-reload" ] &&
	"$ENGINE" --supports-shared-utun >/dev/null 2>&1; then
	exec "$ENGINE" --own-utun
fi
trap 'service_exit $?' EXIT
trap 'exit 0' INT TERM
RELOAD=0
RENET=0
trap 'RELOAD=1' HUP
trap 'RENET=1' USR1
[ -x "$ENGINE" ] && [ -f "$CONF" ] || exit 1
rm -f /var/run/zapret-macos.guard
flush_pf
pkill -9 -x utunws 2>/dev/null

# a connection the DPI silently drops hangs for 75 seconds before the app tries again; 7 seconds, as in
# Flowseal's port, so a video player recovers quickly. the old value comes back on exit
[ -s "$KEEPINIT_FILE" ] || /usr/sbin/sysctl -n net.inet.tcp.keepinit > "$KEEPINIT_FILE"
/usr/sbin/sysctl -w net.inet.tcp.keepinit=7000 >/dev/null

route_get() { /sbin/route -n get "$@" default 2>/dev/null; }

# the physical interface, its gateway and the gateway's MAC: utunws sends packets past the system
# straight to it. fails without a default route or with a gateway that has no MAC (a VPN tunnel)
read_route()
{
	local key value _
	route_iface="" route_gateway=""
	while read -r key value _; do
		case "$key" in
			interface:) route_iface=$value ;;
			gateway:) route_gateway=$value ;;
		esac
	done <<< "$1"
}

detect_net()
{
	read_route "$(route_get)"
	IFACE=$route_iface
	GATEWAY=$route_gateway
	[ -n "$IFACE" ] && [ -n "$GATEWAY" ] || return 1
	/sbin/ping -c 1 -t 1 "$GATEWAY" >/dev/null 2>&1
	GATEWAY_MAC=$(/usr/sbin/arp -n "$GATEWAY" | awk '/ at /{print $4; exit}')
	case "$GATEWAY_MAC" in *:*:*:*:*:*) ;; *) return 1 ;; esac
	PROFILE_DHCP=$(/usr/sbin/ipconfig getoption "$IFACE" server_identifier 2>/dev/null)
	GATEWAY6=$(route_get -inet6 | awk '/gateway:/{print $2; exit}')
	GATEWAY6_MAC=
	[ -n "$GATEWAY6" ] && GATEWAY6_MAC=$(/usr/sbin/ndp -n "$GATEWAY6" 2>/dev/null |
		awk '{for (i = 1; i <= NF; i++) if ($i ~ /^([0-9a-f]{1,2}:){5}[0-9a-f]{1,2}$/) { print $i; exit }}')
	return 0
}

detect_net || exit 75

# utunws makes utun50 itself; the address is ours
spawn_worker()
{
	if [ "$ZAPRET_NO_V6" != 1 ]; then profile_enter; fi
	# smart mode: the engine also reads the replies of servers, and sees the provider's resets and
	# redirects (engine/nfq/macrecv.c); not for strategy tests
	local inbound=0
	# the answers of servers: smart mode learns blocked sites from them, the ladder of the adaptive strategy
	# moves sites by them
	scope=$(cat "$RT/scope" 2>/dev/null)
	if [ "$ZAPRET_NO_V6" != 1 ] && { [ "$scope" = smart ] || grep -Eq -- '^(--ladder=|--flowseal-v2$)' "$CONF"; }; then
		inbound=1
	fi
	# @file is read only when it is the first argument; what the engine says goes to the log
	ZAPRET_IFACE=$IFACE ZAPRET_GATEWAY_MAC=$GATEWAY_MAC ZAPRET_GATEWAY6_MAC=$GATEWAY6_MAC ZAPRET_UTUN_UNIT=51 \
		ZAPRET_STATS_FD6=1 ZAPRET_PREVIOUS_PID=$1 ZAPRET_INBOUND=$inbound "$ENGINE" "@$CONF" 6<>"$STATS" 7>&- 1>&2 &
	NEXT_PID=$!
}

start_engine()
{
	local i=0
	spawn_worker ""
	ENGINE_PID=$NEXT_PID
	NEXT_PID=
	echo "$$ $ENGINE_PID" > "$GUARD_OWNER"
	until /sbin/ifconfig utun50 >/dev/null 2>&1; do
		i=$((i + 1))
		kill -0 "$ENGINE_PID" 2>/dev/null && [ $i -le 108 ] || return 1
		if [ $i -le 10 ]; then sleep 0.02; else sleep 0.1; fi
	done
	/sbin/ifconfig utun50 10.77.0.1 10.77.0.2 netmask 255.255.255.255 up
}

start_engine || exit 1

# if this script is killed with -9, drop the pf rules anyway: without utunws they would cut the traffic off
# Wait for EOF instead of spawning sleep five times a second. Workers never
# inherit the write end, so an abrupt service exit wakes the guard immediately.
fifo=/var/run/zapret-macos.guard.pipe
rm -f "$fifo"
mkfifo -m 600 "$fifo" || exit 1
(
	exec 9>&-
	IFS= read -r _ || :
	read -r owner child < "$GUARD_OWNER" || exit 0
	[ "$owner" = "$$" ] || exit 0
	flush_pf
	restore_keepinit
	if [ "$(cat "$GUARD_OWNER" 2>/dev/null)" = "$$ $child" ]; then
		[ "$(ps -p "$child" -o command=)" = "$ENGINE @$CONF" ] && kill "$child" 2>/dev/null
		rm -f "$GUARD_OWNER" /var/run/zapret-macos.nfqws-{waiting,game}
	fi
) < "$fifo" &
GUARD_PID=$!
exec 7>"$fifo" || exit 1
rm -f "$fifo"
disown "$GUARD_PID"
[ -n "$GUARD_PID" ] && kill -0 "$GUARD_PID" 2>/dev/null || exit 1

if /sbin/pfctl -s info 2>/dev/null | grep -q '^Status: Disabled'; then
	/sbin/pfctl -E 2>&1 | awk '/Token :/ { print $3 }' > "$TOKEN_FILE"
fi

PORTS_TCP="{80,443,2053,2083,2087,2096,8443}"
PORTS_UDP="{443,19294:19344,50000:50100}"
# game filter (zapret.sh game): ports of game servers go to utunws too. a reload keeps the ports,
# so zapret.sh restarts everything when the game filter changed
GAME=$(cat "$RT/game" 2>/dev/null)
case "$GAME" in
	tcp) PORTS_TCP="{80,443,1024:65535}" ;;
	udp) PORTS_UDP="{443,1024:65535}" ;;
	all) PORTS_TCP="{80,443,1024:65535}"; PORTS_UDP="{443,1024:65535}" ;;
esac

# only packets with the address of the physical interface: a VPN that routes 0/1 and 128.0/1 through
# its tunnel keeps the default route, and its packets sent past the tunnel would be dropped.
# $1=1: IPv6 goes to utunws too; otherwise IPv6 web traffic is rejected and browsers fall back to IPv4 at once.
# pfctl -f warns about the main ruleset on every load
load_rules()
{
	{
		echo "pass out quick route-to (utun50 10.77.0.2) inet proto tcp from ($IFACE) to any port $PORTS_TCP user { >root } no state"
		echo "pass out quick route-to (utun50 10.77.0.2) inet proto udp from ($IFACE) to any port $PORTS_UDP user { >root } no state"
		if [ "$1" = 1 ]; then
			echo "pass out quick route-to (utun50 fd00:7a70::2) inet6 proto tcp from ($IFACE) to any port $PORTS_TCP user { >root } no state"
			echo "pass out quick route-to (utun50 fd00:7a70::2) inet6 proto udp from ($IFACE) to any port $PORTS_UDP user { >root } no state"
		else
			echo "block return out quick inet6 proto tcp from ($IFACE) to any port {80,443} user { >root }"
			echo "block return out quick inet6 proto udp from ($IFACE) to any port 443 user { >root }"
		fi
	} | /sbin/pfctl -a "$ANCHOR" -f - 2>/dev/null
}

v6_ok()
{
	local code
	code=$("$@" /usr/bin/curl -q -6 --noproxy '*' -s -o /dev/null -m 5 -w '%{http_code}' https://www.google.com/generate_204) &&
		[ "$code" = 204 ]
}

# IPv6 through utunws when there is IPv6 at all and a test request as an ordinary user passes.
# strategy tests (ZAPRET_NO_V6=1) skip it: it takes seconds, and IPv4 is enough for them
configure_network()
{
	V6=0
	if [ "$ZAPRET_NO_V6" != 1 ] && [ -n "$GATEWAY6_MAC" ] && v6_ok &&
		/sbin/ifconfig utun50 inet6 fd00:7a70::1 fd00:7a70::2 prefixlen 128 2>/dev/null; then
		V6=1
	fi
	load_rules $V6 || exit 1
	if [ $V6 = 1 ] && ! v6_ok sudo -u nobody; then
		echo "IPv6 через utunws не работает, IPv6-сайты пойдут по IPv4" >&2
		V6=0
		load_rules 0 || exit 1
	fi
	echo $V6 > /var/run/zapret-macos.nfqws-ipv6
}
configure_network
echo "${GAME:-off}" > /var/run/zapret-macos.nfqws-game
touch /var/run/zapret-macos.nfqws-ready
# every start is logged: diagnostics and repair see a service that starts over and over (crash_loop)
echo "$(date '+%F %T') движок запущен: $IFACE, шлюз $GATEWAY" >&2

# Worker initialization happens while the current reader is still active.
# Only after the new worker reports readiness does it wait for the old PID.
handoff()
{
	local i=0
	spawn_worker "$ENGINE_PID" 8>"$HANDOFF" || return 1
	while [ ! -s "$HANDOFF" ]; do
		i=$((i + 1))
		kill -0 "$NEXT_PID" 2>/dev/null && [ "$i" -lt 250 ] || return 1
		sleep 0.02
	done
	[ "$(cat "$HANDOFF")" = R ] && kill -0 "$NEXT_PID" 2>/dev/null || return 1
	stop_worker "$ENGINE_PID"
	ENGINE_PID=$NEXT_PID
	NEXT_PID=
	echo "$$ $ENGINE_PID" > "$GUARD_OWNER"
	if [ "$ZAPRET_HANDOFF_V2" = 1 ]; then
		i=0
		while [ "$(cat "$HANDOFF")" != RA ]; do
			i=$((i + 1))
			kill -0 "$ENGINE_PID" 2>/dev/null && [ "$i" -le 200 ] || exit 1
			sleep 0.02
		done
	fi
	rm -f "$HANDOFF"
	kill -0 "$ENGINE_PID" 2>/dev/null || exit 1
}

reload()
{
	rm -f /var/run/zapret-macos.nfqws-ready
	if [ "$ZAPRET_SHARED_UTUN" = 1 ]; then
		if handoff; then
			touch /var/run/zapret-macos.nfqws-ready
			return
		fi
		stop_worker "$NEXT_PID"
		NEXT_PID=
		rm -f "$HANDOFF"
		echo "worker initialization failed; current worker retained" >&2
		kill -0 "$ENGINE_PID" 2>/dev/null || exit 1
		touch "$RT/handoff.failed"
		touch /var/run/zapret-macos.nfqws-ready
		return
	fi
	stop_worker "$ENGINE_PID"
	start_engine || exit 1
	[ $V6 = 1 ] && /sbin/ifconfig utun50 inet6 fd00:7a70::1 fd00:7a70::2 prefixlen 128 2>/dev/null
	# the rules name utun50, which is a new interface now
	load_rules $V6 || exit 1
	touch /var/run/zapret-macos.nfqws-ready
}

# another network (Wi-Fi, a cable, waking up, a VPN that took the default route): the engine starts
# again for it, without the rest of the setup. meanwhile the rules are gone and traffic goes as it is;
# while there is no network with a gateway (offline, a full VPN) the script waits for one
renet()
{
	rm -f /var/run/zapret-macos.nfqws-ready
	/sbin/pfctl -a "$ANCHOR" -F all >/dev/null 2>&1
	stop_worker "$ENGINE_PID"
	if [ "$ZAPRET_NO_V6" != 1 ] && [ "$CONF" = "$RT/nfqws.conf" ]; then profile_remember; fi
	touch /var/run/zapret-macos.nfqws-waiting
	until detect_net; do
		sleep 2 7>&- 9>&- &
		wait $!
	done
	rm -f /var/run/zapret-macos.nfqws-waiting
	start_engine || exit 1
	configure_network
	touch /var/run/zapret-macos.nfqws-ready
	echo "$(date '+%F %T') сеть сменилась: $IFACE, шлюз $GATEWAY" >&2
}

# The capture descriptor can only be opened before dropping privileges.
# Warm a replacement, preserving the old reader if the new capture fails.
recover_capture()
{
	local pid status _
	[ "$ZAPRET_SHARED_UTUN" = 1 ] && [ -s "$STATS" ] && [ "$SECONDS" -ge "$capture_next" ] || return 0
	read -r pid status _ < "$STATS" || return 0
	[ "$pid" = "$ENGINE_PID" ] && [ "$status" = -1 ] || return 0
	capture_next=$((SECONDS + capture_delay))
	if ZAPRET_REQUIRE_CAPTURE=1 handoff; then
		echo "capture restored" >&2
		capture_delay=10
	else
		stop_worker "$NEXT_PID"
		NEXT_PID=
		rm -f "$HANDOFF"
		[ "$capture_delay" -ge 120 ] || capture_delay=$((capture_delay * 2))
		[ "$capture_delay" -le 120 ] || capture_delay=120
	fi
}

route_changed()
{
	read_route "$1"
	[ "$route_iface" != "$IFACE" ] || [ "$route_gateway" != "$GATEWAY" ]
}

# Optional local soak test. No network identifiers, packet data or history.
sample_worker()
{
	local now rss cpu pid capture retries failures until_epoch
	[ "$SECONDS" -ge "$sample_next" ] || return 0
	sample_next=$((SECONDS + 600))
	[ -s "$RT/measure-until" ] && [ -s "$STATS" ] || return 0
	now=$(date +%s)
	read -r until_epoch < "$RT/measure-until" || return 0
	[[ $until_epoch =~ ^[0-9]+$ ]] && [ "$now" -lt "$until_epoch" ] || return 0
	read -r pid capture retries failures < "$STATS" || return 0
	[ "$pid" = "$ENGINE_PID" ] || return 0
	read -r rss cpu <<< "$(LC_ALL=C ps -p "$ENGINE_PID" -o rss=,%cpu=)"
	[[ $rss =~ ^[0-9]+$ && $cpu =~ ^[0-9.]+$ && $capture =~ ^-?[01]$ && $retries =~ ^[0-9]+$ && $failures =~ ^[0-9]+$ ]] || return 0
	echo "$now $pid $rss $cpu $capture $retries $failures" >> "$RT/worker-samples"
}

sample_next=0
net_ticks=0
capture_next=0
capture_delay=10
while true; do
	if [ $RENET = 1 ]; then RENET=0; RELOAD=0; renet
	elif [ $RELOAD = 1 ]; then RELOAD=0; reload; fi
	kill -0 "$ENGINE_PID" 2>/dev/null || exit 1
	# in the background: a signal interrupts wait, not sleep
	sleep 2 7>&- 9>&- &
	wait $!
	# A different router can have the same default address on the same Wi-Fi interface.
	net_ticks=$((net_ticks + 1))
	[ "$RENET" = 0 ] && [ "$RELOAD" = 0 ] || continue
	if route_changed "$(route_get)"; then
		# Ignore one incomplete routing snapshot during a Wi-Fi transition.
		if [ -z "$route_iface" ] || [ -z "$route_gateway" ]; then
			sleep 0.25 7>&- 9>&-
			route_changed "$(route_get)" || continue
		fi
		renet
	elif [ "$net_ticks" -ge 5 ]; then
		net_ticks=0
		mac=$(/usr/sbin/arp -n "$GATEWAY" 2>/dev/null | awk '/ at /{print $4; exit}')
		case "$mac" in *:*:*:*:*:*) [ "$mac" = "$GATEWAY_MAC" ] || { renet; continue; } ;; esac
		if [ "$(route_get -inet6 | awk '/gateway:/{print $2; exit}')" != "$GATEWAY6" ]; then renet; fi
	fi
	recover_capture
	sample_worker
done
