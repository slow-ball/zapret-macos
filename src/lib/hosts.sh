# shellcheck shell=bash
# zapret.sh: /etc/hosts — the address of a site a provider's dead cache doesn't give. Sourced by
# src/zapret.sh, which defines the constants.
#
# A provider sometimes answers a blocked site with a stub (0.0.0.0, a page of its own) and keeps that
# answer in its cache for a day. The site then doesn't open at all, and no trick helps: the browser
# never reaches the server. An address written into /etc/hosts is taken before any DNS. It is a crutch:
# a CDN address changes, so every address is checked — it must serve the site right now — and can be
# dropped any time. The entries live between marks, apart from the rest of the file.

# the entries zapret added: "<address> <name>" lines between its marks
hosts_ours() { awk -v o="$HOSTS_OPEN" -v c="$HOSTS_CLOSE" '$0 == o { f = 1; next } $0 == c { f = 0; next } f' "$HOSTS_FILE" 2>/dev/null; }
hosts_count() { hosts_ours | grep -c .; }

# stdin: the new entries; the rest of the file stays as it is. the file keeps its inode (a temp file is
# copied over it): every lookup on the Mac reads it, and a replaced file is a new one for the resolver
hosts_write()
{
	local tmp entries
	tmp=$(mktemp)
	[ -s "$HOSTS_FILE" ] || { rm -f "$tmp"; return 1; }
	awk -v o="$HOSTS_OPEN" -v c="$HOSTS_CLOSE" '
		$0 == o { if (seen++) bad=1; opened=1 }
		$0 == c { if (!opened) bad=1; opened=0 }
		END { exit (opened || bad) }' "$HOSTS_FILE" || { rm -f "$tmp"; return 1; }
	entries=$(cat)
	{
		awk -v o="$HOSTS_OPEN" -v c="$HOSTS_CLOSE" '$0 == o { f = 1; next } $0 == c { f = 0; next } !f' "$HOSTS_FILE"
		# the block last: it is ours, and the first answer of a name is the one that counts
		if [ -n "$entries" ]; then
			printf '%s\n' "$HOSTS_OPEN"
			printf '%s\n' "$entries"
			printf '%s\n' "$HOSTS_CLOSE"
		fi
	} > "$tmp" || { rm -f "$tmp"; return 1; }
	cp -p "$HOSTS_FILE" "$HOSTS_BAK" 2>/dev/null
	cat "$tmp" > "$HOSTS_FILE" || { rm -f "$tmp"; return 1; }
	rm -f "$tmp"
	return 0
}

# the address of a name in the block, nothing if there is none
hosts_ip() { hosts_ours | awk -v d="$1" '$2 == d { print $1; exit }'; }

# a name with an address in the block: what was there for the name replaces
hosts_set()
{
	{ hosts_ours | awk -v d="$2" '$2 != d'; printf '%s %s\n' "$1" "$2"; } | hosts_write
}

# a name out of the block
hosts_drop() { hosts_ours | awk -v d="$1" '$2 != d' | hosts_write; }

# the address of a name from Cloudflare's DNS over HTTPS: the provider's own answer may be a stub.
# digits only: a CNAME answer is a name, not an address
doh_ip()
{
	curl -fsS -m 6 -H 'accept: application/dns-json' "https://cloudflare-dns.com/dns-query?name=$1&type=A" 2>/dev/null |
		grep -o '"data":"[0-9][0-9.]*"' | head -1 | cut -d'"' -f4
}

# the address really serves the site: an answer of https from it, a page or a redirect
ip_serves()
{
	local code
	code=$(curl -q --noproxy '*' -s -o /dev/null -m 8 --resolve "$2:443:$1" -w '%{http_code}' "https://$2/")
	[[ $code =~ ^[23][0-9][0-9]$ ]]
}

# the names the tests use and a dead cache breaks most; a stub or a missing answer gets the address of
# DoH, and only one that serves the site right now. true when something was written
# Only exact, automatically inserted pairs are eligible. Older and edited entries stay manual.
hosts_maintain()
{
	local d old sys pub
	for d in www.youtube.com redirector.googlevideo.com discord.com; do
		[ -s "$RT/hosts-auto-$d" ] || continue
		old=$(cat "$RT/hosts-auto-$d")
		if [ "$old" != "$(hosts_ip "$d")" ]; then rm -f "$RT/hosts-auto-$d"; continue; fi
		sys=$(dig +short +time=2 +tries=1 "$d" A 2>/dev/null | grep -E '^[0-9.]+$' | head -1)
		if [ -n "$sys" ] && ! is_stub "$sys" && ip_serves "$sys" "$d"; then
			hosts_drop "$d" || continue
			rm -f "$RT/hosts-auto-$d"
		elif ! ip_serves "$old" "$d"; then
			pub=$(doh_ip "$d")
			[ -n "$pub" ] && ! is_stub "$pub" && ip_serves "$pub" "$d" || continue
			hosts_set "$pub" "$d" || continue
			echo "$pub" > "$RT/hosts-auto-$d"
		else
			continue
		fi
		dscacheutil -flushcache 2>/dev/null
	done
	return 0
}

