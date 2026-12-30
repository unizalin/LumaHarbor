#!/usr/bin/env python3
"""Run the whole test suite in groups at the same time.

Usage: Scripts/test-parallel.py [number of groups, default 8]

Exits with 0 only when every test that `swift test list` names has finished
and none failed. NOT FINISHED means that a test crashed or got stuck, NOT RUN
that it never started. A test process is stopped after eight minutes.
"""
import collections
import json
import os
import pathlib
import re
import signal
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor

ROOT = pathlib.Path(__file__).resolve().parent.parent
os.chdir(ROOT)
OUT = ROOT / ".build/parallel-tests"
OUT.mkdir(parents=True, exist_ok=True)
TIMES = OUT / "times.json"
LIMIT = 480
STARTED = re.compile(r"Test Case '-\[(\S+) (\S+)\]' started")
RESULT = re.compile(r"Test Case '-\[(\S+) (\S+)\]' (passed|skipped|failed) \(([\d.]+) seconds")

groups = int(sys.argv[1]) if len(sys.argv) > 1 else 8
subprocess.run(["swift", "build", "--build-tests"], check=True)
listed = subprocess.run(
    ["swift", "test", "list", "--skip-build"], check=True, capture_output=True, text=True
).stdout.split()
if not listed:
    sys.exit("error: no tests found")

# Windows of several processes disturb each other, so these share one group.
windowed = set()
for file in ROOT.glob("Tests/**/*.swift"):
    source = file.read_text()
    if re.search(r"NSWindow\(|NSApplication\.shared|NSApp\b", source):
        windowed.update(re.findall(r"class (\w+)", source))

# The times of the last run keep the groups about equally long. The tests of a
# class stay together, because many share a slow setup. A class that takes
# longer than 25 s is cut into parts.
known = json.loads(TIMES.read_text()) if TIMES.exists() else {}
parts, last = [], {}
for name in listed:
    owner, cost = name.split("/")[0], known.get(name, 0.05)
    part = last.get(owner)
    if part is None or part[0] + cost > 25:
        part = last[owner] = [0.0, []]
        parts.append(part)
    part[0] += cost
    part[1].append(name)
bins = [[0.0, []] for _ in range(max(groups, 2))]
for cost, names in sorted(parts, key=lambda part: part[0], reverse=True):
    shown = re.split(r"[./]", names[0])[1] in windowed
    target = bins[0] if shown else min(bins[1:], key=lambda b: b[0])
    target[0] += cost
    target[1] += names

xctest = subprocess.run(
    ["xcrun", "--find", "xctest"], check=True, capture_output=True, text=True
).stdout.strip()


stopping = False
# A second signal can interrupt stop() itself, so it may take the lock twice.
running, lock = set(), threading.RLock()


def kill(process):
    # The whole group, so that nothing a test started stays behind.
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except OSError:
        pass


def stop(*_):
    global stopping
    with lock:
        stopping = True
        for process in running:
            kill(process)


def run(index):
    modules = collections.defaultdict(list)
    for name in bins[index][1]:
        modules[name.split(".")[0]].append(name)
    clean = True
    with open(OUT / f"group-{index}.log", "w") as log:
        for module, names in modules.items():
            command = [xctest, "-XCTest", ",".join(names), f".build/debug/{module}.xctest"]
            with lock:
                if stopping:
                    return False
                process = subprocess.Popen(
                    command, stdout=log, stderr=subprocess.STDOUT, start_new_session=True
                )
                running.add(process)
            try:
                clean &= process.wait(LIMIT) == 0
            except subprocess.TimeoutExpired:
                clean = False
            kill(process)
            process.wait()
            with lock:
                running.remove(process)
    return clean


for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
    signal.signal(number, stop)
started = time.time()
with ThreadPoolExecutor(len(bins)) as pool:
    clean = all(list(pool.map(run, range(len(bins)))))
if stopping:
    sys.exit("STOPPED")

begun, results, spent = set(), {}, {}
for index in range(len(bins)):
    text = (OUT / f"group-{index}.log").read_text(errors="replace")
    begun.update("/".join(names) for names in STARTED.findall(text))
    for match in RESULT.finditer(text):
        results[f"{match[1]}/{match[2]}"] = match[3]
        spent[f"{match[1]}/{match[2]}"] = float(match[4])
TIMES.write_text(json.dumps(known | spent))

totals = collections.Counter(results.values())
failed = sorted(name for name, result in results.items() if result == "failed")
missing = sorted(set(listed) - set(results))
for name in failed:
    print("FAIL", name)
for name in missing:
    print("NOT FINISHED" if name in begun else "NOT RUN", name)
print(
    f"{len(results)} of {len(listed)} tests executed, {totals['skipped']} skipped, "
    f"{len(failed)} failed, {len(missing)} not finished or not run, {time.time() - started:.0f} s. Logs: {OUT.relative_to(ROOT)}"
)
if failed or missing or not clean:
    sys.exit("FAIL")
print("PASS")
