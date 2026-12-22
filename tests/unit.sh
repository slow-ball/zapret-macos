#!/bin/bash
# The fixtures run in subshells so their mock paths and host lists never leak into the next test.
# shellcheck disable=SC2030,SC2031
# shellcheck source-path=SCRIPTDIR/..
# shellcheck disable=SC2016,SC2034,SC2329  # eval in single quotes on purpose; the sourced code reads PROJECT and json and calls the stubs
# Fast tests of the logic of zapret.sh: no root, no network, a few seconds. Run: tests/unit.sh
# The script is sourced as a library (ZAPRET_LIB_ONLY), /opt is replaced by temporary folders.

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/rt" "$TMP/project/lists"
export ZAPRET_LIB_ONLY=1 ZAPRET_TEST_RT="$TMP/rt"
# shellcheck source=src/zapret.sh
. "$ROOT/src/zapret.sh"
PROJECT="$TMP/project"
# the background search marks itself in /var/run: here in the temporary folder
LEARN_BG="$TMP/learn.pid"
LOG="$TMP/log"
chown() { :; }
install_sudoers() { :; }
launchctl() { :; }
pkill() { :; }
sync_runtime
write_lists

passed=0 failed=0
check() {
	local what=$1
	shift
	if "$@"; then passed=$((passed + 1)); else failed=$((failed + 1)); echo "FAIL: $what"; fi
}
eq() { [ "$1" = "$2" ] || { echo "  получено «$1», ожидалось «$2»"; return 1; }; }
has() { printf '%s' "$1" | grep -qF -- "$2" || { echo "  нет «$2»"; return 1; }; }
lacks() { ! printf '%s' "$1" | grep -qF -- "$2" || { echo "  лишнее «$2»"; return 1; }; }
json() { python3 -I -c 'import json, sys; json.loads(sys.stdin.read())' <<<"$1" || { echo "  не JSON: $1"; return 1; }; }

# strategies
check "Windows-версия по префиксу" is_windows "nfqws general (ALT13)"
check "свои — не Windows" eval '! is_windows "macos (ALT5)"'
check "файл стратегии Windows" eq "$(nfqws_file "nfqws general (SIMPLE FAKE)")" v2-general-simple-fake
check "неизвестная стратегия Windows" eq "$(nfqws_file "nfqws нет такой")" ""
check "стратегии Windows-версии первыми" eq "$(strategy_names | head -1)" "nfqws general"
check "свои после них, адаптивная первой" eq "$(own_names | head -2 | tr '\n' '|')" "Адаптивная|macos|"
strategy_count=$(($(wc -l < "$NQ_STRATS") + $(own_names | wc -l)))
check "все стратегии в каталоге" eq "$(strategy_names | wc -l | tr -d ' ')" "$strategy_count"
check "параметры своей по имени" has "$(strategy_opts "macos (ALT5)")" "--dpi-desync=multisplit"
check "чужое имя — без параметров" eq "$(strategy_opts "macos; rm -rf /")" ""
check "известное имя" known_name "macos (ALT14)"
check "чужое имя — неизвестное" eval '! known_name "general (ALT99)"'

# host names: only these go into curl, nfqws lists and strategy names
check "адрес из ссылки" eq "$(host_of "https://www.Example.COM/page?x=1")" example.com
check "порт отрезается" eq "$(host_of "site.ru:443")" site.ru
check "поддомены остаются" eq "$(host_of "rr3---sn-abc.googlevideo.com")" rr3---sn-abc.googlevideo.com
check "пробелы — не адрес" eq "$(host_of "not a site")" ""
check "кавычки — не адрес" eq "$(host_of 'a.com"; touch /tmp/x; "')" ""
check "перевод строки — не адрес" eq "$(host_of $'a.com\nb.com')" ""
check "без точки — не адрес" eq "$(host_of localhost)" ""

