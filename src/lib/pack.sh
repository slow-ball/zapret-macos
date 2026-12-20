# shellcheck shell=bash
# zapret.sh: fresh strategies without a release. Sourced by src/zapret.sh, which defines the constants.
#
# The strategies of the Windows version, its fake payloads and the site lists come out more often than
# releases. CI packs them (build/pack.sh) and signs the pack with a key of its own, PACK_KEY, in a
# namespace of its own: a pack signature can't pass for a release one. A pack holds no code, and every
# line of it is checked against what a strategy may contain (pack_valid): even a forged one could spoil
# the bypass, not write or run anything. It lives in $RT/pack, apart from the release: while it is newer
# than the release's Windows version, the strategies of the Windows version, the fake payloads and the
# lists come from it (nq_dir, list_file), and without it — from the release again. Our own strategies of
# macOS and the code come only with releases.

PACK_URL="https://github.com/$REPO/releases/download/pack-v2"
PACK_MODES=""          # the modes of the installed pack are fixed once per run (pack_modes)

# the stamp of a pack: <version of the Windows version>+<UTC date and time of the pack>
pack_stamp() { cat "$RT/pack/STAMP" 2>/dev/null; }
packs_on() { [ ! -f "$RT/pack-off" ]; }

# one line of a strategy file: only options of the bypass, paths only into its own folders
pack_option_ok()
{
	local l=$1 v
	case "$l" in *..*|*'$'*|*'`'*|*\\*) return 1 ;; esac
	case "$l" in
		--flowseal-v2|--lua-init=@@BASE@/flowseal/zapret-lib.lua|--lua-init=@@BASE@/flowseal/zapret-antidpi.lua|--lua-init=@@BASE@/flowseal/wssize-compensate.lua|--lua-init=@@BASE@/flowseal/wssize-retry.lua|--lua-init=@@BASE@/flowseal/quic-upgrade.lua) return 0 ;;
		--name=*) [[ $l =~ ^--name=\"[a-zA-Z0-9_.\ -]+\"$ ]]; return ;;
		--blob=*) [[ $l =~ ^--blob=[a-zA-Z0-9_]+:(0x[0-9A-Fa-f]+|@@BASE@/bin/[a-zA-Z0-9_.-]+[.]bin)$ ]]; return ;;
		--lua-desync=*) [[ $l =~ ^--lua-desync=(fake|multisplit|multidisorder|fakedsplit|hostfakesplit|send|syndata|udplen|quic_upgrade|wssize|wssize_fixer|wssize_first_retry|wssize_compensate)(:[a-z_0-9]+(=[a-zA-Z0-9.,_=+-]+)?)*$ ]]; return ;;
		--template=*|--import=*|--in-range=*|--out-range=*|--payload=*|--ipcache-hostname=*|--ipcache-lifetime=*) [[ ${l#*=} =~ ^[a-zA-Z0-9_,-]+$ ]]; return ;;
	esac
	[[ $l =~ ^--(new|ip-id=[a-z]+|filter-(tcp|udp)=\"?[0-9,@A-Z_-]+\"?|filter-l3=ipv[46]|filter-l7=[a-z0-9,]+|hostlist(-exclude)?-domains=[a-z0-9.,-]+|(hostlist|hostlist-exclude|hostlist-auto|ipset|ipset-exclude)=.+|dpi-desync(-[a-z0-9]+)*(=.+)?|dup(-[a-z0-9]+)*(=.+)?|orig(-[a-z0-9]+)*(=.+)?)$ ]] || return 1
	# a value with a path: a fake payload of the pack or a list of zapret
	v=${l#*=}
	v=${v//\"/}
	case "$v" in
		*/*) case "$v" in @BASE@/bin/*.bin|@LISTS@/*.txt) ;; *) return 1 ;; esac ;;
		@*) case "$v" in @IPSET@|@GAMEIPSET@|@GAME_TCP@|@GAME_UDP@) ;; *) return 1 ;; esac ;;
	esac
	return 0
}

# a list: domains (^ — this one only, without subdomains), addresses and networks, comments
pack_list_ok() { ! grep -vE '^([#].*|\^?[a-z0-9.*_-]+|[0-9a-f.:]+(/[0-9]+)?|[[:space:]]*)$' "$1" >/dev/null; }

# the unpacked pack in $1 holds only what a pack may hold, and each piece is what it should be
pack_valid()
{
	local d=$1 f rel l
	[ -d "$d" ] && [ ! -L "$d" ] || return 1
	[ -z "$(find "$d" ! -type f ! -type d)" ] || return 1
	[ -z "$(find "$d" -type f -links +1)" ] || return 1
	[[ $(cat "$d/STAMP" 2>/dev/null) =~ ^[0-9.]+[a-z]?\+[0-9]{8}\.[0-9]{4}$ ]] || return 1
	[ -s "$d/nfqws/strategies.tsv" ] || return 1
	while IFS= read -r f; do
		rel=${f#"$d"/}
		case "$rel" in
			STAMP|nfqws/strategies.tsv|nfqws/windows-version|nfqws/ipset-game.txt) ;;
			nfqws/strategies/*.conf.in)
				while IFS= read -r l || [ -n "$l" ]; do
					[ -z "$l" ] || pack_option_ok "$l" || { echo "pack: $rel: $l" >&2; return 1; }
				done < "$f"
				;;
			nfqws/bin/*.bin) [ "$(stat -f %z "$f")" -le 65536 ] || return 1 ;;
			lists/list-general.txt|lists/list-google.txt|lists/list-exclude.txt|lists/ipset-exclude.txt)
				pack_list_ok "$f" || { echo "pack: $rel" >&2; return 1; } ;;
			*) echo "pack: лишний файл $rel" >&2; return 1 ;;
		esac
	done < <(find "$d" -type f)
	while IFS=$'\t' read -r f _ || [ -n "$f" ]; do
		[[ $f =~ ^[a-z0-9-]+$ ]] && [ -s "$d/nfqws/strategies/$f.conf.in" ] || return 1
	done < "$d/nfqws/strategies.tsv"
	awk -F'\t' 'NF != 2 || $1 !~ /^[a-z0-9-]+$/ || $2 !~ /^[A-Za-z0-9() _.-]+$/ || ids[$1]++ || names[$2]++ { bad = 1 } END { exit bad }' "$d/nfqws/strategies.tsv"
}

# the engine drops root before it reads the pack (droproot) and runs as nobody: every file of the pack
# must be readable by others. a pack built under umask 077 came root-only, and then no strategy of the
# Windows version started at all, so an installed pack gets its modes fixed on first use
pack_modes()
{
	[ "$(id -u)" = 0 ] || return 0
	[ -z "$PACK_MODES" ] || return 0
	PACK_MODES=1
	[ -n "$(find "$RT/pack" \( -type d ! -perm -o=rx \) -o \( -type f ! -perm -o=r \) 2>/dev/null | head -1)" ] &&
		chmod -R u+rwX,go+rX,go-w "$RT/pack" 2>/dev/null
	return 0
}

# a pack is used while it is on and its Windows version is not older than the release's
pack_active()
{
	packs_on && [ -f "$RT/pack/STAMP" ] || return 1
	pack_modes
	local mine theirs
	mine=$(cat "$RT/nfqws/windows-version" 2>/dev/null)
	theirs=$(cat "$RT/pack/nfqws/windows-version" 2>/dev/null)
	[ "$theirs" = "$mine" ] || newer "$theirs" "$mine"
}

# where the strategies of the Windows version, the fake payloads and the game addresses come from
nq_dir() { if pack_active; then echo "$RT/pack/nfqws"; else echo "$RT/nfqws"; fi; }
# where a list of zapret comes from: $1 its name, like list-general.txt
list_file() { if pack_active && [ -f "$RT/pack/lists/$1" ]; then echo "$RT/pack/lists/$1"; else echo "$RT/$1"; fi; }

# pack update: the latest pack if it is new, checked and laid over; pack on|off; pack status [--json]
pack_recover()
{
	local old new live
	[ -f "$RT/pack.pending" ] || return 0
	read -r old new < "$RT/pack.pending" || return 1
	live=$(pack_stamp)
	if [ -n "$live" ] && [ "$live" != "$old" ]; then
		[ "$live" = "$new" ] || return 1
		[ "$old" = - ] || [ "$(cat "$RT/pack.undo/STAMP" 2>/dev/null)" = "$old" ] || return 1
		mv "$RT/pack" "$RT/pack.rejected" || return 1
	fi
	if [ "$old" != - ] && [ ! -e "$RT/pack" ]; then
		[ "$(cat "$RT/pack.undo/STAMP" 2>/dev/null)" = "$old" ] || return 1
		mv "$RT/pack.undo" "$RT/pack" || return 1
	fi
	[ "$old" = - ] || [ "$(pack_stamp)" = "$old" ] || return 1
	rm -f "$RT/pack.pending" || return 1
	rm -rf "$RT/pack.rejected" "$RT/pack.new"
}

# Keep the live catalog and its lists intact. Resolve candidate assets in a subshell.
pack_preflight()
(
	local file name probe current_game current_scope mode
	current_game=$(game_mode)
	current_scope=$(scope)
	probe=$(mktemp "$RT/.preflight.XXXXXX") || return 1
	trap 'rm -f "$probe"' EXIT
	nq_dir() { echo "$RT/pack.new/nfqws"; }
	nq_tsv() { echo "$RT/pack.new/nfqws/strategies.tsv"; }
	game_mode() { if [ "$mode" = full ]; then echo all; else echo "$current_game"; fi; }
	scope() { if [ "$mode" = full ]; then echo all; else echo "$current_scope"; fi; }
	while IFS=$'\t' read -r file name || [ -n "$file" ]; do
		[ "$(head -1 "$RT/pack.new/nfqws/strategies/$file.conf.in")" = --flowseal-v2 ] || return 1
		for mode in full current; do
			if [ "$mode" = current ] && [ "$current_game:$current_scope" = all:all ]; then continue; fi
			: > "$probe" || return 1
			nfqws_conf "nfqws $name" "$probe" && [ -s "$probe" ] &&
				! grep -Eq '@[A-Z_]+@' "$probe" && nfqws_dry_run "$probe" || { log "pack: rejected $file ($mode)"; return 1; }
		done
	done < "$RT/pack.new/nfqws/strategies.tsv"
)

pack_commit()
{
	local old stamp was active=0 mine theirs
	old=$(pack_stamp); stamp=$(cat "$RT/pack.new/STAMP") || return 1
	was=$(current)
	mine=$(cat "$RT/nfqws/windows-version") || return 1
	theirs=$(cat "$RT/pack.new/nfqws/windows-version") || return 1
	[ "$theirs" = "$mine" ] || newer "$theirs" "$mine" || return 1
	if is_windows "$was"; then
		cut -f2 "$RT/pack.new/nfqws/strategies.tsv" | grep -Fxq -- "${was#nfqws }" || return 1
	fi
	if [ -x "$RT/nfqws/bin/utunws" ]; then
		pack_preflight || { echo "$stamp" > "$RT/pack-bad"; return 1; }
	fi
	running && active=1
	rm -rf "$RT/pack.undo" "$RT/pack.rejected" || return 1
	printf '%s %s\n' "${old:--}" "$stamp" > "$RT/pack.marker" && mv "$RT/pack.marker" "$RT/pack.pending" || return 1
	if [ -d "$RT/pack" ]; then mv "$RT/pack" "$RT/pack.undo" || return 1; fi
	if ! mv "$RT/pack.new" "$RT/pack"; then pack_recover; return 1; fi
	if [ "$active" = 0 ] && [ -n "$was" ] && [ -x "$RT/nfqws/bin/utunws" ]; then
		if ! nfqws_conf "$was" "$RT/pack.probe" || ! nfqws_dry_run "$RT/pack.probe"; then
			rm -f "$RT/pack.probe"; pack_recover; return 1
		fi
		rm -f "$RT/pack.probe"
	fi
	if [ "$active" = 1 ]; then
		if [ -f "$RT/stopped" ] || [ "$(current)" != "$was" ]; then pack_recover; return 1; fi
		if ! (cmd_start "$was" >/dev/null 2>&1); then
			pack_recover || return 1
			echo "$stamp" > "$RT/pack-bad"
			if [ ! -f "$RT/stopped" ] && [ "$(current)" = "$was" ]; then (cmd_start "$was" >/dev/null 2>&1); fi
			return 1
		fi
	fi
	rm -f "$RT/pack.pending" || return 1
	if [ -d "$RT/pack.undo" ]; then
		rm -rf "$RT/pack.previous" && mv "$RT/pack.undo" "$RT/pack.previous" || return 1
	fi
	log "pack: $stamp"
}

cmd_pack()
(
	[ "$1" = status ] && { pack_action "$@"; return; }
	need_root pack "$@"
	/usr/bin/shlock -p "$$" -f "$RT/check.lock" || return 1
	trap 'rm -f "$RT/check.lock"' EXIT
	pack_recover || return 1
	pack_action "$@"
)

pack_action()
{
	case "$1" in
		on)  need_root pack on; rm -f "$RT/pack-off"; ok "свежие стратегии без обновления: включены" ;;
		off) need_root pack off; touch "$RT/pack-off"; rm -rf "$RT/pack"; ok "свежие стратегии без обновления: выключены" ;;
		status)
			if [ "$2" = --json ]; then
				printf '{"on":%s,"stamp":%s}\n' "$(jbool packs_on)" "$(jstr "$(pack_stamp)")"
			elif [ -n "$(pack_stamp)" ]; then ok "свежие стратегии: %s" "$(pack_stamp)"
			else say "свежие стратегии: из релиза"; fi
			;;
		recover) return 0 ;;
		foreground)
			update_window_open || return 0
			if blocked_update --foreground && running && [ "$(scope)" = smart ]; then write_lists; nfqws_reload >/dev/null; fi
			packs_on || return 0
			[ -n "$(find "$RT/pack-checked" -mtime -1 2>/dev/null)" ] && return 0
			update_window_open || return 0
			pack_action update --foreground
			;;
		rollback)
			local rejected
			packs_on && pack_valid "$RT/pack.previous" || return 1
			rejected=$(pack_stamp)
			rm -rf "$RT/pack.new" && cp -R "$RT/pack.previous" "$RT/pack.new" || return 1
			pack_commit || die "Не удалось восстановить пакет"
			echo "$rejected" > "$RT/pack-bad"
			;;
		update)
			need_root pack update
			packs_on || return 0
			local tmp stamp
			tmp=$(mktemp -d)
			if ! curl -fsSL -m 30 -o "$tmp/pack.tar.gz" "$PACK_URL/pack.tar.gz" ||
				! curl -fsSL -m 30 -o "$tmp/pack.tar.gz.sig" "$PACK_URL/pack.tar.gz.sig"; then
				rm -rf "$tmp"; die "Не удалось скачать свежие стратегии"
			fi
			if ! verify_pack "$tmp/pack.tar.gz" "$tmp/pack.tar.gz.sig"; then
				rm -rf "$tmp"; log "pack: подпись не совпала"; die "Подпись свежих стратегий не совпала — не ставлю"
			fi
			mkdir "$tmp/x"
			if ! tar -xzf "$tmp/pack.tar.gz" -C "$tmp/x" || ! pack_valid "$tmp/x"; then
				rm -rf "$tmp"; log "pack: недопустимое содержимое"; die "В свежих стратегиях недопустимое содержимое — не ставлю"
			fi
			if [ "$2" = --foreground ]; then
				if ! update_window_open; then rm -rf "$tmp"; return 1; fi
				touch "$RT/pack-checked"
			fi
			stamp=$(cat "$tmp/x/STAMP")
			if [ "$stamp" = "$(pack_stamp)" ] || [ "$stamp" = "$(cat "$RT/pack-bad" 2>/dev/null)" ]; then
				rm -rf "$tmp"; ok "свежие стратегии уже стоят: %s" "$stamp"; return 0
			fi
			local selected
			selected=$(current)
			if is_windows "$selected" && ! cut -f2 "$tmp/x/nfqws/strategies.tsv" | grep -Fxq -- "${selected#nfqws }"; then
				rm -rf "$tmp"; log "pack: keeping $selected"; return 0
			fi
			rm -rf "$RT/pack.new"
			if ! mv "$tmp/x" "$RT/pack.new" || ! chown -R root:wheel "$RT/pack.new" || ! chmod -R u+rwX,go+rX,go-w "$RT/pack.new"; then
				rm -rf "$tmp" "$RT/pack.new"; return 1
			fi
			rm -rf "$tmp"
			pack_commit || die "Не удалось применить пакет %s" "$stamp"
			ok "свежие стратегии: %s" "$stamp"
			;;
		*) die "pack: %s" "update, on, off, status" ;;
	esac
}

# true if $2 signs $1 with the key of packs, in the namespace of packs
verify_pack()
{
	local keys r
	keys=$(mktemp)
	printf 'zapret %s\n' "$PACK_KEY" > "$keys"
	ssh-keygen -Y verify -f "$keys" -I zapret -n zapret-pack -s "$2" < "$1" >/dev/null 2>&1
	r=$?
	rm -f "$keys"
	return $r
}
