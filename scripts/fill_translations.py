#!/usr/bin/env python3
"""Fill every language of the interface catalog with machine translations.

Reads apps/LeoDrop/*/Sources/Resources/Localizable.xcstrings, translates the English
source value into each missing language and writes the result back into the catalog.

Printf placeholders are swapped for private-use tokens before the request so the
translator cannot break them, then restored. Any string whose placeholders do not come
back intact keeps the English value and is reported at the end.

Usage:
    python3 scripts/fill_translations.py [--dry-run] [--langs ja,ko] [--workers 6]
"""

from __future__ import annotations

import argparse
import http.client
import json
import re
import sys
import threading
import time
import urllib.parse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CATALOGS = [
    ROOT / "apps/LeoDrop/leodrop-ios/Sources/Resources/Localizable.xcstrings",
    ROOT / "apps/LeoDrop/leodrop-macos/Sources/Resources/Localizable.xcstrings",
]

# LeoCore 语言码 -> 翻译服务语言码
TARGETS = {
    "ar": "ar", "hy": "hy", "az": "az", "eu": "eu", "be": "be", "bn": "bn", "bg": "bg",
    "ca": "ca", "zh-HK": "zh-TW", "zh-TW": "zh-TW", "cs": "cs", "da": "da", "nl": "nl",
    "et": "et", "fil": "tl", "fi": "fi", "fr": "fr", "gl": "gl", "de": "de", "el": "el",
    "gu": "gu", "he": "iw", "hi": "hi", "hu": "hu", "id": "id", "ga": "ga", "it": "it",
    "ja": "ja", "ko": "ko", "ky": "ky", "lo": "lo", "lo-LA": "lo", "ms": "ms",
    "ml": "ml", "mn": "mn", "ne": "ne", "fa": "fa", "pl": "pl", "pt-BR": "pt",
    "pt-PT": "pt-PT", "ro": "ro", "ru": "ru", "sr-Cyrl": "sr", "sr-Latn": "hr",
    "si": "si", "sk": "sk", "sl": "sl", "es": "es", "sv": "sv", "ta": "ta", "th": "th",
    "tr": "tr", "uk": "uk", "ur": "ur", "uz": "uz", "vi": "vi",
}

HOST = "clients5.google.com"
PATH = "/translate_a/t"
URL_BUDGET = 5000
CACHE_PATH = Path("/tmp/leodrop_translation_cache.json")
PLACEHOLDER = re.compile(r"%(?:\d+\$)?[-+ #0]*[\d.*]*[a-zA-Z@%]{1,3}")
HAS_WORD = re.compile(r"[A-Za-z]{2,}")

cache: dict[str, str] = {}
lock = threading.Lock()
_local = threading.local()


def load_cache() -> None:
    if CACHE_PATH.exists():
        try:
            cache.update(json.loads(CACHE_PATH.read_text()))
        except json.JSONDecodeError:
            pass


def save_cache() -> None:
    with lock:
        CACHE_PATH.write_text(json.dumps(cache, ensure_ascii=False))


def connection() -> http.client.HTTPSConnection:
    conn = getattr(_local, "conn", None)
    if conn is None:
        conn = http.client.HTTPSConnection(HOST, timeout=15)
        _local.conn = conn
    return conn


def drop_connection() -> None:
    conn = getattr(_local, "conn", None)
    if conn is not None:
        conn.close()
        _local.conn = None


def protect(text: str) -> tuple[str, list[str]]:
    tokens: list[str] = []

    def swap(match: re.Match[str]) -> str:
        tokens.append(match.group(0))
        return f"{{{len(tokens) - 1}}}"

    return PLACEHOLDER.sub(swap, text), tokens


def restore(text: str, tokens: list[str]) -> str | None:
    for index, token in enumerate(tokens):
        marker = f"{{{index}}}"
        if marker not in text:
            return None
        text = text.replace(marker, token)
    if "\ue000" in text or "\ue001" in text:
        return None
    if "{" in text and not tokens:
        return None
    return text


def request(google: str, texts: list[str]) -> list[str | None] | None:
    """一次性批量翻译，失败返回 None"""
    query = urllib.parse.urlencode(
        [("client", "dict-chrome-ex"), ("sl", "en"), ("tl", google)]
        + [("q", text) for text in texts]
    )
    for attempt in range(2):
        try:
            conn = connection()
            conn.request("GET", f"{PATH}?{query}", headers={"User-Agent": "Mozilla/5.0"})
            response = conn.getresponse()
            body = response.read()
            if response.status != 200:
                raise RuntimeError(f"HTTP {response.status}")
            data = json.loads(body.decode("utf-8"))
            if not isinstance(data, list) or len(data) != len(texts):
                return None
            return [item if isinstance(item, str) and item.strip() else None for item in data]
        except Exception:  # noqa: BLE001 - 网络异常统一重连降级
            drop_connection()
            if attempt:
                return None
    return None


def cache_key(code: str, protected: str) -> str:
    return f"{code}\x00{protected}"


def needs_translation(text: str) -> bool:
    return bool(text.strip()) and bool(HAS_WORD.search(text))