# configs for each scope, kind of strategy and game filter
c="$TMP/n.conf"
echo all > "$RT/scope"; rm -f "$RT/game"
nfqws_conf "nfqws general (ALT13)" "$c"
check "Windows использует нативные профили" eq "$(head -1 "$c")" --flowseal-v2
check "все сайты: ipset-any" has "$(cat "$c")" "ipset-any.txt"
check "без игр: нет игровых портов" lacks "$(cat "$c")" "1024-65535"
nfqws_conf "nfqws general" "$c"
video_profiles=$(awk '/^--name="Googlevideo( macOS|WS)"$/ { print }' "$c")
check "видеопрофиль macOS выбран раньше Windows" eq "$video_profiles" $'--name="Googlevideo macOS"\n--name="GooglevideoWS"'
check "YouTube: коррекция по умолчанию" has "$(cat "$c")" "--lua-desync=wssize_fixer:"
set_video_window window-off
nfqws_conf "nfqws general" "$c"
check "YouTube: явное отключение" lacks "$(cat "$c")" "--lua-desync=wssize_fixer:"
check "YouTube: отключение сохраняется" eval '! video_window'
set_video_window window-on
nfqws_conf "nfqws general (ALT11)" "$c"
check "тестовый режим ALT11 использует коррекцию окна" has "$(cat "$c")" "--lua-desync=wssize_fixer:wsize=1:scale=1"
rm -f "$RT/video-window"
echo smart > "$RT/scope"
nfqws_conf "macos" "$c"
check "умный: автосписок" has "$(cat "$c")" "--hostlist-auto="
check "умный: ipset-none" has "$(cat "$c")" "ipset-none.txt"
check "умный: известные заблокированные" has "$(cat "$c")" 'list-blocked.txt'
check "умный: со второго сбоя" has "$(cat "$c")" "--hostlist-auto-fail-threshold=2"
rm -f "$RT/scope"
check "по умолчанию — все сайты" eq "$(scope)" all
# the list of blocked sites: names only, a zone without its dot, a short or broken list leaves the last one
curl() { local o; while [ $# -gt 0 ]; do [ "$1" = -o ] && o=$2; shift; done; cat "$TMP/blocked-src" > "$o"; }
{ printf '.ua\nExample.COM\nbad name\n# comment\n'; for i in $(seq 250); do echo "site$i.example"; done; } > "$TMP/blocked-src"
rm -f "$BLOCKED"
check "заблокированные: новый список" blocked_update --force
check "заблокированные: зона без точки" eval 'grep -qx ua "$BLOCKED"'
check "заблокированные: строчными" eval 'grep -qx example.com "$BLOCKED"'
check "заблокированные: мусор отброшен" eval '! grep -q " " "$BLOCKED"'
check "заблокированные: тот же — не новый" eval '! blocked_update --force'
check "заблокированные: раз в сутки" eval '! blocked_update'
printf 'a.example\n' > "$TMP/blocked-src"
blocked_update --force
check "заблокированные: короткий список не принят" eq "$(grep -c . "$BLOCKED")" 252
write_lists
check "заблокированные: в списках движка" eval 'grep -qx example.com "$RT/lists/list-blocked.txt"'
unset -f curl
echo all > "$RT/scope"; echo all > "$RT/game"
nfqws_conf "nfqws general (ALT13)" "$c"
check "игры TCP и UDP" eq "$(grep -c -- '1024-65535' "$c")" 2
check "игры: свой IP-список" has "$(cat "$c")" "ipset-game.txt"
check "плейсхолдеров не осталось" eval '! grep -Eq "@[A-Z_]+@" "$c"'
nfqws_conf "macos (ALT5)" "$c"
check "своя: параметры вместо @DESYNC@" eq "$(grep -c -- '--dpi-desync=multisplit' "$c")" 5
check "своя: QUIC как в general" has "$(cat "$c")" "quic_initial_www_google_com.bin"
check "своя: игры из шаблона" eq "$(grep -c -- '1024-65535' "$c")" 2
check "своя: плейсхолдеров не осталось" lacks "$(cat "$c")" "@"
check "своя: путь к фейкам" has "$(nfqws_conf "macos (ALT8)" "$c"; cat "$c")" "--dpi-desync-split-seqovl-pattern=$RT/nfqws/bin/tls_clienthello_www_google_com.bin"
# the adaptive one: every profile of the template once per rung
nfqws_conf "Адаптивная" "$c"
check "адаптивная: 23 ступени" eq "$(grep -c -- '^--ladder=22$' "$c")/$(grep -c -- '^--ladder=23$' "$c")" "4/0"
check "адаптивная: ступени во всех профилях TCP" eq "$(grep -cE -- '^--ladder=[0-9]+$' "$c")" 92
check "адаптивная: QUIC — 7 ступеней в двух профилях" eq "$(grep -c -- '^--ladder=quic:' "$c")/$(grep -c -- '^--ladder=quic:6$' "$c")" "14/2"
check "адаптивная: голос — 4 ступени" eq "$(grep -c -- '^--ladder=voice:' "$c")" 4
check "адаптивная: пороги автосписка не меняются" eq "$(grep -c -- '^--hostlist-auto-fail-threshold' "$c")" 0
check "адаптивная: файл ступеней один" eq "$(grep -c -- '--ladder-state=' "$c")" 1
check "адаптивная: подъёмы видны в журнале" has "$(cat "$c")" "--hostlist-auto-debug="
check "адаптивная: игровые профили не размножены" eq "$(grep -c -- '1024-65535' "$c")" 2
check "адаптивная: плейсхолдеров не осталось" lacks "$(cat "$c")" "@"
rm -f "$LADDER_RUNGS"
printf 'nfqws general\nmacos (ALT7)\n' > "$WORKED"
check "адаптивная: сработавшие на этой сети — первыми" eq "$(ladder_rungs | head -1)" "$(strategy_opts "macos (ALT7)")"
check "адаптивная: себя не включает" lacks "$(ladder_rungs)" "@LADDER@"
ladder_rungs > "$LADDER_RUNGS"
printf 'youtube.com 3\nquic:youtube.com 1\nvoice 2\n' > "$LADDER_STATE"
printf 'macos (ALT2)\n' > "$WORKED"
check "адаптивная: порядок ступеней не меняется после подбора" eq "$(ladder_rungs | head -1)" "$(strategy_opts "macos (ALT7)")"
check "адаптивная: ступени сайтов на месте" eq "$(head -1 "$LADDER_STATE")" "youtube.com 3"
echo "--dpi-desync=fake --приём-которого-нет" >> "$LADDER_RUNGS"
check "адаптивная: исчезнувший приём — порядок заново" eq "$(ladder_rungs | head -1)" "$(strategy_opts "macos (ALT2)")"
check "адаптивная: и ступени сайтов заново, кроме QUIC и голоса" eq "$(cat "$LADDER_STATE" | tr '\n' '|')" "quic:youtube.com 1|voice 2|"
check "сайту нельзя дать адаптивную" eq "$(site_opts "Адаптивная")" ""
ladder_rungs > "$LADDER_RUNGS"
printf 'youtube.com 1\n' > "$LADDER_STATE"
second=$(own_names | awk 'NR > 1' | while IFS= read -r n; do [ "$(strategy_opts "$n")" = "$(sed -n 2p "$LADDER_RUNGS")" ] && echo "$n" && break; done)
check "лестница в JSON" eq "$(cmd_ladder --json)" "[{\"site\":\"youtube.com\",\"kind\":\"tcp\",\"rung\":2,\"trick\":\"$second\",\"kbps\":0}]"
printf 'quic:googlevideo.com 3\nvoice 1\n' > "$LADDER_STATE"
check "лестница QUIC и голоса в JSON" eq "$(cmd_ladder --json)" '[{"site":"googlevideo.com","kind":"quic","rung":4,"trick":"","kbps":0},{"site":"Discord","kind":"voice","rung":2,"trick":"","kbps":0}]'

: > "$LADDER_STATE"
check "лестница пустая — JSON пустой" eq "$(cmd_ladder --json)" "[]"

# the adaptive strategy at work, for its page
printf 'a.com 10 1793350000 2 1500\nb.com 40 1793350001 0 0\n' > "$LADDER_SEEN"
printf '%s\n' '30.10.2026 12:00:00 : www.c.com : profile 3 : client x : proto tls : incoming RST' \
	'30.10.2026 12:00:01 : c.com : profile 3 : client x : proto tls : ladder rung 1' \
	'30.10.2026 12:02:00 : c.com : profile 3 : client x : proto tls : ladder rung 2' \
	'30.10.2026 12:03:00 : d.c.com : profile 3 : client x : proto tls : redirect to another domain' \
	'30.10.2026 12:03:01 : quic:c.com : profile 3 : client x : proto quic : ladder rung 1' \
	'30.10.2026 12:05:00 : a.com : profile 5 : client  : proto tls : ladder rung 2 faster' >> "$AUTO_WHY"
live=$(cmd_ladder --live)
check "вживую: JSON" json "$live"
check "вживую: частые сайты первыми" eq "$(python3 -I -c 'import json,sys; d=json.loads(sys.argv[1]); print(" ".join(s["site"] for s in d["sites"]))' "$live")" "b.com a.com"
check "вживую: скорость и ступень" has "$live" '"site":"a.com","connections":10,"last":1793350000,"rung":3,"kbps":1500'
check "вживую: события новые первыми, с причиной" eq "$(python3 -I -c 'import json,sys; d=json.loads(sys.argv[1]); print(" ".join(e["site"]+":"+e["reason"] for e in d["events"]))' "$live")" "a.com:faster quic:c.com:redirect c.com:silence c.com:rst"
: > "$LADDER_SEEN"; : > "$AUTO_WHY"

# the rungs by hand (the fight against slowing down) and learning the order
printf 'youtube.com 3\nquic:youtube.com 1\nvoice 2\n' > "$LADDER_STATE"
ladder_set 5 youtube.com googlevideo.com
check "ступень вручную" eq "$(ladder_get youtube.com)/$(ladder_get googlevideo.com)/$(ladder_get ytimg.com)" "5/5/0"
check "другие лестницы не задеты" eq "$(ladder_get quic:youtube.com)/$(ladder_get voice)" "1/2"
ladder_set 0 youtube.com
check "ступень 0 — строки нет" eq "$(grep -c '^youtube.com ' "$LADDER_STATE")" 0
ladder_rungs > "$LADDER_RUNGS"
third=$(sed -n 3p "$LADDER_RUNGS")
first=$(sed -n 1p "$LADDER_RUNGS")
printf 'a.com 2\nb.com 2\ne.com 2\nc.com 1\nd.com 5\ngooglevideo.com 1\nytimg.com 1\nquic:a.com 2\nvoice 1\n' > "$LADDER_STATE"
echo "Адаптивная" > "$CURRENT"
cmd_start() { :; }
rm -f "$RT/ladder-tuned"
auto_ladder_tune
check "обучение: самый частый приём — первый" eq "$(sed -n 1p "$LADDER_RUNGS")" "$third"
check "обучение: прежний первый — второй" eq "$(sed -n 2p "$LADDER_RUNGS")" "$first"
check "обучение: ступени пересчитаны" eq "$(sort "$LADDER_STATE" | tr '\n' '|')" "c.com 2|d.com 5|googlevideo.com 2|quic:a.com 2|voice 1|ytimg.com 2|"
printf 'a.com 1\nb.com 1\nquic:a.com 2\n' > "$LADDER_STATE"
rm -f "$RT/ladder-tuned"; cp "$LADDER_RUNGS" "$TMP/r2"; auto_ladder_tune
check "обучение: двух сайтов мало" eval 'cmp -s "$LADDER_RUNGS" "$TMP/r2"'
printf 'discord.com 3\ndiscordapp.com 3\ndiscordapp.net 3\ndiscord.gg 3\ndiscord.media 3\nyoutube.com 3\ngooglevideo.com 3\nytimg.com 3\n' > "$LADDER_STATE"
rm -f "$RT/ladder-tuned"; auto_ladder_tune
check "обучение: домены одного сервиса — один сайт" eval 'cmp -s "$LADDER_RUNGS" "$TMP/r2"'
check "обучение: раз в сутки" eval 'cp "$LADDER_RUNGS" "$TMP/r"; auto_ladder_tune; cmp -s "$LADDER_RUNGS" "$TMP/r"'
unset -f cmd_start
. "$ROOT/src/lib/start.sh"

# the search on the ladder: a "speed" that depends on the rung of youtube.com, the engine not restarted
nfqws_reload() { :; }
fake_speed() { [ "$(ladder_get youtube.com)" = 4 ] && echo 900 || echo 10; }
printf 'quic:x.com 1\n' > "$LADDER_STATE"
check "поиск: нашёл ступень" eval 'ladder_search fake_speed 500 10 youtube.com googlevideo.com'
check "поиск: ступень у всех ключей" eq "$(ladder_get youtube.com)/$(ladder_get googlevideo.com)/$LADDER_FOUND_SPEED" "4/4/900"
check "поиск: другие лестницы не задеты" eq "$(ladder_get quic:x.com)" 1
never() { echo 5; }
printf 'youtube.com 2\nquic:x.com 1\n' > "$LADDER_STATE"
check "поиск: лучше нет — ложь" eval '! ladder_search never 500 10 youtube.com googlevideo.com'
check "поиск: лучше нет — всё как было" eq "$(sort "$LADDER_STATE" | tr '\n' '|')" "quic:x.com 1|youtube.com 2|"
count() { echo x >> "$TMP/tries"; echo 1; }
: > "$TMP/tries"; ladder_search count 999 5 a.com
check "поиск: не больше восьми попыток" eq "$(wc -l < "$TMP/tries" | tr -d ' ')" 8
# the quick start: Discord found far up the ladder (past eight tries), YouTube that works left alone
: > "$LADDER_STATE"
echo "$ADAPTIVE" > "$CURRENT"
tests_live() { :; }
yt_speed() { echo 900; }
discord_speed() { [ "$(ladder_get discord.com)" = 12 ] && echo 50 || echo 0; }
ladder_warmup
check "быстрый старт: Discord на дальней ступени" eq "$(ladder_get discord.com)/$(ladder_get discord.media)" "12/12"
check "быстрый старт: YouTube не тронут" eq "$(ladder_get youtube.com)" 0
check "быстрый старт: поиск снят" eval '[ ! -f "$LEARN_BG" ]'
echo "macos" > "$CURRENT"; : > "$LADDER_STATE"
ladder_warmup
check "быстрый старт: только у адаптивной" eq "$(ladder_get discord.com)" 0
rm -f "$CURRENT"
unset -f tests_live yt_speed discord_speed
. "$ROOT/src/lib/sites.sh"; . "$ROOT/src/lib/service.sh"
# what the Telegram proxy saw: a failure after the last success, a recent one, means Telegram doesn't answer
mkdir -p "$(dirname "$TG_STATE")"
now=$(date +%s)
rm -f "$TG_STATE"
check "Telegram: ничего не видел — отвечает" telegram_reachable
printf 'ok %s\nfail %s\n' $((now - 60)) $((now - 10)) > "$TG_STATE"
check "Telegram: свежий сбой после успеха — не отвечает" eval '! telegram_reachable'
printf 'ok %s\nfail %s\n' $((now - 5)) $((now - 10)) > "$TG_STATE"
check "Telegram: успех после сбоя — отвечает" telegram_reachable
printf 'ok %s\nfail %s\ngood 2 relay.co.uk\n' $((now - 900)) $((now - 600)) > "$TG_STATE"
check "Telegram: старый сбой — не считается" telegram_reachable
rm -f "$TG_STATE"
check "секрет прокси: 32 hex" eval '[[ $(telegram_secret) =~ ^[0-9a-f]{32}$ ]]'
check "секрет прокси: тот же после переустановки" eq "$(telegram_secret)" "$(telegram_secret)"
# the relays of the Telegram proxy are left alone by the engine: they get into the exclusions of the run
mkdir -p "$(dirname "$TG_BIN")"
printf '#!/bin/sh\n[ "$1" = relays ] && echo relay.example.co.uk\n' > "$TG_BIN"; chmod +x "$TG_BIN"
write_lists
check "посредники Telegram — в исключениях движка" eval 'grep -qx relay.example.co.uk "$RT/lists/list-exclude.txt"'
check "исключения проекта — на месте" eval '[ "$(grep -c . "$RT/lists/list-exclude.txt")" -gt 1 ]'
rm -f "$TG_BIN"
# the sites used most, for the watchdog
now=$(date +%s)
printf 'a.com 5 %s\nb.com 50 %s\nyoutube.com 900 %s\nold.com 999 %s\ndiscordapp.com 70 %s\nsn-ab.googlevideo.com 80 %s\n' "$now" "$now" "$now" $((now - 300000)) "$now" "$now" > "$LADDER_SEEN"
check "частые сайты: по убыванию, без YouTube, Discord и старых" eq "$(busy_sites 5 | tr '\n' '|')" "b.com|a.com|"
check "частые сайты: не больше заданного" eq "$(busy_sites 1)" b.com
: > "$LADDER_SEEN"
# YouTube video over TCP: QUIC of its servers dropped, first in the adaptive config
touch "$RT/video-tcp"
nfqws_conf "Адаптивная" "$c"
check "видео по TCP: QUIC видеосерверов отбрасывается" eq "$(grep -n -- '^--drop$' "$c" | cut -d: -f1)/$(grep -c -- '^--hostlist-domains=googlevideo.com$' "$c")" "3/1"
check "адаптивная: учёт сайтов" has "$(cat "$c")" "--ladder-seen="
rm -f "$RT/video-tcp"
nfqws_conf "Адаптивная" "$c"
check "видео по QUIC по умолчанию: ничего не отбрасывается" eq "$(grep -c -- '^--drop$' "$c")" 0
touch "$RT/video-tcp"
nfqws_conf "macos (ALT5)" "$c"
check "своя стратегия: QUIC не трогается" eq "$(grep -c -- '^--drop$' "$c")" 0
rm -f "$RT/video-tcp"
# the generator: a new trick changes one thing of the old one and is a valid line of options
for i in 1 2 3 4 5 6 7 8; do
	m=$(trick_mutate "--dpi-desync=fake,multisplit --dpi-desync-split-pos=1 --dpi-desync-fooling=ts --dpi-desync-repeats=6 --dpi-desync-fake-tls=@BASE@/bin/tls_clienthello_www_google_com.bin")
	pack_line=1; for w in $m; do pack_option_ok "$w" || pack_line=0; done
	[ $pack_line = 1 ] || echo "  недопустимый приём: $m"
	[[ $m == --dpi-desync=* ]] || echo "  без способа: $m"
done
check "генератор: приёмы допустимые" eq "$pack_line" 1
check "генератор: hostfakesplit без места разреза" eval '! TRICK_MODES=hostfakesplit trick_mutate "--dpi-desync=fake" | grep -q split-pos'
check "генератор: прочие параметры остаются" has "$(TRICK_MODES=multisplit trick_mutate "--dpi-desync=multisplit --dpi-desync-autottl=2 --dpi-desync-split-seqovl=1")" "--dpi-desync-autottl=2 --dpi-desync-split-seqovl=1"
check "генератор: перекрытие только при разрезе" lacks "$(TRICK_MODES=multidisorder trick_mutate "--dpi-desync=multidisorder --dpi-desync-split-seqovl=1")" "seqovl"
# the generator over stats: rung 2 fails a lot and no site stays on it, rung 1 is the best
cmd_start() { :; }
trick_ok() { :; }
echo "Адаптивная" > "$CURRENT"
ladder_rungs > "$LADDER_RUNGS"
size0=$(grep -c . "$LADDER_RUNGS")
printf '0 20 1 900\n1 30 0 3000\n2 20 15 100\n3 12 1 800\n' > "$LADDER_STATS"
printf 'a.com 3\n' > "$LADDER_STATE"
old2=$(sed -n 3p "$LADDER_RUNGS")
rm -f "$RT/ladder-evolved" "$LADDER_GEN" "$LADDER_RETIRED"
auto_ladder_evolve
check "генератор: плохая ступень заменена на месте" eval '[ "$(sed -n 3p "$LADDER_RUNGS")" != "$old2" ]'
check "генератор: ступени сайтов не тронуты" eq "$(sed -n 4p "$LADDER_RUNGS")" "$(ladder_rungs | sed -n 4p)"
check "генератор: лестница выросла" eq "$(grep -c . "$LADDER_RUNGS")" $((size0 + 2))
check "генератор: замеры заменённой ступени с нуля" eq "$(awk '$1 == 2' "$LADDER_STATS")" "2 0 0 0"
check "генератор: новые приёмы — свои для лестницы" eq "$(grep -c . "$LADDER_GEN")" 3
check "генератор: раз в сутки" eval 'cp "$LADDER_RUNGS" "$TMP/g"; auto_ladder_evolve; cmp -s "$LADDER_RUNGS" "$TMP/g"'
check "генератор: заменённый приём не возвращается" eval '! ladder_rungs | grep -qxF -- "$old2"'
# the watchdog: YouTube answers even if its page is slow; a lost connection is tried again
as_user() { echo x >> "$TMP/tries"; [ "$(grep -c . "$TMP/tries")" -ge 2 ] && echo 200 || echo 000; }
rm -f "$TMP/tries"; check "сторож: потерянное соединение — ещё раз" yt_answers https://x/
as_user() { echo 000; }
check "сторож: нет ответа — недоступен" eval '! yt_answers https://x/'
unset -f as_user
. "$ROOT/src/lib/helpers.sh"
# the source brings the real one back: the tests must not write to /etc
install_sudoers() { :; }
unset -f cmd_start trick_ok
. "$ROOT/src/lib/start.sh"; . "$ROOT/src/lib/service.sh"
rm -f "$LADDER_RUNGS" "$LADDER_GEN" "$LADDER_RETIRED" "$CURRENT" "$RT/ladder-evolved"; : > "$LADDER_STATS"; : > "$LADDER_STATE"
unset -f nfqws_reload fake_speed never
. "$ROOT/src/lib/nfqws.sh"
: > "$LADDER_STATE"; rm -f "$LADDER_RUNGS" "$CURRENT" "$RT/ladder-tuned"
rm -f "$WORKED" "$LADDER_RUNGS"
rm -f "$RT/game" "$RT/scope"
check "неизвестная стратегия — ошибка" eval '! nfqws_conf "nfqws нет такой" "$c"'

# sites with their own strategy get the first profile
check "нативные профили не передаются старому формату подбора сайта" eq "$(site_opts "nfqws general (ALT13)")" ""
check "параметры своей для сайта" eq "$(site_opts "macos (ALT2)")" "--dpi-desync=multidisorder --dpi-desync-split-pos=1"
printf 'example.com\tmacos (ALT3)\n' > "$SITES"
nfqws_conf "macos" "$c"
check "профиль сайта первый" eq "$(head -2 "$c" | tr '\n' ' ')" "--filter-tcp=80,443 --hostlist=$RT/lists/site-1.txt "
check "в профиле сайта — его стратегия" eq "$(sed -n 3,4p "$c" | tr '\n' ' ')" "--dpi-desync=multidisorder --dpi-desync-split-pos=2,sniext+1 "
check "список сайта" eq "$(cat "$RT/lists/site-1.txt")" example.com
: > "$SITES"
nfqws_site_conf "--dpi-desync=fake --dpi-desync-fake-tls=@BASE@/bin/x.bin" "$TMP/s.txt" "$c"
check "конфиг для пробы сайта" eq "$(tr '\n' ' ' < "$c")" "--filter-tcp=80,443 --hostlist=$TMP/s.txt --dpi-desync=fake --dpi-desync-fake-tls=$RT/nfqws/bin/x.bin "

# deep search
check "глубокий подбор: больше 80 вариантов" eval '[ "$(deep_candidates | wc -l)" -gt 80 ]'
check "глубокий подбор: без повторов" eq "$(deep_candidates | sort | uniq -d)" ""
check "глубокий подбор: без кавычек и пробелов в путях" eval '! deep_candidates | grep -q "[\"'"'"']"'

# versions
check "2.10.0 новее 2.9.0" newer 2.10.0 2.9.0
check "одинаковые — не новее" eval '! newer 2.1.0 2.1.0'
check "2.0.9 не новее 2.1.0" eval '! newer 2.0.9 2.1.0'
check "пустая — не новее" eval '! newer "" 2.1.0'

# JSON for the app
check "jstr экранирует" json "$(jstr 'кавычка " и \ слеш')"
json=1
check "событие — JSON" json "$(event result name 'nfqws general "x"' ok 1)"
json=0
check "событие молчит без --json" eq "$(event result name x)" ""
check "status --json" json "$(cmd_status --json)"

# lists
printf '# комментарий\n\na.com\nb.com\n' > "$TMP/list.txt"
check "записи без комментариев" eq "$(count_entries "$TMP/list.txt")" 2
check "нет файла — 0" eq "$(count_entries "$TMP/нет")" 0
check "свой список читается" has "$(user_cat "$TMP/list.txt")" "a.com"

# releases
check "версия из редиректа" eq "$(printf 'HTTP/2 302\r\nLocation: https://github.com/a/b/releases/tag/v3.1.0\r\n\r\n' | release_of)" 3.1.0
check "через несколько переадресаций" eq "$(printf 'HTTP/2 301\r\nLocation: https://github.com/a/c/releases/latest\r\n\r\nHTTP/2 302\r\nLocation: https://github.com/a/c/releases/tag/v4.0.1\r\n\r\n' | release_of)" 4.0.1
check "без релиза — пусто" eq "$(printf 'HTTP/2 302\r\nlocation: https://github.com/a/b/releases\r\n' | release_of)" ""
check "номер версии" valid_version 3.0.0
check "не номер версии" eval '! valid_version "3.0; rm -rf /"'
echo 1.0.0 > "$RT/previous"
check "предыдущая версия" eq "$(VERSION=1.0.1 previous_version)" 1.0.0
check "предыдущая — не та же" eq "$(VERSION=1.0.0 previous_version)" ""
rm -f "$RT/previous"
# an install over an older version (a release unpacked by hand, the project of a fresh app) is the
# version to go back to, exactly like an update
echo 1.0.0 > "$RT/VERSION"
VERSION=1.0.1 sync_runtime
check "установка поверх: предыдущая записана" eq "$(cat "$RT/previous" 2>/dev/null)" 1.0.0
rm -f "$RT/previous"

# signed releases
ssh-keygen -q -t ed25519 -N "" -C test -f "$TMP/key"
ssh-keygen -q -t ed25519 -N "" -C test -f "$TMP/backup"
RELEASE_KEY=$(cut -d' ' -f1,2 "$TMP/key.pub")
RELEASE_KEY_BACKUP=$(cut -d' ' -f1,2 "$TMP/backup.pub")
echo "архив" > "$TMP/a.tar.gz"
ssh-keygen -q -Y sign -f "$TMP/key" -n zapret-release "$TMP/a.tar.gz"
check "подпись сходится" verify_release "$TMP/a.tar.gz" "$TMP/a.tar.gz.sig"
echo "подмена" >> "$TMP/a.tar.gz"
check "подменённый архив не проходит" eval '! verify_release "$TMP/a.tar.gz" "$TMP/a.tar.gz.sig"'
ssh-keygen -q -t ed25519 -N "" -C other -f "$TMP/other"
echo "архив" > "$TMP/b.tar.gz"
ssh-keygen -q -Y sign -f "$TMP/other" -n zapret-release "$TMP/b.tar.gz"
check "чужой ключ не проходит" eval '! verify_release "$TMP/b.tar.gz" "$TMP/b.tar.gz.sig"'
echo "архив" > "$TMP/c.tar.gz"
ssh-keygen -q -Y sign -f "$TMP/backup" -n zapret-release "$TMP/c.tar.gz"
check "запасной ключ проходит" verify_release "$TMP/c.tar.gz" "$TMP/c.tar.gz.sig"
rm -f "$TMP/b.tar.gz.sig"
ssh-keygen -q -Y sign -f "$TMP/key" -n file "$TMP/b.tar.gz" </dev/null
check "подпись для другого назначения не проходит" eval '! verify_release "$TMP/b.tar.gz" "$TMP/b.tar.gz.sig"'

: > "$SITES"; : > "$SITES_TESTED"

# smart mode: what the provider did, from the engine's log; sites learn hasn't looked at
mkdir -p "$(dirname "$AUTO_WHY")"
printf '%s\n' '29.10.2026 01:02:03 : a.com : profile 2 : client 192.168.1.5:5 : proto tls : fail counter 1/3' \
	'29.10.2026 01:02:03 : a.com : profile 2 : client [fe80::1]:5 : proto tls : incoming RST' \
	'29.10.2026 01:02:04 : a.com : profile 2 : client 192.168.1.5:5 : proto tls : adding to /x' \
	'29.10.2026 01:02:05 : b.com : profile 2 : client 1.2.3.4:5 : proto http : redirect to another domain' \
	'29.10.2026 01:02:06 : c.com : profile 2 : client 1.2.3.4:5 : proto tls : retrans threshold reached' > "$AUTO_WHY"
check "причина: сброс" eq "$(found_why a.com)" rst
check "причина: переадресация" eq "$(found_why b.com)" redirect
check "причина: без ответа" eq "$(found_why c.com)" silence
check "причина неизвестна — пусто" eq "$(found_why d.com)" ""
check "причина не путает сайты" eq "$(found_why b.co)" ""
printf 'a.com\nb.com\n' > "$AUTO_LIST"
printf 'b.com\tmacos (ALT3)\n' > "$SITES"
check "таблица найденных" eq "$(found_table | tr '\037' '|')" "$(printf 'a.com||rst\nb.com|macos (ALT3)|redirect')"
check "найденные в JSON" eq "$(cmd_found --json)" '[{"site":"a.com","strategy":"","why":"rst"},{"site":"b.com","strategy":"macos (ALT3)","why":"redirect"}]'
: > "$SITES"
for i in $(seq 900); do echo "29.10.2026 01:02:07 : a.com : profile 2 : client 1.2.3.4:5 : proto tls : fail counter 1/3"; done >> "$AUTO_WHY"
auto_why_trim
check "журнал причин обрезан" eq "$(wc -l < "$AUTO_WHY" | tr -d ' ')" 3
check "причины после обрезки на месте" eq "$(found_why a.com)$(found_why c.com)" rstsilence
check "есть непроверенный найденный сайт" eval 'echo a.com > "$SITES_TESTED"; untested_found'
printf 'bad_name\n' >> "$AUTO_LIST"
echo a.com > "$SITES_TESTED"
check "есть непроверенный найденный сайт" untested_found
echo b.com >> "$SITES_TESTED"
check "все найденные проверены" eval '! untested_found'
: > "$AUTO_LIST"; : > "$AUTO_WHY"; : > "$SITES_TESTED"

# the order of a check: the running one, those that worked, the rest
echo "macos (ALT3)" > "$CURRENT"
printf 'nfqws general (ALT5)\ngeneral (ALT6)\nmacos (ALT3)\n' > "$WORKED"
o=$(strategy_names | check_order)
check "порядок: сначала текущая" eq "$(sed -n 1p <<<"$o")" "macos (ALT3)"
check "порядок: потом сработавшие" eq "$(sed -n 2p <<<"$o")" "nfqws general (ALT5)"
check "порядок: потом остальные" eq "$(sed -n 3p <<<"$o")" "nfqws general"
check "порядок: каждая один раз, исчезнувших нет" eq "$(wc -l <<<"$o" | tr -d ' ')" "$strategy_count"
o=$(windows_names | check_order)
check "порядок --quick: только Windows-версии" eq "$(sed -n 1p <<<"$o")" "nfqws general (ALT5)"
rm -f "$CURRENT" "$WORKED"
check "хорошая: всё, голос, 2 МБ/с" good_enough 4/4 2097152 1
check "без голоса — ищем дальше" eval '! good_enough 4/4 2097152 0'
check "медленная — ищем дальше" eval '! good_enough 4/4 300000 1'
check "не всё открылось — ищем дальше" eval '! good_enough 3/4 2097152 1'

# messages in the user's language
check "по-русски" eq "$(msg "Обновлено до %s" 3.1.0)" "Обновлено до 3.1.0"
UI=en
check "по-английски" eq "$(msg "Обновлено до %s" 3.1.0)" "Updated to 3.1.0"
check "без перевода — как есть" eq "$(msg "Такой строки нет %s" x)" "Такой строки нет x"
check "русские строки не равны в английской локали" eq "$(LANG=en_US.UTF-8 msg "Такой строки нет %s" x)" "Такой строки нет x"
check "ok по-английски" has "$(ok "%s открывается" example.com)" "example.com opens"
check "аргумент с процентом не ломает формат" has "$(ok "%s открывается" "100%s")" "100%s opens"
UI=ru

# why a site doesn't open
check "открылся — open" eq "$(reason_of 0 200 0.05 "" "<html>")" open
check "сервис сам не пускает — geo" eq "$(reason_of 0 403 0.05 "" '{"error":{"code":"unsupported_country_region_territory"}}')" geo
check "переадресация на «недоступно в регионе» — geo" eq "$(reason_of 0 302 0.05 "https://x.example/app-unavailable-in-region" "")" geo
check "451 — geo" eq "$(reason_of 0 451 0.05 "" "")" geo
check "по-русски — geo" eq "$(reason_of 0 403 0.05 "" "Сервис недоступен в вашей стране")" geo
check "обычный 403 — open" eq "$(reason_of 0 403 0.05 "" "Forbidden")" open
check "нет имени — nodns" eq "$(reason_of 6 000 0 "" "")" nodns
check "соединение отклонено — ip" eq "$(reason_of 7 000 0 "" "")" ip
check "не соединилось за время — ip" eq "$(reason_of 28 000 0.000000 "" "")" ip
check "соединилось и повисло — dpi" eq "$(reason_of 28 000 0.041 "" "")" dpi
check "оборвалось на TLS — dpi" eq "$(reason_of 35 000 0.04 "" "")" dpi
check "сброс после соединения — dpi" eq "$(reason_of 56 000 0.04 "" "")" dpi
check "заглушка DNS" is_stub 0.0.0.0
check "локальный адрес — заглушка" is_stub 10.10.34.35
check "обычный адрес — не заглушка" eval '! is_stub 142.250.74.14'

# Clear only a known journal, retaining its inode for the process writing it.
journal_fixture() (
	need_root() { :; }
	LOG=$TMP/journal
	echo entry > "$LOG"
	local inode
	inode=$(stat -f %i "$LOG")
	! cmd_clear_log "$LOG" && ! cmd_clear_log zapret extra && [ -s "$LOG" ] &&
		cmd_clear_log zapret && [ ! -s "$LOG" ] && [ "$(stat -f %i "$LOG")" = "$inode" ]
)
check "очистка только выбранного журнала" journal_fixture

# fresh strategies without a release: only options of the bypass, paths only into their folders
bad_lines=0
while IFS= read -r l; do
	[ -z "$l" ] || pack_option_ok "$l" || { echo "  отвергнута своя строка: $l"; bad_lines=$((bad_lines + 1)); }
done < <(cat "$ROOT"/src/nfqws/strategies/v2-general*.conf.in; grep -hv '^#' "$ROOT"/src/nfqws/ladder-*.conf | tr ' ' '\n'; grep -v '^#' "$ROOT/src/nfqws/macos.conf" | cut -d'|' -f2 | grep -v '^@LADDER@$' | tr ' ' '\n'; deep_candidates | tr ' ' '\n')
check "пакет: все строки стратегий проходят" eq "$bad_lines" 0
for l in "--pidfile=/tmp/x" "--debug=@/tmp/x" "--user=root" "--daemon" "--hostlist=/etc/passwd" \
	"--dpi-desync-fake-tls=@BASE@/bin/../../etc/x.bin" "--dpi-desync-fake-tls=/etc/passwd" \
	"--ipset=@LISTS@/../x.txt" '--dpi-desync-fake-tls=$(id)' "--dpi-desync=fake; rm -rf /" \
	"--dpi-desync-fake-tls=@BASE@/x.sh" "--hostlist=@LISTS@/list.sh" "--filter-l3=all"; do
	check "пакет: отвергнуто $l" eval '! pack_option_ok "$l"'
done
# CI builds the pack under umask 077 (the signing key): the engine reads it as nobody, so the archive
# must carry the read bits for others all the same
(umask 077; "$ROOT/build/pack.sh" "$TMP/pk" >/dev/null 2>&1)
mkdir -p "$TMP/pk/x" && tar -xzf "$TMP/pk/pack.tar.gz" -C "$TMP/pk/x"
check "пакет: собранный проходит проверку" pack_valid "$TMP/pk/x"
pack_modes_fixture()
(
	RT=$TMP/candidate
	mkdir -p "$RT"
	cp -R "$TMP/pk/x" "$RT/pack.new"
	game_mode() { echo off; }
	scope() { echo smart; }
	nfqws_conf() { echo "$(game_mode) $(scope)" > "$2"; }
	nfqws_dry_run() { cat "$1" >> "$RT/results"; }
	pack_preflight || return 1
	n=$(awk 'END {print NR}' "$RT/pack.new/nfqws/strategies.tsv")
	[ "$(grep -c '^all all$' "$RT/results")" -eq "$n" ] && [ "$(grep -c '^off smart$' "$RT/results")" -eq "$n" ] || return 1
	nfqws_dry_run() { grep -qx 'all all' "$1"; }
	! pack_preflight || return 1
	printf 'missing\tMissing\n' >> "$RT/pack.new/nfqws/strategies.tsv"
	! pack_valid "$RT/pack.new"
)
check "пакет: оба режима, отказ движка и отсутствие файла" pack_modes_fixture
check "пакет: читается движком (nobody)" eq "$(find "$TMP/pk/x" ! -perm -o=r | head -1)" ""
cp -R "$TMP/pk/x" "$TMP/pk/extra" && echo x > "$TMP/pk/extra/nfqws/run.sh"
check "пакет: лишний файл — нет" eval '! pack_valid "$TMP/pk/extra" 2>/dev/null'
cp -R "$TMP/pk/x" "$TMP/pk/link" && ln -s /etc/passwd "$TMP/pk/link/lists/list-google.txt.x"
check "пакет: ссылка — нет" eval '! pack_valid "$TMP/pk/link" 2>/dev/null'
cp -R "$TMP/pk/x" "$TMP/pk/list" && echo 'evil.example; rm' >> "$TMP/pk/list/lists/list-general.txt"
check "пакет: кривая строка списка — нет" eval '! pack_valid "$TMP/pk/list" 2>/dev/null'
cp -R "$TMP/pk/x" "$TMP/pk/stamp" && echo '1; id' > "$TMP/pk/stamp/STAMP"
check "пакет: кривая метка — нет" eval '! pack_valid "$TMP/pk/stamp" 2>/dev/null'
saved_pack_key=$PACK_KEY
ssh-keygen -q -t ed25519 -N "" -C test -f "$TMP/packkey"
PACK_KEY=$(cut -d' ' -f1,2 "$TMP/packkey.pub")
ssh-keygen -q -Y sign -f "$TMP/packkey" -n zapret-pack "$TMP/pk/pack.tar.gz" </dev/null
check "пакет: подпись ключом пакетов" verify_pack "$TMP/pk/pack.tar.gz" "$TMP/pk/pack.tar.gz.sig"
rm -f "$TMP/pk/pack.tar.gz.sig"
ssh-keygen -q -Y sign -f "$TMP/packkey" -n zapret-release "$TMP/pk/pack.tar.gz" </dev/null
check "пакет: подпись релиза за пакет не сойдёт" eval '! verify_pack "$TMP/pk/pack.tar.gz" "$TMP/pk/pack.tar.gz.sig"'
PACK_KEY=$saved_pack_key
# where the strategies come from: the pack while it is not older than the release
check "без пакета — стратегии релиза" eq "$(nq_dir)" "$RT/nfqws"
cp -R "$TMP/pk/x" "$RT/pack"
check "пакет той же версии — из пакета" eq "$(nq_dir)" "$RT/pack/nfqws"
check "списки — из пакета" eq "$(list_file list-general.txt)" "$RT/pack/lists/list-general.txt"
echo 0.1 > "$RT/pack/nfqws/windows-version"
check "пакет старее релиза — из релиза" eq "$(nq_dir)" "$RT/nfqws"
echo 99.0 > "$RT/pack/nfqws/windows-version"
touch "$RT/pack-off"
check "пакеты выключены — из релиза" eq "$(nq_dir)" "$RT/nfqws"
rm -rf "$RT/pack" "$RT/pack-off"

# DNS for services closed to Russia
dns_profile webshift "$TMP/dns.mobileconfig"
check "профиль DNS — правильный plist" eval 'plutil -lint -s "$TMP/dns.mobileconfig"'
check "профиль DNS — DoH сервиса" has "$(cat "$TMP/dns.mobileconfig")" "<string>https://d.webshiftvpn.ru/dns-query</string>"
check "профиль DNS — постоянный UUID" eq "$(dns_profile webshift /dev/stdout | grep -c "$(sed -n 's/.*<key>PayloadUUID<\/key><string>\(.*\)<\/string>/\1/p' "$TMP/dns.mobileconfig" | head -1)")" 1
profiles() { printf '_computerlevel[1] attribute: profileIdentifier: %s\nThere are 1 configuration profiles installed\n' "$PROFILE"; }
PROFILE=ru.dns-ai.profile
check "профиль с сайта DNS-AI узнаётся" eq "$(dns_active)" dnsai
PROFILE=com.zapret-macos.dns.webshift
check "свой профиль узнаётся" eq "$(dns_active)" webshift
PROFILE=love.geodema.dns.encrypted-dns
check "профиль Geodema с сайта" eq "$(dns_active)" geodema
dns_profile geodema "$TMP/geo.mobileconfig"
check "Geodema DoH" eq "$(/usr/libexec/PlistBuddy -c 'Print :PayloadContent:0:DNSSettings:ServerURL' "$TMP/geo.mobileconfig")" https://dns.geodema.love/dns-query
PROFILE=com.example.other
check "чужой профиль — не DNS" eq "$(dns_active)" ""
unset -f profiles

# the best strategy
check "первая — лучшая" better "general" 100 0 "" 0 -1
check "голос важнее скорости" better "general (ALT)" 100 1 "general" 900 0
check "без голоса не обгоняет с голосом" eval '! better "general (ALT)" 900 0 "general" 100 1'
check "заметно быстрее — лучше" better "general (ALT)" 160 1 "general" 100 1
check "чуть быстрее — нет" eval '! better "general (ALT)" 120 1 "general" 100 1'
check "Windows-версия обгоняет свою на равных" better "nfqws general" 90 1 "macos" 100 1
check "своя не обгоняет Windows-версию на равных" eval '! better "macos" 110 1 "nfqws general" 100 1'
check "Windows-версия не обгоняет заметно быструю свою" eval '! better "nfqws general" 50 1 "macos" 100 1'

# the report of a strategy search and the history of them
check_dir_old=$CHECK_DIR
CHECK_DIR=$TMP/check
rows=$TMP/rows
printf '✓\tnfqws general\t4/4\t2534\t1\t1\n✗\tmacos\t2/4\t0\t0\t0\n' > "$rows"
check_save "2026-12-09 13:00:00" "1/4" "nfqws general" 2534 1 1 0 "$rows"
check "отчёт: лучшая" has "$(cat "$CHECK_DIR/last.txt")" "nfqws general"
check "отчёт: строка без zapret" has "$(cat "$CHECK_DIR/last.txt")" "1/4"
check "история: строка" eq "$(cut -f3- "$CHECK_DIR/history.tsv")" "nfqws general	full	2534	1	1"
check_save "2026-12-09 14:00:00" "1/4" "" 0 0 0 0 "$rows"
check "история: без лучшей" eq "$(tail -1 "$CHECK_DIR/history.tsv" | cut -f3,4)" "-	"
check "отчёт: ни одной" has "$(cat "$CHECK_DIR/last.txt")" "ни одна"
check "отчёт по команде" has "$(cmd_check_report)" "Последние проверки"
check_save "2026-12-09 15:00:00" "1/4" general 123 1 1 0 "$rows" "" 0 -
check "отчёт: голос и TLS до запуска" has "$(cat "$CHECK_DIR/last.txt")" "голос Discord ✗, TLS 1.2 —"
check "история: неудачная проверка" has "$(cmd_check_report)" "✗"
CHECK_DIR=$check_dir_old
check "частичная: больше сайтов" partial_better 3/4 100 2/4 900
check "частичная: заметно быстрее" partial_better 3/4 160 3/4 100
check "частичная: чуть быстрее — нет" eval '! partial_better 3/4 120 3/4 100'
check "частичная: меньше сайтов — нет" eval '! partial_better 2/4 900 3/4 10'

address_fixture() (
    local TESTS="https://www.youtube.com/ https://i.ytimg.com/image https://discord.com/"
    curl() {
        case "$*" in *discord.com*) echo "200 200 30" ;; *ytimg*) echo "503 0 0" ;; *) echo "200 100 0" ;; esac
    }
    [ "$(probe "" 0 "$TMP/reached")" = "1/3 0" ] && [ "$(cat "$TMP/reached")" = "discord.com " ]
)
check "адреса: короткая страница и ошибка HTTP исключены" address_fixture
single_fixture() (
	RT="$TMP/single-$1"
	mkdir -p "$RT"
	CURRENT="$RT/current"; CHECK_DIR="$RT/check"; WORKED="$RT/worked"
	echo manual > "$CURRENT"
	SELF="$RT/restore"
	printf '#!/bin/bash\necho "$@" > "%s/after"\n' "$RT" > "$SELF"; chmod +x "$SELF"
	need_root() { :; }; installed() { :; }; known_name() { :; }
	vpn_pause() { return 1; }; vpn_active() { return 1; }; vpn_route() { return 1; }
	dig() { echo 1.1.1.1; }; running() { :; }; sync_runtime() { :; }
	write_lists() { :; }; nfqws_install() { :; }; nfqws_stop() { :; }
	nfqws_conf() { :; }; nfqws_try() { :; }; nfqws_untry() { :; }
	tls12_ok() { :; }; stun_ok() { :; }; probe_base() { echo 1/4; }
	probe() { [ "$2" = 0 ] && echo "3/4 2048000"; }
	if [ "$1" = late ] || [ "$1" = stable ] || [ "$1" = inactive ]; then
		local stage=$1 rc=0
		if [ "$stage" = inactive ]; then
			running() { return 1; }
			cmd_stop() { touch "$RT/stopped"; }
		fi
		check_network() { if [ -f "$RT/changed" ]; then echo B; else echo A; fi; }
		strategy_names() { echo candidate; }; log() { :; }
		probe() { echo "4/4 3000000"; }
		cmd_start() { echo "$1" > "$CURRENT"; if [ "$stage" != stable ]; then touch "$RT/changed"; fi; }
		check_run --json > "$RT/events" || rc=$?
		if [ "$stage" = inactive ]; then
			[ "$rc" = 75 ] && [ -f "$RT/stopped" ] && [ "$(current)" = manual ] && [ ! -e "$WORKED" ]
		elif [ "$stage" = late ]; then
			[ "$rc" = 75 ] && [ "$(cat "$RT/after")" = "start manual" ] && [ ! -e "$WORKED" ] && [ ! -e "$CHECK_DIR/history.tsv" ]
		else
			[ "$rc" = 0 ] && [ "$(current)" = candidate ] && [ -s "$WORKED" ] && [ -s "$CHECK_DIR/history.tsv" ]
		fi
		return
	fi
	if [ "$1" = switched ]; then
		check_network() { if [ -f "$RT/changed" ]; then echo B; else echo A; fi; }
		probe() { touch "$RT/changed"; echo "4/4 3000000"; }
		local rc=0
		check_run --json --one candidate > "$RT/events" || rc=$?
		[ "$rc" = 75 ] && [ "$(cat "$RT/after")" = "start manual" ] && [ ! -e "$WORKED" ] && [ ! -e "$CHECK_DIR/history.tsv" ]
		return
	fi
	check_run --json --playback --one candidate <<<played > "$RT/events" || return 1
	grep -q '"media":"played".*"pass":"3/4".*"voice":"1","tls12":"1"' "$RT/events" &&
		[ "$(cat "$RT/after")" = "start manual" ] && [ ! -f "$WORKED" ]
)
check "отдельная проверка: возврат к ручному выбору" single_fixture
check "смена маршрута: возврат без записи замера" single_fixture switched
check "смена маршрута в момент запуска победителя" single_fixture late
check "смена сети: выключенное приложение остаётся выключенным" single_fixture inactive
check "стабильная сеть: сохранить результат один раз" single_fixture stable
manual_watchdog_fixture() (
	RT="$TMP/manual-watchdog"; mkdir -p "$RT"; CURRENT="$RT/current"
	echo manual > "$CURRENT"; echo 5 > "$RT/watchdog.fails"
	auto_why_trim() { :; }; auto_pack() { touch "$RT/download"; }; blocked_update() { touch "$RT/download"; return 1; }
	auto_update() { touch "$RT/download"; }; os_build() { :; }; autoupdate_on() { :; }; telegram_on() { return 1; }; telegram_repair() { :; }
	watchdog_on() { :; }; running() { :; }; vpn_pause() { return 1; }
	stat() { if [ "$2" = %z ]; then command stat "$@"; else echo user; fi; }; dig() { :; }; vpn_route() { return 1; }; hosts_maintain() { :; }
	yt_answers() { return 1; }; curl() { :; }; log() { :; }; notify() { :; }
	cmd_check() { touch "$RT/switched"; }; cmd_start() { touch "$RT/switched"; }
	watchdog_run && [ ! -e "$RT/download" ] && [ ! -e "$RT/switched" ] && [ "$(current)" = manual ]
)
check "автопочинка: ручной выбор не меняется при сбое" manual_watchdog_fixture
closed_updates_fixture() (
	RT="$TMP/closed-update"; mkdir -p "$RT"
	need_root() { :; }; autoupdate_on() { :; }; update_window_open() { return 1; }
	remote_version() { touch "$RT/download"; echo 9.9.9; }
	blocked_update() { touch "$RT/download"; }
	cmd_app() { touch "$RT/launched"; }
	cmd_update --auto && pack_action foreground && [ ! -e "$RT/download" ] && [ ! -e "$RT/launched" ] || return 1
	update_window_open() { [ ! -e "$RT/download" ]; }
	cmd_update --auto && [ -e "$RT/download" ] && [ ! -e "$RT/launched" ]
)
check "закрытое окно: без обновлений и повторного запуска" closed_updates_fixture
window_policy_fixture() (
	# Run the actual JXA checks with a simulated NSRunningApplication.
	as_user() {
		local script=${5//ObjC/stub}
		/usr/bin/osascript -l JavaScript -e "
			const stub = {import: () => {}, unwrap: v => v}
			const gui = {bundleIdentifier:'com.zapret-macos.app', activationPolicy:$policy,
				bundleURL:{path:'/Applications/zapret.app'}, processIdentifier:123}
			const mock = {NSWorkspace:{sharedWorkspace:{frontmostApplication:gui,runningApplications:{js:[gui]}}}}
			${script//\$.NSWorkspace/mock.NSWorkspace}"
	}
	for policy in 0 '"0"'; do
		update_window_open && [ "$(update_app_pid)" = 123 ] || return 1
	done
	policy='"1"'
	! update_window_open && [ -z "$(update_app_pid)" ]
)
check "режим окна macOS может быть строкой или числом" window_policy_fixture
partial_update_fixture() (
	RT="$TMP/partial"; mkdir -p "$RT"
	echo "$VERSION" > "$RT/VERSION"
	need_root() { :; }; remote_version() { echo "$VERSION"; }
	app_installed() { :; }; cmd_app() { return 1; }; finish_update() { return 1; }
	ok() { touch "$RT/success"; }
	cmd_update && return 1
	echo 1.0.6 > "$RT/VERSION"
	cmd_update && return 1
	[ ! -e "$RT/success" ]
)
check "ошибка обновления службы или приложения не выдаётся за успех" partial_update_fixture
app_update_gate_fixture() (
	RT="$TMP/app-gate"; mkdir -p "$RT"
	id() { echo 501; }; bundle_version() { echo 0.0.1; }; update_app_pid() { return 1; }; say() { :; }; bad() { :; }
	update_window_open() { return 1; }
	curl() { touch "$RT/download"; return 1; }
	APPSHA256="fixture"
	! cmd_app --if-outdated && [ ! -e "$RT/download" ]
)
check "установщик не скачивает приложение при закрытом окне" app_update_gate_fixture
split_fixture() (
	skipped=""
	dig() { case "$*" in *discord.com*) echo 1.2.3.4 ;; *) echo 2.3.4.5 ;; esac; }
	vpn_route() { [ "$1" = 1.2.3.4 ]; }
	pin_hosts
	[ "$skipped" = " discord.com" ] && [ "${#PIN[@]}" = 6 ] && [[ $TESTS != *discord.com* ]]
)
check "VPN: исключается только адрес за туннелем" split_fixture

