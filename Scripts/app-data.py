#!/usr/bin/env python3
"""Compare LumaHarbor app data before and after an installation. Read-only.

Usage:
  app-data.py compare <before> <after> [--strict]
      Exits with 1 when anything is missing or different, except for what
      opening the app changes by itself. With --strict every difference counts.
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

# Opening the app and scanning again may change this, and may add rows and files.
EXPECTED_FILES = "cache/"
EXPECTED_COLUMNS = {
    "photo": {"last_seen_at"},
    "library": {"last_scan_at", "is_online", "is_writable", "connection_state", "scan_state"},
}


def files(root):
    """Every file with its hash. SQLite rebuilds the -shm file by itself."""
    found = {}
    for path in root.rglob("*"):
        if path.is_file() and not path.name.endswith("-shm"):
            found[str(path.relative_to(root))] = hashlib.sha256(path.read_bytes()).hexdigest()
    return found


def database(root):
    """Reads a copy, so that the original and its -wal file stay untouched."""
    if not (root / "library.sqlite").exists():
        return None
    with tempfile.TemporaryDirectory() as copy:
        for path in root.glob("library.sqlite*"):
            shutil.copy(path, copy)
        stored, connection = sqlite3.connect(copy + "/library.sqlite"), sqlite3.connect(":memory:")
        stored.backup(connection)
        stored.close()
    connection.row_factory = sqlite3.Row
    return connection


def rows(connection, table, columns):
    names = ", ".join(f'"{name}"' for name in columns)
    return collections.Counter(repr(tuple(r)) for r in connection.execute(f'select {names} from "{table}"'))


def compare(before, after, strict):
    if not before.is_dir() or not after.is_dir():
        print("one of the folders does not exist")
        return 1
    old, new = files(before), files(after)
    if not old:
        print("there is nothing to compare")
        return 1
    # The database files change on every launch. Their content is compared below.
    differences = collections.Counter()
    allowed = collections.Counter()
    for name in old.keys() | new.keys():
        if name.startswith("library.sqlite") or old.get(name) == new.get(name):
            continue
        kind = "missing" if name not in new else "new" if name not in old else "changed"
        expected = kind == "new" or name.startswith(EXPECTED_FILES)
        (allowed if expected else differences)[f"{kind} files"] += 1
    a, b = database(before), database(after)
    if (a is None) != (b is None):
        differences["database only on one side"] += 1
    elif a is not None:
        if b.execute("pragma integrity_check").fetchone()[0] != "ok":
            differences["damaged database"] += 1
        tables = "select name from sqlite_master where type = 'table' and name not like 'sqlite_%'"
        left = {r[0] for r in b.execute(tables)}
        for (table,) in a.execute(tables).fetchall():
            columns, kept = ([r["name"] for r in c.execute(f'pragma table_info("{table}")')] for c in (a, b))
            if table not in left or set(columns) - set(kept):
                differences[f"table {table} incomplete"] += 1
                continue
            whole, other = rows(a, table, columns), rows(b, table, columns)
            if whole == other:
                continue
            fixed = [name for name in columns if name not in EXPECTED_COLUMNS.get(table, ())]
            lost = rows(a, table, fixed) - rows(b, table, fixed)
            if lost:
                differences[f"rows of {table} lost or changed"] += lost.total()
            else:
                allowed[f"rows of {table} new or seen again"] += (other - whole).total()
    print(f"{len(old)} files before, {len(new)} after")
    for label, found in (("expected", allowed), ("UNEXPECTED", differences)):
        for name, count in sorted(found.items()):
            print(f"{label}: {count} {name}")
    print("DIFFERENT" if differences else "EXPECTED CHANGES ONLY" if allowed else "IDENTICAL")
    return int(bool(differences or (strict and allowed)))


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