def plan_language(catalog: dict, code: str):
    """返回 (jobs, trivial) —— jobs 需要翻译，trivial 直接复用英文"""
    jobs = []
    trivial = []
    for name, entry in catalog["strings"].items():
        localizations = entry.get("localizations", {})
        en = localizations.get("en")
        if not en:
            continue
        current = localizations.get(code)
        units = []
        if "stringUnit" in en:
            units.append(("unit", None, en["stringUnit"]["value"],
                          current.get("stringUnit", {}).get("value") if current else None))
        for group, variant in en.get("variations", {}).get("plural", {}).items():
            existing = None
            if current:
                existing = (
                    current.get("variations", {})
                    .get("plural", {})
                    .get(group, {})
                    .get("stringUnit", {})
                    .get("value")
                )
            units.append(("plural", group, variant["stringUnit"]["value"], existing))
        for kind, group, source, existing in units:
            if existing is not None and existing != source:
                continue  # 已有真正译文
            if needs_translation(source):
                jobs.append((name, kind, group, source, *protect(source)))
            else:
                trivial.append((name, kind, group, source))
    return jobs, trivial


def run_language(google: str, jobs) -> list[tuple[str, str]]:
    failures: list[tuple[str, str]] = []
    queue = [job for job in jobs if cache_key(google, job[4]) not in cache]
    offset = 0
    while offset < len(queue):
        group = []
        size = 0
        while offset < len(queue):
            text = queue[offset][4]
            encoded = len(urllib.parse.quote(text)) + 3
            if group and size + encoded > URL_BUDGET:
                break
            group.append(queue[offset])
            size += encoded
            offset += 1
        results = request(google, [job[4] for job in group])
        if results is None:
            continue
        with lock:
            for job, raw in zip(group, results):
                if raw:
                    cache[cache_key(google, job[4])] = raw
    save_cache()

    # 第二轮：批量里漏掉的单条补译，逐条重试
    missing = [job for job in jobs if cache_key(google, job[4]) not in cache]
    for job in missing:
        for attempt in range(3):
            result = request(google, [job[4]])
            if result and result[0]:
                with lock:
                    cache[cache_key(google, job[4])] = result[0]
                break
            time.sleep(0.8)
    save_cache()
    return failures


def fill(catalog: dict, langs: list[str], workers: int) -> list[tuple[str, str]]:
    plans = {}
    for code in langs:
        jobs, trivial = plan_language(catalog, code)
        plans[code] = (jobs, trivial)

    with ThreadPoolExecutor(max_workers=workers) as pool:
        futures = {
            code: pool.submit(run_language, TARGETS[code], plans[code][0]) for code in langs
        }
        for code, future in futures.items():
            future.result()
            print(f"  {code}: {len(plans[code][0])} strings fetched", flush=True)

    failures: list[tuple[str, str]] = []
    for code in langs:
        jobs, trivial = plans[code]
        for name, kind, group, source in trivial:
            loc = catalog["strings"][name].setdefault("localizations", {}).setdefault(code, {})
            if kind == "unit":
                loc["stringUnit"] = {"state": "translated", "value": source}
            else:
                loc.setdefault("variations", {}).setdefault("plural", {}).setdefault(
                    group, {}
                )["stringUnit"] = {"state": "translated", "value": source}
        for name, kind, group, source, protected, tokens in jobs:
            raw = cache.get(cache_key(TARGETS[code], protected))
            value = restore(raw, tokens) if raw else None
            if value is None:
                failures.append((code, source))
                value = source
            loc = catalog["strings"][name].setdefault("localizations", {}).setdefault(code, {})
            if kind == "unit":
                loc["stringUnit"] = {"state": "translated", "value": value}
            else:
                loc.setdefault("variations", {}).setdefault("plural", {}).setdefault(
                    group, {}
                )["stringUnit"] = {"state": "translated", "value": value}
        print(f"  {code}: applied", flush=True)
    return failures


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--langs", default="")
    parser.add_argument("--workers", type=int, default=6)
    parser.add_argument("--catalog", action="append", default=[])
    args = parser.parse_args()

    load_cache()
    langs = [item for item in args.langs.split(",") if item] or list(TARGETS)
    unknown = [code for code in langs if code not in TARGETS]
    if unknown:
        print(f"unknown language codes: {unknown}", file=sys.stderr)
        return 2
    paths = [Path(p) for p in args.catalog] or [p for p in CATALOGS if p.exists()]

    all_failures: list[tuple[str, str]] = []
    for path in paths:
        label = path.relative_to(ROOT) if path.is_relative_to(ROOT) else path
        print(f"{label}", flush=True)
        catalog = json.loads(path.read_text())
        all_failures.extend(fill(catalog, langs, args.workers))
        if args.dry_run:
            print("  dry run, nothing written", flush=True)
            continue
        path.write_text(json.dumps(catalog, ensure_ascii=False, indent=2, sort_keys=True) + "\n")

    if all_failures:
        print(f"\n{len(all_failures)} strings kept their English value:")
        for code, source in all_failures[:60]:
            print(f"  {code}: {source}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
