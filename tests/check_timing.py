"""Offline comparison of check scheduling. No requests and no changes to the running engine."""
import json
import pathlib
import platform
import statistics
import subprocess
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]
SCRIPT = r"""
export ZAPRET_LIB_ONLY=1 ZAPRET_TEST_RT="$1"
. src/zapret.sh
PIN=()
curl() {
    sleep 0.08
    case "${!#}" in
        https://www.youtube.com/) echo "200 500000 1234567" ;;
        https://discord.com/) echo "503 0 0" ;;
        *) echo "200 200 100" ;;
    esac
}
case "$2" in
    serial) probe "" 0 "$1/hosts" ;;
    paired) probe_paired "" "$1/hosts" ;;
esac
cat "$1/hosts"
"""


def main():
    times = {"serial": [], "paired": []}
    with tempfile.TemporaryDirectory() as work:
        for i in range(6):
            output = {}
            for mode in list(times)[::1 if i % 2 else -1]:
                (pathlib.Path(work) / "hosts").write_bytes(b"")
                start = time.monotonic()
                output[mode] = subprocess.check_output(
                    ["/bin/bash", "-c", SCRIPT, "test", work, mode], cwd=ROOT, timeout=10
                )
                times[mode].append(round(1000 * (time.monotonic() - start)))
            if output["serial"] != output["paired"] or not output["paired"].startswith(b"3/4 1234567\n"):
                raise RuntimeError(output)
    print(json.dumps({"arch": platform.machine(), "version": (ROOT / "src/VERSION").read_text().strip(),
                      "fixture_ms": times, "median_ms": {k: statistics.median(v) for k,v in times.items()}}))


if __name__ == "__main__":
    main()
