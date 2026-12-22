# shellcheck shell=bash
# zapret.sh: DNS. Sourced by src/zapret.sh, which defines the constants.

# encrypted DNS of other people for services that are closed to Russia (neural networks and the like):
# for those they answer with the addresses of their servers abroad, other sites resolve as usual.
# id|name|DoH URL|addresses for the first connection|identifiers of the profiles on their own site
dns_providers()
{
	cat <<'EOF2'
webshift|WebShift DNS|https://d.webshiftvpn.ru/dns-query|31.31.207.68|ru.webshiftvpn.dns
dnsai|DNS-AI|https://dns.dns-ai.ru/dns-query|194.87.196.13 45.151.102.219|ru.dns-ai.profile
magicdns|MagicDNS|https://dns.magicdns.ru/dns-query|217.144.190.216 109.120.187.249|ru.magicdns.dns.doh.main ru.magicdns.dns.dot.main
malw|Malw.link|https://dns.malw.link/dns-query|179.254.166.171 164.5.224.81|com.notjakob.apple-dns.3be4b4f7-2416-4264-874d-685deb49e9fa
geodema|Geodema DNS|https://dns.geodema.love/dns-query|2.27.169.10 2.27.169.11|love.geodema.dns.encrypted-dns
EOF2
}

dns_field() { dns_providers | awk -F'|' -v id="$1" -v n="$2" '$1 == id { print $n; exit }'; }

# identifiers of the installed configuration profiles (profiles needs root for the computer level)
installed_profiles() { profiles list 2>/dev/null | sed -n 's/.*profileIdentifier: *//p'; }

# the provider whose profile is installed, ours or from its site; nothing if none
dns_active()
{
	local ids id theirs t
	ids=$(installed_profiles)
	while IFS='|' read -r id _ _ _ theirs; do
		for t in "com.zapret-macos.dns.$id" $theirs; do
			printf '%s\n' "$ids" | grep -qxF -e "$t" && { echo "$id"; return; }
		done
	done < <(dns_providers)
}

# the same UUID for the same text, in the form of a random one (version 4): installing the profile again
# replaces it instead of adding another
dns_uuid()
{
	printf '%s' "$1" | shasum | cut -c1-32 | tr a-f A-F |
		sed -E 's/(.{8})(.{4}).(.{3}).(.{3})(.{12})/\1-\2-4\3-8\4-\5/'
}

# the profile macOS installs for the whole system: DoH to the provider. $1 id, $2 file.
# PayloadScope System: at the level of the user macOS can't set up DNS ("couldn't create the VPN service")
dns_profile()
{
	local name url addrs a list="" u1 u2
	name=$(dns_field "$1" 2); url=$(dns_field "$1" 3); addrs=$(dns_field "$1" 4)
	for a in $addrs; do list="$list<string>$a</string>"; done
	u1=$(dns_uuid "zapret-dns-$1-settings")
	u2=$(dns_uuid "zapret-dns-$1")
	cat > "$2" <<EOF2
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>PayloadContent</key>
	<array>
		<dict>
			<key>DNSSettings</key>
			<dict>
				<key>DNSProtocol</key><string>HTTPS</string>
				<key>ServerURL</key><string>$url</string>
				<key>ServerAddresses</key><array>$list</array>
			</dict>
			<key>PayloadDisplayName</key><string>$name</string>
			<key>PayloadIdentifier</key><string>com.zapret-macos.dns.$1.settings</string>
			<key>PayloadType</key><string>com.apple.dnsSettings.managed</string>
			<key>PayloadUUID</key><string>$u1</string>
			<key>PayloadVersion</key><integer>1</integer>
		</dict>
	</array>
	<key>PayloadDisplayName</key><string>zapret: $name</string>
	<key>PayloadDescription</key><string>$(msg "Зашифрованный DNS %s для всей системы. Удалить — в zapret или здесь же." "$name")</string>
	<key>PayloadIdentifier</key><string>com.zapret-macos.dns.$1</string>
	<key>PayloadOrganization</key><string>zapret</string>
	<key>PayloadScope</key><string>System</string>
	<key>PayloadRemovalDisallowed</key><false/>
	<key>PayloadType</key><string>Configuration</string>
	<key>PayloadUUID</key><string>$u2</string>
	<key>PayloadVersion</key><integer>1</integer>
</dict>
</plist>
EOF2
}

