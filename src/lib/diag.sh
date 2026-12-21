# shellcheck shell=bash
# zapret.sh: diagnostics. Sourced by src/zapret.sh, which defines the constants.

# with diag --tags: a fix for the line above, as a button in the app (see fixes in Model.swift)
hint() { [ "$DIAG_TAGS" = 1 ] && echo "    @fix $1"; return 0; }

# the engine's tunnel really carries the traffic of programs: tcpdump counts packets with data (PSH)
# while a request goes as nobody through pf. rules that didn't load leave utun50 silent, and every
# strategy then looks broken. true when tcpdump isn't there: nothing to tell
intercept_alive()
{
	command -v tcpdump >/dev/null 2>&1 || return 0
	local dump ok=1 i p
	dump=$(mktemp)
	tcpdump -i utun50 -n -q -l -c 4 'tcp[tcpflags] & tcp-push != 0' > "$dump" 2>/dev/null &
	p=$!
	sleep 0.3
	sudo -u nobody curl -q --noproxy '*' -s -o /dev/null -m 6 https://www.youtube.com/ 2>/dev/null
	for i in $(seq 20); do [ -s "$dump" ] && { ok=0; break; }; sleep 0.1; done
	kill "$p" 2>/dev/null
	wait "$p" 2>/dev/null
	rm -f "$dump"
	return $ok
}

# how many times the engine's service started in the last ten minutes (run.sh logs every start): a
# service that starts over and over is killed right after (a broken engine file, a network that keeps
# changing), and no strategy can work that way
engine_starts()
{
	local since
	since=$(date -v-10M '+%F %T' 2>/dev/null)
	[ -n "$since" ] || { echo 0; return; }
	awk -v s="$since" '$0 >= s && /движок запущен/ { n++ } END { print n + 0 }' "$NQ_LOG" 2>/dev/null
}
crash_loop() { [ "$(engine_starts)" -ge 4 ]; }

# another program listens on the port of the Telegram proxy: ours can't (Flowseal's app takes 1443
# too, and anything else may take it after a restart)
telegram_port_foreign()
{
	telegram_on || return 1
	local port pid
	port=$(telegram_port)
	while IFS= read -r pid; do
		[ -n "$pid" ] || continue
		ps -p "$pid" -o comm= 2>/dev/null | grep -q 'zapret-tg' || return 0
	done < <(lsof -nP -iTCP:"$port" -sTCP:LISTEN -t 2>/dev/null)
	return 1
}

# the system proxy points at this Mac and nothing listens on that port: a leftover of a tool that was
# removed, and every browser still asks it for pages. prints the port
dead_proxy()
{
	local port
	port=$(scutil --proxy 2>/dev/null | awk '
		$1 == "HTTPEnable" { he = $3 } $1 == "HTTPProxy" { h = $3 } $1 == "HTTPPort" { hp = $3 }
		$1 == "HTTPSEnable" { se = $3 } $1 == "HTTPSProxy" { s = $3 } $1 == "HTTPSPort" { sp = $3 }
		$1 == "SOCKSEnable" { ke = $3 } $1 == "SOCKSProxy" { k = $3 } $1 == "SOCKSPort" { kp = $3 }
		END {
			if (he == 1 && (h == "127.0.0.1" || h == "::1") && hp != "") print hp
			else if (se == 1 && (s == "127.0.0.1" || s == "::1") && sp != "") print sp
			else if (ke == 1 && (k == "127.0.0.1" || k == "::1") && kp != "") print kp
		}')
	[ -n "$port" ] || return 1
	nc -z 127.0.0.1 "$port" 2>/dev/null && return 1
	echo "$port"
}

# a big upload to a site that isn't blocked, through the running engine (as nobody, like any app): the provider
# freezes a connection to foreign hosting it can't name after its first ~16 KB — what a trick on every site does
upload_ok()
{
	local f code
	f=$(mktemp /tmp/zapret-upload.XXXXXX)
	head -c 262144 /dev/urandom > "$f"
	chmod 644 "$f"
	code=$(sudo -u nobody curl -s -o /dev/null -m 10 -X POST --data-binary @"$f" -w '%{http_code}' https://speed.cloudflare.com/__up)
	rm -f "$f"
	[ "$code" = 200 ]
}

engine_diag()
{
	local owner pid worker state retries failures uptime rss stamp
	stamp=$(pack_stamp)
	[ -n "$stamp" ] || stamp=$(cat "$RT/nfqws/windows-version" 2>/dev/null)
	[ -z "$stamp" ] || ok "Стратегии · %s" "$stamp"
	[ -s /var/run/zapret-macos.guard ] || return 0
	read -r owner pid < /var/run/zapret-macos.guard || return 0
	[[ $owner =~ ^[0-9]+$ && $pid =~ ^[0-9]+$ ]] || return 0
	read -r uptime rss <<< "$(ps -p "$pid" -o etime=,rss= 2>/dev/null)"
	[[ $rss =~ ^[0-9]+$ ]] || return 0
	ok "Процесс · %s, память %s МБ" "$uptime" "$((rss / 1024))"
	say "  Запусков службы за 10 минут · %s" "$(engine_starts)"
	[ -s /var/run/zapret-macos.worker ] || return 0
	read -r worker state retries failures < /var/run/zapret-macos.worker || return 0
	[ "$worker" = "$pid" ] && [[ $retries =~ ^[0-9]+$ && $failures =~ ^[0-9]+$ ]] || return 0
	case "$state" in
		1) ok "Входящие пакеты · наблюдение работает" ;;
		-1) warn "Входящие пакеты · наблюдение недоступно" ;;
	esac
	if [ "$failures" = 0 ]; then ok "Отправка · повторов %s, ошибок %s" "$retries" "$failures"
	else warn "Отправка · повторов %s, ошибок %s" "$retries" "$failures"; fi
}

