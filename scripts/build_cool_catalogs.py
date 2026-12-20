#!/usr/bin/env python3
"""Build LeoCool String Catalogs from the legacy Swift lookup tables.

The iOS / macOS apps used to keep four Swift dictionaries (`IOSStringsEN` …) keyed by
the Chinese source text. LeoDrop instead ships `Localizable.xcstrings` — a String
Catalog whose keys are the Chinese source text and whose localizations cover every
interface language. This script converts the old tables into that format so both
products can share LeoCore's `InterfaceLanguageStore` lookup path.

Only the languages the old tables already had (`en`, `de`, `fr`, `es`) are written
here; the remaining catalog languages are filled by `scripts/fill_cool_translations.py`.

Usage:
    python3 scripts/build_cool_catalogs.py
"""

from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

TARGETS = [
    (
        ROOT / "apps/LeoCool/leocool-ios/Sources/DesignSystem/IOSStrings",
        ROOT / "apps/LeoCool/leocool-ios/Sources/Resources/Localizable.xcstrings",
    ),
    (
        ROOT / "apps/LeoCool/leocool-macos/Sources/DesignSystem/MacStrings",
        ROOT / "apps/LeoCool/leocool-macos/Sources/Resources/Localizable.xcstrings",
    ),
]

LANGS = ("en", "de", "fr", "es")
ENTRY_RE = re.compile(r'^\s*"((?:\\.|[^"\\])*)"\s*:\s*"((?:\\.|[^"\\])*)"\s*,\s*$', re.M)


def unescape(text: str) -> str:
    return text.replace('\\"', '"').replace("\\\\", "\\")


def load_table(prefix: Path, language: str) -> dict[str, str]:
    path = Path(f"{prefix}{language.upper()}.swift")
    if not path.exists():
        return {}
    content = path.read_text(encoding="utf-8")
    return {unescape(k): unescape(v) for k, v in ENTRY_RE.findall(content)}


def unit(value: str) -> dict:
    return {"stringUnit": {"state": "translated", "value": value}}


def build(prefix: Path) -> dict:
    tables = {code: load_table(prefix, code) for code in LANGS}
    keys = list(tables["en"].keys())
    strings: dict[str, dict] = {}
    for key in keys:
        localizations = {"zh-Hans": unit(key)}
        for code in LANGS:
            value = tables[code].get(key)
            if value:
                localizations[code] = unit(value)
        strings[key] = {"localizations": localizations}
    return {"sourceLanguage": "zh-Hans", "strings": strings, "version": "1.0"}


def main() -> None:
    for prefix, out in TARGETS:
        catalog = build(prefix)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(
            json.dumps(catalog, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        missing = sum(1 for entry in catalog["strings"].values() if "en" not in entry["localizations"])
        print(f"wrote {out.relative_to(ROOT)}: {len(catalog['strings'])} keys, {missing} without English")


if __name__ == "__main__":
    main()
