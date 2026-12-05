#!/usr/bin/env python3
"""Переносит стратегии из Windows-версии Flowseal (zapret-discord-youtube) в src/nfqws.

Запуск: build/import-windows.py <распакованный релиз Windows-версии> [папка src/nfqws] [--lists src]

Для Flowseal 2.0 ключ --append-compatible добавляет полный набор рядом с профилями 1.x; при ошибке сохраняется прежний набор.

Из каждого general*.bat берётся командная строка winws.exe, пути заменяются на
@LISTS@/, @BASE@/bin/ и @IPSET@. Профили игрового фильтра (%GameFilter...%) уходят
в отдельные <стратегия>.game-tcp.conf.in и .game-udp.conf.in с @GAME_TCP@, @GAME_UDP@
и @GAMEIPSET@: они подключаются, только когда игровой фильтр включён.
Файлы фейков не копируются: их делает build/fakes.swift по именам, на которые ссылаются
стратегии (запускается после импорта). IP-список для игр (.service/ipset-service.txt) — в <папка>/ipset-game.txt,
номер версии — в <папка>/windows-version.
С --lists src новые домены из списков Windows-версии добавляются в src/list-general.txt
и src/list-exclude.txt, а src/list-google.txt и src/ipset-exclude.txt заменяются (первая
строка-комментарий остаётся).
Домены, SHA256 которых есть в build/skip-domains.sha256, в проект не попадают: из списков
они выбрасываются, а файлы фейков с таким доменом в имени получают нейтральное имя.
"""

import hashlib
import pathlib
import re
import shlex
import shutil
import runpy
import tempfile
import sys


# Flowseal 2.0 base profiles. Translate only operations with a native equivalent.
def translate_v2(text):
    command = text.split('winws2.exe"', 1)[1]
    command = re.sub(r"\^\s*\n", " ", command)
    args = shlex.split(command)
    templates, blocks, block = {}, [], []
    for arg in args + ["--new"]:
        if arg != "--new":
            block.append(arg)
            continue
        options, template, payload = [], None, None
        actions = 0
        for opt in block:
            key, _, val = opt.partition("=")
            if key in ("--wf-tcp-out", "--wf-udp-out", "--name") or opt in ("%YoutubeWSOptions%", "%YoutubeWSProfile%"):
                continue  # optional Windows video mode is separate from the base strategy
            if key == "--lua-init" and val in {"@%LUA%blobs.lua", "@%LUA%zapret-lib.lua", "@%LUA%zapret-antidpi.lua"}:
                continue
            if key == "--template":
                template = val
            elif key == "--import" and val in templates:
                options.extend(templates[val])
            elif key in ("--hostlist", "--hostlist-exclude", "--ipset", "--ipset-exclude", "--filter-tcp", "--filter-udp",
                         "--hostlist-domains", "--filter-l7"):
                options.append(opt)
            elif key == "--out-range" and re.fullmatch(r"-n[1-9][0-9]*", val):
                options.append("--dpi-desync-cutoff=n" + str(int(val[2:]) + 1))
            elif key == "--payload":
                payload = val
            elif key == "--lua-desync" and not actions:
                options.extend(native_action(val, payload))
                actions += 1
            else:
                raise ValueError(f"winws2: unsupported option {opt}")
        if template:
            if actions or template in templates:
                raise ValueError("winws2: unsupported template")
            templates[template] = options
        elif actions:
            blocks.append(list(dict.fromkeys(options)))
        elif options:
            raise ValueError("winws2: missing action")
        block = []
    if not blocks:
        raise ValueError("winws2: empty strategy")
    return [arg for block in blocks for arg in [*block, "--new"]][:-1]


