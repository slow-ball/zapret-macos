# shellcheck shell=bash
# zapret.sh: the user's own strategies (custom). Sourced by src/zapret.sh, which defines the constants.
#
# A strategy is one line of the engine's trick options in $USTRATS: name|options. It then behaves like
# any own one: it appears in `list`, can be started, checked, given to a site of its own and joins the
# ladder of the adaptive strategy. What goes into the file becomes the engine's arguments, so every
# word is checked against the allow-list of the pack (pack_option_ok) and against the words of a trick
# here: no profiles, lists, filters or scripts of the user's. The engine then takes a dry run of the
# whole line before the strategy is saved — what it rejects never reaches the file.

# names of the user's strategies
custom_names() { awk -F'|' 'NF >= 2 { print $1 }' "$USTRATS" 2>/dev/null; }
custom_has()   { custom_names | grep -qxF -- "$1"; }

# one word of a user's strategy: only the trick itself. a profile, a list, a filter or a script of the
# user's would either not work in our template (it has its own) or reach beyond a trick
custom_option_ok()
{
	local w=$1
	pack_option_ok "$w" || return 1
	case "$w" in
		--new|--name=*|--filter-*|--hostlist*|--ipset*|--wf-*|--template=*|--import=*|--blob=*|--lua-*|--flowseal-v2|--payload=*|--in-range=*|--out-range=*|--ipcache-*) return 1 ;;
	esac
	return 0
}

# a whole line of options: at least one trick and every word allowed
custom_line_ok()
{
	local w n=0
	case "$1" in *'|'*|*'$'*|*'`'*|*'..'*) return 1 ;; esac
	for w in $1; do custom_option_ok "$w" || return 1; n=$((n + 1)); done
	[ $n -gt 0 ] || return 1
	case " $1 " in *' --dpi-desync='*) return 0 ;; esac
	return 1
}

