#!/usr/bin/env bash
# GitHub Actions 的 macOS runner 上跑单元测试（Tests/NinebotDebugTests）：
#   挑一台 iPhone 模拟器 → xcodebuild test -only-testing:NinebotDebugTests。
# 工程要先 xcodegen generate（工作流里是单独的一步）。完整日志在 unit-test.log。
# 用法：bash scripts/ci-unit-test.sh
# 退出码 = xcodebuild test 的退出码。
set -uo pipefail

# 优先 iOS 版本最高的那台 iPhone
UDID="$(python3 - <<'PY'
import json
import re
import subprocess

devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
runtimes = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "runtimes", "-j"]))
versions = {}
for runtime in runtimes["runtimes"]:
    match = re.search(r"iOS-([0-9]+(?:-[0-9]+)*)$", runtime["identifier"])
    if match and runtime.get("isAvailable"):
        versions[runtime["identifier"]] = tuple(int(part) for part in match.group(1).split("-"))

candidates = []
for identifier, group in devices["devices"].items():
    version = versions.get(identifier)
    if not version:
        continue
    for device in group:
        if device.get("isAvailable") and device["name"].startswith("iPhone"):
            candidates.append((version, device))
assert candidates, "no available iPhone simulator"

version, device = max(candidates, key=lambda candidate: candidate[0])
print(device["udid"])
PY
)"
echo "simulator: $UDID"
xcrun simctl boot "$UDID" >/dev/null 2>&1 || true
xcrun simctl bootstatus "$UDID" -b

xcodebuild -version
rm -rf UnitTestResults.xcresult unit-test.log
status=0
xcodebuild \
  -project NinebotDebug.xcodeproj \
  -scheme NinebotDebug \
  -configuration Debug \
  -destination "platform=iOS Simulator,id=$UDID" \
  -derivedDataPath build \
  -resultBundlePath UnitTestResults.xcresult \
  -parallel-testing-enabled NO \
  -only-testing:NinebotDebugTests \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  test > unit-test.log 2>&1 || status=$?

echo "--- unit-test.log (filtered) ---"
grep -E "WIFIOTA|Test Suite|Executed |error:|Testing failed|\*\* TEST|failed \(" unit-test.log | head -400 || true
exit $status