def native_action(value, payload):
    action, *fields = value.split(":")
    options = ["--dpi-desync=" + action]
    blobs = {"tls_google": "tls_clienthello_www_google_com.bin", "tls_4pda": "tls_clienthello_4pda_to.bin",
             "quic_google": "quic_initial_www_google_com.bin", "ACTIVE_GAME": "ACTIVE_GAME_UDP.bin",
             "ACTIVE_DISCORD": "ACTIVE_DISCORD_UDP.bin"}
    protocols = {"tls_client_hello": "tls", "tls_client_hello,http_req": "tls,http", "quic_initial": "quic",
                 "discord_ip_discovery,stun": "discord,stun"}
    if payload == "all":
        options.append("--dpi-desync-any-protocol=1")
    elif payload in protocols:
        options.append("--filter-l7=" + protocols[payload])
    else:
        raise ValueError(f"winws2: unsupported payload {payload}")
    if action == "udplen":
        args = {}
        for field in fields:
            key, sep, val = field.partition("=")
            if not sep or key not in {"increment", "min", "max"} or key in args or not re.fullmatch(r"-?[0-9]+", val):
                raise ValueError(f"winws2: unsupported udplen field {field}")
            args[key] = int(val)
        lo, hi = args.get("min", 0), args.get("max", 65535)
        increment = args.get("increment", 2)
        if not (0 <= lo <= hi <= 65535 and -32768 <= increment <= 32767):
            raise ValueError("winws2: invalid udplen range or increment")
        return options + [f"--dpi-desync-udplen-increment={increment}", f"--dpi-desync-udplen-range={lo}-{hi}"]
    if action not in ("fake", "multisplit", "multidisorder"):
        raise ValueError(f"winws2: unsupported action {action}")
    for field in fields:
        key, _, val = field.partition("=")
        if key == "payload" and val == payload:
            continue
        if key in ("seqovl", "repeats") and val.isdecimal():
            options.append(("--dpi-desync-split-seqovl=" if key == "seqovl" else "--dpi-desync-repeats=") + val)
        elif key == "pos" and re.fullmatch(r"[a-z0-9,+-]+", val):
            options.append("--dpi-desync-split-pos=" + val)
        elif key == "ip_id" and val == "zero":
            options.append("--ip-id=zero")
        elif key == "seqovl_pattern" and val in blobs:
            options.append("--dpi-desync-split-seqovl-pattern=%BIN%" + blobs[val])
        elif key == "blob" and val in blobs and payload in ("quic_initial", "discord_ip_discovery,stun", "all"):
            kinds = {"quic_initial": ["quic"], "discord_ip_discovery,stun": ["discord", "stun"], "all": ["unknown-udp"]}
            options.extend("--dpi-desync-fake-" + kind + "=%BIN%" + blobs[val] for kind in kinds[payload])
        else:
            raise ValueError(f"winws2: unsupported action parameter {field}")
    return options


def convert(bat_text):
    text = bat_text.replace("\r", "")
    # continuation lines end with ^
    text = re.sub(r"\^\n", " ", text)
    line = next((l for l in text.splitlines() if 'winws.exe"' in l), None)
    if 'winws2.exe"' in bat_text:
        args = translate_v2(bat_text.replace("\r", ""))
    elif line is not None:
        line = re.sub(r"\^(.)", r"\1", line).replace("%%", "%")
        args = shlex.split(line.split('winws.exe"', 1)[1])
    else:
        raise ValueError("не найден winws или winws2")
    profiles, cur = [], []
    for a in args + ["--new"]:
        if a == "--new":
            profiles.append(cur)
            cur = []
        else:
            cur.append(a)
    out = {"main": [], "game-tcp": [], "game-udp": []}
    for p in profiles:
        # --wf-* are WinDivert port filters (on macOS pf does that), they also mention the game filter
        p = [a for a in p if not a.startswith(("--wf-tcp=", "--wf-udp="))]
        if not p:
            continue
        game = any("%GameFilter" in a for a in p)
        kind = "main"
        if game:
            kind = "game-udp" if any(a.startswith("--filter-udp=") for a in p) else "game-tcp"
        if out[kind]:
            out[kind].append("--new")
        for a in p:
            a = a.replace("%GameFilterTCP%", "@GAME_TCP@").replace("%GameFilterUDP%", "@GAME_UDP@")
            a = a.replace("%LISTS%ipset-all.txt", "@GAMEIPSET@" if game else "@IPSET@")
            a = a.replace("%LISTS%", "@LISTS@/").replace("%BIN%", "@BASE@/bin/")
            if "=" in a and ("@" in a.split("=", 1)[1]):
                k, v = a.split("=", 1)
                a = '%s="%s"' % (k, v)
            out[kind].append(a)
    return out


SKIP = {l.strip() for l in (pathlib.Path(__file__).parent / "skip-domains.sha256").read_text().split("\n")
        if l.strip() and not l.startswith("#")}


def skipped(domain):
    return hashlib.sha256(domain.lstrip("^").encode()).hexdigest() in SKIP


def bin_name(name):
    # tls_clienthello_www_example_com.bin → www.example.com, and the parent domains
    m = re.match(r"(tls_clienthello|quic_initial)_(.+)\.bin$", name)
    if not m:
        return name
    parts = m.group(2).split("_")
    if any(skipped(".".join(parts[i:])) for i in range(len(parts) - 1)):
        return "%s_%s.bin" % (m.group(1), hashlib.sha256(name.encode()).hexdigest()[:8])
    return name