# the servers of a check are pinned once
dig() { echo 142.250.74.14; }
pin_hosts
check "проверка: адреса закреплены" eq "${#PIN[@]}" 8
check "проверка: --resolve с именем" eq "${PIN[0]} ${PIN[1]}" "--resolve www.youtube.com:443:142.250.74.14"
unset -f dig

# the engine's tunnel: without tcpdump there is nothing to tell
# shellcheck disable=SC2123  # PATH пуст нарочно: ищем tcpdump по нему
intercept_fixture() ( PATH=/nonexistent; intercept_alive )
check "перехват: без tcpdump не судим" intercept_fixture

# a service that starts over and over
nq_log_old=$NQ_LOG
NQ_LOG=$TMP/nq.log
now=$(date '+%F %T')
: > "$NQ_LOG"
for i in 1 2 3 4; do echo "$now движок запущен: en0, шлюз 192.168.1.1" >> "$NQ_LOG"; done
check "цикл падений: четыре запуска" crash_loop
check "цикл падений: счёт" eq "$(engine_starts)" 4
echo "2020-01-01 00:00:00 движок запущен: en0, шлюз 1.1.1.1" >> "$NQ_LOG"
check "цикл падений: старые не в счёт" eq "$(engine_starts)" 4
: > "$NQ_LOG"
check "цикл падений: пусто" eval '! crash_loop'
NQ_LOG=$nq_log_old

