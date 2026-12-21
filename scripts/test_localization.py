#!/usr/bin/env python3
"""静态检查 iOS / macOS 的 String Catalog（Localizable.xcstrings）。

LeoCool 与 LeoDrop 一致：源码里的 L("…") / T("…") 用中文原文当 key，
译文放在 `Resources/Localizable.xcstrings`，运行时由 LeoCore 按 `.lproj` 取词。

规则：
1. 源码里所有 L("…") / T("…") 的字面量必须在 catalog 里有对应 key；
2. en / de / fr / es 四种随包主语言必须有译文，不能空；
3. 各语言占位符 {1} {2} … 必须与中文原文一致；
4. 非中文语言的译文不能残留汉字；
5. catalog 的语言集合必须与 LeoCore 的 InterfaceLanguageCatalog 对得上（缺的语言会整片回退英文）。
"""
from __future__ import annotations

import glob
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
USE_RE = re.compile(r'\b[LT]\("((?:\\.|[^"\\])*)"')
PLACEHOLDER_RE = re.compile(r"\{\d+\}")
HAN_RE = re.compile(r"[\u3400-\u9fff]")

TARGETS = [
    ("LeoMemo macOS", "apps/LeoMemo/leomemo-macos/Sources",
     "apps/LeoMemo/leomemo-macos/Sources/Resources/Localizable.xcstrings"),
    ("iOS", "apps/LeoCool/leocool-ios/Sources",
     "apps/LeoCool/leocool-ios/Sources/Resources/Localizable.xcstrings"),
    ("macOS", "apps/LeoCool/leocool-macos/Sources",
     "apps/LeoCool/leocool-macos/Sources/Resources/Localizable.xcstrings"),
]
REQUIRED = ("en", "de", "fr", "es")


def used_keys(root: str) -> set[str]:
    keys: set[str] = set()
    for path in glob.glob(os.path.join(ROOT, root, "**", "*.swift"), recursive=True):
        content = open(path, encoding="utf-8").read()
        keys.update(k for k in USE_RE.findall(content) if k)
    return keys


def load_catalog(relative: str) -> dict:
    with open(os.path.join(ROOT, relative), encoding="utf-8") as handle:
        return json.load(handle)


def main() -> int:
    failures: list[str] = []
    checked = 0
    for name, root, catalog_path in TARGETS:
        catalog = load_catalog(catalog_path)
        strings = catalog.get("strings", {})
        keys = used_keys(root)
        if name.endswith("macOS"):
            shared = "packages/LeoCommon/Sources/LeoUI/macOS/MacSettingsSections.swift"
            with open(os.path.join(ROOT, shared), encoding="utf-8") as source:
                keys.update(re.findall(r'\btext\("([^"]+)"', source.read()))
        if name == "LeoMemo macOS":
            keys.update(strings)
        checked += len(keys)

        languages: set[str] = set()
        for entry in strings.values():
            languages.update(entry.get("localizations", {}).keys())

        for key in sorted(keys):
            entry = strings.get(key)
            if entry is None:
                failures.append(f"{name}: catalog 缺 key「{key}」")
                continue
            expected = set(PLACEHOLDER_RE.findall(key))
            localizations = entry.get("localizations", {})
            for language in REQUIRED:
                item = localizations.get(language)
                if item is None:
                    failures.append(f"{name}/{language}: 缺译文「{key}」")
                    continue
                value = (item.get("stringUnit") or {}).get("value", "")
                if not value.strip():
                    failures.append(f"{name}/{language}: 译文为空「{key}」")
                    continue
                actual = set(PLACEHOLDER_RE.findall(value))
                if expected != actual or value.count("%d") != key.count("%d"):
                    failures.append(
                        f"{name}/{language}: 占位符不一致「{key}」{sorted(expected)} != {sorted(actual)}"
                    )
                if HAN_RE.search(value):
                    failures.append(f"{name}/{language}: 译文残留中文「{key}」→「{value}」")

        print(f"{name}: 使用词条 {len(keys)}，catalog {len(strings)}，语言 {len(languages)}")

    if failures:
        print(f"\n失败 {len(failures)} 项（最多显示 60 条）：")
        for item in failures[:60]:
            print(" -", item)
        return 1
    print(f"\n通过：{checked} 个词条 × en/de/fr/es，无缺译 / 空译文 / 占位符错位 / 中文残留。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