def entries(path):
    return [l.strip() for l in path.read_text(errors="replace").replace("\r", "").split("\n")
            if l.strip() and not l.startswith("#") and not skipped(l.strip())]


def merge_lists(win, src, version):
    for name in ("list-general.txt", "list-exclude.txt"):
        ours = src / name
        new = [e for e in entries(win / "lists" / name) if e not in set(entries(ours))]
        if new:
            with ours.open("a") as f:
                f.write("# Windows-версия %s\n%s\n" % (version, "\n".join(new)))
    for name in ("list-google.txt", "ipset-exclude.txt"):
        ours = src / name
        head = ours.read_text().split("\n", 1)[0]
        ours.write_text(head + "\n" + "\n".join(entries(win / "lists" / name)) + "\n")


def main():
    args = sys.argv[1:]
    append = "--append-compatible" in args
    if append:
        args.remove("--append-compatible")
        if "--lists" in args:
            sys.exit("--append-compatible preserves the installed lists")
    lists = None
    if "--lists" in args:
        i = args.index("--lists")
        lists = pathlib.Path(args[i + 1])
        del args[i:i + 2]
    win = pathlib.Path(args[0])
    dst = pathlib.Path(args[1] if len(args) > 1 else "src/nfqws")
    version = (win / ".service" / "version.txt").read_text().strip()
    if not any(win.glob("general*.bat")):
        sys.exit(f"Windows {version}: нет профилей general*.bat")
    dst.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dst.parent) as tmp:
        stage = pathlib.Path(tmp) / "nfqws"
        staged_lists = pathlib.Path(tmp) / "lists" if lists else None
        if lists:
            staged_lists.mkdir()
            for name in ("list-general.txt", "list-exclude.txt", "list-google.txt", "ipset-exclude.txt"):
                shutil.copy2(lists / name, staged_lists / name)
        if (dst / "strategies").is_dir():
            shutil.copytree(dst / "strategies", stage / "strategies", ignore=shutil.ignore_patterns("*.conf.in"))
        if append:
            shutil.copytree(dst / "strategies", stage / "strategies", dirs_exist_ok=True)
            shutil.copy2(dst / "strategies.tsv", stage / "strategies.tsv")
        try:
            generate(win, stage, staged_lists, version, append)
        except (ValueError, OSError) as exc:
            sys.exit(f"Windows {version}: {exc}. Текущий набор сохранён.")
        dst.mkdir(exist_ok=True)
        replacements = [(item, dst / item.name) for item in stage.iterdir()]
        if lists:
            replacements.extend((item, lists / item.name) for item in staged_lists.iterdir())
        with tempfile.TemporaryDirectory(dir=dst.parent) as backup:
            moved = []
            try:
                for index, (source, target) in enumerate(replacements):
                    saved = pathlib.Path(backup) / str(index) if target.exists() else None
                    if saved:
                        target.rename(saved)
                    moved.append((source, target, saved))
                    source.rename(target)
            except OSError:
                for source, target, saved in reversed(moved):
                    if target.exists():
                        target.rename(source)
                    if saved:
                        saved.rename(target)
                raise


