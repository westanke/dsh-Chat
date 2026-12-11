#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""CI 专用（.github/workflows/mirror-sync.yml）：把 Gitee 上的 Release 回填到 GitHub。

口径（2026-12-11 用户定）：**GitHub 侧所有发布包都由 GitHub Actions 自己构建并上传**
（release.yml 的 Android / iOS / HAP job 调 scripts/ci/attach-release-asset.sh），
本脚本**不搬运任何二进制资产**。它只同步 Release 元数据：

- Gitee 有、GitHub 没有的 Release → 用 tag / 名称 / 正文 / prerelease 标记建一条；
- GitHub 已有的 Release → 只更新正文（说明文字跟随 Gitee 源）。
- 资产完全交给 release.yml，避免把本机打的包同步到 GitHub（也不受 Gitee 附件配额影响）。

环境变量：
  GH_TOKEN / GITHUB_TOKEN  必需（优先 GH_TOKEN）—— GitHub token，需 contents: write
  GITHUB_REPOSITORY        必需，owner/repo（Actions runner 自动注入）
  GITEE_REPO               可选，默认 westanke/dsh-Chat
  DRY_RUN=1                只打印不写
"""
import json
import os
import sys
import urllib.parse
import urllib.request

GITEE_REPO = os.environ.get("GITEE_REPO", "westanke/dsh-Chat")

TOKEN = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN", "")
REPO = os.environ.get("GITHUB_REPOSITORY", "")
DRY_RUN = os.environ.get("DRY_RUN") == "1"

if not TOKEN or not REPO:
    sys.exit("需要 GITHUB_TOKEN 与 GITHUB_REPOSITORY")


def http(method, url, body=None):
    req = urllib.request.Request(url, method=method)
    req.add_header("Authorization", "token " + TOKEN)
    req.add_header("Accept", "application/vnd.github+json")
    req.add_header("User-Agent", "dsh-mirror-sync")
    data = None
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        req.add_header("Content-Type", "application/json")
    if data is not None:
        req.data = data
    with urllib.request.urlopen(req, timeout=120) as resp:
        raw = resp.read()
    return json.loads(raw.decode("utf-8")) if raw else {}


def gitee_releases():
    out, page = [], 1
    while True:
        url = ("https://gitee.com/api/v5/repos/%s/releases?per_page=100&page=%d"
               % (GITEE_REPO, page))
        with urllib.request.urlopen(url, timeout=60) as resp:
            batch = json.loads(resp.read().decode("utf-8"))
        if not batch:
            break
        out.extend(batch)
        page += 1
    return out


def gh_release_by_tag(tag):
    url = "https://api.github.com/repos/%s/releases/tags/%s" % (
        REPO, urllib.parse.quote(tag, safe=""))
    try:
        return http("GET", url)
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return None
        raise


def main():
    failures = 0
    releases = gitee_releases()
    print("Gitee 共 %d 个 Release（源 %s）" % (len(releases), GITEE_REPO))

    for rel in releases:
        tag = rel["tag_name"]
        name = rel.get("name") or tag
        body = rel.get("body") or ""
        prerelease = bool(rel.get("prerelease"))
        try:
            gh = gh_release_by_tag(tag)
            if gh is None:
                print("＋ 创建 Release %s（资产留给 release.yml）" % tag)
                if not DRY_RUN:
                    gh = http("POST",
                              "https://api.github.com/repos/%s/releases" % REPO,
                              {"tag_name": tag, "name": name, "body": body,
                               "draft": False, "prerelease": prerelease})
                else:
                    gh = {"id": 0, "body": ""}
            else:
                print("＝ Release %s 已存在（id=%s）" % (tag, gh["id"]))
                if not DRY_RUN and (gh.get("body") or "") != body:
                    http("PATCH",
                         "https://api.github.com/repos/%s/releases/%s" % (REPO, gh["id"]),
                         {"body": body})
                    print("    ✎ 已同步正文")
        except Exception as e:  # 单个失败不拖垮其余
            failures += 1
            print("::error::%s 同步失败：%r" % (tag, e))
            continue

    if failures:
        sys.exit("有 %d 个 Release 同步失败" % failures)
    print("✅ Release 元数据同步完成（DRY_RUN=%s；资产由 release.yml 构建）" % DRY_RUN)


if __name__ == "__main__":
    main()
