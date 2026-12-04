#!/bin/bash
# LeogotoPlay 自动化冒烟测试：
#   1) Core 单元测试（Swift Package）
#   2) iOS / macOS 本地化静态检查
#   3) iOS 模拟器：5 语言 × 3 主页面 截图
#   4) macOS：5 语言 × 3 主页面 截图
# 截图默认输出到 build/test-artifacts/，不写入 docs/。
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="${SMOKE_OUT:-$ROOT/build/test-artifacts/smoke-$STAMP}"
IOS_DERIVED="${IOS_DERIVED:-/tmp/lgp_ios}"
MAC_DERIVED="${MAC_DERIVED:-/tmp/lgp_mac}"
UDID="${IOS_UDID:-A2AFCEB1-8F8D-48A7-84F1-BE944D9FFDC8}"
LANGUAGES=(en zh de fr es)
IOS_TABS=(list cut mine)
MAC_SECTIONS=(library cut mine)

mkdir -p "$OUT"
FAILURES=0
CORE_OK=0
LOCALIZATION_OK=0
PASS_IOS=0
PASS_MAC=0
IOS_COUNT=$(( ${#LANGUAGES[@]} * ${#IOS_TABS[@]} ))
MAC_COUNT=$(( ${#LANGUAGES[@]} * ${#MAC_SECTIONS[@]} ))

pass() { printf '  ✓ %s\n' "$1"; }
fail() { printf '  ✗ %s\n' "$1"; FAILURES=$((FAILURES + 1)); }

validate_shot() {
  local path="$1" min_width="${2:-200}" min_height="${3:-200}"
  [ -s "$path" ] || { fail "截图缺失：$path"; return 1; }
  local dims width height
  dims="$(sips -g pixelWidth -g pixelHeight "$path" 2>/dev/null | awk '/pixelWidth/{w=$2}/pixelHeight/{h=$2}END{print w" "h}')"
  width="$(echo "$dims" | awk '{print $1}')"
  height="$(echo "$dims" | awk '{print $2}')"
  if [ "${width:-0}" -lt "$min_width" ] || [ "${height:-0}" -lt "$min_height" ]; then
    fail "截图尺寸异常：$path (${width}x${height})"
    return 1
  fi
  return 0
}

echo "== 1/4 Core 单元测试 =="
if (cd "$ROOT/packages/LeogotoPlayCore" && swift test 2>&1 | tee "$OUT/core-tests.log" | tail -6); then
  CORE_OK=1
  pass "Core 单元测试"
else
  fail "Core 单元测试"
fi

echo "== 2/4 本地化静态检查 =="
if python3 "$ROOT/scripts/test_localization.py" 2>&1 | tee "$OUT/localization.log"; then
  LOCALIZATION_OK=1
  pass "本地化：iOS + macOS / en,zh,de,fr,es"
else
  fail "本地化静态检查"
fi

echo "== 3/4 iOS 冒烟：${IOS_COUNT} 个页面 =="
if [ "${SMOKE_SKIP_BUILD:-0}" != "1" ]; then
  (cd "$ROOT" && python3 scripts/generate_xcodeproj.py) >"$OUT/generate.log" 2>&1 || fail "生成 Xcode 工程"
  xcodebuild -workspace "$ROOT/LeogotoPlay.xcworkspace" -scheme LeogotoPlay-iOS \
    -destination 'platform=iOS Simulator,name=iPhone 15 Pro Max' -configuration Debug \
    build CODE_SIGNING_ALLOWED=NO -derivedDataPath "$IOS_DERIVED" >"$OUT/build-ios.log" 2>&1 \
    || fail "iOS 构建"
fi
IOS_APP="$IOS_DERIVED/Build/Products/Debug-iphonesimulator/LeogotoPlay.app"
if [ -d "$IOS_APP" ]; then
  xcrun simctl bootstatus "$UDID" -b >"$OUT/simulator-boot.log" 2>&1 || true
  xcrun simctl install "$UDID" "$IOS_APP" >"$OUT/install-ios.log" 2>&1 || fail "iOS 安装"
  for lang in "${LANGUAGES[@]}"; do
    for tab in "${IOS_TABS[@]}"; do
      test_root="/tmp/leogoto-smoke-ios-$lang-$tab"
      rm -rf "$test_root"
      xcrun simctl terminate "$UDID" com.leogotocool.app >/dev/null 2>&1 || true
      if ! SIMCTL_CHILD_LEOGOTO_TEST_LIBRARY_ROOT="$test_root" \
        xcrun simctl launch "$UDID" com.leogotocool.app -startTab "$tab" -app.language "$lang" \
        >"$OUT/launch-ios-$lang-$tab.log" 2>&1; then
        fail "iOS 启动失败：$lang/$tab"; continue
      fi
      sleep 2
      shot="$OUT/ios-$lang-$tab.png"
      xcrun simctl io "$UDID" screenshot "$shot" >/dev/null 2>&1 || true
      if validate_shot "$shot" 300 600; then
        PASS_IOS=$((PASS_IOS + 1))
      fi
    done
  done
else
  fail "找不到 iOS App"
fi

echo "== 4/4 macOS 冒烟：${MAC_COUNT} 个页面 =="
if [ "${SMOKE_SKIP_BUILD:-0}" != "1" ]; then
  xcodebuild -workspace "$ROOT/LeogotoPlay.xcworkspace" -scheme LeogotoPlay-macOS \
    -destination 'platform=macOS' -configuration Debug \
    build CODE_SIGNING_ALLOWED=NO -derivedDataPath "$MAC_DERIVED" >"$OUT/build-mac.log" 2>&1 \
    || fail "macOS 构建"
fi
MAC_APP="$MAC_DERIVED/Build/Products/Debug/LeogotoPlay.app/Contents/MacOS/LeogotoPlay"
WID_HELPER="$OUT/window-id"
if [ "${SMOKE_SKIP_MAC:-0}" = "1" ]; then
  echo "  跳过 macOS（SMOKE_SKIP_MAC=1）"
elif [ -x "$MAC_APP" ]; then
  cat >"$OUT/window-id.swift" <<'SWIFT'
import Foundation
import CoreGraphics
let pid = Int(CommandLine.arguments[1])!
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String:Any]] ?? []
var best = 0, area = 0
for w in list {
    guard (w[kCGWindowOwnerPID as String] as? Int) == pid,
          (w[kCGWindowLayer as String] as? Int) == 0 else { continue }
    let b = w[kCGWindowBounds as String] as? [String:Any] ?? [:]
    let width = b["Width"] as? Double ?? 0, height = b["Height"] as? Double ?? 0
    if Int(width * height) > area { area = Int(width * height); best = w[kCGWindowNumber as String] as? Int ?? 0 }
}
print(best)
SWIFT
  swiftc -O "$OUT/window-id.swift" -o "$WID_HELPER" >"$OUT/compile-window-id.log" 2>&1 || fail "编译 macOS 窗口定位工具"
  for lang in "${LANGUAGES[@]}"; do
    for section in "${MAC_SECTIONS[@]}"; do
      test_root="/tmp/leogoto-smoke-mac-$lang-$section"
      rm -rf "$test_root"
      LEOGOTO_TEST_LIBRARY_ROOT="$test_root" "$MAC_APP" -startSection "$section" -app.language "$lang" \
        >"$OUT/launch-mac-$lang-$section.log" 2>&1 &
      pid=$!
      wid=0
      for _ in $(seq 1 20); do
        sleep 0.5
        [ -x "$WID_HELPER" ] && wid="$("$WID_HELPER" "$pid" 2>/dev/null || echo 0)"
        [ "$wid" != "0" ] && break
      done
      if [ "$wid" = "0" ]; then
        fail "macOS 无窗口：$lang/$section"
      else
        shot="$OUT/mac-$lang-$section.png"
        screencapture -x -l "$wid" "$shot" >/dev/null 2>&1 || true
        if validate_shot "$shot" 600 300; then
          PASS_MAC=$((PASS_MAC + 1))
        fi
      fi
      kill -9 "$pid" >/dev/null 2>&1 || true
      wait "$pid" 2>/dev/null || true
      sleep 0.5
    done
  done
else
  fail "找不到 macOS App"
fi

cat >"$OUT/report.md" <<REPORT
# LeogotoPlay 自动化冒烟测试

- 时间：$(date '+%Y-%m-%d %H:%M:%S')
- Core 单元测试：$(grep -oE "Executed [0-9]+ tests" "$OUT/core-tests.log" 2>/dev/null | tail -1 | grep -oE "[0-9]+" || echo 0) 条（$([ "$CORE_OK" -eq 1 ] && echo 通过 || echo 失败)）
- 本地化检查：$([ "$LOCALIZATION_OK" -eq 1 ] && echo 通过 || echo 失败)（iOS 364 + macOS 426 个词条 × en/zh/de/fr/es）
- iOS 页面截图：$PASS_IOS / $IOS_COUNT
- macOS 页面截图：$PASS_MAC / $MAC_COUNT
- 失败项：$FAILURES
- 日志与截图：$OUT
REPORT

echo
echo "== 结果 =="
cat "$OUT/report.md"
if [ "$FAILURES" -ne 0 ] || [ "$PASS_IOS" -ne "$IOS_COUNT" ] || { [ "${SMOKE_SKIP_MAC:-0}" != "1" ] && [ "$PASS_MAC" -ne "$MAC_COUNT" ]; }; then
  echo "退出码 1"
  exit 1
fi
echo "退出码 0"
