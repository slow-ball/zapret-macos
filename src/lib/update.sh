# shellcheck shell=bash
# zapret.sh: update / rollback / uninstall. Sourced by src/zapret.sh, which defines the constants.

# a version number, nothing else: it goes into a URL
valid_version() { [[ $1 =~ ^[0-9]+(\.[0-9]+){1,3}$ ]]; }

# the version that was installed before the last update: the app offers to go back to it
previous_version()
{
	local p
	p=$(cat "$RT/previous" 2>/dev/null)
	valid_version "$p" && [ "$p" != "$VERSION" ] && echo "$p"
}

# true if $2 is a signature of the file $1 made with a release key (build/release.sh)
verify_release()
{
	local keys r
	keys=$(mktemp)
	printf 'zapret %s\n' "$RELEASE_KEY" ${RELEASE_KEY_BACKUP:+"$RELEASE_KEY_BACKUP"} > "$keys"
	ssh-keygen -Y verify -f "$keys" -I zapret -n zapret-release -s "$2" < "$1" >/dev/null 2>&1
	r=$?
	rm -f "$keys"
	return $r
}

# Staging is optional. Cancel a long transfer if the main window loses focus.
release_download()
{
	local mode=$1 pid
	shift
	if [ "$mode" != --stage ]; then curl "$@"; return; fi
	autoupdate_on && update_window_open || return 1
	curl "$@" &
	pid=$!
	while kill -0 "$pid" 2>/dev/null; do
		sleep 1
		if ! autoupdate_on || ! update_window_open; then
			kill "$pid" 2>/dev/null
			wait "$pid" 2>/dev/null
			return 1
		fi
	done
	wait "$pid"
}

release_space()
{
	local path free
	for path in /tmp "$RT" "$PROJECT" /Applications; do
		[ -d "$path" ] || continue
		free=$(LC_ALL=C df -Pk "$path" | awk 'END {print $4}')
		if ! [[ $free =~ ^[0-9]+$ ]] || [ "$free" -lt 131072 ]; then
			bad "Для обновления нужно 128 МБ свободного места."
			return 1
		fi
	done
}

release_zip()
{
	echo "$1  $2" | shasum -a 256 -c --status && /usr/bin/unzip -tq "$2" >/dev/null 2>&1
}