# a name: short, printable, not the adaptive one and not one of the Windows version's
custom_name_ok()
{
	case "$1" in ""|*'|'*|"nfqws "*|"$ADAPTIVE") return 1 ;; esac
	[ ${#1} -le 40 ]
}

# the strategy alone, as the engine takes it: a dry run. @BASE@ — its fake payloads
custom_try()
{
	local f r
	f=$(mktemp)
	{ printf '%s\n' --filter-tcp=443; printf '%s\n' "$1" | tr ' ' '\n'; } | sed "s|@BASE@|$(nq_dir)|g" > "$f"
	nfqws_dry_run "$f"
	r=$?
	rm -f "$f"
	return $r
}


# a Windows .bat: the command line of winws.exe or winws2.exe becomes one line of our options. What
# names lists, ports or Windows-only filters is dropped — our template has its own — and the paths of
# fake payloads point where they are: %BIN%x.bin → @BASE@/bin/x.bin. A v2 operation becomes the
# native one where the engine has it.
bat_opts()
{
	local text
	text=$(tr -d '\r' < "$1" | sed -e 's/\^[[:space:]]*$//' | tr '\n' ' ')
	case "$text" in *'winws2.exe"'*) text=${text##*winws2.exe\"} ;; *'winws.exe"'*) text=${text##*winws.exe\"} ;; esac
	printf '%s\n' "$text" | awk '
		BEGIN {
			n = split("tls_google:tls_clienthello_www_google_com.bin tls_4pda:tls_clienthello_4pda_to.bin quic_google:quic_initial_www_google_com.bin", b, " ")
			for (i = 1; i <= n; i++) { split(b[i], p, ":"); blob[p[1]] = p[2] }
		}
		function put(w) { out = out (out == "" ? "" : " ") w }
		function lua(w,   v, a, i, f, kv, act) {
			v = w; sub(/^--lua-desync=/, "", v)
			act = v; sub(/:.*$/, "", act)
			if (act !~ /^(fake|multisplit|multidisorder|fakedsplit|fakeddisorder|hostfakesplit)$/) return
			put("--dpi-desync=" act)
			n = split(v, a, ":")
			for (i = 2; i <= n; i++) {
				f = a[i]
				split(f, kv, "=")
				if (kv[1] == "pos") put("--dpi-desync-split-pos=" kv[2])
				else if (kv[1] == "seqovl") put("--dpi-desync-split-seqovl=" kv[2])
				else if (kv[1] == "repeats") put("--dpi-desync-repeats=" kv[2])
				else if (kv[1] == "blob" && (kv[2] in blob)) put("--dpi-desync-fake-tls=@BASE@/bin/" blob[kv[2]])
				else if (kv[1] == "ip_id" && kv[2] == "zero") put("--ip-id=zero")
			}
		}
		{
			for (i = 1; i <= NF; i++) {
				w = $i
				gsub(/"/, "", w)
				if (w == "") continue
				gsub(/%BIN%/, "@BASE@/bin/", w)
				if (w ~ /^--out-range=-n[0-9]+$/) {
					sub(/^--out-range=-n/, "", w)
					put("--dpi-desync-cutoff=n" (w + 1))
					continue
				}
				if (w ~ /^--lua-desync=/) { lua(w); continue }
				if (w ~ /^--(dpi-desync|dup|orig|ip-id)/) { put(w); continue }
			}
		}
		END { print out }'
}

# a simple TOML of a strategy: name = "…" and options = "…" (or args = ["…", "…"])
toml_name() { sed -n 's/^[[:space:]]*name[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$1" | head -1; }
toml_opts()
{
	local o
	o=$(sed -n 's/^[[:space:]]*options[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$1" | head -1)
	if [ -n "$o" ]; then
		printf '%s\n' "$o"
		return
	fi
	sed -n '/^[[:space:]]*args[[:space:]]*=/,/]/p' "$1" | grep -o '"[^"]*"' | tr -d '"' | tr '\n' ' ' | sed 's/ *$//'
}


custom_add()
{
	local name=$1 opts
	shift
	opts=$*
	[ -n "$name" ] || { bad "нет имени стратегии"; return 1; }
	[ -n "$opts" ] || { bad "нет параметров стратегии"; return 1; }
	# the same name of the user's own is replaced; the name of another strategy stays its own
	if ! custom_has "$name" && known_name "$name"; then bad "стратегия «%s» уже есть" "$name"; return 1; fi
	custom_name_ok "$name" || { bad "имя «%s» не годится" "$name"; return 1; }
	custom_line_ok "$opts" || { bad "в параметрах есть недопустимое"; return 1; }
	custom_try "$opts" || { bad "движок не принимает такую стратегию"; return 1; }
	mkdir -p "$RT"
	touch "$USTRATS"
	{ grep -vF "$name|" "$USTRATS"; printf '%s|%s\n' "$name" "$opts"; } > "$USTRATS.new"
	cat "$USTRATS.new" > "$USTRATS"
	rm -f "$USTRATS.new"
	chown root:wheel "$USTRATS" 2>/dev/null
	chmod 644 "$USTRATS"
	ok "своя стратегия «%s» добавлена" "$name"
}

custom_remove()
{
	local name=$1
	[ -n "$name" ] || { bad "нет имени стратегии"; return 1; }
	custom_has "$name" || { bad "своей стратегии «%s» нет" "$name"; return 1; }
	grep -vF "$name|" "$USTRATS" > "$USTRATS.new"
	cat "$USTRATS.new" > "$USTRATS"
	rm -f "$USTRATS.new"
	ok "своя стратегия «%s» убрана" "$name"
	# it may be the one that runs, or the one of a site of its own
	if [ "$(current)" = "$name" ]; then cmd_start "$DEFAULT_STRATEGY" >/dev/null 2>&1; fi
	if [ -s "$SITES" ] && awk -F'\t' -v n="$name" '$2 == n { f = 1 } END { exit !f }' "$SITES"; then
		awk -F'\t' -v n="$name" '$2 != n' "$SITES" > "$SITES.new"
		cat "$SITES.new" > "$SITES"
		rm -f "$SITES.new"
		say "  Сайты, у которых она была, вернулись к основной"
		[ -n "$(current)" ] && cmd_start >/dev/null 2>&1
	fi
}

custom_list()
{
	local name opts first=1
	if [ "$1" = --json ]; then
		printf '['
		while IFS='|' read -r name opts; do
			[ -n "$name" ] || continue
			[ $first = 1 ] || printf ','
			first=0
			printf '{"name":%s,"options":%s}' "$(jstr "$name")" "$(jstr "$opts")"
		done < "$USTRATS"
		echo ']'
		return
	fi
	if [ ! -s "$USTRATS" ]; then say "Своих стратегий нет"; return; fi
	say "%sСвои стратегии%s" "${B}" "${N}"
	while IFS='|' read -r name opts; do
		[ -n "$name" ] || continue
		printf '  %s\n    %s%s%s\n' "$name" "${D}" "$opts" "${N}"
	done < "$USTRATS"
}

custom_check()
{
	local opts=$*
	[ -n "$opts" ] || { bad "нет параметров стратегии"; return 1; }
	custom_line_ok "$opts" || { bad "в параметрах есть недопустимое"; return 1; }
	custom_try "$opts" || { bad "движок не принимает такую стратегию"; return 1; }
	ok "движок принимает стратегию"
}

# a file, a link to one or the command line of a Windows .bat: strategies of ours (name|options), a
# simple TOML, a .bat of the Windows version or one line of options. what is already there under the
# same name is replaced
custom_import()
{
	local src=$1 tmp name opts kind n=0
	[ -n "$src" ] || { bad "нет файла или ссылки"; return 1; }
	tmp=$(mktemp)
	if [[ $src =~ ^https?:// ]]; then
		if ! curl -fsSL -m 20 -o "$tmp" "$src"; then rm -f "$tmp"; bad "не удалось скачать %s" "$src"; return 1; fi
		name=$(basename "${src%%\?*}")
	else
		[ -f "$src" ] || { bad "нет файла %s" "$src"; return 1; }
		cat "$src" > "$tmp"
		name=$(basename "$src")
	fi
	name=${name%.*}
	[ -n "$name" ] || name=svoja
	kind=conf
	if grep -qi 'winws' "$tmp" 2>/dev/null; then
		kind=bat
	elif grep -qE '^[[:space:]]*(name|options|args)[[:space:]]*=' "$tmp" 2>/dev/null; then
		kind=toml
	elif ! grep -q '|' "$tmp" && grep -q -- '--dpi-desync' "$tmp"; then
		kind=opts
	fi
	case "$kind" in
		bat)
			opts=$(bat_opts "$tmp")
			[ -n "$opts" ] && custom_add "$name" "$opts" && n=1
			;;
		toml)
			opts=$(toml_opts "$tmp")
			name=$(toml_name "$tmp")
			[ -n "$name" ] || name=imported
			[ -n "$opts" ] && custom_add "$name" "$opts" && n=1
			;;
		opts)
			opts=$(tr '\n' ' ' < "$tmp" | sed 's/  */ /g; s/ $//')
			custom_add "$name" "$opts" && n=1
			;;
		conf)
			while IFS='|' read -r name opts; do
				[ -n "$name" ] && [ -n "$opts" ] || continue
				custom_add "$name" "$opts" && n=$((n + 1))
			done < "$tmp"
			;;
	esac
	rm -f "$tmp"
	[ $n -gt 0 ] || { bad "в %s не нашлось стратегий" "$src"; return 1; }
	ok "импортировано стратегий: %s" "$n"
}

cmd_custom()
{
	case "$1" in
		""|list) shift; custom_list "$@" ;;
		add)
			shift
			need_root custom add "$@"
			custom_add "$@"
			;;
		remove|rm)
			shift
			need_root custom remove "$@"
			custom_remove "$1"
			;;
		check|test) shift; custom_check "$@" ;;
		import)
			shift
			need_root custom import "$@"
			custom_import "$1"
			;;
		*) die "custom: list, add, remove, check, import" ;;
	esac
}