# a VPN: zapret stands aside unless the user keeps it on (a split-tunnel VPN)
check "VPN: по умолчанию уступает" eval '! vpn_keep'
vpn_fixture() (
	vpn_active() { return 0; }
	vpn_pause || return 1
	touch "$RT/vpn-keep"
	if vpn_pause; then rm -f "$RT/vpn-keep"; return 1; fi
	rm -f "$RT/vpn-keep"
	return 0
)
check "VPN: пауза только без keep" vpn_fixture
touch "$RT/vpn-keep"
check "статус: vpnKeep" eq "$(cmd_status --json | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["vpnKeep"])')" True
# the user's own strategies: checked before they are saved
nfqws_dry_run() { :; }
rm -f "$USTRATS"
check "своя: строка допустима" custom_line_ok "--dpi-desync=multisplit --dpi-desync-split-pos=1"
check "своя: профиль нельзя" eval '! custom_line_ok "--filter-tcp=443 --dpi-desync=fake"'
check "своя: список нельзя" eval '! custom_line_ok "--hostlist=x.txt --dpi-desync=fake"'
check "своя: без приёма нельзя" eval '! custom_line_ok "--filter-tcp=443"'
custom_add "своя первая" "--dpi-desync=multisplit --dpi-desync-split-pos=2" >/dev/null
check "своя: в общем списке" known_name "своя первая"
check "своя: параметры" eq "$(strategy_opts "своя первая")" "--dpi-desync=multisplit --dpi-desync-split-pos=2"
check "своя: занятое имя" eval '! custom_add "macos (ALT5)" "--dpi-desync=fake" >/dev/null'
check "своя: адаптивную нельзя" eval '! custom_add "Адаптивная" "--dpi-desync=fake" >/dev/null'
check "своя: JSON" eq "$(custom_list --json)" '[{"name":"своя первая","options":"--dpi-desync=multisplit --dpi-desync-split-pos=2"}]'
custom_remove "своя первая" >/dev/null
check "своя: убрана" eval '! known_name "своя первая"'
cat > "$TMP/a.bat" <<'BAT'
@echo off
start "zapret" /min "%~dp0bin\winws.exe" --wf-tcp=80,443 --filter-tcp=80,443 --hostlist="%LISTS%list-general.txt" --dpi-desync=fake,multisplit --dpi-desync-split-pos=1 --dpi-desync-fooling=ts --dpi-desync-repeats=6 --dpi-desync-fake-tls="%BIN%tls_clienthello_www_google_com.bin" --new
BAT
o=$(bat_opts "$TMP/a.bat")
check "bat: приём перенесён" has "$o" "--dpi-desync=fake,multisplit"
check "bat: список выброшен" lacks "$o" "hostlist"
check "bat: порты выброшены" lacks "$o" "wf-tcp"
check "bat: путь фейка" has "$o" "--dpi-desync-fake-tls=@BASE@/bin/tls_clienthello_www_google_com.bin"
cat > "$TMP/b.bat" <<'BAT'
"%~dp0bin\winws2.exe" --wf-tcp-out=80,443 --filter-tcp=443 --hostlist="%LISTS%list-general.txt" --lua-init=@"%LUA%zapret-lib.lua" --lua-desync=multidisorder:pos=1:repeats=2 --out-range=-n6 --new
BAT
o=$(bat_opts "$TMP/b.bat")
check "bat v2: операция" has "$o" "--dpi-desync=multidisorder"
check "bat v2: поле" has "$o" "--dpi-desync-split-pos=1"
check "bat v2: out-range" has "$o" "--dpi-desync-cutoff=n7"
custom_import "$TMP/a.bat" >/dev/null
check "импорт .bat: стратегия" known_name a
rm -f "$USTRATS"
printf 'name = "из toml"\noptions = "--dpi-desync=fake --dpi-desync-fooling=ts"\n' > "$TMP/c.toml"
check "toml: имя" eq "$(toml_name "$TMP/c.toml")" "из toml"
check "toml: параметры" eq "$(toml_opts "$TMP/c.toml")" "--dpi-desync=fake --dpi-desync-fooling=ts"
custom_import "$TMP/c.toml" >/dev/null
check "импорт toml: стратегия" eq "$(strategy_opts "из toml")" "--dpi-desync=fake --dpi-desync-fooling=ts"
rm -f "$USTRATS"
printf 'моя|--dpi-desync=multidisorder --dpi-desync-split-pos=1\n' > "$TMP/my.conf"
custom_import "$TMP/my.conf" >/dev/null
check "импорт свой: стратегия" eq "$(strategy_opts моя)" "--dpi-desync=multidisorder --dpi-desync-split-pos=1"
rm -f "$USTRATS"
unset -f nfqws_dry_run

