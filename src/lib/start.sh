# shellcheck shell=bash
# zapret.sh: install / apply. Sourced by src/zapret.sh, which defines the constants.

cmd_install()
{
	need_root install "$@"
	# files from a browser-downloaded ZIP are quarantined; one approval of zapret.command is enough
	xattr -dr com.apple.quarantine "$PROJECT" 2>/dev/null
	sync_runtime
	nfqws_install || die "Не удалось установить движок nfqws"
	blocked_update --force
	ok "zapret установлен в %s" "$RT"
	cmd_start "$DEFAULT_STRATEGY" || exit 1
	set_autostart on
	# it looks after itself from the start: both can be turned off in Settings
	touch "$RT/autofix" "$RT/autoupdate"
	# --no-app: the installation runs from the app itself
	[ "$1" = --no-app ] && return 0
	cmd_app || say "  %sПриложение можно поставить позже, пункт меню 7.%s" "${D}" "${N}"
}

cmd_start()
{
	need_root start "$@"
	installed || [ "$SRC" != "$RT" ] || die "zapret не установлен. Запустить zapret.command"
	if [ "$1" = --select-only ]; then
		[ -n "$2" ] && [[ $2 != *$'\n'* ]] && ! running && known_name "$2" || return 1
		printf '%s\n' "$2" > "$CURRENT"
		return
	fi
	local name=$1 auto=off was
	was=$(current)
	sync_runtime
	background_job
	trim_logs
	[ -n "$name" ] || name=$(current)
	# a strategy that is gone (a new Windows version dropped it) gives way to the default one
	if ! known_name "$name"; then
		[ -n "$name" ] && warn "стратегии «%s» больше нет — включаю «%s»" "$name" "$DEFAULT_STRATEGY"
		name=$DEFAULT_STRATEGY
	fi
	autostart_on && auto=on
	write_lists
	nfqws_install || die "Движок nfqws не установлен"
	local candidate backup=""
	candidate=$(mktemp "$RT/.candidate.XXXXXX") || return 1
	nfqws_conf "$name" "$candidate" || { rm -f "$candidate"; die "Нет стратегии «%s»" "$name"; }
	local r=0
	nfqws_dry_run "$candidate" || r=$?
	# killed by macOS (137): the binary was overwritten while it ran, a fresh copy starts again
	if [ $r = 137 ]; then
		log "$(msg "start: движок убит системой, ставлю заново")"
		rm -f "$RT/nfqws/bin/VERSION"
		nfqws_install >/dev/null && { nfqws_dry_run "$candidate"; r=$?; }
	fi
	[ $r = 0 ] || { rm -f "$candidate"; die "nfqws не принимает стратегию «%s»" "$name"; }
	if [ -n "$was" ] && [ -s "$RT/nfqws.conf" ] && running; then
		backup=$(mktemp "$RT/.previous.XXXXXX") && cp -p "$RT/nfqws.conf" "$backup" || { rm -f "$candidate" "$backup"; return 1; }
	fi
	chmod 644 "$candidate" && mv -f "$candidate" "$RT/nfqws.conf" || { rm -f "$candidate" "$backup"; return 1; }
	# one line, even if a name had more: the app and the scripts read the first
	printf '%s\n' "$name" | head -1 > "$CURRENT"
	rm -f "$RT/stopped" "$RT/engine-paused" "$RT/engine-failures"

	local started=1
	if nfqws_reload; then
		started=0
	elif [ "$?" = 2 ] && [ -n "$backup" ] && running; then
		mv -f "$backup" "$RT/nfqws.conf" && printf '%s\n' "$was" > "$CURRENT" || return 1
		log "strategy initialization rejected; kept active worker"
		bad "zapret не запустился. Подробности — в диагностике."
		return 1
	else
		nfqws_stop
		nfqws_launch && running && started=0
	fi
	if [ -n "$backup" ]; then
		if [ $started = 0 ]; then
			rm -f "$backup"
		else
			nfqws_stop
			if mv -f "$backup" "$RT/nfqws.conf" && printf '%s\n' "$was" > "$CURRENT"; then
				if nfqws_launch && running; then log "rollback $was"; else log "rollback failed"; fi
			fi
		fi
	fi
	set_autostart $auto
	# the Telegram proxy is on but its service is gone, or is one of an older release: set it up again
	if telegram_on && { ! telegram_running || ! telegram_service_current; }; then
		cmd_telegram on >/dev/null
	fi
	if [ $started = 0 ]; then
		if [ -n "$was" ] && [ "$was" != "$name" ]; then printf '%s\n' "$was" > "$RT/previous-strategy"; fi
		# the adaptive one just switched on (or after a reset) finds tricks for the main services at once
		[ "$name" = "$ADAPTIVE" ] && { [ "$was" != "$ADAPTIVE" ] || [ ! -s "$LADDER_STATE" ]; } && ladder_warmup_bg
		ok "zapret запущен: %s%s%s" "${B}" "$name" "${N}"
		say "  %sПерезапустить браузер (Cmd+Q), чтобы сбросились старые соединения.%s" "${D}" "${N}"
		notify "$(msg "Запущен: %s" "$name")"
		log "start $name"
	else
		bad "zapret не запустился. Подробности — в диагностике."
		notify "$(msg "Не удалось запустить")"
		log "$(msg "start %s: не запустился" "$name")"
		return 1
	fi
}