cmd_diag()
{
	need_root diag "$@"
	[ "$1" = --tags ] && DIAG_TAGS=1
	local u p rv tg_result
	echo "${B}zapret-macos $VERSION${N}, macOS $(sw_vers -productVersion), $(uname -m)"
	echo

	echo "${B}zapret${N}"
	if installed; then ok "установлен"; else bad "не установлен — запустить zapret.command"; fi
	if running; then ok "работает, стратегия: %s" "$(current)"; else bad "не запущен"; hint start; fi
	if autostart_on; then ok "автозапуск включён"; else warn "автозапуск выключен"; fi
	if watchdog_on; then ok "автопочинка включена"; else say "  %s· автопочинка выключена%s" "${D}" "${N}"; fi
	if autoupdate_on; then ok "автообновление включено"; else say "  %s· автообновление выключено%s" "${D}" "${N}"; fi
	if telegram_on; then
		local last_reply reason
		last_reply=$(awk '$1 == "active-reply" && $2 ~ /^[0-9]+$/ {print $2}' "$TG_STATE" 2>/dev/null | tail -1)
		if [ -n "$last_reply" ]; then say "Последний ответ активной сессии Telegram · %s" "$(date -r "$last_reply" '+%Y-%m-%d %H:%M:%S')"; fi
		reason=$(grep -F 'WebSocket heartbeat timed out' /var/log/zapret-macos-telegram.log 2>/dev/null | tail -1)
		[ -z "$reason" ] || say "    %s" "$reason"
		if ! telegram_running; then
			bad "прокси для Telegram не запущен — включить заново"; hint telegram
		elif telegram_port_foreign; then
			bad "порт %s занят другой программой — прокси не может слушать" "$(telegram_port)"; hint repair
		elif tg_result=$(telegram_test 2>&1); then
			ok "Telegram отвечает через прокси (127.0.0.1:%s)" "$(telegram_port)"
		else
			bad "прокси для Telegram запущен, но Telegram через него не отвечает"; hint telegram
			[ -z "$tg_result" ] || say "    MTProto: %s" "$tg_result"
			telegram_paths
		fi
		flowseal_tg_running && { warn "запущено приложение TG WS Proxy — его лучше закрыть, прокси уже встроен"; hint quit-flowseal; }
	fi
	case "$(scope)" in
		all)   ok "обрабатываются все сайты" ;;
		smart) ok "умный режим: найдено сайтов %s, своих стратегий %s" "$(count_entries "$AUTO_LIST")" "$(count_entries "$SITES")" ;;
		*)     ok "обрабатываются YouTube, Discord и свои списки" ;;
	esac
	if pfctl -s info 2>/dev/null | grep -q 'Status: Enabled'; then ok "файрвол pf включён"; else bad "файрвол pf выключен — перезапустить стратегию"; hint restart; fi
	if pfctl -a $NQ_ANCHOR -s rules 2>/dev/null | grep -q route-to; then
		ok "трафик заворачивается в nfqws (utun50)"
		# the rules are there — but do packets really come back through the tunnel?
		if running && ! vpn_pause; then
			if intercept_alive; then ok "движок видит трафик"; else bad "движок не видит трафик — перезапустить стратегию"; hint restart; fi
		fi
	elif running; then
		bad "правила pf для nfqws не загружены — перезапустить стратегию"; hint restart
	fi
	if [ -f "$RT/engine-paused" ]; then bad "Повторные запуски приостановлены. Включите zapret или верните предыдущий пакет."
	elif crash_loop; then bad "движок перезапускался %s раз за 10 минут — поставить его заново" "$(engine_starts)"; hint repair; fi
	echo

	say "%sСостояние движка%s" "${B}" "${N}"
	if nfqws_installed; then ok "движок nfqws (%s)" "$NQ_TAG"; else bad "движок nfqws не установлен — перезапустить стратегию"; hint restart; fi
	engine_diag
	echo
	say "%sСеть%s" "${B}" "${N}"
	if vpn_active && vpn_keep; then
		ok "включён VPN — zapret работает с трафиком мимо тоннеля"
	elif vpn_active; then
		warn "включён VPN — пока он работает, zapret не участвует"; hint vpn
	else
		ok "VPN не обнаружен"
	fi
	if scutil --proxy | grep -qE '(HTTP|HTTPS|SOCKS)Enable : 1'; then
		if p=$(dead_proxy); then
			warn "системный прокси 127.0.0.1:%s не отвечает — трафик идёт мимо zapret" "$p"; hint proxy-off
		else
			warn "в системе настроен прокси — трафик может идти мимо zapret"; hint proxy-settings
		fi
	else
		ok "системный прокси не настроен"
	fi
	if running && ! vpn_active; then
		if upload_ok; then
			ok "большие загрузки на зарубежные сайты проходят"
		elif [ "$(scope)" = all ]; then
			bad "загрузки на зарубежные сайты зависают: режим «Все сайты» прячет и незаблокированные сайты"; hint smart
		else
			bad "загрузки на зарубежные сайты зависают"
		fi
	fi
	for p in spoofdpi ciadpi byedpi goodbyedpi warp-svc sing-box xray v2ray mihomo clash hiddify nekoray; do
		pgrep -qix "$p" && { warn "запущен %s — может конфликтовать с zapret" "$p"; hint monitor; }
	done
	if ifconfig | grep -q 'inet6 2[0-9a-f]*:'; then
		if [ "$(cat /var/run/zapret-macos.nfqws-ipv6 2>/dev/null)" = 1 ]; then
			ok "есть IPv6 — nfqws обрабатывает и его"
		else
			ok "есть IPv6 — nfqws его не обрабатывает, сайты открываются по IPv4"
		fi
	fi
	u=$(dig +short +time=2 +tries=1 www.youtube.com 2>/dev/null | grep -E '^[0-9.]+$' | tail -1)
	case "$u" in
		"") warn "DNS не ответил на www.youtube.com" ;;
		0.0.0.0|127.*|10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) bad "DNS подменяет YouTube (%s) — указать 1.1.1.1 / 8.8.8.8 в настройках сети" "$u"; hint hosts ;;
		*) ok "DNS отвечает нормально (%s)" "$u" ;;
	esac
	# the addresses zapret itself put into /etc/hosts (hosts): the way around a provider's dead cache
	if [ "$(hosts_count)" -gt 0 ]; then say "  %s· адресов сайтов в hosts: %s%s" "${D}" "$(hosts_count)" "${N}"; fi
	echo

	say "%sДоступность (как в браузере)%s" "${B}" "${N}"
	for p in https://www.youtube.com/ https://redirector.googlevideo.com/generate_204 https://discord.com/; do
		if as_user curl -q --noproxy '*' -fs -o /dev/null -m 8 "$p"; then ok "%s" "$p"; else bad "%s" "$p"; hint check; fi
	done
	if stun_ok user; then ok "UDP (STUN)"; else bad "UDP (STUN) — подобрать стратегию"; hint check; fi
	echo

	rv=$(remote_version)
	if newer "$rv" "$VERSION"; then warn "доступно обновление: %s" "$rv"; hint update; elif [ -n "$rv" ]; then ok "последняя версия"; fi
	echo

	say "%sБраузеры%s %s(если YouTube всё равно тормозит — и перезапустить браузер)%s" "${B}" "${N}" "${D}" "${N}"
	if [ -d "/Applications/Google Chrome.app" ]; then
		say "  · Chrome: выключить «Безопасный DNS» (Настройки → Конфиденциальность → Безопасность)"; hint chrome-dns
		say "  · Chrome: выключить QUIC (chrome://flags/#enable-quic → Disabled)"; hint chrome-quic
	fi
	say "  · Safari: выключить iCloud Private Relay"; hint relay
}
