"""Initialize every Flowseal profile in an unprivileged local zapret 2 interpreter."""
import argparse
import os
import pathlib
import re
import runpy
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[1]
arguments = runpy.run_path(str(ROOT / "build/flowseal-v2.py"))["arguments"]


def check(engine, release):
    if os.geteuid() == 0:
        raise ValueError("Run as an ordinary user")
    profiles = sorted(release.glob("general*.bat"))
    if not profiles:
        raise ValueError("No Flowseal profiles")
    count = 0
    for profile in profiles:
        for game in (False, True):
            for mode in ("disabled", "ws-disorder", "ws-disorder2", "ws-fake"):
                args = arguments(profile, game, mode)
                names = {a.partition("=")[2].partition(":")[0] for a in args if a.startswith("--lua-desync=")}
                if not names or not all(re.fullmatch(r"[a-zA-Z_][a-zA-Z_0-9]*", n) for n in names):
                    raise ValueError(f"{profile.name}: invalid Lua function")
                verify = ";".join(f'assert(type({name})=="function")' for name in sorted(names))
                run = subprocess.run([engine, "--interpreter", *args, "--lua-init=" + verify],
                                     cwd=release, env={**os.environ, "EXEDIR": str(release)},
                                     capture_output=True, text=True, timeout=15)
                if run.returncode:
                    raise RuntimeError(f"{profile.name}, game={game}, {mode}: {run.stdout}{run.stderr}")
                count += 1
    print(f"{len(profiles)} profiles, {count} runtime initialization checks passed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("engine", type=pathlib.Path)
    parser.add_argument("release", type=pathlib.Path)
    args = parser.parse_args()
    check(args.engine.resolve(), args.release.resolve())
