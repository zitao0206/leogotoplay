#!/usr/bin/env python3
"""Populate the local SwiftPM cache from an official llama.cpp release zip."""
import hashlib
from pathlib import Path
import re
import subprocess
import sys
import tempfile

if len(sys.argv) != 2:
    raise SystemExit("Usage: python3 scripts/cache_llama.py <llama-xcframework.zip>")
package = Path(__file__).resolve().parents[1] / "packages/LeoAgent"
manifest = (package / "Package.swift").read_text()
checksum = re.search(r'checksum: "([a-f0-9]{64})"', manifest)[1]
folder = re.search(r'let cached = "(Vendor/b[0-9]+/llama.xcframework)"', manifest)[1]
archive = Path(sys.argv[1]).resolve()
with archive.open("rb") as f:
    digest = hashlib.sha256()
    for block in iter(lambda: f.read(1024 * 1024), b""):
        digest.update(block)
if digest.hexdigest() != checksum:
    raise SystemExit("Incorrect llama.cpp release or incomplete download")
target = package / folder
target.parent.mkdir(parents=True, exist_ok=True)
if not target.exists():
    with tempfile.TemporaryDirectory(dir=target.parent) as tmp:
        subprocess.run(["/usr/bin/ditto", "-xk", str(archive), tmp], check=True)
        next(Path(tmp).rglob("llama.xcframework")).rename(target)
print(target)