# installs the latest release; --to: the previous version (going back) or this one again (the files
# of /opt/zapret-macos differ from the release, see the integrity check of the app). no password is
# asked (sudoers): whoever runs it gets only a signed release, and no older one than the previous.
# a release is the archive build/release.sh attached to it, signed with the release key: whoever gets
# hold of the GitHub account still can't push code to the macs. tests set ZAPRET_UPDATE_REF to a
# commit and get its unsigned archive: only root can pass it, the sudoers rule allows no variables
cmd_update()
{
	need_root update "$@"
	local rv="" ref tmp src back=0 again=0
	local cache="$RT/pending-release" stage tag digest
	if [ "$1" = --apply ] || [ "$1" = --stage ]; then
		autoupdate_on && update_window_open && [ -z "$ZAPRET_UPDATE_REF" ] || return 1
		if [ "$1" = --apply ]; then
			rv=$(cat "$cache/version" 2>/dev/null)
		else
			rv=$2
		fi
		valid_version "$rv" && newer "$rv" "$VERSION" && newer "$rv" "$(cat "$RT/skip-version" 2>/dev/null)" || return 1
	elif [ "$1" = --auto ]; then
		autoupdate_on && update_window_open || return 0
		rv=$(remote_version)
		newer "$rv" "$(cat "$RT/skip-version" 2>/dev/null)" || return 0
		autoupdate_on && update_window_open || return 0
	elif [ "$1" = --to ]; then
		valid_version "$2" || die "Не похоже на номер версии: %s" "$2"
		if [ "$2" = "$VERSION" ]; then
			again=1
		elif [ "$2" = "$(previous_version)" ]; then
			back=1
		else
			die "Вернуть можно только предыдущую версию"
		fi
		rv=$2
	elif [ -n "$ZAPRET_UPDATE_REF" ]; then
		rv=$(release_download "$1" -fsSL -m 8 "https://raw.githubusercontent.com/$REPO/$ZAPRET_UPDATE_REF/src/VERSION" | head -1)
	else
		rv=$(remote_version)
	fi
	[ -n "$rv" ] || die "Не удалось проверить обновления (GitHub недоступен?)"
	if [ $back = 0 ] && [ $again = 0 ] && ! newer "$rv" "$VERSION"; then
		# the files are new but the root copy the app and services use may not be: the project
		# folder was replaced by hand, or an update stopped halfway
		if [ "$SRC" != "$RT" ] && [ "$(cat "$RT/VERSION" 2>/dev/null)" != "$VERSION" ]; then
			finish_update "$SELF" || return 1
			ok "Обновлено до %s" "$VERSION"
		else
			# the scripts are current, the app may not be: an update stopped before it was replaced
			if app_installed; then cmd_app --if-outdated || return 1; fi
			ok "Установлена последняя версия (%s)" "$VERSION"
		fi
		return
	fi
	if [ $again = 1 ]; then say "Переустанавливаю %s" "${B}$rv${N}"
	elif [ $back = 1 ]; then say "Возвращаю %s → %s" "$VERSION" "${B}$rv${N}"
	else say "Обновляю %s → %s" "$VERSION" "${B}$rv${N}"; fi
	# in /tmp: root's own temporary folder is closed to the user, who copies the files into the project
	release_space || return 1
	tmp=$(mktemp -d /tmp/zapret-update.XXXXXX) || return 1
	if [ -n "$ZAPRET_UPDATE_REF" ]; then
		curl -fsSL -o "$tmp/u.tar.gz" "https://github.com/$REPO/archive/$ZAPRET_UPDATE_REF.tar.gz" || { rm -rf "$tmp"; die "Не удалось скачать %s" "$rv"; }
	else
		ref="https://github.com/$REPO/releases/download/v$rv/zapret-macos-$rv.tar.gz"
		if [ "$1" = --apply ]; then
			cp "$cache/u.tar.gz" "$cache/u.tar.gz.sig" "$tmp/" || { rm -rf "$tmp"; return 1; }
		elif ! release_download "$1" -fsSL -m 90 -o "$tmp/u.tar.gz" "$ref" || ! release_download "$1" -fsSL -m 20 -o "$tmp/u.tar.gz.sig" "$ref.sig"; then
			rm -rf "$tmp"; die "Не удалось скачать %s" "$rv"
		fi
		if ! verify_release "$tmp/u.tar.gz" "$tmp/u.tar.gz.sig"; then
			[ "$1" != --apply ] || rm -rf "$cache"
			rm -rf "$tmp"
			log "$(msg "update: подпись %s не совпала, обновление отменено" "$rv")"
			die "Подпись обновления %s не совпала — обновление отменено" "$rv"
		fi
	fi
	mkdir "$tmp/x" || { rm -rf "$tmp"; return 1; }
	tar -xzf "$tmp/u.tar.gz" -C "$tmp/x" || { rm -rf "$tmp"; die "Не удалось распаковать"; }
	src=$(find "$tmp/x" -mindepth 1 -maxdepth 1 -type d | head -1)
	[ "$(cat "$src/src/VERSION" 2>/dev/null)" = "$rv" ] || { rm -rf "$tmp"; die "В загрузке не та версия"; }
	if [ "$1" = --stage ] || [ "$1" = --apply ]; then
		tag=$(awk -F'[= ]' '/^APPTAG=/{print $2;exit}' "$src/src/zapret.sh")
		digest=$(awk -F'[= ]' '/^APPSHA256=/{print $2;exit}' "$src/src/zapret.sh")
		if ! [[ $tag =~ ^utunws-[0-9]+$ && $digest =~ ^[a-fA-F0-9]{64}$ ]]; then rm -rf "$tmp"; return 1; fi
		if [ "$1" = --stage ]; then
			stage=$(mktemp -d "$RT/.stage.XXXXXX") || { rm -rf "$tmp"; return 1; }
			if autoupdate_on && update_window_open &&
				release_download "$1" -fsSL -m 120 -o "$stage/app.zip" "https://github.com/$REPO/releases/download/$tag/zapret-app.zip" &&
				release_zip "$digest" "$stage/app.zip" &&
				mv "$tmp/u.tar.gz" "$tmp/u.tar.gz.sig" "$stage/" && echo "$rv" > "$stage/version" &&
				chmod -R go+rX "$stage" && autoupdate_on && update_window_open &&
				rm -rf "$cache" && mv "$stage" "$cache"; then
				rm -rf "$tmp"
				return 0
			fi
			rm -rf "$stage" "$tmp"
			return 1
		fi
		release_zip "$digest" "$cache/app.zip" || { rm -rf "$tmp" "$cache"; return 1; }
	fi
	if { [ "$1" = --auto ] || [ "$1" = --apply ]; } && ! { autoupdate_on && update_window_open; }; then
		rm -rf "$tmp"
		return 1
	fi
	release_space || { rm -rf "$tmp"; return 1; }
	chmod -R go+rX "$tmp" || { rm -rf "$tmp"; return 1; }
	if [ -d "$PROJECT/.git" ]; then
		as_user git -C "$PROJECT" pull --ff-only || die "git pull не удался"
	else
		# the user's own lists stay
		as_user rsync -a --exclude lists/list-user.txt --exclude lists/list-exclude-user.txt \
			"$src/" "$PROJECT/" || die "Не удалось обновить файлы"
	fi
	ok "Файлы обновлены"
	if [ $again = 0 ]; then
		echo "$VERSION" > "$RT/previous"
		# after going back the daily autoupdate leaves the version it came from alone
		if [ $back = 1 ]; then echo "$VERSION" > "$RT/skip-version"; else rm -f "$RT/skip-version"; fi
	fi
	log "update: $VERSION → $rv"
	# the new script runs from this download, never from the project folder: any program of the user
	# can change that one
	finish_update "$src/src/zapret.sh" || { rm -rf "$tmp"; return 1; }
	rm -rf "$cache"
	rm -rf "$tmp"
}

