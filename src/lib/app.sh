# shellcheck shell=bash
# zapret.sh: the app. Sourced by src/zapret.sh, which defines the constants.

# Inspect the active GUI without sending Apple events that could launch a closed app.
# MainView switches zapret to accessory mode when its last window closes.
update_window_open()
{
	[ "$(as_user /usr/bin/osascript -l JavaScript -e '
		ObjC.import("AppKit")
		const app = $.NSWorkspace.sharedWorkspace.frontmostApplication
		ObjC.unwrap(app.bundleIdentifier) === "com.zapret-macos.app" && String(app.activationPolicy) === "0" && !app.hidden
	' 2>/dev/null)" = true ]
}

# Manual updates survive switching windows. A closed window becomes accessory.
update_app_pid()
{
	as_user /usr/bin/osascript -l JavaScript -e '
		ObjC.import("AppKit")
		const apps = $.NSWorkspace.sharedWorkspace.runningApplications.js.filter(a =>
			ObjC.unwrap(a.bundleIdentifier) === "com.zapret-macos.app")
		if (apps.length === 1 && String(apps[0].activationPolicy) === "0" &&
			ObjC.unwrap(apps[0].bundleURL.path) === "/Applications/zapret.app") apps[0].processIdentifier
	' 2>/dev/null
}

bundle_version()
{
	/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1/Contents/Info.plist" 2>/dev/null
}

valid_app_bundle()
{
	[ -x "$1/Contents/MacOS/zapret" ] &&
		[ "$(bundle_version "$1")" = "$VERSION" ] &&
		[ "$(bundle_version "$1/Contents/PlugIns/ZapretWidget.appex")" = "$VERSION" ] &&
		/usr/bin/codesign --verify --deep --strict "$1"
}

# installs zapret.app into /Applications: from the release, checked against the pinned checksum,
# or built from the project's sources (needs Command Line Tools)
cmd_app()
{
	if [ "$(id -u)" = 0 ]; then
		as_user "$SELF" app "$@"
		return
	fi
	local tmp ok=1 have pid=""
	if [ "$1" = --if-outdated ]; then
		have=$(bundle_version /Applications/zapret.app 2>/dev/null)
		# only an older app is replaced: the scripts may be the older part, and a newer app stays
		newer "$VERSION" "$have" || return 0
		pid=$(update_app_pid)
		[[ $pid =~ ^[1-9][0-9]*$ ]] || return 1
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
		if [ "$1" = --if-outdated ] && [ "$(update_app_pid)" != "$pid" ]; then
			rm -rf "$tmp"
			return 1
		fi
		local swap
		swap=$(mktemp -d /Applications/.zapret.XXXXXX) || { rm -rf "$tmp"; return 1; }
		if ! ditto "$tmp/zapret.app" "$swap/zapret.app" || ! valid_app_bundle "$swap/zapret.app" ||
			{ [ "$1" = --if-outdated ] && [ "$(update_app_pid)" != "$pid" ]; }; then
			rm -rf "$tmp" "$swap"
			return 1
		fi
		if [ -n "$pid" ]; then
			kill -TERM "$pid" || { rm -rf "$tmp" "$swap"; return 1; }
			local i
			for ((i=0; i<50; i++)); do
				kill -0 "$pid" 2>/dev/null || break
				sleep 0.1
			done
			if kill -0 "$pid" 2>/dev/null; then rm -rf "$tmp" "$swap"; return 1; fi
		elif pgrep -u "$(id -u)" -x zapret >/dev/null; then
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
