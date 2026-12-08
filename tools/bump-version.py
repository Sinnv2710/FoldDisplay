#!/usr/bin/env python3
"""Prints the next version. usage: bump-version.py patch|minor|major|X.Y.Z   (reads ./VERSION)"""
import re, sys, pathlib
root = pathlib.Path(__file__).resolve().parent.parent
cur = (root / "VERSION").read_text().strip()
m = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)", cur)
if not m: sys.exit(f"VERSION must look like 1.2.3, got {cur!r}")
a, b, c = map(int, m.groups())
kind = sys.argv[1] if len(sys.argv) > 1 else "patch"
if kind == "patch": c += 1
elif kind == "minor": b, c = b + 1, 0
elif kind == "major": a, b, c = a + 1, 0, 0
elif re.fullmatch(r"\d+\.\d+\.\d+", kind): a, b, c = map(int, kind.split("."))
else: sys.exit("argument must be patch, minor, major or X.Y.Z")
if b > 99 or c > 99: sys.exit("minor and patch must stay below 100 (the Android versionCode is major*10000+minor*100+patch)")
print(f"{a}.{b}.{c}")