# after new files: the root copy, the running strategy and the app follow them.
# done by the new script ($1): it knows the new version
finish_update()
{
	local new=$1
	if running; then
		say "Перезапускаю zapret…"
		ZAPRET_PROJECT="$PROJECT" "$new" start || return 1
	else
		# the root copy the app and launchd use must be new too
		ZAPRET_PROJECT="$PROJECT" "$new" sync || return 1
	fi
	if app_installed; then ZAPRET_PROJECT="$PROJECT" "$new" app --if-outdated; fi
}

remove_runtime()
{
	local i
	[ -n "$RT" ] && [ "$RT" != / ] || return 1
	for i in 1 2 3 4 5; do
		rm -rf "$RT" 2>/dev/null && [ ! -e "$RT" ] && return 0
		sleep 0.2
	done
	return 1
}

cmd_uninstall()
{
	need_root uninstall "$@"
	local a=y
	# --yes: confirmed elsewhere (the app asks itself)
	[ "$1" = --yes ] || read -r -p "$(msg "Удалить zapret полностью (службы, правила файрвола, %s)? [y/N] " "$RT")" a
	case "$a" in y|Y) ;; *) return ;; esac
	if grep -Fxq "$HOSTS_OPEN" "$HOSTS_FILE"; then
		hosts_write </dev/null || return 1
		dscacheutil -flushcache
	fi
	rm -f "$RT/autofix" "$RT/autoupdate"
	background_job off
	nfqws_stop
	rm -f "$NQ_PLIST" "$NQ_READY"
	launchctl bootout system/$TG_LABEL 2>/dev/null
	rm -f "$TG_PLIST"
	# the DNS for neural networks would stay in the system without the app that switches it off
	dns_restore || return 1
	dns_remove_ours
	if running || telegram_running || launchctl print "system/$WD_LABEL" >/dev/null 2>&1 ||
		launchctl print "system/$NQ_LABEL" >/dev/null 2>&1 || launchctl print "system/$TG_LABEL" >/dev/null 2>&1; then return 1; fi
	rm -f "$LEARN_BG" /var/run/zapret-macos.guard
	rmdir /var/run/zapret-macos.telegram.lock 2>/dev/null || :
	rm -f /var/run/zapret-macos.nfqws-{game,ipv6,waiting} "$LOG" "$NQ_LOG" /var/log/zapret-macos-telegram.log
	rm -f /etc/sudoers.d/zapret-macos
	remove_runtime || { bad "Не удалось удалить папку службы"; return 1; }
	ok "zapret удалён. Папку проекта можно удалить вручную."
}