# hosts: the entries of zapret live between its marks, the rest of the file stays
hosts_old=$HOSTS_FILE
hosts_bak_old=$HOSTS_BAK
HOSTS_FILE=$TMP/hosts
HOSTS_BAK=$TMP/hosts.bak
printf '127.0.0.1 localhost\n255.255.255.255 broadcasthost\n::1 localhost\n' > "$HOSTS_FILE"
check "hosts: пусто" eq "$(hosts_count)" 0
printf '1.2.3.4 www.youtube.com\n' | hosts_write
check "hosts: запись" eq "$(hosts_ours)" "1.2.3.4 www.youtube.com"
hosts_set 5.6.7.8 www.youtube.com
check "hosts: замена" eq "$(hosts_ours)" "5.6.7.8 www.youtube.com"
check "hosts: чужие строки целы" eq "$(grep -c . "$HOSTS_FILE")" 6
check "hosts: резервная копия" eval '[ -s "$HOSTS_BAK" ]'
hosts_drop www.youtube.com
check "hosts: блок убран" eq "$(hosts_count)" 0
check "hosts: чужие строки целы после" eq "$(grep -c . "$HOSTS_FILE")" 3
curl() { case "$*" in *cloudflare-dns.com*) printf '{"Answer":[{"data":"142.250.74.14","type":1}]}\n' ;; *) echo 200 ;; esac; }
check "hosts: адрес из DoH" eq "$(doh_ip www.youtube.com)" 142.250.74.14
check "hosts: адрес отдаёт сайт" ip_serves 142.250.74.14 www.youtube.com
unset -f curl
hosts_recovery_fixture() (
	RT="$TMP/host-recovery"; mkdir -p "$RT"
	dig() { echo 1.2.3.4; }; ip_serves() { :; }; dscacheutil() { :; }
	hosts_set 5.6.7.8 www.youtube.com; echo 5.6.7.8 > "$RT/hosts-auto-www.youtube.com"
	hosts_set 9.8.7.6 discord.com; echo 5.6.7.8 > "$RT/hosts-auto-discord.com"
	hosts_maintain
	[ -z "$(hosts_ip www.youtube.com)" ] && [ "$(hosts_ip discord.com)" = 9.8.7.6 ]
)
check "hosts: после восстановления DNS ручная правка остаётся" hosts_recovery_fixture
HOSTS_FILE=$hosts_old
HOSTS_BAK=$hosts_bak_old


