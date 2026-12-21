"""Compare identical offline configuration loads on macOS, interleaving both binaries."""
import argparse
import time
import resource
import statistics
import subprocess
import tempfile
from pathlib import Path


def measure(binary, config):
    before = resource.getrusage(resource.RUSAGE_CHILDREN)
    start = time.monotonic_ns()
    result = subprocess.run(["/usr/bin/time", "-l", binary, "@" + str(config)],
                            stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
                            text=True, timeout=15, check=True)
    wall = (time.monotonic_ns() - start) / 1e6
    after = resource.getrusage(resource.RUSAGE_CHILDREN)
    cpu = after.ru_utime + after.ru_stime - before.ru_utime - before.ru_stime
    rss = next(int(line.split()[0]) for line in result.stderr.splitlines() if "maximum resident set size" in line)
    return wall, cpu * 1000, rss / 1048576


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline")
    parser.add_argument("candidate")
    parser.add_argument("--config", type=Path, default=Path("/opt/zapret-macos/nfqws.conf"))
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        cfg = Path(tmp) / "check"
        cfg.write_bytes(b"--dry-run\n" + args.config.read_bytes())
        bins = [args.baseline, args.candidate]
        rows = [[], []]
        for i in range(8):
            for j in (i % 2, 1 - i % 2):
                rows[j].append(measure(bins[j], cfg))
        for name, group in zip(("baseline", "candidate"), rows):
            print(name, dict(zip(("elapsed_ms", "cpu_ms", "rss_MiB"),
                                 [round(statistics.median(col), 2) for col in zip(*group)])))