cmd_stop()
{
	need_root stop
	nfqws_stop
	touch "$RT/stopped"
	if running; then
		bad "zapret всё ещё работает"
	else
		ok "zapret остановлен"
		notify "$(msg "Остановлен")"
		log stop
	fi
}

# all sites, smart (lists + sites found blocked) or only YouTube, Discord and the user's list
cmd_scope()
{
	need_root scope "$@"
	local s=$1 c
	if [ -z "$s" ]; then
		say "  1) Все сайты, кроме исключений"
		say "  2) Умный: YouTube, Discord, свои списки, заблокированные сайты и те, что не открылись без обхода"
		say "  3) Только YouTube, Discord и свои списки"
		read -r -p "$(msg "Номер: ")" c
		case "$c" in 1) s=all ;; 2) s=smart ;; 3) s=lists ;; *) return 0 ;; esac
	fi
	case "$s" in
		all)   rm -f "$RT/scope"; ok "zapret обрабатывает все сайты (кроме исключений)" ;;
		smart) mkdir -p "$RT"; echo smart > "$RT/scope"
		       ok "умный режим: заблокированные сайты и те, что не открылись, — с обходом, остальные как есть" ;;
		lists) mkdir -p "$RT"; echo lists > "$RT/scope"; ok "zapret обрабатывает только YouTube, Discord и свои списки" ;;
		*)     die "scope: all, smart или lists" ;;
	esac
	if running; then cmd_start; fi
}

# the adaptive strategy: YouTube video over QUIC, as the browser picks (the default), or over TCP. the speed of
# QUIC can't be measured (curl of macOS has none); over TCP the ladder measures and tunes it: QUIC to the video
# servers is dropped, the browser falls back to TCP at once
video_quic() { [ ! -f "$RT/video-tcp" ]; }
# Previous builds used absence for both "off" and "never configured".
video_window() { [ ! -f "$RT/video-window-off" ]; }
set_video_window()
{
	case "$1" in
		window-on) touch "$RT/video-window" && rm -f "$RT/video-window-off" ;;
		window-off) touch "$RT/video-window-off" && rm -f "$RT/video-window" ;;
		*) return 1 ;;
	esac
}
cmd_video()
{
	case "$1" in
		window-on | window-off)
			need_root video "$@"
			set_video_window "$1" || return 1
			if running && is_windows "$(current)"; then cmd_start; fi
			return ;;
		tcp) need_root video "$@"; mkdir -p "$RT"; touch "$RT/video-tcp" ;;
		quic) need_root video "$@"; rm -f "$RT/video-tcp" ;;
		status | "") if video_quic; then say "видео YouTube: QUIC"; else say "видео YouTube: TCP"; fi; return 0 ;;
		*) die "video: tcp или quic" ;;
	esac
	if video_quic; then ok "видео YouTube: QUIC"; else ok "видео YouTube: TCP"; fi
	if running && adaptive_on; then cmd_start; fi
}

cmd_game()
{
	need_root game "$@"
	local g=$1 c
	if [ -z "$g" ]; then
		say "  Обход для игр, как Game Filter в Windows-версии: порты 1024–65535 серверов игр и облаков."
			say "  1) Выключить   2) TCP   3) UDP   4) TCP и UDP"
		read -r -p "$(msg "Номер: ")" c
		case "$c" in 1) g=off ;; 2) g=tcp ;; 3) g=udp ;; 4) g=all ;; *) return 0 ;; esac
	fi
	case "$g" in
		off) rm -f "$RT/game" ;;
		tcp|udp|all) mkdir -p "$RT"; echo "$g" > "$RT/game" ;;
		*) die "game: off, tcp, udp или all" ;;
	esac
	ok "игровой фильтр: %s" "$(game_name)"
	if running; then cmd_start; fi
}

# a VPN takes the default route, and the rules of zapret match only the packets of the physical
# interface: it stands aside. vpn keep is for a split-tunnel VPN, where Russian sites go past the
# tunnel and are exactly what zapret helps: the checks, the watchdog and the diagnostics then treat a
# VPN as a working network
cmd_vpn()
{
	case "$1" in
		routes)
			vpn_pause && vpn_route "$(dig +short +time=2 +tries=1 www.youtube.com A | grep -E '^[0-9.]+$' | head -1)" &&
				vpn_route "$(dig +short +time=2 +tries=1 discord.com A | grep -E '^[0-9.]+$' | head -1)"
			return ;;

		keep)
			need_root vpn keep
			mkdir -p "$RT"
			touch "$RT/vpn-keep"
			ok "при включённом VPN zapret продолжает работать"
			;;
		auto)
			need_root vpn auto
			rm -f "$RT/vpn-keep"
			ok "при включённом VPN zapret уступает VPN"
			;;
		""|status)
			if vpn_keep; then say "при включённом VPN: zapret работает"; else say "при включённом VPN: zapret уступает VPN"; fi
			;;
		*) die "vpn: keep или auto" ;;
	esac
}
