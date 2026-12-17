# shellcheck shell=bash
# zapret.sh: check (strategy search). Sourced by src/zapret.sh, which defines the constants.

# true if a strategy ($1 name, $2 bytes/s, $3 voice 0/1) beats the best one so far ($4 name, $5, $6).
# voice wins; speeds are noisy, so among equals the earlier stays unless another is clearly faster,
# and the Windows version's strategies beat our own unless ours is clearly faster
better()
{
	[ -z "$4" ] && return 0
	[ "$3" -gt "$6" ] && return 0
	[ "$3" = "$6" ] || return 1
	[ "$2" -gt $(($5 * 3 / 2)) ] && return 0
	is_windows "$1" && ! is_windows "$4" && [ $(($2 * 3 / 2)) -ge "$5" ]
}

# the order of a check: the running strategy, then the ones that passed last time, then the rest.
# $1: the names to order, one per line
check_order()
{
	local cur all
	cur=$(current)
	all=$(cat)
	{
		if [ "${recover:-0}" = 1 ] && [ -s "$RT/last-good" ]; then head -1 "$RT/last-good"; fi
		[ -n "$cur" ] && printf '%s\n' "$cur"
		[ -f "$WORKED" ] && cat "$WORKED"
		printf '%s\n' "$all"
	} | ALL=$all awk 'BEGIN { n = split(ENVIRON["ALL"], a, "\n"); for (i = 1; i <= n; i++) ok[a[i]] = 1 }
		$0 != "" && ok[$0] && !seen[$0]++'
}

# good enough to stop looking: everything opens, voice works, YouTube faster than 1 MB/s.
# $1 passed/total, $2 bytes/s, $3 voice
good_enough() { [ "${1%/*}" = "${1#*/}" ] && [ "$3" = 1 ] && [ "$2" -ge 1048576 ]; }

# a partial result ($1 pass, $2 bytes/s) beats the best so far ($3 pass, $4 bytes/s): more of the test
# sites open first, and among equals a clearly faster one wins. nothing so far — it wins
partial_better()
{
	[ -z "$3" ] && return 0
	[ "${1%/*}" -gt "${3%/*}" ] && return 0
	[ "${1%/*}" = "${3%/*}" ] && [ "$2" -gt $(($4 * 3 / 2)) ]
}

# the symbol for a yes/no part of the result: the same in every language
yn() { if "$@"; then echo ✓; else echo ✗; fi; }

# the report of a search: what was tried and how it went — for the user, an issue and the app
# (check --report). the last one in $CHECK_DIR/last.txt, every one a line of $CHECK_DIR/history.tsv,
# the last fifty kept
# $1 when, $2 the line without zapret, $3 best name, $4 КБ/с, $5 voice 0/1, $6 TLS 1.2 0/1,
# $7 = 1 when the best is partial, $8 the rows file (mark<TAB>name<TAB>pass<TAB>КБ/с<TAB>voice<TAB>tls12),
# $9 the pass line of a partial best
check_mark() { case "$1" in 1) echo ✓ ;; 0) echo ✗ ;; *) echo — ;; esac; }
check_save()
{
	local playback_state
	local when=$1 base=$2 best=$3 kbps=$4 voice=$5 tls=$6 partial=$7 rows=$8 partpass=$9 mark name pass rk rv rt
	mkdir -p "$CHECK_DIR"
	{
		msg "zapret-macos %s, macOS %s, %s\n" "$VERSION" "$(sw_vers -productVersion)" "$(uname -m)"
		echo
		msg "проверка: %s, без zapret %s, голос Discord %s, TLS 1.2 %s\n" "$when" "$base" "$(check_mark "${10:--}")" "$(check_mark "${11:--}")"
		while IFS=$'\t' read -r mark name pass rk rv rt playback_state; do
			[ -n "$name" ] || continue
			msg "  %s %-34s %-5s %6s КБ/с  голос %s  TLS 1.2 %s\n" "$mark" "$name" "$pass" "$rk" "$(check_mark "$rv")" "$(check_mark "$rt")"
			if [ -n "$playback_state" ]; then printf '    YouTube: %s\n' "$playback_state"; fi
		done < "$rows"
		echo
		if [ -z "$best" ]; then
			msg "ни одна стратегия не прошла проверки\n"
		elif [ "$partial" = 1 ]; then
			msg "лучшая из частичных: %s — открылось %s\n" "$best" "$partpass"
		else
			msg "лучшая: %s — %s КБ/с, голос %s, TLS 1.2 %s\n" "$best" "$kbps" "$(check_mark "$voice")" "$(check_mark "$tls")"
		fi
	} > "$CHECK_DIR/last.txt"
	printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$when" "$VERSION" "${best:--}" "${best:+$([ "$partial" = 1 ] && echo partial || echo full)}" \
		"${kbps:-0}" "${voice:-0}" "${tls:-0}" >> "$CHECK_DIR/history.tsv"
	tail -50 "$CHECK_DIR/history.tsv" > "$CHECK_DIR/history.new" && cat "$CHECK_DIR/history.new" > "$CHECK_DIR/history.tsv"
	rm -f "$CHECK_DIR/history.new"
	chmod 644 "$CHECK_DIR/last.txt" "$CHECK_DIR/history.tsv"
}

