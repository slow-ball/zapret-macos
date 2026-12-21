"""Summarize only the bounded, opt-in performance samples of the local test."""
from pathlib import Path
from statistics import median
import sys


def summary(lines):
    sessions = []
    rss, cpu = [], []
    missing = 0
    for line in lines:
        try:
            ts, pid, mem, usage, capture, retries, failures = line.split()
            ts, pid, mem, capture, retries, failures = map(int, (ts, pid, mem, capture, retries, failures))
            usage = float(usage)
        except ValueError:
            continue
        if not sessions or pid != sessions[-1][0]:
            sessions.append([pid, ts, ts, mem, mem, 0, 0])
        entry = sessions[-1]
        entry[2], entry[4] = ts, mem
        entry[5:] = [max(entry[5], retries), max(entry[6], failures)]
        rss.append(mem / 1024)
        cpu.append(usage)
        missing += capture == -1
    if not sessions:
        return "Пока нет замеров"
    longest = max(sessions, key=lambda row: row[2] - row[1])
    return (f"Замеров {len(cpu)} · процессов {len(sessions)} · без захвата {missing}\n"
            f"CPU медиана {median(cpu):.2f}% · RSS медиана {median(rss):.1f} МБ · пик {max(rss):.1f} МБ\n"
            f"Самая длинная серия {(longest[2]-longest[1])/3600:.1f} ч · "
            f"изменение RSS {(longest[4]-longest[3])/1024:+.1f} МБ\n"
            f"Повторов {sum(s[5] for s in sessions)} · ошибок отправки {sum(s[6] for s in sessions)}")


if __name__ == "__main__":
    path = Path(sys.argv[1] if len(sys.argv) > 1 else "/opt/zapret-macos/worker-samples")
    print(summary(path.read_text().splitlines() if path.exists() else []))
