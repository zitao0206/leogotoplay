#!/usr/bin/env python3
"""静态检查 iOS / macOS 本地化表。

规则：
1. 源码里所有 L("…") / T("…") 的字面量，必须在英文表里存在；
2. de / fr / es 三张表必须覆盖所有被使用的词条，不能静默回退英文；
3. 各语言占位符 {1} {2} … 必须与英文完全一致；
4. 译文不能为空；
5. 非中文语言的译文不能残留中文字符。
"""
from __future__ import annotations

import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENTRY_RE = re.compile(r'^\s*"((?:\\.|[^"\\])*)"\s*:\s*"((?:\\.|[^"\\])*)"\s*,\s*$', re.M)
USE_RE = re.compile(r'\b[LT]\("((?:\\.|[^"\\])*)"')
PLACEHOLDER_RE = re.compile(r"\{\d+\}")
HAN_RE = re.compile(r"[\u3400-\u9fff]")

TARGETS = [
    ("iOS", "apps/LeoCool/leocool-ios/Sources", "IOSStrings"),
    ("macOS", "apps/LeoCool/leocool-macos/Sources", "MacStrings"),
]
LOCALES = ("en", "de", "fr", "es")


def unescape(text: str) -> str:
    return text.replace('\\"', '"').replace("\\\\", "\\")


def load_tables(prefix: str, root: str) -> dict[str, dict[str, str]]:
    tables: dict[str, dict[str, str]] = {}
    pattern = os.path.join(ROOT, root, "DesignSystem", prefix + "*.swift")
    for path in glob.glob(pattern):
        language = os.path.basename(path).replace(prefix, "").replace(".swift", "").lower()
        content = open(path, encoding="utf-8").read()
        entries: dict[str, str] = {}
        duplicates: set[str] = set()
        for key, value in ENTRY_RE.findall(content):
            key, value = unescape(key), unescape(value)
            if key in entries:
                duplicates.add(key)
            entries[key] = value
        entries["__duplicates__"] = ",".join(sorted(duplicates))  # type: ignore[assignment]
        tables[language] = entries
    return tables


def used_keys(root: str) -> set[str]:
    keys: set[str] = set()
    for path in glob.glob(os.path.join(ROOT, root, "**", "*.swift"), recursive=True):
        if "/DesignSystem/" in path and "Strings" in os.path.basename(path):
            continue
        content = open(path, encoding="utf-8").read()
        keys.update(k for k in USE_RE.findall(content) if k)
    return keys


def main() -> int:
    failures: list[str] = []
    checked = 0
    for name, root, prefix in TARGETS:
        tables = load_tables(prefix, root)
        base = tables.get("en", {})
        if not base:
            failures.append(f"{name}: 找不到英文表")
            continue
        keys = used_keys(root)
        checked += len(keys)
        for language in LOCALES:
            table = tables.get(language, {})
            duplicates = table.get("__duplicates__", "")
            if duplicates:
                failures.append(f"{name}/{language}: 重复词条 {duplicates}")
            for key in sorted(keys):
                if key not in base:
                    failures.append(f"{name}/en: 源码词条缺英文翻译「{key}」")
                    continue
                if language == "zh":
                    continue
                if key not in table:
                    failures.append(f"{name}/{language}: 缺少翻译「{key}」")
                    continue
                value = table[key]
                if not value.strip():
                    failures.append(f"{name}/{language}: 翻译为空「{key}」")
                expected = set(PLACEHOLDER_RE.findall(base[key]))
                actual = set(PLACEHOLDER_RE.findall(value))
                if expected != actual:
                    failures.append(
                        f"{name}/{language}: 占位符不一致「{key}」{sorted(expected)} != {sorted(actual)}"
                    )
                if HAN_RE.search(value):
                    failures.append(f"{name}/{language}: 译文残留中文「{key}」→「{value}」")
        print(f"{name}: 使用词条 {len(keys)}，英文表 {len(base)}，语言 {sorted(k for k in tables if k != 'en')}")

    if failures:
        print(f"\n失败 {len(failures)} 项：")
        for item in failures:
            print(" -", item)
        return 1
    print(f"\n通过：{checked} 个词条 × 5 种语言，无缺译 / 空译文 / 占位符错位 / 中文残留。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
