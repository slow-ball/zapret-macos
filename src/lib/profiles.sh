# shellcheck shell=bash
# Loaded by the service and watchdog. Keys also bind saved indexes to the exact rung order.
profile_enter()
{
	local key last legacy dir="$RT/network-profiles" state="$RT/lists/ladder.txt"
	[ -f "$RT/autofix" ] && [ ! -e "$RT/check.lock" ] && [ ! -e "$RT/pack.pending" ] || return 0
	[ "$CONF" = "$RT/nfqws.conf" ] && grep -q '^--ladder=' "$CONF" || return 0
	[ -n "$IFACE" ] && [ -n "$GATEWAY_MAC" ] && [ -s "$RT/lists/ladder-rungs.txt" ] || return 0
	key=$({
		printf '%s\n' "$IFACE" "$GATEWAY_MAC"
		[ -z "$GATEWAY" ] || printf '%s\n' "$GATEWAY"
		[ -z "$PROFILE_DHCP" ] || printf '%s\n' "$PROFILE_DHCP"
		cat "$RT/lists/ladder-rungs.txt"
	} | shasum -a 256 | cut -d' ' -f1)
	[[ $key =~ ^[0-9a-f]{64}$ ]] || return 1
	mkdir -p -m 700 "$dir" || return 1
	last=$(cat "$dir/current" 2>/dev/null)
	[ "$key" != "$last" ] || return 0
	[ -f "$state" ] && [ ! -L "$state" ] || return 0
	# Keep the old interface/router profile on the first visit after upgrading.
	if [ -n "$last" ] && [ ! -f "$dir/$key.state" ]; then
		legacy=$({ printf '%s\n' "$IFACE" "$GATEWAY_MAC"; cat "$RT/lists/ladder-rungs.txt"; } | shasum -a 256 | cut -d' ' -f1)
		if [ "$last" = "$legacy" ]; then
			echo "$key" > "$dir/current"
			return
		fi
	fi
	if [ -f "$dir/$key.state" ]; then
		cat "$dir/$key.state" > "$state" || return 1
	elif [ -n "$last" ]; then
		: > "$state" || return 1
	fi
	echo "$key" > "$dir/current"
}

profile_remember()
{
	local key dir="$RT/network-profiles" state="$RT/lists/ladder.txt"
	[ -f "$RT/autofix" ] && grep -q '^--ladder=' "$RT/nfqws.conf" || return 0
	[ -f "$dir/current" ] && [ ! -e "$RT/check.lock" ] && [ ! -e "$RT/pack.pending" ] || return 0
	[ -s "$state" ] && [ ! -L "$state" ] || return 0
	key=$(cat "$dir/current")
	[[ $key =~ ^[0-9a-f]{64}$ ]] || return 1
	local tmp
	tmp=$(mktemp "$dir/save.XXXXXX") || return 1
	awk 'NF!=2 || length($1)>255 || $2 !~ /^[0-9]+$/ || NR>4096 {exit 1} {print $1, $2}' "$state" > "$tmp" &&
		[ -s "$tmp" ] && [ "$key" = "$(cat "$dir/current")" ] &&
		mv "$tmp" "$dir/$key.state" || { rm -f "$tmp"; return 1; }
	find "$dir" -name '*.state' -mtime +30 -delete
}
