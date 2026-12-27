#!/usr/bin/env python3
"""Check docs/coordination/CURRENT.md at a commit (default HEAD).

Fails when the file names a product baseline that differs from the last merge
that changed product files, or when the file is over the size limit.
"""
import re
import subprocess
import sys

LIMIT = 20_000
PRODUCT = [f":(top){name}" for name in ("Sources", "Apps", "Package.swift", "Plugins", "Resources")]


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout


ref = sys.argv[1] if len(sys.argv) > 1 else "HEAD"
text = git("show", f"{ref}:docs/coordination/CURRENT.md")
named = re.search(r"產品(?:基準為|程式碼是) `([0-9a-f]{7,40})`", text)
latest = git("log", "-1", "--first-parent", "--format=%H", ref, "--", *PRODUCT).strip()
problems = []
if not named:
    problems.append("no product baseline line")
else:
    try:
        if git("diff", "--name-only", named[1], latest, "--", *PRODUCT):
            problems.append(f"baseline is {named[1][:7]} but the product is {latest[:7]}")
    except subprocess.CalledProcessError:
        problems.append(f"baseline {named[1]} is not a commit here")
size = len(text.encode())
if size > LIMIT:
    problems.append(f"{size} bytes, limit {LIMIT}")
print("\n".join("FAIL " + problem for problem in problems) or "PASS")
sys.exit(bool(problems))
