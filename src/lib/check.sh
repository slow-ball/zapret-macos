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
check_save()
{
	local when=$1 base=$2 best=$3 kbps=$4 voice=$5 tls=$6 partial=$7 rows=$8 partpass=$9 mark name pass rk rv rt
	mkdir -p "$CHECK_DIR"
	{
		msg "zapret-macos %s, macOS %s, %s\n" "$VERSION" "$(sw_vers -productVersion)" "$(uname -m)"
		echo
		msg "проверка: %s, без zapret %s, голос Discord %s, TLS 1.2 %s\n" "$when" "$base" "$(yn test "$voice" = 1)" "$(yn test "$tls" = 1)"
		while IFS=$'\t' read -r mark name pass rk rv rt; do
			[ -n "$name" ] || continue
			msg "  %s %-34s %-5s %6s КБ/с  голос %s  TLS 1.2 %s\n" "$mark" "$name" "$pass" "$rk" "$(yn test "$rv" = 1)" "$(yn test "$rt" = 1)"
		done < "$rows"
		echo
		if [ -z "$best" ]; then
			msg "ни одна стратегия не прошла проверки\n"
		elif [ "$partial" = 1 ]; then
			msg "лучшая из частичных: %s — открылось %s\n" "$best" "$partpass"
		else
			msg "лучшая: %s — %s КБ/с, голос %s, TLS 1.2 %s\n" "$best" "$kbps" "$(yn test "$voice" = 1)" "$(yn test "$tls" = 1)"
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
		msg "  %s  %-34s %-5s %s КБ/с\n" "${when% *}" "$best" "$([ "$pass" = partial ] && echo ~ || echo ✓)" "$kbps"
	done
	return 0
}

# every strategy runs for real, one by one, and is tested as nobody through pf: the running zapret is
# stopped for that time and comes back afterwards. the likely ones go first and the search stops at
# a good one (good_enough), usually in seconds. --all: every strategy, the fastest wins.
# --quick: only the Windows version's strategies
cmd_check()
{
	# the report of the last search, for the app and an issue: no root needed to read it
	[ "$1" = --report ] && { cmd_check_report; return; }
	need_root check "$@"
	installed || die "zapret не установлен. Запустить zapret.command"
	local auto=0 quiet=0 quick=0 json=0 full=0 a
	for a in "$@"; do
		case "$a" in
			--auto) auto=1 ;;
			--quiet) quiet=1; auto=1 ;;
			--quick) quick=1 ;;
			--all) full=1 ;;
			# events for the app instead of text; applies the best strategy itself
			--json) json=1; quiet=1; auto=1 ;;
		esac
	done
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
	if [ $quick = 1 ]; then
		while IFS= read -r name; do names+=("$name"); done < <(windows_names | check_order)
	else
		while IFS= read -r name; do names+=("$name"); done < <(strategy_names | check_order)
	fi
	event start total "${#names[@]}"
	[ $quiet = 1 ] || say "%sПроверка без zapret…%s" "${B}" "${N}"
	tmp=$(mktemp -d)
	: > "$tmp/rows"
	# the same servers for every strategy and for the line without zapret (pin_hosts)
	pin_hosts
	( stun_ok "" && touch "$tmp/voice" ) &
	( tls12_ok && touch "$tmp/tls12" ) &
	base=$(probe_base)
	wait
	[ -f "$tmp/voice" ] && vbase=1
	[ -f "$tmp/tls12" ] && vbase12=1
	[ $quiet = 1 ] || say "  открылось %s, голос Discord %s, TLS 1.2 %s" "$base" "$(yn test $vbase = 1)" "$(yn test $vbase12 = 1)"
	event base pass "$base" voice "$vbase" tls12 "$vbase12"

	local best="" best_speed=-1 best_voice=-1 best_tls=0 partial=0
	local pbest="" pspeed=-1 ppass="" pvoice=0 res pass yt tls worked=() failed=()
	report_row() { printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$@" >> "$tmp/rows"; }
	consider()
	{
		local v t
		[ "$4" = 1 ] && v="$(msg "голос ✓")" || v="$(msg "голос ✗")"
		t="TLS 1.2 $(yn test "$5" = 1)"
		[ $quiet = 1 ] || ok "%-36s %s  %5s КБ/с  %s  %s" "$1" "$2" $(($3 / 1024)) "$v" "$t"
		event result name "$1" ok 1 pass "$2" kbps "$(($3 / 1024))" voice "$4" tls12 "$5"
		report_row ✓ "$1" "$2" "$(($3 / 1024))" "$4" "$5"
		worked+=("$3 $1")
		if better "$1" "$3" "$4" "$best" "$best_speed" "$best_voice"; then
			best=$1; best_speed=$3; best_voice=$4; best_tls=$5
		fi
	}

	local was was_running=0
	was=$(current)
	running && was_running=1
	sync_runtime
	write_lists >/dev/null
	if [ $quiet = 1 ]; then nfqws_install >/dev/null; else nfqws_install; fi || die "Движок nfqws не установлен"
	[ $quiet = 1 ] || { echo; say "%sСтратегии проверяются по очереди, интернет на это время может пропадать…%s" "${B}" "${N}"; }
	nfqws_stop
	# shellcheck disable=SC2064
	trap "nfqws_untry; rm -rf '$tmp'; [ $was_running = 1 ] && '$SELF' start '$was' >/dev/null; exit 130" INT TERM
	for name in "${names[@]}"; do
		nfqws_conf "$name" "$tmp/nq.conf" || continue
		if nfqws_try "$tmp/nq.conf"; then
			sleep 0.3
			res=$(probe user 1)
		else
			res="0/0 0"
		fi
		pass=${res% *}; yt=${res#* }
		voice=0
		tls=0
		if [ "${pass%/*}" = "${pass#*/}" ] && [ "${pass%/*}" != 0 ]; then
			stun_ok user && voice=1
			# some providers cut one TLS version only: the same page with 1.2 forced
			tls12_ok user && tls=1
			consider "$name" "$pass" "$yt" $voice $tls
			if [ $full = 0 ] && good_enough "$pass" "$yt" $voice; then
				[ $quiet = 1 ] || say "  %s· подходит — дальше не ищу (все стратегии: check --all)%s" "${D}" "${N}"
				break
			fi
		elif [ "${pass%/*}" != 0 ]; then
			# a part of the sites opens: a working YouTube with no voice is still better than nothing.
			# it is taken only when no strategy passes everything
			[ $quiet = 1 ] || echo "  ${Y}~ $(printf '%-36s %s' "$name" "$pass") $(msg "часть сайтов")${N}"
			event result name "$name" ok 0 partial 1 pass "$pass" kbps "$(($yt / 1024))" voice "$voice"
			report_row '~' "$name" "$pass" "$(($yt / 1024))" "$voice" 0
			worked+=("$yt $name")
			if [ -z "$pbest" ] || partial_better "$pass" "$yt" "${ppass:-0/4}" "$pspeed"; then
				pbest=$name; pspeed=$yt; ppass=$pass; pvoice=$voice
			fi
		else
			[ $quiet = 1 ] || echo "  ${D}✗ $(printf '%-36s %s' "$name" "$pass")${N}"
			event result name "$name" ok 0 pass "$pass"
			report_row ✗ "$name" "$pass" 0 0 0
			failed+=("$name")
		fi
	done
	nfqws_untry
	trap - INT TERM
	# the next check starts with these, the fastest first. what failed now is out; a full check
	# forgets the rest
	{
		[ ${#worked[@]} -gt 0 ] && printf '%s\n' "${worked[@]}" | sort -rn | cut -d' ' -f2-
		[ $full = 0 ] && [ -f "$WORKED" ] && cat "$WORKED"
	} | FAILED=$(printf '%s\n' "${failed[@]}") awk 'BEGIN { n = split(ENVIRON["FAILED"], a, "\n"); for (i = 1; i <= n; i++) bad[a[i]] = 1 }
		$0 != "" && !bad[$0] && !seen[$0]++' > "$tmp.w"
	mv -f "$tmp.w" "$WORKED"

	# nothing opens everything: the best partial one still helps with what it opens
	if [ -z "$best" ] && [ -n "$pbest" ]; then
		best=$pbest; best_speed=$pspeed; best_voice=$pvoice; best_tls=0; partial=1
	fi
	check_save "$(date '+%F %T')" "$base" "$best" "$((best_speed < 0 ? 0 : best_speed / 1024))" \
		"$([ "${best_voice:-0}" = 1 ] && echo 1 || echo 0)" "$best_tls" "$partial" "$tmp/rows" "$ppass"
	rm -rf "$tmp"

	if [ -z "$best" ]; then
		event finish best ""
		[ $quiet = 1 ] || { echo; bad "Ни одна стратегия не прошла все проверки."; say "  Можно создать Issue на GitHub и приложить этот вывод и вывод диагностики."; }
		[ $was_running = 1 ] && cmd_start "$was" >/dev/null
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
			n|N) [ $was_running = 1 ] && cmd_start "$was"; return 0 ;;
		esac
	fi
	if [ $quiet = 1 ]; then cmd_start "$best" >/dev/null; else cmd_start "$best"; fi
	log "check: $best"
	event finish best "$best" kbps "$((best_speed / 1024))" voice "$best_voice" tls12 "$best_tls" partial "$partial"
	# watchdog reads the chosen name from the last line
	[ $quiet = 1 ] && [ $json = 0 ] && echo "$best"
	return 0
}
