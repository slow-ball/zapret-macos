#!/usr/bin/env python3
"""Read a Flowseal Windows profile as data and emit argv for a zapret 2 parser.
Usage: flowseal-v2.py PROFILE [--game] [--video-mode MODE]
The caller supplies the extracted release's lists, bin and lua directories.
"""
import argparse
import pathlib
import re
import shlex


def arguments(profile, game=False, video_mode="ws-disorder", keep_game_ports=False):
    root = profile.resolve().parent
    service = (root / "service.bat").read_text(encoding="utf-8-sig")
    modes = {}
    settings = {}
    for line in service.splitlines():
        if line.startswith("call :youtube_ws_mode "):
            name, *values = shlex.split(line)[2:]
            modes[name] = values
        match = re.fullmatch(r'set "(YoutubeWSOptions|YoutubeWSProfile)=(.+)"', line)
        if match:
            settings[match[1]] = match[2]
    if video_mode not in modes:
        raise ValueError(f"Unknown YouTube video mode: {video_mode}")
    values = modes[video_mode]
    actions = values[0] if values else ""
    extra = values[1] if len(values) > 1 else ""
    options = settings["YoutubeWSOptions"].replace('..\\lua\\', '%LUA%')
    video = settings["YoutubeWSProfile"].replace("%YoutubeWSActions%", actions)
    text = profile.read_text(encoding="utf-8-sig")
    command = re.search(r'^start [^\n]*?"%BIN%winws2\.exe" (.+)', text, re.M | re.S)
    if not command:
        raise ValueError(f"{profile.name}: missing winws2 command")
    command = re.sub(r'\^\s*\n', ' ', command[1]).replace("%YoutubeWSOptions%", (options + " " + extra) if actions else "")
    command = command.replace("%YoutubeWSProfile%", video if actions else "")
    blocks, block = [], []
    for arg in shlex.split(command) + ["--new"]:
        if arg.startswith(("--wf-tcp-out=", "--wf-udp-out=", "--wf-tcp-empty=")):
            continue
        if arg != "--new":
            block.append(arg)
            continue
        if block and (game or not any("%GameFilter" in token for token in block)):
            blocks.append(block)
        block = []
    result = []
    for block in blocks:
        if result:
            result.append("--new")
        for arg in block:
            for var, directory in (("LISTS", "lists"), ("BIN", "bin"), ("LUA", "lua")):
                arg = arg.replace(f"%{var}%", str(root / directory) + "/")
            if not keep_game_ports:
                arg = arg.replace("%GameFilterTCP%", "1024-65535").replace("%GameFilterUDP%", "1024-65535")
            if "%" in arg.replace("%GameFilterTCP%", "").replace("%GameFilterUDP%", "") or not arg.startswith("--"):
                raise ValueError(f"{profile.name}: unresolved argument {arg}")
            result.append(arg)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("profile", type=pathlib.Path)
    parser.add_argument("--game", action="store_true")
    parser.add_argument("--video-mode", default="ws-disorder")
    args = parser.parse_args()
    for option in arguments(args.profile, args.game, args.video_mode):
        print(option)
