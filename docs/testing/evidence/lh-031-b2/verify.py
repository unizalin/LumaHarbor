#!/usr/bin/env python3
import hashlib, re, statistics, subprocess
from pathlib import Path

EXPECTED_HEAD = "299465146208ceede42f8d88452d569863c24db9"
PROBES = ("B201ProbeTests.swift", "B201PublicationTests.swift", "B202ProbeTests.swift",
          "B202ThumbnailTests.swift", "Recovery031ProbeTests.swift")
ALLOWED = {"docs/superpowers/plans/MASTER-PLAN.md",
           "docs/coordination/CURRENT.md", "docs/coordination/OPTIMIZATION-STATUS.md",
           "docs/coordination/RESUME.md", "docs/coordination/DECISIONS.md",
           "docs/coordination/2026-12-21-lh-opt-b-16.md"}
ALLOWED |= {f"docs/testing/evidence/lh-031-b2/{n}" for n in PROBES + ("verify.py",)}

def fail(msg):
    print(f"FAIL {msg}")
    raise SystemExit(1)

def run(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT)

def sha(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""): h.update(block)
    return h.hexdigest()

def safe_backup(root, rel):
    p = Path(rel)
    if p.is_absolute() or ".." in p.parts or not rel.startswith("Backup/"):
        fail("backup-path")
    base = (root / ".build/QA031-B2/Results/LH_B2_ROOT/Backup").resolve()
    cur = root / ".build/QA031-B2/Results/LH_B2_ROOT"
    for part in p.parts:
        cur /= part
        if cur.is_symlink(): fail("backup-symlink")
    resolved = cur.resolve(strict=False)
    if resolved != base / Path(*p.parts[1:]) or not resolved.is_relative_to(base):
        fail("backup-path")
    return cur

def test_summary(text, label):
    if "Executed 1 test, with 0 failures" not in text or "skipped" in text.lower():
        fail(f"summary-{label}")
    if re.search(r"stopping case|dragStopped=true", text, re.I): fail(f"rejected-{label}")