rm -f "$RT/vpn-keep"


paired_fixture() (
	local PIN=()
	local TESTS="https://www.youtube.com/ https://i.ytimg.com/image https://discord.com/ https://example.com/"
	curl() {
		case "$*" in *discord.com*) echo "200 200 30" ;; *ytimg*) echo "503 0 0" ;; *) echo "200 400000 5000" ;; esac
	}
	local serial paired
	serial=$(probe "" 0 "$TMP/serial")
	paired=$(probe_paired "" "$TMP/paired")
	[ "$serial" = "3/4 5000" ] && [ "$serial" = "$paired" ] && cmp "$TMP/serial" "$TMP/paired"
)
check "пары: один результат и порядок при частичной ошибке" paired_fixture

dns_fixture() (
	local file="$TMP/dns.bin"
	printf '\000\000\201\200\000\001\000\001\000\000\000\000\007example\003com\000\000\001\000\001' > "$file"
	if dns_valid_reply "$file"; then return 1; fi
	printf '\300\014\000\001\000\001\000\000\000\074\000\004\001\002\003\004' >> "$file"
	dns_valid_reply "$file" || return 1
	printf z | dd of="$file" bs=1 seek=14 conv=notrunc 2>/dev/null
	! dns_valid_reply "$file"
)
check "DNS: полный ответ, обрыв и чужой вопрос" dns_fixture