def native_profile(win, bat):
    args = runpy.run_path(str(pathlib.Path(__file__).with_name("flowseal-v2.py")))["arguments"]
    scripts = pathlib.Path(__file__).resolve().parents[1] / "src/nfqws/flowseal"
    blobs = dict(re.findall(r'^\s*(\w+)\s*=\s*"([\w.]+)"', (win / "lua/blobs.lua").read_text(), re.M))
    if not blobs:
        raise ValueError("нет таблицы образцов")
    groups = {"main": ["--flowseal-v2"], "game-tcp": [], "game-udp": []}
    block = []
    for arg in args(bat, True, keep_game_ports=True) + ["--new"]:
        if arg != "--new":
            block.append(arg)
            continue
        game = next((k for k in ("TCP", "UDP") if f"--filter-{k.lower()}=%GameFilter{k}%" in block), None)
        target = groups["game-" + game.lower() if game else "main"]
        if target and target != ["--flowseal-v2"]:
            target.append("--new")
        for opt in block:
            key, eq, val = opt.partition("=")
            if not eq:
                raise ValueError(f"неизвестный параметр {opt}")
            if key == "--lua-init":
                if val == 'zero256=string.rep(string.char(0),256)':
                    target.append("--blob=zero256:0x" + "00"*256)
                    continue
                path = pathlib.Path(val[1:])
                if not val.startswith("@") or path.parent != win.resolve() / "lua":
                    raise ValueError("неизвестная команда Lua")
                if path.name == "blobs.lua":
                    for name, file in sorted(blobs.items()):
                        target.append(f'--blob={name}:@@BASE@/bin/{bin_name(file)}')
                    continue
                if not (scripts / path.name).is_file() or path.read_text() != (scripts / path.name).read_text():
                    raise ValueError(f"требуется обновление библиотеки {path.name}")
                val = "@@BASE@/flowseal/" + path.name
            elif key in ("--hostlist", "--hostlist-exclude", "--ipset", "--ipset-exclude"):
                path = pathlib.Path(val)
                if path.parent != win.resolve() / "lists" or not re.fullmatch(r"[a-z0-9-]+[.]txt", path.name):
                    raise ValueError("неизвестный список")
                val = "@LISTS@/" + path.name
                if path.name == "ipset-all.txt":
                    val = "@GAMEIPSET@" if game else "@IPSET@"
            elif key == "--name":
                if not re.fullmatch(r"[A-Za-z0-9 _.-]+", val):
                    raise ValueError("неизвестное имя профиля")
                val = '"' + val + '"'
            else:
                val = val.replace("%GameFilterTCP%", "@GAME_TCP@").replace("%GameFilterUDP%", "@GAME_UDP@")
                if key not in {"--blob", "--filter-tcp", "--filter-udp", "--filter-l7", "--hostlist-domains",
                               "--hostlist-exclude-domains", "--import", "--template", "--ipcache-hostname",
                               "--ipcache-lifetime", "--in-range", "--out-range", "--payload", "--lua-desync"}:
                    raise ValueError(f"неизвестный параметр {key}")
                if not re.fullmatch(r"[A-Za-z0-9_.=,@:+-]+", val):
                    raise ValueError(f"неизвестный аргумент {key}")
                if key == "--lua-desync" and val.partition(":")[0] not in {
                    "fake", "multisplit", "multidisorder", "fakedsplit", "hostfakesplit", "send", "syndata",
                    "udplen", "quic_upgrade", "wssize", "wssize_first_retry", "wssize_compensate"}:
                    raise ValueError(f"неизвестная операция {val}")
            target.append(key + "=" + val)
        block = []
    return groups


def generate(win, dst, lists, version, append=False):
    (dst / "strategies").mkdir(parents=True, exist_ok=True)
    for old in (dst / "strategies").glob("v2-*.conf.in" if append else "*.conf.in"):
        old.unlink()
    service = win / ".service" / "ipset-service.txt"
    if service.exists() and not append:
        (dst / "ipset-game.txt").write_text(service.read_text().replace("\r", ""))

    def order(path):
        # general, general (ALT), (ALT2)…, then the named ones, as in the Windows menu
        m = re.search(r"\(ALT(\d*)\)", path.name)
        return (0 if path.name == "general.bat" else 1 if m else 2, int(m.group(1) or 1) if m else 0,
                path.stem.replace(")", ""))

    rows, bins = [], set()
    if append:
        rows = [r for r in (dst / "strategies.tsv").read_text().splitlines() if not r.startswith("v2-")]
    unsupported = []
    original_count = len(rows)
    for bat in sorted(win.glob("general*.bat"), key=order):
        name = bat.stem
        file = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")
        try:
            parts = native_profile(win, bat) if append else convert(bat.read_text(encoding="utf-8"))
        except (ValueError, KeyError, OSError) as exc:
            if not append:
                raise
            unsupported.append(f"{name}: {exc}")
            continue
        if append:
            file = "v2-" + file
            name = f"{name} · {version}"

        for kind, lines in parts.items():
            if not lines:
                continue
            suffix = "" if kind == "main" else "." + kind
            used = re.findall(r"@BASE@/bin/([A-Za-z0-9_.-]+[.]bin)", "\n".join(lines))
            text = "\n".join(lines) + "\n"
            for b in used:
                text = text.replace("@BASE@/bin/" + b + '"', "@BASE@/bin/" + bin_name(b) + '"')
            (dst / "strategies" / (file + suffix + ".conf.in")).write_text(text)
            bins.update(used)
        rows.append("%s\t%s" % (file, name))
    if unsupported:
        raise ValueError("неполный импорт:\n" + "\n".join(unsupported))
    (dst / "strategies.tsv").write_text("\n".join(rows) + "\n")
    if original_count == len(rows):
        raise ValueError("нет совместимых стратегий")
    stamp = "windows-v2-version" if append else "windows-version"
    (dst / stamp).write_text(version + "\n")
    if lists:
        merge_lists(win, lists, version)
    print("Windows %s: стратегий %d, файлов фейков %d" % (version, len(rows) - original_count, len(bins)))


if __name__ == "__main__":
    main()