def main():
    here = Path(run("git", "rev-parse", "--show-toplevel").strip())
    entries = run("git", "worktree", "list", "--porcelain").splitlines()
    rc = None
    for i, line in enumerate(entries):
        if line == "branch refs/heads/codex/lh-031-rc":
            for prior in reversed(entries[max(0, i - 2):i]):
                if prior.startswith("worktree "): rc = Path(prior[9:]); break
            if rc: break
    if rc is None or run("git", "-C", str(rc), "rev-parse", "HEAD").strip() != EXPECTED_HEAD:
        fail("rc-head")
    logs = rc / ".build/QA031-B2/logs"
    pub_names = ["pub1000.txt", "pub10000.txt"]
    pub_names += [f"pub20000{suffix}.txt" for suffix in ("", *[f"-{n}" for n in range(2, 11)])]
    pub_names += [f"pub50000{suffix}.txt" for suffix in ("", *[f"-{n}" for n in range(2, 11)])]
    names = ("index.txt", "pubscan.txt", "matched.txt", *pub_names)
    names += tuple(f"{stem}{suffix}.txt" for stem in ("drag", "thumb")
                   for suffix in ("", *[f"-{n}" for n in range(2, 11)]))
    for name in names:
        p = logs / name
        if not p.is_file(): fail(f"missing-log-{name}")
        test_summary(p.read_text(errors="replace"), name)
    index_text = (logs / "index.txt").read_text()
    index_rows = re.findall(r"B201 size=(\d+) .*sameFirstCount=(\d+) sameFullCount=(\d+) newFirstCount=(\d+) newFullCount=(\d+)", index_text)
    if len(index_rows) != 4 or any(int(size) not in (1000, 10000, 20000, 50000) or int(first) != 200 or int(full) != int(size) or int(new_first) != 200 or int(new_full) != int(size) for size, first, full, new_first, new_full in index_rows):
        fail("index-counts")
    if not re.search(r"B201UI scan decoder=stub files=100 first=100 rescan=100", (logs / "pubscan.txt").read_text()):
        fail("scan-counts")
    metrics = []
    expected_rows = {"pub1000.txt": 1000, "pub10000.txt": 10000}
    expected_rows.update({f"pub20000{suffix}.txt": 20000 for suffix in ("", *[f"-{n}" for n in range(2, 11)])})
    expected_rows.update({f"pub50000{suffix}.txt": 50000 for suffix in ("", *[f"-{n}" for n in range(2, 11)])})
    for name in pub_names:
        p = logs / name
        found = list(re.finditer(r"B201UI rows=(\d+) firstMS=([\d.]+) fullMS=([\d.]+) maxGapMS=([\d.]+) publications=(\d+) order=(\w+)", p.read_text()))
        if len(found) != 1 or int(found[0].group(1)) != expected_rows[name]: fail("publication-result-count")
        for m in found:
            row, first, full, gap, pubs, order = m.groups()
            if order != "ok" or float(gap) > 100: fail("publication-metrics")
            metrics.append((int(row), float(first), float(full), float(gap), int(pubs)))
    if len(metrics) != 22: fail("publication-rounds")
    if sum(x[0] == 20000 for x in metrics) != 10 or sum(x[0] == 50000 for x in metrics) != 10 or sum(x[0] == 1000 for x in metrics) != 1 or sum(x[0] == 10000 for x in metrics) != 1:
        fail("publication-size-counts")
    for row in (1000, 10000, 20000, 50000):
        group = [x for x in metrics if x[0] == row]
        print("PUB rows=%d rounds=%d medianFirst=%.2f medianFull=%.2f maxGap=%.2f" %
              (row, len(group), statistics.median(x[1] for x in group), statistics.median(x[2] for x in group), max(x[3] for x in group)))
    matched = logs / "matched.txt"
    if not matched.is_file(): fail("missing-matched")
    test_summary(matched.read_text(), "matched.txt")
    mm = re.search(r"B201UI profile rows=(\d+) pages=(\d+) publishMS=([\d.]+) pageMS=([\d.]+) maxPageMS=([\d.]+) .*mainGapMS=([\d.]+) sort=(\S+) order=(\w+)", matched.read_text())
    if not mm: fail("matched-metrics")
    rows, pages, publish, page, max_page, main_gap, sort, order = mm.groups()
    if int(rows) != 50000 or int(pages) != 250 or order != "ok" or sort != "captureDateDescending" or float(publish) <= 0 or float(page) <= 0 or float(max_page) > 100 or float(main_gap) > 100:
        fail("matched-metrics")
    print(f"MATCHED rows={rows} pages={pages} order=ok publish={float(publish):.2f} page={float(page):.2f} maxPage={float(max_page):.2f} gap={float(main_gap):.2f}")
    for p in (logs / "drag.txt", *sorted(logs.glob("drag-[2-9].txt")), logs / "drag-10.txt"):
        text = p.read_text()
        dm = re.search(r"dragFrames=(\d+) dragMaxHeartbeatMs=([\d.]+).*dragStopped=(\w+).*quality=(\w+)", text)
        if not dm or int(dm.group(1)) != 30 or float(dm.group(2)) > 100 or dm.group(3) != "false" or dm.group(4) != "high": fail("drag-metrics")
    for p in (logs / "thumb.txt", *sorted(logs.glob("thumb-[2-9].txt")), logs / "thumb-10.txt"):
        if not re.search(r"decodes=1 cacheHits=1", p.read_text()): fail("thumbnail-metrics")
    for p in (logs / "State.txt", logs / "Restore.txt"):
        test_summary(p.read_text(), p.name)
        if not re.search(r"REC031 restored=2 rolledBack=1 green=1 clear=1", p.read_text()): fail("recovery-state")
    for name in PROBES:
        src = next(rc.glob(f".build/QA031-B2/Source/Tests/**/{name}"), None)
        dst = here / "docs/testing/evidence/lh-031-b2" / name
        if src is None or not dst.is_file() or sha(src) != sha(dst): fail(f"probe-hash-{name}")
    backup = rc / ".build/QA031-B2/Results/backup.sha"
    lines = [x.split(maxsplit=1) for x in backup.read_text().splitlines() if x.strip()]
    if len(lines) != 14 or len({rel for _, rel in lines}) != 14: fail("backup-count")
    for expected, rel in lines:
        path = safe_backup(rc, rel)
        if not path.is_file() or sha(path) != expected: fail("backup-hash")
    changed = set(run("git", "diff", "--name-only", "HEAD").splitlines())
    changed |= set(run("git", "ls-files", "--others", "--exclude-standard").splitlines())
    if changed != ALLOWED: fail(f"scope-count-{len(changed)}")
    print(f"PASS rounds={len(metrics)} backup=14 probes=5 scope=12")

if __name__ == "__main__": main()
