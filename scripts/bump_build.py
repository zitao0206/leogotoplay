#!/usr/bin/env python3
"""把共享构建号 +1 并重新生成 Xcode 工程。

iOS / macOS 读同一个 build.number，保证两端 build 一致。
用法：python3 scripts/bump_build.py
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
BUILD_FILE = os.path.join(HERE, "build.number")

try:
    with open(BUILD_FILE, encoding="utf-8") as fh:
        n = int(fh.read().strip() or "0")
except (OSError, ValueError):
    n = 0

n += 1
with open(BUILD_FILE, "w", encoding="utf-8") as fh:
    fh.write(str(n) + "\n")

subprocess.run(
    [sys.executable, os.path.join(HERE, "generate_xcodeproj.py")],
    check=True,
)
print(f"build number -> {n}")