pack_fixture() (
	RT="$TMP/pack-test-$1"; mkdir -p "$RT/nfqws"
	cp -R "$TMP/pk/x" "$RT/pack"
	cp -R "$TMP/pk/x" "$RT/pack.new"
	cp "$RT/pack/nfqws/windows-version" "$RT/nfqws/windows-version"
	echo 2.0+20261210.1100 > "$RT/pack/STAMP"
	echo 2.0+20261211.1100 > "$RT/pack.new/STAMP"
	log() { :; }; running() { :; }; current() { echo manual; }
	cmd_start() { [ "$1" = manual ] && [ "$(pack_stamp)" != "$bad_stamp" ]; }
	local bad_stamp=""
	case "$1" in
		rollback)
			pack_commit && [ "$(pack_stamp)" = 2.0+20261211.1100 ] &&
				pack_action rollback && [ "$(pack_stamp)" = 2.0+20261210.1100 ] ;;
		full)
			mv() {
				if [ "$1" = "$RT/pack.new" ]; then return 1; fi
				command mv "$@"
			}
			! pack_commit && [ "$(pack_stamp)" = 2.0+20261210.1100 ] && [ ! -f "$RT/pack.pending" ] ;;
		fail)
			bad_stamp=2.0+20261211.1100
			! pack_commit && [ "$(pack_stamp)" = 2.0+20261210.1100 ] && [ ! -e "$RT/pack.pending" ] ;;
		removed)
			current() { echo 'nfqws missing'; }
			! pack_commit && [ "$(pack_stamp)" = 2.0+20261210.1100 ] ;;
		*)
			echo "2.0+20261210.1100 2.0+20261211.1100" > "$RT/pack.pending"
			mv "$RT/pack" "$RT/pack.undo"
			if [ "$1" != between ]; then mv "$RT/pack.new" "$RT/pack"; fi
			if [ "$1" = conflict ]; then
				echo edited > "$RT/pack/STAMP"
				! pack_recover && [ "$(pack_stamp)" = edited ]
			else
				pack_recover && pack_recover && [ "$(pack_stamp)" = 2.0+20261210.1100 ]
			fi ;;
	esac
)
for stage in rollback full fail removed between interrupted conflict; do check "смена пакета: $stage" pack_fixture "$stage"; done

engine_exit_fixture() (
	RT="$TMP/exits"; mkdir -p "$RT"; CONF="$RT/nfqws.conf"
	sed -n '/^service_exit()/,/^}/p' "$ROOT/src/nfqws/run.sh" > "$RT/exit.sh"
	# shellcheck disable=SC1091
	. "$RT/exit.sh"
	cleanup() { :; }
	(service_exit 75) || :
	(service_exit 0) || :
	[ ! -f "$RT/engine-failures" ] || return 1
	(service_exit 1) || :
	(service_exit 1) || :
	[ ! -e "$RT/engine-paused" ] || return 1
	(service_exit 1) 2>/dev/null && [ -f "$RT/engine-paused" ]
)
check "движок: три аварии, сетевой сбой и штатное завершение" engine_exit_fixture