# Only profiles created by this installation are eligible for removal.
dns_remove_others()
{
	local id
	while IFS='|' read -r id _; do
		[ "$id" = "$1" ] && continue
		profiles remove -identifier "com.zapret-macos.dns.$id" >/dev/null 2>&1 || :
	done < <(dns_providers)
}

dns_remove_ours() { dns_remove_others ""; }

# Plain DNS repair is distinct from a DoH profile. Preserve per-service settings.
dns_snapshot()
{
	local svc=$1 path previous
	[ -n "$svc" ] && [[ $svc != -* && $svc != *$'\n'* ]] || return 1
	mkdir -p -m 700 "$RT/dns-original" || return 1
	path=$RT/dns-original/$(printf '%s' "$svc" | shasum -a 256 | cut -d' ' -f1).txt
	previous=$(LC_ALL=C networksetup -getdnsservers "$svc") || return 1
	if [ "$previous" = $'1.1.1.1\n1.0.0.1\n8.8.8.8' ]; then return 0; fi
	case "$previous" in
		"There aren't any DNS Servers set on "*) previous=Empty ;;
		*) printf '%s\n' "$previous" | awk '!/^[a-fA-F0-9:.%]+$/ {exit 1}' || return 1 ;;
	esac
	printf '%s\n%s\n' "$svc" "$previous" > "$path.tmp" && mv "$path.tmp" "$path"
}

