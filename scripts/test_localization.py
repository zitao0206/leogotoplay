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
from pathlib import Path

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


def check_mac_settings(failures: list[str]) -> None:
    """校验三款产品共用的设置词条，以及 Memo 的产品设置和弹窗。"""
    common = Path(ROOT) / "packages/LeoCommon/Sources"
    catalog = (common / "LeoCore/Shared/Localization/InterfaceLanguageCatalog.swift").read_text()
    codes = set(re.findall(r'\.init\(code: "([^"]+)"', catalog))
    # 英语（印度）复用英语，Xcode 把西里尔塞尔维亚语存为 sr。
    resources = {"en-IN": "en", "sr-Cyrl": "sr"}
    shared = (common / "LeoUI/macOS/MacSettingsSections.swift").read_text()
    general, other = shared.split("public struct MacOtherSettings:", 1)
    for product in ("Cool", "Drop", "Memo"):
        app = Path(ROOT) / f"apps/Leo{product}/leo{product.lower()}-macos"
        strings = json.loads((app / "Sources/Resources/Localizable.xcstrings").read_text())["strings"]
        keys = set(re.findall(r'\btext\("([^"]+)"', general))
        if product != "Drop":
            keys.update(re.findall(r'\btext\("([^"]+)"', other))
        if product == "Memo":
            for source in (app / "Sources/Features").glob("*Settings*.swift"):
                keys.update(USE_RE.findall(source.read_text()))
            project = next(app.glob("*.xcodeproj/project.pbxproj")).read_text()
            regions = project.split("knownRegions = (", 1)[1].split(");", 1)[0]
            missing = codes - set(re.findall(r"[\w-]+", regions))
            if missing:
                failures.append(f"LeoMemo 工程缺少地区 {sorted(missing)}")
        for key in sorted(keys):
            translations = strings.get(key, {}).get("localizations", {})
            for code in sorted(codes):
                entry = translations.get(resources.get(code, code), {})
                value = entry.get("stringUnit", {}).get("value", "")
                if not value.strip() or re.findall(r"%[d@]", key) != re.findall(r"%[d@]", value):
                    failures.append(f"Leo{product}/{code} 设置缺译或占位符不匹配「{key}」")
        print(f"Leo{product} macOS 设置：{len(keys)} 个词条 × {len(codes)} 个语言及地区选项")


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
    check_mac_settings(failures)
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
            # Xcode 还会自动提取空标签和裸数字插值，不需要为它们创建译文。
            keys.update(strings.keys() - {"", "%lld"})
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
