#!/usr/bin/env bash
# 把构建产物附到 GitHub Release（CI 用；Android / iOS / HAP job 共用）。
#
# 口径（2026-12-11 用户定）：GitHub 侧所有发布包都由 GitHub Actions 自己构建，
# mirror-sync 只同步代码与 Release 元数据/正文，不再从 Gitee 搬运二进制。
#
# 用法：attach-release-asset.sh <tag> <文件路径> <资产名>
#   环境：GH_TOKEN（github.token 或 PAT）与 GITHUB_REPOSITORY
# 幂等：同名资产已存在则跳过；Release 不存在时最多等 5 分钟（mirror-sync 建），
# 仍等不到就自建一条（正文只写构建来源）。
set -euo pipefail

TAG="${1:?用法: attach-release-asset.sh <tag> <file> <asset-name>}"
FILE="${2:?缺少文件路径}"
NAME="${3:?缺少资产名}"
: "${GH_TOKEN:?GH_TOKEN 未设置}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY 未设置}"
[ -f "$FILE" ] || { echo "::error::文件不存在：$FILE"; exit 1; }

API="https://api.github.com/repos/${GITHUB_REPOSITORY}"
REL_ID=""
for i in $(seq 1 30); do
  CODE="$(curl -s -o rel.json -w '%{http_code}' \
    -H "Authorization: Bearer ${GH_TOKEN}" "${API}/releases/tags/${TAG}")"
  if [ "$CODE" = "200" ]; then
    REL_ID="$(python3 -c 'import json;print(json.load(open("rel.json"))["id"])')"
    break
  fi
  echo "Release ${TAG} 尚未由 mirror-sync 建好（HTTP ${CODE}），等待 10s（${i}/30）"
  sleep 10
done
if [ -z "$REL_ID" ]; then
  echo "::warning::等待 5 分钟仍无 Release，直接创建 ${TAG}"
  curl -sf -X POST -H "Authorization: Bearer ${GH_TOKEN}" \
    -H "Content-Type: application/json" \
    -d "{\"tag_name\":\"${TAG}\",\"name\":\"${TAG}\",\"body\":\"dsh-Chat ${TAG} 发版（资产由 GitHub Actions 构建）\"}" \
    "${API}/releases" > rel-create.json
  REL_ID="$(python3 -c 'import json;print(json.load(open("rel-create.json"))["id"])')"
fi

if curl -sf -H "Authorization: Bearer ${GH_TOKEN}" \
     "${API}/releases/${REL_ID}/assets?per_page=100" > assets.json \
   && python3 -c 'import json,sys;names=[a["name"] for a in json.load(open("assets.json"))];sys.exit(0 if sys.argv[1] in names else 1)' "$NAME"; then
  echo "资产已存在，跳过：$NAME"
  exit 0
fi

CODE="$(curl -s -o up.json -w '%{http_code}' -X POST \
  -H "Authorization: Bearer ${GH_TOKEN}" \
  -H "Content-Type: application/octet-stream" \
  --data-binary @"$FILE" \
  "https://uploads.github.com/repos/${GITHUB_REPOSITORY}/releases/${REL_ID}/assets?name=${NAME}")"
head -c 400 up.json; echo
[ "$CODE" = "201" ] || { echo "::error::上传 ${NAME} 失败 HTTP ${CODE}"; exit 1; }
echo "✅ 已附到 Release ${TAG}：${NAME}"
