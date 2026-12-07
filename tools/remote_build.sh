#!/usr/bin/env bash
# 一键：建仓库 -> 推源码 -> 等 Actions 编译 -> 拉回 deb
# 用法: bash remote_build.sh <PAT>
#   PAT 需要 repo + workflow 权限（classic token 勾选 repo、workflow 即可）
set -uo pipefail

TOKEN="${1:-${GH_TOKEN:-}}"
if [ -z "$TOKEN" ]; then
  echo "用法: bash remote_build.sh <github_pat>"; exit 2
fi

OWNER=1261588712
REPO=kwreply
SRC="D:/WorkBuddyData/re/KWReply"
DIST="D:/WorkBuddyData/re/KWReply/dist"
API="https://api.github.com"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

jget() { python -c "import sys,json;d=json.load(sys.stdin);print($1)" 2>/dev/null; }

api() { curl -s -H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json" \
             -H "X-GitHub-Api-Version: 2022-11-28" "$@"; }

echo "== 1/5 校验 token"
LOGIN="$(api "$API/user" | jget "d.get('login','')")"
if [ -z "$LOGIN" ]; then echo "token 无效"; exit 3; fi
echo "   登录身份: $LOGIN"
[ "$LOGIN" != "$OWNER" ] && echo "   注意: 仓库会建在 $LOGIN 下" && OWNER="$LOGIN"

echo "== 2/5 确保仓库存在"
CODE="$(curl -s -o "$TMP/repo.json" -w '%{http_code}' \
  -H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json" \
  -X POST "$API/user/repos" \
  -d "{\"name\":\"$REPO\",\"private\":true,\"description\":\"WeChat keyword auto-reply tweak (Theos)\",\"auto_init\":false}")"
case "$CODE" in
  201) echo "   已创建 $OWNER/$REPO (private)" ;;
  422) echo "   仓库已存在，直接复用" ;;
  *)   echo "   建仓库失败 HTTP $CODE"; cat "$TMP/repo.json"; exit 4 ;;
esac

echo "== 3/5 推送源码"
cd "$SRC" || exit 5
[ -d .git ] || git init -q
git symbolic-ref HEAD refs/heads/main 2>/dev/null
git add -A
git -c user.name="YG" -c user.email="yg@local" commit -q -m "KWReply 1.1.0: 关键词自动回复 + 群管理员维度" 2>/dev/null
git remote remove origin 2>/dev/null
git remote add origin "https://x-access-token:$TOKEN@github.com/$OWNER/$REPO.git"
if ! git push -f origin HEAD:main 2>"$TMP/push.err"; then
  echo "   推送失败:"; sed 's/x-access-token:[^@]*@/***@/' "$TMP/push.err"; exit 6
fi
echo "   已推送 -> https://github.com/$OWNER/$REPO"

echo "== 4/5 等待 Actions"
RID=""
for i in $(seq 1 100); do
  sleep 9
  RUN="$(api "$API/repos/$OWNER/$REPO/actions/runs?per_page=1")"
  RID="$(printf '%s' "$RUN" | jget "(d.get('workflow_runs') or [{}])[0].get('id','')")"
  ST="$(printf '%s' "$RUN" | jget "(d.get('workflow_runs') or [{}])[0].get('status','')")"
  CC="$(printf '%s' "$RUN" | jget "(d.get('workflow_runs') or [{}])[0].get('conclusion') or ''")"
  [ -z "$RID" ] && continue
  echo "   run $RID  $ST $CC  (${i}0s)"
  if [ "$ST" = "completed" ]; then
    if [ "$CC" != "success" ]; then
      echo "== 编译失败，抓日志"
      api -L "$API/repos/$OWNER/$REPO/actions/runs/$RID/logs" -o "$TMP/logs.zip"
      python - "$TMP/logs.zip" "$TMP/logs" <<'PY'
import sys, zipfile, os
z, out = sys.argv[1], sys.argv[2]
try:
    zipfile.ZipFile(z).extractall(out)
except Exception as e:
    print("  日志解压失败:", e); raise SystemExit
for root, _, files in os.walk(out):
    for f in files:
        p = os.path.join(root, f)
        try: t = open(p, encoding='utf-8', errors='replace').read()
        except Exception: continue
        bad = [l for l in t.splitlines() if ('error:' in l or 'Error' in l) and 'apt' not in l]
        if bad:
            print("--- " + os.path.relpath(p, out))
            for l in bad[:25]: print("   " + l)
PY
      exit 7
    fi
    break
  fi
done
[ -z "$RID" ] && { echo "   等不到 run，检查 Actions 是否被禁用"; exit 8; }

echo "== 5/5 下载产物"
ART="$(api "$API/repos/$OWNER/$REPO/actions/artifacts" | jget "next((a['id'] for a in d.get('artifacts',[]) if a['name']=='kwreply-deb'), '')")"
if [ -z "$ART" ]; then echo "   找不到 artifact"; exit 9; fi
mkdir -p "$DIST"
curl -sL -H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json" \
  "$API/repos/$OWNER/$REPO/actions/artifacts/$ART/zip" -o "$TMP/deb.zip"
python - "$TMP/deb.zip" "$DIST" <<'PY'
import sys, zipfile, os
zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])
for r, _, fs in os.walk(sys.argv[2]):
    for f in fs:
        if f.endswith('.deb'):
            p = os.path.join(r, f)
            print("   %s  (%.1f KB)" % (p, os.path.getsize(p)/1024))
PY
echo "完成。"