hosts_fix()
{
	local d sys pub added=0
	for d in www.youtube.com redirector.googlevideo.com discord.com; do
		sys=$(dig +short +time=2 +tries=1 "$d" A 2>/dev/null | grep -E '^[0-9.]+$' | head -1)
		[ -z "$(hosts_ip "$d")" ] || continue
		# a good answer stays: a pinned address is a crutch
		[ -n "$sys" ] && ! is_stub "$sys" && continue
		pub=$(doh_ip "$d")
		[ -n "$pub" ] || continue
		is_stub "$pub" && continue
		ip_serves "$pub" "$d" || continue
		hosts_set "$pub" "$d" || continue
		echo "$pub" > "$RT/hosts-auto-$d"
		added=$((added + 1))
	done
	if [ $added -gt 0 ]; then
		dscacheutil -flushcache 2>/dev/null
		killall -HUP mDNSResponder 2>/dev/null
		return 0
	fi
	return 1
}

cmd_hosts()
{
	case "$1" in
		""|list)
			if [ "$(hosts_count)" = 0 ]; then
				say "В hosts адресов сайтов нет"
			else
				say "%sАдреса сайтов в hosts%s" "${B}" "${N}"
				hosts_ours | while read -r ip d; do printf '  %-15s %s\n' "$ip" "$d"; done
			fi
			;;
		add)
			shift
			need_root hosts add "$@"
			hosts_add "$1" "$2"
			;;
		remove|rm)
			shift
			need_root hosts remove "$@"
			local d
			d=$(host_of "$1")
			[ -n "$d" ] || die "Не похоже на адрес сайта: %s" "$1"
			hosts_drop "$d" || die "Не удалось записать /etc/hosts"
			dscacheutil -flushcache 2>/dev/null
			killall -HUP mDNSResponder 2>/dev/null
			ok "%s убран из hosts" "$d"
			;;
		fix)
			need_root hosts fix
			if hosts_fix; then ok "адреса сайтов прописаны в hosts"; else say "Подмены адресов нет — hosts не нужен"; fi
			;;
		test)
			shift
			hosts_test "$1"
			;;
		*) die "hosts: list, add, remove, fix, test" ;;
	esac
}

hosts_add()
{
	local d ip
	d=$(host_of "$1")
	[ -n "$d" ] || die "Не похоже на адрес сайта: %s" "$1"
	ip=$2
	if [ -z "$ip" ]; then
		ip=$(doh_ip "$d")
		[ -n "$ip" ] || die "DNS 1.1.1.1 не ответил на %s" "$d"
	fi
	[[ $ip =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || die "Не похоже на адрес: %s" "$ip"
	is_stub "$ip" && die "Это заглушка провайдера, а не адрес сайта: %s" "$ip"
	# a pinned address is a crutch: it must serve the site right now
	ip_serves "$ip" "$d" || die "Адрес %s не отдаёт %s — не прописываю" "$ip" "$d"
	hosts_set "$ip" "$d" || die "Не удалось записать /etc/hosts"
	case "$d" in www.youtube.com|redirector.googlevideo.com|discord.com) rm -f "$RT/hosts-auto-$d" ;; esac
	ok "%s → %s в hosts" "$d" "$ip"
	dscacheutil -flushcache 2>/dev/null
	killall -HUP mDNSResponder 2>/dev/null
}

# where a name really resolves, for hosts test
hosts_test()
{
	local d sys pub ip
	d=$(host_of "$1")
	[ -n "$d" ] || die "Не похоже на адрес сайта: %s" "$1"
	ip=$(hosts_ip "$d")
	sys=$(dig +short +time=2 +tries=1 "$d" A 2>/dev/null | grep -E '^[0-9.]+$' | head -1)
	pub=$(doh_ip "$d")
	[ -n "$ip" ] && say "  hosts: %s" "$ip"
	[ -n "$sys" ] && say "  DNS провайдера: %s" "$sys"
	[ -n "$pub" ] && say "  DNS 1.1.1.1: %s" "$pub"
	if [ -n "$ip" ] && ip_serves "$ip" "$d"; then ok "%s открывается с адреса из hosts" "$d"
	elif [ -n "$ip" ]; then bad "адрес %s из hosts больше не отдаёт %s — убрать: hosts remove %s" "$ip" "$d" "$d"
	elif [ -n "$sys" ] && is_stub "$sys"; then bad "DNS провайдера подменяет %s — hosts fix" "$d"
	else ok "%s: подмены нет" "$d"; fi
}