dns_restore()
{
	local path svc current server failed=0
	local -a servers
	for path in "$RT"/dns-original/*.txt; do
		[ -f "$path" ] && [ ! -L "$path" ] || continue
		IFS= read -r svc < "$path" || { failed=1; continue; }
		current=$(LC_ALL=C networksetup -getdnsservers "$svc") || { failed=1; continue; }
		if [ "$current" = $'1.1.1.1\n1.0.0.1\n8.8.8.8' ]; then
			servers=()
			while IFS= read -r server; do servers+=("$server"); done < <(tail -n +2 "$path")
			[ "${#servers[@]}" -gt 0 ] && networksetup -setdnsservers "$svc" "${servers[@]}" || { failed=1; continue; }
		fi
		rm -f "$path"
	done
	return "$failed"
}

# Probe the configured DoH endpoint with one A query for example.com. Verify the DNS header
# and require an answer, so a captive portal or an HTTP error page cannot count as DNS.
# Require a complete matching question and a complete IPv4 answer, not just ANCOUNT.
dns_valid_reply()
{
	od -An -v -tu1 "$1" | awk '
		function skipname(   len) {
			while (p<=n) {
				len=b[p++]
				if (!len) return 1
				if (len>=192) {
					if (p>n || (len-192)*256+b[p] >= p-2) return 0
					p++; return 1
				}
				if (len>63) return 0
				p+=len
			}
			return 0
		}
		{for (i=1;i<=NF;i++) b[++n]=$i}
		END {
			if (n<29 || b[1] || b[2] || b[3]<128 || b[3]>=136 || int(b[3]/2)%2 || b[4]%16 || b[5] || b[6]!=1) exit 1
			split("7 101 120 97 109 112 108 101 3 99 111 109 0 0 1 0 1",q)
			for (i=1;i<=17;i++) if (b[12+i]!=q[i]) exit 1
			count=b[7]*256+b[8]; p=30
			for (i=0;i<count;i++) {
				if (!skipname() || p+9>n) exit 1
				len=b[p+8]*256+b[p+9]
				if (!b[p] && b[p+1]==1 && !b[p+2] && b[p+3]==1 && len==4) ok=1
				p+=10+len
				if (p>n+1) exit 1
			}
			exit !ok
		}'
}

dns_probe()
{
	local url host addrs ip reply
	url=$(dns_field "$1" 3)
	[ -n "$url" ] || return 2
	host=${url#https://}; host=${host%%/*}
	addrs=$(dns_field "$1" 4)
	reply=$(mktemp) || return 1
	for ip in $addrs; do
		if curl -fsS --max-filesize 65535 --max-time 4 --resolve "$host:443:$ip" -H 'Accept: application/dns-message' \
			-o "$reply" "$url?dns=AAABAAABAAAAAAAAB2V4YW1wbGUDY29tAAABAAE" 2>/dev/null &&
			dns_valid_reply "$reply"; then
			rm -f "$reply"
			return 0
		fi
	done
	rm -f "$reply"
	return 1
}

# dns: public DNS 1.1.1.1 for the active connection (some providers answer YouTube with a stub).
# dns webshift|dnsai|magicdns|malw|geodema: that provider for the whole system — macOS installs the profile only after the
# user confirms it in System Settings, so the profile opens there. dns off: no provider.
# dns status [--json]
cmd_dns()
{
	case "$1" in
		"") dns_public ;;
		probe) dns_probe "$2" ;;
		status)
			need_root dns status "$2"
			local a pending
			pending=$(cat "$RT/dns.pending" 2>/dev/null)
			if [ -n "$pending" ] && installed_profiles | grep -qxF "com.zapret-macos.dns.$pending"; then
				dns_remove_others "$pending"
				rm -f "$RT/dns.pending"
			fi
			a=$(dns_active)
			if [ "$2" = --json ]; then
				printf '{"dns":%s,"name":%s}\n' "$(jstr "$a")" "$(jstr "$(dns_field "$a" 2)")"
			elif [ -n "$a" ]; then ok "DNS: %s" "$(dns_field "$a" 2)"
			else say "DNS: системный"; fi
			;;
		off)
			need_root dns off
			dns_restore || return 1
			rm -f "$RT/dns.pending"
			dns_remove_others ""
			dscacheutil -flushcache; killall -HUP mDNSResponder 2>/dev/null
			log "dns off"
			ok "DNS: системный"
			;;
		*)
			need_root dns "$1"
			[ -n "$(dns_field "$1" 1)" ] || die "dns: %s" "$(dns_providers | cut -d"|" -f1 | tr "\n" " ")off status"
			local f
			f=$(mktemp -d /tmp/zapret-dns.XXXXXX) || return 1
			chmod 711 "$f"
			f=$f/$1.mobileconfig
			dns_profile "$1" "$f"
			chown "$(console_user)" "$f"
			if [ "$(dns_active)" = "$1" ]; then rm -f "$f"; rmdir "$(dirname "$f")"; return 0; fi
			echo "$1" > "$RT/dns.pending"
			log "dns $1"
			# the profile appears in System Settings → Profiles (Device Management) and waits there
			as_user open "$f"
			sleep 1
			rm -f "$f"; rmdir "$(dirname "$f")"
			as_user open "x-apple.systempreferences:com.apple.Profiles-Settings.extension"
			say "Профиль %s открыт в Системных настройках: дважды щёлкнуть по нему и нажать «Установить»." "$(dns_field "$1" 2)"
			;;
	esac
}

# the active network service gets public DNS: some providers answer YouTube with a stub
dns_public()
{
	need_root dns
	local dev svc
	dev=$(route -n get default 2>/dev/null | awk '/interface:/ { print $2; exit }')
	svc=$(networksetup -listnetworkserviceorder | awk -v dev="$dev" '
		/^\([0-9]+\) / { name = $0; sub(/^\([0-9]+\) /, "", name) }
		index($0, "Device: " dev ")") { print name; exit }')
	[ -n "$svc" ] || die "Не удалось найти активное подключение"
	dns_snapshot "$svc" || return 1
	networksetup -setdnsservers "$svc" 1.1.1.1 1.0.0.1 8.8.8.8 || die "Не удалось сменить DNS"
	dscacheutil -flushcache; killall -HUP mDNSResponder 2>/dev/null
	ok "DNS для «%s»: 1.1.1.1, 1.0.0.1, 8.8.8.8" "$svc"
}