# the report of the last search and the last few runs before it: check --report
cmd_check_report()
{
	local hist=$CHECK_DIR/history.tsv
	if [ ! -s "$CHECK_DIR/last.txt" ]; then
		say "Отчётов пока нет — запустить проверку"
		return 1
	fi
	cat "$CHECK_DIR/last.txt"
	[ -s "$hist" ] || return 0
	[ "$(grep -c . "$hist")" -gt 1 ] || return 0
	echo
	say "Последние проверки"
	# the last runs before this one, newest first
	tail -5 "$hist" | sed '$d' | tail -r | while IFS=$'\t' read -r when _ best pass kbps _ _; do
		msg "  %s  %-34s %-5s %s КБ/с\n" "${when% *}" "$best" "$(if [ "$best" = - ]; then echo ✗; elif [ "$pass" = partial ]; then echo ~; else echo ✓; fi)" "$kbps"
	done
	return 0
}

# every strategy runs for real, one by one, and is tested as nobody through pf: the running zapret is
# stopped for that time and comes back afterwards. the likely ones go first and the search stops at
# a good one (good_enough), usually in seconds. --all: every strategy, the fastest wins.
# --quick: only the Windows version's strategies
cmd_check()
{
	[ "$1" = --report ] && { cmd_check_report; return; }
	need_root check "$@"
	/usr/bin/shlock -p "$$" -f "$RT/check.lock" || return 1
	trap 'rm -f "$RT/check.lock"' EXIT
	check_run "$@"
	local rc=$?
	rm -f "$RT/check.lock"
	trap - EXIT
	return "$rc"
}

# Never persist or apply results from two different routes.
check_network()
{
	{ /sbin/route -n get default 2>/dev/null; /sbin/route -n get -inet6 default 2>/dev/null; } |
		awk '/gateway:|interface:/{print $1, $2}'
	vpn_active && echo vpn
	return 0
}

# Measure the large page alone. Run at most two of the other hosts concurrently.
probe_paired()
(
	local urls=$TESTS url n=0 i pass=0 yt=0 res speed dir
	dir=$(mktemp -d) || exit 1
	trap 'rm -rf "$dir"' EXIT
	for url in $urls; do
		[ "$url" = "https://www.youtube.com/" ] || continue
		TESTS=$url probe "$1" 0 "$dir/h$n" > "$dir/r$n"
		n=$((n+1))
	done
	local batch=0
	for url in $urls; do
		[ "$url" != "https://www.youtube.com/" ] || continue
		TESTS=$url probe "$1" 0 "$dir/h$n" > "$dir/r$n" &
		batch=$((batch+1)); n=$((n+1))
		if [ "$batch" -eq 2 ]; then wait; batch=0; fi
	done
	wait
	for ((i=0;i<n;i++)); do
		read -r res speed < "$dir/r$i" || continue
		[ "$res" = 1/1 ] || continue
		pass=$((pass+1))
		[ "$speed" -gt 0 ] && yt=$speed
		[ -z "$2" ] || cat "$dir/h$i" >> "$2"
	done
	echo "$pass/$n $yt"
)

