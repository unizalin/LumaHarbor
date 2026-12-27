#!/usr/bin/env python3
"""Compare LumaHarbor app data before and after an installation. Read-only.

Usage:
  app-data.py compare <before> <after> [--strict]
      Exits with 1 when a file, a photo record or the database integrity is
      lost. With --strict every difference counts.
  app-data.py sources <app data folder>
      Prints one line for each photo source: its edits, and the sizes and
      dates of its files. Never prints a path.
  app-data.py outside <app data folder> <folder>
      Exits with 1 when a photo source is not inside <folder>.
"""
import collections
import hashlib
import json
import os
import pathlib
import shutil
import sqlite3
import sys
import tempfile


def files(root):
    """Every file with its hash. SQLite rebuilds the -shm file by itself."""
    found = {}
    for path in root.rglob("*"):
        if path.is_file() and not path.name.endswith("-shm"):
            found[str(path.relative_to(root))] = hashlib.sha256(path.read_bytes()).hexdigest()
    return found


def database(root):
    """Opens a copy, so that the original and its -wal file stay untouched."""
    copy = tempfile.mkdtemp()
    for path in root.glob("library.sqlite*"):
        shutil.copy(path, copy)
    if not os.path.exists(copy + "/library.sqlite"):
        return None
    connection = sqlite3.connect(copy + "/library.sqlite")
    connection.row_factory = sqlite3.Row
    return connection


def compare(before, after, strict):
    old, new = files(before), files(after)
    # The database files change on every launch. Their content is compared below.
    changed = sorted(n for n in old.keys() & new.keys() if old[n] != new[n] and not n.startswith("library.sqlite"))
    missing = sorted(n for n in old.keys() - new.keys() if not n.startswith("library.sqlite-"))
    added = sorted(n for n in new.keys() - old.keys() if not n.startswith("library.sqlite-"))
    print(f"files {len(old)} -> {len(new)}, missing {len(missing)}, new {len(added)}, changed {len(changed)}")
    lost, same = bool(missing), not (missing or added or changed)
    a, b = database(before), database(after)
    if (a is None) != (b is None):
        print("database: only on one side")
        return 1
    if a is not None:
        integrity = b.execute("pragma integrity_check").fetchone()[0]
        lost |= integrity != "ok"
        tables = [r[0] for r in a.execute("select name from sqlite_master where type='table' and name not like 'sqlite_%'")]
        left = {r[0] for r in b.execute("select name from sqlite_master where type='table'")}
        for table in sorted(tables):
            if table not in left:
                print(f"table {table}: gone")
                lost = True
                continue
            x, y = (sorted(repr(tuple(r)) for r in c.execute(f'select * from "{table}"')) for c in (a, b))
            if x != y:
                same = False
                print(f"table {table}: {len(x)} -> {len(y)} rows, different")
        if "photo" in tables and "photo" in left:
            x, y = ({r["photo_id"]: dict(r) for r in c.execute("select * from photo")} for c in (a, b))
            columns = collections.Counter(k for i in x.keys() & y.keys() for k in x[i] if x[i][k] != y[i].get(k))
            print(f"photo records {len(x)} -> {len(y)}, lost {len(x.keys() - y.keys())}, changed columns {dict(columns)}")
            lost |= bool(x.keys() - y.keys())
        print("integrity", integrity)
    print("IDENTICAL" if same else "DATA LOST" if lost else "CHANGED, nothing lost")
    return int(lost or (strict and not same))


def source_paths(data):
    paths = [json.loads(p.read_text()).get("lastKnownPath") for p in sorted((data / "bookmarks").glob("*.json"))]
    connection = database(data)
    if connection is not None:
        paths += [r["root_path"] for r in connection.execute("select root_path from library order by root_path")]
    return [p for p in dict.fromkeys(paths) if p]


def sources(data):
    for number, path in enumerate(source_paths(data), 1):
        if not os.path.isdir(path):
            print(f"source {number}: offline, NOT RUN")
            continue
        photos, edits, count, edited = hashlib.sha256(), hashlib.sha256(), 0, 0
        for folder, folders, names in os.walk(path):
            folders.sort()
            inside = ".lumaharbor" in pathlib.Path(folder).relative_to(path).parts
            for name in sorted(names):
                full = os.path.join(folder, name)
                relative = os.path.relpath(full, path)
                if inside:
                    edited += 1
                    edits.update(relative.encode() + pathlib.Path(full).read_bytes())
                elif name != ".DS_Store":
                    state = os.lstat(full)
                    count += 1
                    photos.update(f"{relative}|{state.st_size}|{state.st_mtime_ns}\n".encode())
        print(f"source {number}: {count} photo files {photos.hexdigest()[:12]}, {edited} app files {edits.hexdigest()[:12]}")
    return 0


def outside(data, folder):
    folder = os.path.realpath(folder) + os.sep
    bad = [p for p in source_paths(data) if not (os.path.realpath(p) + os.sep).startswith(folder)]
    if bad:
        print(f"{len(bad)} photo source(s) are outside the test folder")
    return int(bool(bad))


arguments = [a for a in sys.argv[1:] if a != "--strict"]
if len(arguments) == 3 and arguments[0] == "compare":
    sys.exit(compare(pathlib.Path(arguments[1]), pathlib.Path(arguments[2]), "--strict" in sys.argv))
if len(arguments) == 2 and arguments[0] == "sources":
    sys.exit(sources(pathlib.Path(arguments[1])))
if len(arguments) == 3 and arguments[0] == "outside":
    sys.exit(outside(pathlib.Path(arguments[1]), arguments[2]))
sys.exit(__doc__)