guard_fixture() (
	local dir="$TMP/guard"
	mkdir "$dir" || return 1
	{
		cat <<'SH'
GUARD_OWNER="$1/owner"
echo "$$ 0" > "$GUARD_OWNER"
flush_pf() { :; }
restore_keepinit() { :; }
SH
		sed -n '/^fifo=\/var\/run/,/^\[ -n "\$GUARD_PID" \]/p' "$ROOT/src/nfqws/run.sh" |
			sed 's|/var/run/|$1/|g;s|kill "$child"|false|g'
		cat <<'SH'
[ -n "$GUARD_PID" ] && [ -f "$GUARD_OWNER" ] || exit 1
exec 7>&-
for i in {1..100}; do
	[ -f "$GUARD_OWNER" ] || exit 0
	sleep 0.02
done
exit 1
SH
	} > "$dir/test"
	/bin/bash "$dir/test" "$dir"
)
check "служба: освобождение ресурсов при закрытии канала" guard_fixture

rollback_fixture() (
	. "$ROOT/src/lib/start.sh"
	RT="$TMP/rollback"
	mkdir "$RT"
	CURRENT="$RT/current"
	echo manual > "$CURRENT"
	echo original > "$RT/nfqws.conf"
	need_root() { :; }; sync_runtime() { :; }; background_job() { :; }; trim_logs() { :; }
	current() { cat "$CURRENT"; }; installed() { :; }; known_name() { :; }
	autostart_on() { return 1; }; set_autostart() { :; }; write_lists() { :; }; nfqws_install() { :; }
	nfqws_conf() { echo new > "$2"; }; nfqws_dry_run() { [ "$reject" != yes ]; }
	nfqws_reload() { return 1; }; nfqws_stop() { :; }; running() { :; }
	nfqws_launch() { cat "$RT/nfqws.conf" >> "$RT/attempts"; grep -qx original "$RT/nfqws.conf"; }
	notify() { :; }; telegram_on() { return 1; }; log() { echo "$*" >> "$RT/events"; }
	reject=yes
	(cmd_start broken) >/dev/null 2>&1 && return 1
	[ ! -f "$RT/attempts" ] && grep -qx original "$RT/nfqws.conf" || return 1
	reject=no
	(nfqws_reload() { return 2; }; nfqws_stop() { touch "$RT/stopped"; }; cmd_start broken) >/dev/null 2>&1 && return 1
	[ ! -e "$RT/stopped" ] && [ ! -e "$RT/attempts" ] && [ "$(current)" = manual ] && grep -qx original "$RT/nfqws.conf" || return 1
	cmd_start broken >/dev/null 2>&1 && return 1
	[ "$(current)" = manual ] && grep -qx original "$RT/nfqws.conf" && grep -qx 'rollback manual' "$RT/events" &&
		[ "$(cat "$RT/attempts")" = "$(printf 'new\noriginal')" ]
)
check "стратегии: откат при ошибке запуска" rollback_fixture

stage_fixture() (
	RT="$TMP/staging"
	mkdir -p "$RT" "$TMP/release/src"
	VERSION=1.0.6
	echo 1.0.7 > "$TMP/release/src/VERSION"
	/usr/bin/zip -jq "$TMP/app.zip" "$TMP/release/src/VERSION" || return 1
	printf 'APPTAG=utunws-9\nAPPSHA256=%s\n' "$(shasum -a 256 "$TMP/app.zip" | cut -d' ' -f1)" > "$TMP/release/src/zapret.sh"
	need_root() { :; }; autoupdate_on() { :; }; update_window_open() { [ "$active" = yes ]; }
	verify_release() { [ "$(cat "$2")" = signed ]; }
	curl() {
		case "$5" in
			*/app.zip)
				if [ "$failure" = interrupted ]; then printf partial > "$5"; return 18; fi
				cp "$TMP/app.zip" "$5" ;;
			*.sig) echo signed > "$5" ;;
			*.tar.gz) tar -czf "$5" -C "$TMP" release ;;
			*) return 1 ;;
		esac
	}
	as_user() { :; }; finish_update() { touch "$RT/applied"; }
	active=no
	cmd_update --stage 1.0.7 >/dev/null && return 1
	active=yes
	cmd_update --stage 1.0.7 >/dev/null && [ ! -e "$RT/applied" ] && [ -f "$RT/pending-release/version" ] || return 1
	failure=interrupted
	cmd_update --stage 1.0.7 >/dev/null 2>&1 && return 1
	cmp "$TMP/app.zip" "$RT/pending-release/app.zip" || return 1
	failure=
	(df() { echo "disk 100 99 1"; }; cmd_update --apply) >/dev/null 2>&1 && return 1
	[ ! -e "$RT/applied" ] && [ -f "$RT/pending-release/version" ] || return 1
	printf invalid > "$TMP/invalid.zip"
	release_zip "$(shasum -a 256 "$TMP/invalid.zip" | cut -d' ' -f1)" "$TMP/invalid.zip" && return 1
	active=no
	cmd_update --apply >/dev/null && return 1
	active=yes
	echo broken > "$RT/pending-release/app.zip"
	cmd_update --apply >/dev/null && return 1
	[ ! -e "$RT/applied" ] && cmd_update --stage 1.0.7 >/dev/null && cmd_update --apply >/dev/null &&
		[ -f "$RT/applied" ] && [ ! -e "$RT/pending-release" ]
)
check "обновление: отложенная установка и повторная проверка" stage_fixture

profile_fixture() (
	RT="$TMP/network"; CONF="$RT/nfqws.conf"; IFACE=en0; GATEWAY_MAC=a; GATEWAY=192.0.2.254; PROFILE_DHCP=
	mkdir -p "$RT/lists"; touch "$RT/autofix"
	echo --ladder=1 > "$CONF"
	echo rungs > "$RT/lists/ladder-rungs.txt"
	echo 'example.org 1' > "$RT/lists/ladder.txt"
	profile_enter && profile_remember || return 1
	GATEWAY_MAC=b
	profile_enter && [ ! -s "$RT/lists/ladder.txt" ] || return 1
	echo 'example.org 2' > "$RT/lists/ladder.txt"
	profile_remember || return 1
	GATEWAY_MAC=a
	profile_enter && grep -qx 'example.org 1' "$RT/lists/ladder.txt" || return 1
	PROFILE_DHCP=192.0.2.1
	profile_enter && [ ! -s "$RT/lists/ladder.txt" ] || return 1
	PROFILE_DHCP=
	profile_enter && grep -qx 'example.org 1' "$RT/lists/ladder.txt" || return 1
	echo --flowseal-v2 > "$CONF"
	GATEWAY_MAC=b
	profile_enter && grep -qx 'example.org 1' "$RT/lists/ladder.txt"
)
check "профили: смена сети, возврат, ручной выбор" profile_fixture

dns_restore_fixture()
(
	RT=$TMP/dns-restore
	mkdir -p "$RT"
	networksetup() {
		case "$1" in
			-getdnsservers) cat "$RT/current" ;;
			-setdnsservers) shift 2; printf '%s\n' "$@" > "$RT/current" ;;
		esac
	}
	echo 192.168.1.1 > "$RT/current"
	dns_snapshot "Wi-Fi" || return 1
	printf '1.1.1.1\n1.0.0.1\n8.8.8.8\n' > "$RT/current"
	dns_snapshot "Wi-Fi" && dns_restore && grep -qx 192.168.1.1 "$RT/current" || return 1
	dns_snapshot "Wi-Fi" || return 1
	echo 9.9.9.9 > "$RT/current"
	dns_restore && grep -qx 9.9.9.9 "$RT/current"
)
check "DNS: восстановление и ручная смена" dns_restore_fixture

select_fixture()
(
	CURRENT=$TMP/selected
	need_root() { :; }
	installed() { return 0; }
	known_name() { [ "$1" = demo ]; }
	running() { return 1; }
	cmd_start --select-only demo && ! cmd_start --select-only wrong || return 1
	running() { return 0; }
	! cmd_start --select-only demo && grep -qx demo "$CURRENT"
)
check "выбор без запуска только при остановленной службе" select_fixture

remove_runtime_fixture()
(
	RT=$TMP/remove-runtime
	mkdir "$RT"
	local n=0
	sleep() { :; }
	rm() {
		n=$((n + 1))
		[ "$n" = 2 ] || return 1
		rmdir "$RT"
	}
	remove_runtime && [ "$n" = 2 ] || return 1
	mkdir "$RT"
	! remove_runtime && [ "$n" = 7 ]
)
check "удаление: временная и постоянная ошибка" remove_runtime_fixture

uninstall_fixture()
(
	# Record every target, never issue a removal or service command on this Mac.
	RT=$TMP/uninstall
	mkdir -p "$RT"
	HOSTS_FILE=$RT/hosts
	touch "$HOSTS_FILE"
	LEARN_BG=$RT/learn.pid
	need_root() { :; }
	background_job() { :; }
	nfqws_stop() { :; }
	launchctl() { [ "$1" = bootout ]; }
	running() { return 1; }
	telegram_running() { return 1; }
	dns_restore() { echo restore >> "$RT/steps"; }
	dns_remove_ours() { echo profiles >> "$RT/steps"; }
	ok() { :; }
	rm() { printf '%s\n' "$@" >> "$RT/steps"; }
	remove_runtime() { rm -rf "$RT"; }
	rmdir() { printf '%s\n' "$@" >> "$RT/steps"; }
	cmd_uninstall --yes || return 1
	for item in restore profiles "$NQ_PLIST" "$TG_PLIST" "$LEARN_BG" /var/run/zapret-macos.guard /var/run/zapret-macos.telegram.lock /etc/sudoers.d/zapret-macos; do
		grep -Fxq "$item" "$RT/steps" || return 1
	done
	[ "$(tail -1 "$RT/steps")" = "$RT" ] || return 1
	: > "$RT/steps"
	telegram_running() { return 0; }
	! cmd_uninstall --yes && ! grep -Fxq "$RT" "$RT/steps"
)
check "удаление: очистка и защита работающих процессов" uninstall_fixture

echo "unit: $passed прошло, $failed не прошло"
[ $failed = 0 ]