check_run()
{
	installed || die "zapret не установлен. Запустить zapret.command"
	local passed="" single="" playback=0 media=unknown rank=0 best_rank=-1 ptls=0 recover=0 TESTS="$TESTS" skipped="" voice_skip=0
	local network paired=0 auto=0 quiet=0 quick=0 json=0 full=0 a
	for a in "$@"; do
		case "$a" in
			--one) single=${!#}; [ -n "$single" ] && [[ $single != *$'\n'* ]] && known_name "$single" || return 1 ;;
			--paired) paired=1 ;;
			--playback) playback=1 ;;
			--recover) recover=1 ;;
			--auto) auto=1 ;;
			--quiet) quiet=1; auto=1 ;;
			--quick) quick=1 ;;
			--all) full=1 ;;
			# events for the app instead of text; applies the best strategy itself
			--json) json=1; quiet=1; auto=1 ;;
		esac
	done
	network=$(check_network)
	if vpn_pause; then
		event error message "$(msg "Включён VPN — его нужно выключить")"
		[ $quiet = 1 ] && return 1
		die "Включён VPN — его нужно выключить, иначе проверка покажет не провайдера, а VPN."
	fi
	# vpn keep: the user asked zapret to work with the VPN on. the tests go the way they go
	if vpn_active; then
		[ $quiet = 1 ] || warn "включён VPN: проверка покажет VPN, а не провайдера"
	fi

	local tmp names=() name base vbase=0 voice vbase12=0
	if [ -n "$single" ]; then
		names=("$single")
	elif [ $quick = 1 ]; then
		while IFS= read -r name; do names+=("$name"); done < <(windows_names | check_order)
	else
		while IFS= read -r name; do names+=("$name"); done < <(strategy_names | check_order)
	fi
	event start total "${#names[@]}"
	[ $quiet = 1 ] || say "%sПроверка без zapret…%s" "${B}" "${N}"
	tmp=$(mktemp -d) || return 1
	: > "$tmp/rows"
	# the same servers for every strategy and for the line without zapret (pin_hosts)
	pin_hosts
	if [ -n "$skipped" ]; then
		event excluded hosts "$skipped"
		if [ -z "$TESTS" ] || [ "$recover" = 1 ]; then
			rm -rf "$tmp"; event error message "$(msg "Включён VPN — его нужно выключить")"; return 1
		fi
	fi
	vpn_route "$(dig +short +time=2 +tries=1 stun.l.google.com A | grep -E '^[0-9.]+$' | head -1)" && voice_skip=1
	( [ "$voice_skip" = 0 ] && stun_ok "" && touch "$tmp/voice" ) &
	( [[ $skipped != *www.youtube.com* ]] && tls12_ok && touch "$tmp/tls12" ) &
	base=$(probe_base)
	wait
	[ -f "$tmp/voice" ] && vbase=1
	[ -f "$tmp/tls12" ] && vbase12=1
	[ "$voice_skip" = 1 ] && event excluded hosts "$skipped stun.l.google.com"
	[ $quiet = 1 ] || say "  открылось %s, голос Discord %s, TLS 1.2 %s" "$base" "$(check_mark "$vbase")" "$(check_mark "$vbase12")"
	[ "$voice_skip" = 1 ] && vbase=-
	[[ $skipped == *www.youtube.com* ]] && vbase12=-
	event base pass "$base" voice "$vbase" tls12 "$vbase12"

	local best="" best_speed=-1 best_voice=-1 best_tls=0 partial=0
	local pbest="" pspeed=-1 ppass="" pvoice=0 res pass yt tls worked=() failed=()
	report_row() { printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$@" "$media" >> "$tmp/rows"; }
	consider()
	{
		local v t
		[ "$4" = 1 ] && v="$(msg "голос ✓")" || v="$(msg "голос ✗")"
		t="TLS 1.2 $(yn test "$5" = 1)"
		[ $quiet = 1 ] || ok "%-36s %s  %5s КБ/с  %s  %s" "$1" "$2" $(($3 / 1024)) "$v" "$t"
		event result media "$media" passed "$passed" name "$1" ok 1 pass "$2" kbps "$(($3 / 1024))" voice "$4" tls12 "$5"
		report_row ✓ "$1" "$2" "$(($3 / 1024))" "$4" "$5"
		worked+=("$3 $1")
		if [ "$rank" -gt "$best_rank" ] || { [ "$rank" = "$best_rank" ] && better "$1" "$3" "${4/-/0}" "$best" "$best_speed" "${best_voice/-/0}"; }; then
			best_rank=$rank
			best=$1; best_speed=$3; best_voice=$4; best_tls=$5
		fi
	}

	local was was_running=0 applying=0
	was=$(current)
	running && was_running=1
	if [ "$recover" = 1 ]; then
		adaptive_on && [ "$was_running" = 1 ] && [ ! -f "$RT/stopped" ] || { rm -rf "$tmp"; return 1; }
		local before
		before=$(probe user 0)
		[ "${before% *}" != "${base#*/}/${base#*/}" ] || { rm -rf "$tmp"; return 1; }
	fi
	sync_runtime
	write_lists >/dev/null
	if [ $quiet = 1 ]; then nfqws_install >/dev/null; else nfqws_install; fi || die "Движок nfqws не установлен"
	[ $quiet = 1 ] || { echo; say "%sСтратегии проверяются по очереди, интернет на это время может пропадать…%s" "${B}" "${N}"; }
	restore_check() {
		nfqws_untry
		rm -rf "$tmp"
		if [ "$was_running" = 1 ] && [ ! -f "$RT/stopped" ] &&
			{ [ "$(current)" = "$was" ] || { [ "$applying" = 1 ] && [ "$(current)" = "$best" ]; }; }; then
			("$SELF" start "$was" >/dev/null) || return 1
		elif [ "$was_running" = 0 ] && [ "$applying" = 1 ] && [ "$(current)" = "$best" ]; then
			cmd_stop >/dev/null
			if [ -n "$was" ]; then printf '%s\n' "$was" > "$CURRENT"; else rm -f "$CURRENT"; fi
		fi
	}
	trap 'restore_check; exit 130' INT TERM
	nfqws_stop
	for name in "${names[@]}"; do
		media=unknown; rank=0; voice=-; tls=-; passed=""
		if nfqws_conf "$name" "$tmp/nq.conf" && nfqws_try "$tmp/nq.conf"; then
			sleep 0.3
			rm -f "$tmp/v" "$tmp/t"
			( [ "$voice_skip" = 0 ] && stun_ok user && touch "$tmp/v" ) &
			local vp=$!
			( [[ $skipped != *www.youtube.com* ]] && tls12_ok user && touch "$tmp/t" ) &
			local tp=$!
			: > "$tmp/passed"
			if [ "$paired" = 1 ]; then res=$(probe_paired user "$tmp/passed")
			else res=$(probe user 0 "$tmp/passed"); fi
			passed=$(cat "$tmp/passed")
			wait "$tp" || :
			wait "$vp" || :
			if [ "$voice_skip" = 0 ]; then voice=0; [ -f "$tmp/v" ] && voice=1; fi
			if [[ $skipped != *www.youtube.com* ]]; then tls=0; [ -f "$tmp/t" ] && tls=1; fi
		else
			res="0/0 0"
		fi
		pass=${res% *}; yt=${res#* }
		if [ "$playback$json" = 11 ] && [ "$yt" -gt 0 ] && [[ $skipped != *youtube* && $skipped != *googlevideo* ]]; then
			event playback name "$name"
			IFS= read -r -t 20 media || media=unknown
			case "$media" in played) rank=1 ;; failed|stalled) rank=-1 ;; *) media=unknown ;; esac
		fi
		if [ "$network" != "$(check_network)" ]; then trap - INT TERM; restore_check; return 75; fi
		if [ "${pass%/*}" = "${pass#*/}" ] && [ "${pass%/*}" != 0 ] && [ "$rank" -ge 0 ]; then
			consider "$name" "$pass" "$yt" $voice $tls
			if [ $full = 0 ] && [ "$rank" = "$playback" ] && good_enough "$pass" "$yt" $voice; then
				[ $quiet = 1 ] || say "  %s· подходит — дальше не ищу (все стратегии: check --all)%s" "${D}" "${N}"
				break
			fi
		elif [ "${pass%/*}" != 0 ]; then
			# a part of the sites opens: a working YouTube with no voice is still better than nothing.
			# it is taken only when no strategy passes everything
			[ $quiet = 1 ] || echo "  ${Y}~ $(printf '%-36s %s' "$name" "$pass") $(msg "часть сайтов")${N}"
			event result media "$media" passed "$passed" name "$name" ok 0 partial 1 pass "$pass" kbps "$(($yt / 1024))" voice "$voice" tls12 "$tls"
			report_row '~' "$name" "$pass" "$(($yt / 1024))" "$voice" "$tls"
			worked+=("$yt $name")
			if [ "$rank" -ge 0 ] && { [ -z "$pbest" ] || partial_better "$pass" "$yt" "${ppass:-0/4}" "$pspeed"; }; then
				pbest=$name; pspeed=$yt; ppass=$pass; pvoice=$voice; ptls=$tls
			fi
		else
			[ $quiet = 1 ] || echo "  ${D}✗ $(printf '%-36s %s' "$name" "$pass")${N}"
			event result media "$media" passed "$passed" name "$name" ok 0 pass "$pass" voice "$voice" tls12 "$tls"
			report_row ✗ "$name" "$pass" 0 "$voice" "$tls"
			failed+=("$name")
		fi
	done
	if [ "$network" != "$(check_network)" ]; then trap - INT TERM; restore_check; return 75; fi
	if [ -n "$single" ]; then
		nfqws_untry
		check_save "$(date '+%F %T')" "$base" "${best:-$pbest}" "$((yt / 1024))" "$voice" "$tls" "$([ -z "$best" ] && echo 1 || echo 0)" "$tmp/rows" "$pass" "$vbase" "$vbase12"
		trap - INT TERM
		restore_check
		return $?
	fi
	nfqws_untry
	if [ "$recover" = 1 ] && { ! adaptive_on || [ -z "$best" ] || [ -f "$RT/stopped" ]; }; then
		trap - INT TERM; restore_check; return 1
	fi
	# nothing opens everything: the best partial one still helps with what it opens
	if [ -z "$best" ] && [ -n "$pbest" ]; then
		best=$pbest; best_speed=$pspeed; best_voice=$pvoice; best_tls=$ptls; partial=1
	fi
	commit_measurements() {
		# the next check starts with these, the fastest first. what failed now is out; a full check
		# forgets the rest
		{
			[ ${#worked[@]} -gt 0 ] && printf '%s\n' "${worked[@]}" | sort -rn | cut -d' ' -f2-
			[ $full = 0 ] && [ -f "$WORKED" ] && cat "$WORKED"
		} | FAILED=$(printf '%s\n' "${failed[@]}") awk 'BEGIN { n = split(ENVIRON["FAILED"], a, "\n"); for (i = 1; i <= n; i++) bad[a[i]] = 1 }
			$0 != "" && !bad[$0] && !seen[$0]++' > "$tmp/worked"
		mv -f "$tmp/worked" "$WORKED"

		check_save "$(date '+%F %T')" "$base" "$best" "$((best_speed < 0 ? 0 : best_speed / 1024))" \
			"$best_voice" "$best_tls" "$partial" "$tmp/rows" "$ppass" "$vbase" "$vbase12"
		rm -rf "$tmp"
	}

	if [ -z "$best" ]; then
		commit_measurements
		trap - INT TERM
		event finish best ""
		[ $quiet = 1 ] || { echo; bad "Ни одна стратегия не прошла все проверки."; say "  Можно создать Issue на GitHub и приложить этот вывод и вывод диагностики."; }
		[ $was_running = 1 ] && [ "$(current)" = "$was" ] && [ ! -f "$RT/stopped" ] && cmd_start "$was" >/dev/null
		return 1
	fi
	if [ $partial = 1 ]; then
		[ $quiet = 1 ] || { echo; say "Лучшая из частичных: %s%s%s (%s, голос Discord %s) — открывает не всё" "${B}" "$best" "${N}" "$ppass" "$([ "$best_voice" = 1 ] && echo ✓ || echo ✗)"; }
	else
		[ $quiet = 1 ] || { echo; say "Лучшая: %s%s%s (%s КБ/с, голос Discord %s, TLS 1.2 %s)" "${B}" "$best" "${N}" "$((best_speed / 1024))" "$([ "$best_voice" = 1 ] && echo ✓ || echo ✗)" "$([ "$best_tls" = 1 ] && echo ✓ || echo ✗)"; }
	fi
	if [ $auto = 0 ]; then
		read -r -p "$(msg "Применить? [Y/n] ")" a
		case "$a" in
			n|N) trap - INT TERM; restore_check; return 0 ;;
		esac
	fi
	if [ "$(current)" != "$was" ] || { [ "$was_running" = 1 ] && [ -f "$RT/stopped" ]; }; then trap - INT TERM; rm -rf "$tmp"; return 1; fi
	if [ "$network" != "$(check_network)" ]; then trap - INT TERM; restore_check; return 75; fi
	applying=1
	if ! (if [ $quiet = 1 ]; then cmd_start "$best" >/dev/null; else cmd_start "$best"; fi); then
		trap - INT TERM; restore_check
		return 1
	fi
	if [ "$recover" = 1 ] && ! { yt_answers https://www.youtube.com/ && yt_answers https://redirector.googlevideo.com/generate_204 && [ "$(probe user 0 | cut -d' ' -f1)" = "${base#*/}/${base#*/}" ]; }; then
		trap - INT TERM; restore_check
		return 1
	fi
	if [ "$network" != "$(check_network)" ]; then trap - INT TERM; restore_check; return 75; fi
	trap - INT TERM
	commit_measurements
	if [ "$partial" = 0 ] && [ -z "$skipped" ]; then printf '%s\n' "$best" > "$RT/last-good"; fi
	log "check: $best"
	event finish best "$best" kbps "$((best_speed / 1024))" voice "$best_voice" tls12 "$best_tls" partial "$partial"
	# watchdog reads the chosen name from the last line
	[ $quiet = 1 ] && [ $json = 0 ] && echo "$best"
	return 0
}
