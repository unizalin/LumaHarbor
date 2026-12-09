#!/usr/bin/env python3
"""Sample a single macOS process through one C1 export attempt."""

import argparse
import csv
import json
from pathlib import Path
import subprocess
import sys
import time

INTERVAL_SECONDS = 0.05
MAX_GAP_SECONDS = 0.1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pid", type=int, help="PID of the current Mac candidate")
    parser.add_argument("--samples", required=True, type=Path, help="Local output CSV")
    args = parser.parse_args()
    if args.pid <= 0:
        parser.error("pid must be positive")

    started = time.monotonic()
    next_sample = started
    times = []
    peak_kib = 0
    reason = "process-ended"
    with args.samples.open("x", newline="") as destination:
        writer = csv.writer(destination)
        writer.writerow(("elapsed_seconds", "rss_kib"))
        try:
            while True:
                result = subprocess.run(
                    ["/bin/ps", "-p", str(args.pid), "-o", "rss="],
                    capture_output=True,
                    text=True,
                    check=False,
                )
                if result.returncode == 1 and not result.stderr.strip() and not result.stdout.strip():
                    break
                result.check_returncode()
                rss_kib = int(result.stdout.strip())
                now = time.monotonic()
                times.append(now)
                peak_kib = max(peak_kib, rss_kib)
                writer.writerow((f"{now - started:.6f}", rss_kib))
                destination.flush()
                next_sample = max(next_sample + INTERVAL_SECONDS, now)
                time.sleep(max(0, next_sample - time.monotonic()))
        except KeyboardInterrupt:
            reason = "operator-stopped"

    gaps = [later - earlier for earlier, later in zip(times, times[1:])]
    final_gap = time.monotonic() - times[-1] if times else 0
    max_gap = max([final_gap, *gaps]) if times else None
    valid = bool(
        gaps and peak_kib > 0 and max_gap <= MAX_GAP_SECONDS
        and times[0] - started <= MAX_GAP_SECONDS
    )
    print(json.dumps({
        "samples": len(times),
        "peak_rss_mib": peak_kib / 1024 if times else None,
        "max_gap_ms": round(max_gap * 1000, 2) if max_gap is not None else None,
        "sampling_valid": valid,
        "stop": reason,
    }))
    return 0 if valid else 1


if __name__ == "__main__":
    try:
        status = main()
    except OSError:
        print("Could not run ps or write the local CSV. Use a new, writable destination.", file=sys.stderr)
        status = 1
    except (subprocess.CalledProcessError, ValueError):
        print("Could not read RSS from ps. Check the candidate PID.", file=sys.stderr)
        status = 1
    raise SystemExit(status)
