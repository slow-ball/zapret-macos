# shellcheck shell=bash
# zapret.sh: the app. Sourced by src/zapret.sh, which defines the constants.

# Inspect the active GUI without sending Apple events that could launch a closed app.
# MainView switches zapret to accessory mode when its last window closes.
update_window_open()
{
	[ "$(as_user /usr/bin/osascript -l JavaScript -e '
		ObjC.import("AppKit")
		const app = $.NSWorkspace.sharedWorkspace.frontmostApplication
		ObjC.unwrap(app.bundleIdentifier) === "com.zapret-macos.app" && app.activationPolicy === 0 && !app.hidden
	' 2>/dev/null)" = true ]
}

# installs zapret.app into /Applications: from the release, checked against the pinned checksum,
# or built from the project's sources (needs Command Line Tools)
cmd_app()
{
	if [ "$(id -u)" = 0 ]; then
		as_user "$SELF" app "$@"
		return
	fi
	local tmp ok=1 have
	if [ "$1" = --if-outdated ]; then
		have=$(defaults read /Applications/zapret.app/Contents/Info.plist CFBundleShortVersionString 2>/dev/null)
		# only an older app is replaced: the scripts may be the older part, and a newer app stays
		newer "$VERSION" "$have" || return 0
		update_window_open || return 1
		say "Обновляю приложение: %s → %s" "${have:-?}" "$VERSION"
	fi
	tmp=$(mktemp -d)
	if [ -n "$APPSHA256" ]; then
		say "%sСкачиваю приложение…%s" "${B}" "${N}"
		if { { [ -f "$RT/pending-release/app.zip" ] && cp "$RT/pending-release/app.zip" "$tmp/app.zip" &&
			echo "$APPSHA256  $tmp/app.zip" | shasum -a 256 -c --status; } ||
			curl -fL -m 120 --retry 3 --retry-delay 3 --retry-connrefused --progress-bar -o "$tmp/app.zip" "https://github.com/$REPO/releases/download/$APPTAG/zapret-app.zip"; } &&
			echo "$APPSHA256  $tmp/app.zip" | shasum -a 256 -c --status && ditto -x -k "$tmp/app.zip" "$tmp"; then
			ok=0
		else
			bad "Не удалось скачать приложение или контрольная сумма не совпала"
		fi
	elif xcrun --find swiftc >/dev/null 2>&1 && [ -x "$PROJECT/build/app.sh" ]; then
		say "%sСобираю приложение из исходников (около 20 секунд)…%s" "${B}" "${N}"
		if "$PROJECT/build/app.sh" "$tmp" >/dev/null 2>&1; then ok=0; else bad "Сборка не удалась"; fi
	else
		bad "Нужны Command Line Tools: выполнить xcode-select --install"
	fi
	if [ $ok = 0 ]; then
		# Never wake the GUI after a quit during the download, including updates from old scripts.
		if [ "$1" = --if-outdated ] && ! update_window_open; then
			rm -rf "$tmp"
			return 1
		fi
		local swap
		swap=$(mktemp -d /Applications/.zapret.XXXXXX) || { rm -rf "$tmp"; return 1; }
		if ! ditto "$tmp/zapret.app" "$swap/zapret.app" || [ ! -x "$swap/zapret.app/Contents/MacOS/zapret" ] ||
			{ [ "$1" = --if-outdated ] && ! update_window_open; }; then
			rm -rf "$tmp" "$swap"
			return 1
		fi
		if pgrep -u "$(id -u)" -x zapret >/dev/null; then
			osascript -e 'if application "zapret" is running then tell application "zapret" to quit' >/dev/null 2>&1
			pkill -x zapret 2>/dev/null
		fi
		if [ -d /Applications/zapret.app ]; then
			mv /Applications/zapret.app "$swap/previous.app" || { rm -rf "$tmp"; return 1; }
		fi
		xattr -dr com.apple.quarantine "$swap/zapret.app" 2>/dev/null
		if ! mv "$swap/zapret.app" /Applications/zapret.app || ! open /Applications/zapret.app; then
			if [ -d "$swap/previous.app" ]; then
				mv /Applications/zapret.app "$swap/failed.app" 2>/dev/null
				mv "$swap/previous.app" /Applications/zapret.app
			fi
			rm -rf "$tmp"
			return 1
		fi
		rm -rf "$swap"
		ok "приложение zapret установлено и открыто — иконка в строке меню"
	fi
	rm -rf "$tmp"
	return $ok
}
