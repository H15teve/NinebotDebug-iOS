#!/usr/bin/env bash
# 一键：建仓库 → 推送 → 手动触发 CI → 下载未签名 IPA
#
#   ./publish.sh <github_token> [repo_name] [owner]
#
# token 需要 Contents 和 Actions 的读写权限，
#            想自动建库再加 Administration: Read and write。
# 脚本不会回显 token；跑完请在 GitHub 上撤销它。
set -euo pipefail

TOKEN="${1:-${GITHUB_TOKEN:-}}"
REPO="${2:-NinebotDebug-iOS}"
OWNER="${3:-}"
API="https://api.github.com"
OUT_DIR="${OUT_DIR:-/var/minis/shared}"

if [ -z "$TOKEN" ]; then
  echo "用法: ./publish.sh <github_token> [repo_name] [owner]" >&2
  exit 2
fi
command -v unzip >/dev/null 2>&1 || apk add --no-cache unzip >/dev/null 2>&1 || true

api() {
  local method="$1" path="$2" data="${3:-}" version="${4:-2022-11-28}"
  if [ -n "$data" ]; then
    curl -sS -X "$method" -H "Authorization: Bearer $TOKEN" \
      -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: $version" \
      -d "$data" "$API$path"
  else
    curl -sS -X "$method" -H "Authorization: Bearer $TOKEN" \
      -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: $version" "$API$path"
  fi
}

json() { python3 -c 'import json,sys;d=json.load(sys.stdin);print(eval(sys.argv[1],{"d":d}))' "$1"; }

echo "→ 校验 token"
LOGIN=$(api GET /user | json 'd.get("login","")')
if [ -z "$LOGIN" ]; then
  echo "token 无效或权限不足" >&2
  api GET /user >&2
  exit 1
fi
OWNER="${OWNER:-$LOGIN}"
echo "  账号: $LOGIN  仓库: $OWNER/$REPO"

echo "→ 确保仓库存在"
api GET "/repos/$OWNER/$REPO" > /tmp/repo_check.json 2>/dev/null || true
if ! grep -q '"full_name"' /tmp/repo_check.json; then
  echo "  仓库不存在，尝试创建私有仓库"
  api POST /user/repos "{\"name\":\"$REPO\",\"private\":true,\"description\":\"NinebotDebug iOS port (SwiftUI + CoreBluetooth)\"}" > /tmp/repo_create.json 2>/dev/null || true
  sleep 2
  api GET "/repos/$OWNER/$REPO" > /tmp/repo_check.json 2>/dev/null || true
  if ! grep -q '"full_name"' /tmp/repo_check.json; then
    echo "  创建失败：$(python3 -c 'import json;d=json.load(open("/tmp/repo_create.json"));print(d.get("message"),d.get("errors"))' 2>/dev/null)" >&2
    echo "  请在网页新建空仓库 $OWNER/$REPO 后重跑" >&2
    exit 1
  fi
fi

echo "→ 推送代码"
cd "$(dirname "$0")"
git branch -M main 2>/dev/null || true
git remote remove origin 2>/dev/null || true
git remote add origin "https://x-access-token:${TOKEN}@github.com/${OWNER}/${REPO}.git"
if ! git push -q -u origin main 2>/tmp/push.err; then
  echo "  首次推送被拒，尝试强制覆盖"
  git push -q -u origin main --force 2>&1 | sed "s/${TOKEN}/***/g"
fi
git remote set-url origin "https://github.com/${OWNER}/${REPO}.git"

echo "→ 手动触发 IPA 构建"
DISPATCH=$(api POST "/repos/$OWNER/$REPO/actions/workflows/ios.yml/dispatches" '{"ref":"main"}' 2026-03-10)
RUN_ID=$(printf '%s' "$DISPATCH" | json 'd.get("workflow_run_id", "")' || true)
if [[ ! "$RUN_ID" =~ ^[0-9]+$ ]]; then
  echo "无法触发 IPA 构建，请检查令牌的 Actions 写入权限和工作流状态。" >&2
  exit 1
fi

echo "→ 等待 Actions 构建（首次约 4-8 分钟）"
for i in $(seq 1 100); do
  RUN=$(api GET "/repos/$OWNER/$REPO/actions/runs/$RUN_ID")
  STATUS=$(printf '%s' "$RUN" | json 'd.get("status", "")')
  CONCL=$(printf '%s' "$RUN" | json 'd.get("conclusion") or ""')
  printf "\r  %s %s   " "$STATUS" "$CONCL"
  if [ "$STATUS" = "completed" ]; then break; fi
  sleep 10
done
echo

if [ "${STATUS:-}" != "completed" ]; then
  echo "构建超时，去看: https://github.com/$OWNER/$REPO/actions" >&2
  exit 1
fi

if [ "${CONCL:-}" != "success" ]; then
  echo "构建失败（$CONCL）。日志: https://github.com/$OWNER/$REPO/actions/runs/$RUN_ID" >&2
  JOB=$(api GET "/repos/$OWNER/$REPO/actions/runs/$RUN_ID/jobs" | python3 -c 'import json,sys
d=json.load(sys.stdin); print(d["jobs"][0]["id"] if d.get("jobs") else "")')
  if [ -n "$JOB" ]; then
    echo "--- 失败步骤 ---" >&2
    api GET "/repos/$OWNER/$REPO/actions/jobs/$JOB" | python3 -c 'import json,sys
d=json.load(sys.stdin)
for s in d.get("steps",[]):
  print(("× " if s.get("conclusion")=="failure" else "· ")+s.get("name","")+" ["+str(s.get("conclusion"))+"]")' >&2
  fi
  exit 1
fi
echo "  构建成功: https://github.com/$OWNER/$REPO/actions/runs/$RUN_ID"

echo "→ 下载 artifact"
ART=$(api GET "/repos/$OWNER/$REPO/actions/runs/$RUN_ID/artifacts")
URL=$(printf '%s' "$ART" | python3 -c 'import json,sys
d=json.load(sys.stdin)
for a in d.get("artifacts",[]):
  if "ipa" in a["name"]:
    print(a["archive_download_url"]); break')
NAME=$(printf '%s' "$ART" | python3 -c 'import json,sys
d=json.load(sys.stdin)
for a in d.get("artifacts",[]):
  if "ipa" in a["name"]:
    print(a["name"]); break')
[ -n "$URL" ] || { echo "没有找到 ipa artifact" >&2; exit 1; }

TMP=$(mktemp -d)
curl -sSL -H "Authorization: Bearer $TOKEN" "$URL" -o "$TMP/artifact.zip"
unzip -oq "$TMP/artifact.zip" -d "$TMP/out"
IPA=$(find "$TMP/out" -name '*.ipa' | head -1)
[ -n "$IPA" ] || { echo "artifact 里没有 ipa" >&2; exit 1; }

mkdir -p "$OUT_DIR"
cp "$IPA" "$OUT_DIR/NinebotDebug-unsigned.ipa"
rm -rf "$TMP"
echo
echo "✅ 完成：$OUT_DIR/NinebotDebug-unsigned.ipa"
ls -lh "$OUT_DIR/NinebotDebug-unsigned.ipa"
