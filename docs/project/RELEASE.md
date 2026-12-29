# 发版流程 — dsh-Chat（三端：Android / iOS / 鸿蒙）

> 回答：版本号怎么定、包怎么出、怎么发、发完回读什么。
> 工程宪法在 [`AGENTS.md`](../../AGENTS.md) §10（推送纪律）与 §6（命令口径）。
> 本文件是**操作手册**；踩坑细节看 `AGENTS.md` §11 的坑位索引。
>
> **铁律**（`AGENTS.md` §10）：未经用户明确同意，不 push / release / tag / 上传产物。
> 本地 commit、构建、测试、写文档可以直接做。

---

## 0. 三端现状一览

| 平台 | 产物 | 怎么出 | 能不能上架 | 当前状态 |
|---|---|---|---|---|
| Android | `.apk` | `flutter build apk --release --target-platform android-arm64` | 能（APK 直传 Gitee Release） | **已发版**（v3.4.0，2026-12-29），已装机验证（vivo V2080A） |
| 鸿蒙 | `.app`（上架，主流程）/ `.hap`（真机直装，备用） | `scripts/harmony-release.sh`（skill + hvigor assembleApp）/ `scripts/sign-hap.sh` | 本机可出**发布证书签名的 .app** 并上传 AGC | **已真机验证**（HUAWEI Mate X6 / API 26，debug 签名安装；AGC 上架暂停，见 §5） |
| iOS | `.ipa` | 本机 Linux **打不了** → GitHub Actions macOS（`release.yml` 已改用 Flutter-OH）打未签名 IPA | 需 Apple 开发者证书 | **2026-11-25 已在 `macos-15` runner 实跑成功**（未签名 IPA 12,128,741 字节，run 45613676673）；未真机；iOS 原生桥已补齐通知/TTS/分享/选图/打开文件，安装走 App Store |

三端**共用一份 Dart 代码**（`app/lib/`）。平台差异全在两处：

- `app/ohos/entry/src/main/ets/` —— 鸿蒙宿主工程 + 三个自研 MethodChannel 插件；
- `app/android/`、`app/ios/` —— 各自的平台壳。

---

## 1. 工具链（出包前必须先 source）

```sh
source /media/wangke/OFFICE/workspace/tools/env.sh
```

`env.sh` 是**唯一入口**，它设了：

| 变量 | 值 | 为什么 |
|---|---|---|
| `FLUTTER_ROOT` | `tools/flutter-oh` | **Flutter-OH `3.50.0+ohos-1.4.3`**。三端必须统一用它——上游 Flutter 的 `TargetPlatform` 没有 `ohos` 常量，编不过 ohos fork 的 material_ui（`AGENTS.md` §11 `上游 Flutter 编不过 ohos fork`） |
| `JAVA_HOME` | `tools/jdk17` | Android 构建 |
| `ANDROID_HOME` | `tools/sdk` | Android SDK；adb 在 `tools/sdk/platform-tools/adb` |
| `GRADLE_USER_HOME` | `tools/gradle-home` | gradle 缓存（走腾讯 wrapper 镜像） |
| `DEVECO_SDK_HOME` / `HOS_SDK_HOME` | `tools/ohos-sdk/sdk` | HarmonyOS SDK **API 26**（26.0.0.105）。API 18 编不过 |
| `HDC_HOME` / `DEVECO_HOME` / `DEVECO_NODE_HOME` | `tools/ohos-sdk/…` | hdc / ohpm / hvigorw / node |
| `PUB_HOSTED_URL` / `FLUTTER_STORAGE_BASE_URL` | flutter-io.cn | 国内镜像 |

> CI 的 Android / iOS job 不装完整 HarmonyOS SDK：`scripts/ci/setup-flutter-oh.sh`
> 在 `HOS_SDK_HOME` / `DEVECO_SDK_HOME` 都未设置时，会在 Flutter-OH 根目录建
> `.hos-sdk-stub/{hmscore,openharmony}` 空骨架，仅满足 Flutter-OH 写
> `ohos/local.properties` 时的 SDK 探测；真正构建 HAP 的 self-hosted job
> 必须提供完整 SDK，脚本不会覆盖已有的 `HOS_SDK_HOME` / `DEVECO_SDK_HOME`。

> ⚠️ 不 source 就构建会用系统 `/usr/lib/android-sdk`，报
> `LicenceNotAcceptedException: Failed to install the following Android SDK packages ... ndk;28.2.13676358`。

---

## 2. 本机自测（不涉及任何远端动作，可随时做）

```sh
source /media/wangke/OFFICE/workspace/tools/env.sh
cd app

flutter pub get                                  # 依赖变更后必跑
flutter analyze                                  # 提交前必绿
flutter test                                     # 全量 flutter test

# Android 调试包（装机验证用）
flutter build apk --debug
# 产物：app/build/app/outputs/flutter-apk/app-debug.apk

# 鸿蒙调试包（本机无签名，必须 --no-codesign）
flutter build hap --debug --no-codesign
# 产物：app/build/ohos/hap/entry-default-unsigned.hap
```

真机装机：

```sh
# Android
tools/sdk/platform-tools/adb install -r app/build/app/outputs/flutter-apk/app-debug.apk
# vivo 会弹风险拦截页：勾「已了解应用的风险检测结果」再点继续安装

# 鸿蒙（需要先 hdc 连接设备）
hdc list targets
hdc install app/build/ohos/hap/entry-default-unsigned.hap
```

---

## 2.5 版本号怎么升（semver，2026-12-13 用户口径）

口径与桥仓 `dsh-remote-bridge/docs/project/RELEASE.md` §0 一致，识别 **major / minor** 两个就够：

| 段 | 什么时候升 | 客户端的具体判据 |
|---|---|---|
| **major** | 不兼容变更 | 打断对旧客户端的兼容：协议主版本（`hello.protocol`）跳号、`Accept-Language`/`X-DSH-Client` 等对外契约改语义、本地存储（`flutter_shared_preferences` 的键、缓存布局）需要无法自动迁移的改动、分享/深链格式不兼容 |
| **minor** | 向后兼容的新能力 | 新页面/新交互/新设置项、消费桥的新能力位（如 `media-blocks-v1`、`translation-v1`）、新增协议字段的读取 |
| **patch** | 修 bug、文案、内部重构 | 崩溃/错位/卡顿修复、性能优化、文档与注释、依赖小版本跟进 |

- 版本号**唯一真源**是 `app/pubspec.yaml` 的 `version: <name>+<code>`；每次发版必须同步
  `app/ohos/AppScope/app.json5` 的 `versionName` / `versionCode`（`scripts/harmony-release.sh` 把一致性当闸门），
  且 `versionCode` **必须比上一个 Release 大**（应用市场拒收同号/降号）。
- 客户端目前不分叉自己的版本线（Android / iOS / 鸿蒙同一个 `versionName`），三端一起发同一号。
- 判定拿不准时按「对旧客户端有没有破坏」降级判断：不破坏 → minor/patch；破坏 → major。

## 3. 发版：四阶段

v1.0.17 以来实测定稿，照做不出错。阶段 A/B 由 `scripts/release.sh` 承担，
阶段 C/D 需要 GitHub Actions + API。

### 阶段 A · 本机构包 + 回填文档（不推送）

```sh
cd /media/wangke/OFFICE/workspace/dsh-Chat
source /media/wangke/OFFICE/workspace/tools/env.sh

# 1) 先 bump 版本：app/pubspec.yaml 的 version: <name>+<code>
#    versionName <ver> / versionCode <code>（比上一个 Release 大）
#    versionCode 必须比上一个 Release 大，否则应用市场拒收

# 2) 跑发版脚本（阶段 A）
bash scripts/release.sh
```

阶段 A 做的事：

1. **门禁**：`scripts/ci/docs-check.sh` → `flutter analyze` → `flutter test`；
2. **Android 打包**：`flutter build apk --release --target-platform android-arm64`
   （只 arm64 单 ABI：三 ABI 全打约 74 MB，只打 arm64 约 26.5 MB）；
3. **鸿蒙打包**：`flutter build hap --release --no-codesign`
   （AOT 产物约 34 MB；默认 unsigned 用于本机验证。要出本地签名包用
   `HAP_SIGN=1 bash scripts/release.sh`，口令走环境变量，见下）；
4. **回填**：`scripts/backfill-release.py` 把版本号、字节数、SHA-256 写进
   `README.md` 的「当前状态」与「下载安装」两处，并写 `artifacts/SHA256SUMS.txt`；
5. 自检 README 徽章版本唯一性。

脚本的环境开关：

| 变量 | 作用 |
|---|---|
| `DRY_RUN=1` | 只打印计划，不动文件 |
| `SKIP_CHECK=1` | 跳过门禁（已在别处跑过） |
| `BUILD_APP=0` | 不构建鸿蒙 `.app`（只发 Android 时） |
| `BUILD_HAP=0` | 不构建鸿蒙 HAP（备用产物；只发 Android 时） |
| `HAP_SIGN=1` | 构建后用 `scripts/sign-hap.sh` 签 HAP；默认只出 unsigned |
| `HAP_KEYSTORE_PWD` / `HAP_KEY_PWD` | 签名口令（`HAP_SIGN=1` 时必填；`HAP_KEY_PWD` 默认同 store） |
| `HAP_KEY_ALIAS` | 默认 `dsh-chat-harmony` |
| `FLUTTER=…` | 覆盖 SDK 路径（默认 `tools/flutter-oh/bin/flutter`） |

签名 HAP（不经过完整发版脚本，单独签也可）：

```sh
# 先把 harmony/signing/README.txt 里的 store/key 口令读进环境变量（不要写进命令历史/仓库）
export HAP_KEYSTORE_PWD=...
export HAP_KEY_PWD=...
bash scripts/sign-hap.sh \
  app/build/ohos/hap/entry-default-unsigned.hap \
  artifacts/dsh-Chat-v<ver>-harmony.hap
# 脚本内部用 verify-app 验签；默认 release 材料（发布证书 + 发布 p7b）
```

阶段 A 结束后**人工**做：

```sh
git add -A && git commit -m "release: v<ver>+<code> 产物与文档"
```

> 为什么要先提交：tag 必须指向「文档与产物一致」的提交，否则 tag 里是旧文档，
> 变成「文档描述一个不存在的状态」。阶段 B 会校验 tag 内的
> `artifacts/SHA256SUMS.txt` 与本地一致，不一致直接中止。

### 阶段 B · 双站 Release（**须用户明确同意**）

```sh
bash scripts/release.sh --publish
```

依次做：

1. 前置检查：工作区必须干净、`artifacts/` 产物存在、README 里的 SHA 与产物一致；
2. 打 annotated tag（tag=v<versionName>），校验 tag 内 `SHA256SUMS.txt` 与本地 `cmp` 一致；
3. `PUSH_TAGS=1 bash scripts/push-all.sh` —— 推 Gitee 主站 + AtomGit 备站
   （分支先推、tag 再**逐个**推，不用 `git push --tags`）；
4. 建 **Gitee Release**（API v5）：`access_token` 必须挂 query 不进 JSON body
   （挂 body 会报 40001）；附件上传 APK + HAP + SHA256SUMS.txt；
5. 建 **AtomGit Release**（API v5）：推 tag 后 AtomGit 的
   `.gitcode/workflows/release-android.yml` 会自动构建 APK 并建 Release/传附件；
   本机脚本也会兜底建 Release（不存在时）并用「tag 维度 `upload_url` + `PUT`」补传
   APK / SHA256SUMS /（可选）HAP（见 §3.5）。两条路都幂等：附件同名就跳过。
   旧文档写的「该站不支持附件」已于 2026-11-28 实测纠正。
   该接口按创建时间**升序**返回，要在整个 `per_page=100` 里找本 tag，不能取首项；
6. **回读**：Gitee 的 APK / HAP 下载链接 HTTP 200、下载回来的字节 SHA 与本地一致、
   两站 tag 都在；AtomGit 附件是**尽力而为**（CI 排队或令牌没配时可能暂缺），
   缺了只提示不算失败，以 Gitee 为准。

   ⚠️ **Gitee 仓库附件总配额 1 GB**（2026-12-04 v1.0.48 实测撞满）：配额满了之后
   `attach_files` 回 **HTTP 400 + `{"message":"验证失败：文件大小已超出仓库附件配额：1 GB"}`**，
   而老脚本把响应 `>/dev/null` 丢掉、照样打 ✅，直到第 6 步回读才发现下载 404。
   脚本已改成读响应码、非 201 立刻 `❌` 并报出 message。
   腾空间的办法：删掉最老几个版本的 Release（正文先备份），**用同样的 tag / name / body
   重建只留正文的 Release** —— tag 与说明都还在，只是那几个旧版本的二进制不再提供下载。
   `curl -X DELETE …/releases/<id>` 是 204；重建要带 `target_commitish`（不带会 400
   `target_commitish is missing`）。

### 阶段 C · iOS IPA（两段式，本机打不了）

1. 触发镜像立即同步（别等 3 小时 cron）：

   ```sh
   curl -X POST https://api.github.com/repos/westanke/dsh-Chat/actions/workflows/mirror-sync.yml/dispatches \
     -d '{"ref":"main"}' -H "Authorization: Bearer <github token>"
   ```

2. 等 main 就位（约 45 秒；GitHub main HEAD == 本地 HEAD 才继续），
   tag 随 mirror 上传后 `release.yml`（`on: push tags v*`）自动跑：
   ubuntu 用 `scripts/ci/setup-flutter-oh.sh` 装 Flutter-OH 后打 APK；
   macos-15（arm64）用同一脚本打未签名 iOS IPA；
   HAP 是可选 job：仓库变量 `BUILD_HAP=true` 且接好 `[self-hosted, linux, harmonyos]` runner 才跑。
   **2026-12-11 用户口径：GitHub 侧所有包都由 Actions 自己构建，本机不上传任何包。**
   三个 job 构建完都调 `scripts/ci/attach-release-asset.sh` 把产物附到 GitHub Release
   （脚本会等 mirror-sync 建 Release，最多 5 分钟，等不到就自建；已存在同名资产则跳过）。
3. **iOS IPA 只保留在 GitHub Release**（用户 2026-12-11 定）：ios job 构建完自动附到
   GitHub Release，**不再同步到 Gitee / AtomGit**；`scripts/sync-gitee-release.sh` 降为
   历史工具，只在明确要求临时同步时才用（它会删 Gitee Release 旧附件，慎用）。

### 阶段 D · GitHub Release + CI 绿检查

**Release 对象由 `mirror-sync.yml` 同步，包由 `release.yml` 的 Actions 自己打**：

- `mirror-sync.yml` 的 `releases` job 在 `mirror` job 之后 `checkout ref: main`，
  跑 `scripts/ci/sync-releases.py` —— 拉 Gitee Release 列表，只同步 **tag / 名称 / 正文 /
  prerelease 标记**（GitHub 缺 Release 就建、正文有差异就更新）；**不搬运任何二进制资产**
  （2026-12-11 起）。源码包由 GitHub 同 tag 自动生成。
- 发布包（APK / IPA / HAP）一律由 `release.yml` 的三个 job 构建后经
  `scripts/ci/attach-release-asset.sh` 上传，本机不再往 GitHub 传包。
- 想立刻补一次 Release 元数据：`POST /actions/workflows/mirror-sync.yml/dispatches -d '{"ref":"main"}'`
  （阶段 C 第 1 步已经会触发，正常情况下无需额外动作）；或本机直接跑同一脚本：

  ```sh
  GH_TOKEN=<~/.git-credentials 里的 github token> \
  GITHUB_REPOSITORY=westanke/dsh-Chat python3 scripts/ci/sync-releases.py
  # 加 DRY_RUN=1 只打印不写
  ```

- 历史提示：GitHub Release 资产的扩展名白名单不收 `.app`（`uploads.github.com` 回 422）。
  新口径下 `.app` 只留在 AGC/本机，不再上传 GitHub，这条只影响旧的已同步资产。

最后查 Actions 全绿（`ci.yml` 三道闸门 + `release.yml` 的 Android / iOS job；
HAP job 若启用也要绿）。

---

## 3.5 AtomGit Actions 自动构建（可选，2026-11-28 接入）

`.gitcode/workflows/release-android.yml` 让 **AtomGit 备站自己出 APK**，本机只当兜底。

- **触发**：`push.tags: ["v*"]`（发版推 tag 即自动跑）或 Actions 页 `workflow_dispatch`（可传 tag）；
- **演练**：tag 名以 `-ci` 结尾 → `TESTONLY=1`，只构建、不建 Release
  （例：`v<ver>-ci` 是演练 tag，验完可删）；
- **产物**：`artifacts/dsh-Chat-<tag>.apk` + `SHA256SUMS.txt`，同时进 Actions artifact 与 Release 附件；
- **前提**：项目设置 → 基础设置 →「Actions 权限控制」已开启；代码化流水线需 AtomGit
  **内测名额**（名额有限，找客服申请）；要让它建 Release/传附件，再在
  「项目设置 → Action 密钥与变量」配 `ATOMGIT_TOKEN`（仓库读写令牌）；
- **环境**：托管 runner 用 `[ubuntu-latest, x64, medium]`（4c16G），预装 Java 17 / Node 20 / Python 3，
  **没有 Android SDK**——工作流从腾讯云镜像铺 platform-tools / platforms;android-36 /
  build-tools;36.0.0 / cmdline-tools；纯 Dart+Java 工程不依赖 NDK，所以**不装 NDK**（省约 700MB）；
- **Flutter**：走 `scripts/ci/setup-flutter-oh.sh`（从 AtomGit 的 `oh-flutter/flutter_flutter` clone，
  国内可达），并同时写 `GITHUB_ENV|ATOMGIT_ENV` 与 `GITHUB_PATH|ATOMGIT_PATH`；
- **失败不影响发版**：本机 `release.sh` 仍是权威出口（Gitee 必传、AtomGit 兜底），
  AtomGit 流水线只当「备站自己出包」的加速项；某次没跑成就照旧看 Gitee 的包；
- **排查**：平台没有公开的运行查询 API（`actions/runs` / `pipelines` / `check-runs` 全 404），
  只能看网页 Actions 页；工作流最后一步会往 Issue #1 发一条收尾评论（`if: always()`、
  任何失败都 `exit 0`，不阻塞构建），没有评论通常意味着 Job 没启动（入口/内测/权限没开）。

---

## 4. 凭据与远端口径

| 站 | 用途 | 凭据位置 |
|---|---|---|
| Gitee | **主站**，Release 产物落这里 | `~/.config/dsh-git/tokens.conf` 的 `gitee.com` 行 |
| AtomGit | **备站**：CI 自动构建 APK 并建 Release/传附件；本机脚本兜底（幂等，见 §3.5） | 同上的 `atomgit.com` 行 |
| GitHub | **镜像从站**：`mirror-sync.yml` 每 3 小时镜像 refs（`push --mirror`）**并回填 Release 元数据/正文**（`scripts/ci/sync-releases.py`，不搬二进制）；APK/IPA/HAP 全部由 `release.yml` 的 Actions 自己构建并附到 Release | `~/.git-credentials` 里的 token（`tokens.conf` 的 github 行已 401 失效，勿用） |

- 本机到 `github.com:443` 长期被阻断，`api.github.com` 可达；
- `tokens.conf` 可能读不到（构建期 `HOME` 常被覆盖到 `tools/dsh-home`），
  `scripts/release.sh` 已做 `/home/wangke` 绝对路径兜底；
- 三远端走 **SSH**（`~/.ssh/id_ed25519_{gitee,atomgit,github}`），本机没有 PAT，
  不要改成 HTTPS。

---

## 5. 鸿蒙发版与上架（主流程：hmos-connect-api-cli-skill）

**主流程**：`scripts/harmony-release.sh` —— 用 skill `hmos-connect-api-cli-skill` v1.1.4
（`provision encrypt-pwd` + `upload file` + `publish submit`）+ hvigor `assembleApp`
出**发布证书签名的 `.app`**（上架包）。旧流程（`scripts/sign-hap.sh` 本地签 HAP）
降为**备用**，仅用于真机直装验证。

```sh
bash scripts/harmony-release.sh --build            # 只打包出 .app
bash scripts/harmony-release.sh --upload           # 打包 + 上传 AGC（不提交审核）
bash scripts/harmony-release.sh --upload --submit   # 打包 + 上传 + 提交审核
```

`scripts/release.sh` 阶段 A 会自动调 `--build`，产出 `artifacts/dsh-Chat-v<ver>-harmony.app`，
并把 `.app` 一起写进 README 下载表、`artifacts/SHA256SUMS.txt` 与两站 Release 附件。

主流程要点（每一步都有脚本内的断言兜底）：

1. **版本一致**：`app/pubspec.yaml` 的 `version` 与 `app/ohos/AppScope/app.json5` 的
   `versionCode`/`versionName` 必须一致，否则 AGC 会拒收同版本号；脚本不匹配直接退出。
2. **签名材料**：只用 `harmony/signing/` 里的 `.p12` + **发布**证书 `.cer` + 发布 Profile
   `.p7b`（脚本会检查 p7b 明文里的 `"type": "release"`）。材料**绝不入库**。
3. **material 目录**：`harmony/signing/material` 必须存在（hvigor 用它解密密钥），
   脚本自动链到 `$DEVECO_HOME/hvigor/hvigor-ohos-plugin/res/material`；缺它会报
   `00308018 ENOENT ... /harmony/signing/material`。
4. **口令必须加密**：`build-profile.json5` 里写明文口令 → hvigor 报
   `00303116 ... storePassword or keyPassword ... less than 32`。脚本用 skill 的
   `provision encrypt-pwd --pwd <口令> --config-dir ~/.ohos/config` 拿 hex 口令，
   **明文不落盘**，且只在构建期间临时注入 `build-profile.json5`，构建后立刻还原
   （仓库里的 `build-profile.json5` 始终保持 `signingConfigs: []`）。
5. **构建**：`flutter build app --release`（内部即 hvigor `assembleApp -p buildMode=release`，
   注意 `buildMode` 必须**驼峰**），失败则退回 `$OHPM install` + `$HVIGORW assembleApp
   --mode project -p product=default -p buildMode=release --no-daemon`。
6. **校验**：解包 `.app`（内层是 `.hap`，`module.json` 在 hap 里）断言 `app.buildMode == "release"`
   且 `app.debug == false`。
7. **上传**：分两条通道，由脚本按应用是否在架自动选：
   - **未上架**（`app-info.releaseState != 4`）：正式通道
     `upload file -a <appId> -f <file>.app -r 1`（要求 `bound == true`）
     → `publish compile-status` → `publish submit`。
   - **已在架**（`releaseState == 4`）：正式通道会被 AGC 拒（`204144743 app state can not be
     modified!`），脚本自动改走**测试分发（公开测试）**通道：
     `upload file -r 6`（只传 OBS）→ `test version-create --test-type 4`
     → `test pkg-add` → `test version-update`（绑包 + 时间窗 + 配额 + 实名信息）
     → `test version-submit`（提交审核需用户明确同意）。
     公开测试必填的实名信息（`HARMONY_REG_ID_TYPE` / `HARMONY_REG_ID_NUMBER`）从环境变量传入，
     **不落仓库**。

技能 CLI 必须在**工作区根** `/media/wangke/OFFICE/workspace` 下运行才有凭证
（`.env` 与 `agc-sa-dev-120040937.json` 都在那里；在仓库目录里跑会报「Missing AGC credentials」）。

公开测试提交成功的必要条件（少一个都会被 AGC 表单校验挡下，错误码 204144692）：

| AGC 报错 | 缺什么 | 放哪个字段 |
|---|---|---|
| `appInfo is null or package list is empty` | 包没绑到版本 | `version-update` 的 `pkgId`（来自 `test pkg-add` 返回的 `pkgVersion[0].pkgId`） |
| `open test time not exist!` | 测试时间窗 | `openTestInfo.startTime` / `endTime`（毫秒；跨度 ≤30 天） |
| `publicTestInstallLimit is necessary for public test` | 安装配额 | `openTestInfo.testTaskInfo.publicTestInstallLimit` |
| `registeredIdType and registeredIdNumber can not be null` | 实名信息 | `appInfo.registeredIdType` / `appInfo.registeredIdNumber`（**与 `publicTestInstallLimit` 一起给才过**） |
| `displayArea is necessary for invite test` | 分组可见范围 | `openTestInfo.testTaskInfo.displayArea`（公开测试填 `"1"`） |

即：`version-update` 的 body 至少要同时给 `versionId`、`pkgId`、
`appInfo.{registeredIdType,registeredIdNumber}` 与
`openTestInfo.{startTime,endTime,testTaskInfo.publicTestInstallLimit}`，
否则会依次撞上上面这些报错。

**提审备注（2026-12-13 用户口径，每次提审都要写）**：`extInfo.appRemark` 就是审核页的「备注」栏。
应用名称相似问题的申诉已通过企微走通，所以公开测试与正式提审的备注一律写
**「应用名称相似问题已通过企微申诉通过」**（脚本默认值，可用 `HARMONY_APP_REMARK` 覆盖）。

证件类型口径（`VersionExtInfo`）：**1=企业（统一社会信用代码） 2=个人（身份证） 3=机构（机构代码）**。
本账号是个人开发者，默认取 `2`；填成 `1` 等于把身份证号当信用代码报上去，审核必退。

**已知阻塞（2026-12-13 实测，待解决）**：公开测试 `version-submit` 还会校验
`registeredEntity` / `registeredEntityName`，但这两个字段：

- 不在测试版本的 `VersionExtInfo`（官方数据模型里只有 `registeredIdType/Number`、`appRemark` 等）；
- 挂到 `version-update` 的 `appInfo` / 顶层 / `extInfo` 都不生效（接口回 0，submit 仍报空）；
- 应用级 `publish app-info-update`（v3 与 v2 回读都确认已存 `registeredEntity=1`、
  `registeredEntityName=王轲`、`registeredDclType=0`）也不被 submit 采纳。

所以这一步目前只能在 AGC 控制台点「提交」（版本已建好、包已绑、时间窗/配额/实名/备注都配好），
或等 AGC 开放对应的版本级字段。报错原文：
`[AppGalleryConnectAppMetaInfoService]registeredEntity and registeredEntityName can not be empty.`

AGC 上架注意：

- 上架用 **`.app` 不是 `.hap`**；
- AGC 上架审核会拒收非 **1024×1024** 的应用图标；
- 换新版本前建议先更新 AGC 上的应用描述（`languages[].newFeatures`），
  否则会沿用上一版的「更新说明」文案；
- 鸿蒙应用**只能 AppGallery 分发、不允许自更新** —— 应用内更新逻辑已按此口径写
  （`app/lib/bridge/platform.dart` 的 `supportsInAppUpdate` 只在 Android 为真，
  鸿蒙/iOS 会提示「请到应用市场搜索升级」）。

### 5.1 商店素材与 AI 资质（2026-12-08 实跑，v1.0.50 重新提交）

**商店截图/图标**（`publish file-info-update`，`appIconList` / `screenShotList`）：

- AGC 要求 16:9 的 **1080×1920** 图；真机是 1080×2400，所以用
  `app/build/agc2026/compose.py`（Pillow 5.x，无 `rounded_rectangle`，手画圆角）
  把真机截图缩到宽 856、贴到白底 1080×1920 中间并描圆角边框，版式与旧截图一致：
  `raw-empty.png` / `raw-drawer.png` / `raw-settings.png` → `store-*.png`。
- 图标必须是**包内图标**：`app/ohos/entry/src/main/resources/base/media/icon.png`（1024×1024，
  青色对话气泡+闪电）；`AppScope/app_icon.png` 还是模板图，别拿它上架。
- 传完必须回读校验：`publish app-info` 里 `languages[].deviceMaterials[].appIcon/screenShots`
  是带签名的临时 URL（5 分钟），下载后与本地文件比 sha256，一致才算真的换上了。

**AI 相关资质**（`qual-dependent` 查得到 100013/100012/100219，AI 应用三个都必选）：

- **资质文件类型**：JPG/PNG 可以，**PDF 会被拒**（`204144788 qualification file type illegal`）。
  《安全评估报告》要把 PDF 每页 `pdftoppm -jpeg -r 130` 渲染成图片再逐张上传；
  一次任务里 `qualificationFileInfos` 放多张（≤10）即可。
- **100013** 用**手签扫描件**（有签字、手印、日期），不是平台导出的空白签字栏版本；
  平台导出件用于 **100012** 的「审核通过」截图（截到「名称/业务类型/审核状态/审核单位」几行）。
- **100219** 选「（1）应用未提供文件导出/下载」分支，交**应用内显式标识截图**即可：
  回复末尾「AI」角标、输入条「回答由 AI 生成，仅供参考」、首启书面告知。
- `qual-update` **只在任务 `state=0` 时可用**；提交后 `state=1` 会报
  `204144855 [amis] modify qualification review task`。要改证据先 `qual-cancel --task-id`
  退回 `state=0`，再 `qual-update`（会生成新的 taskId 并重新进入审核）。

**app-info 整体 PUT 的两个坑**：

- `publish app-info-update` 只传部分字段时，`kindMainTag` / `kindSubTags` 会被**清成 `-1`/`[]`**，
  随后 `publish submit` 报 `204144692 ... no main tag`，或 `204144696 ... harmony kind
  main tag need to belong to second harmony kind`。
  必须把 `parentType: 13`、`harmonyChildType: 10000000`、`kindMainTag`、`kindSubTags` 一起带上
  （本项目为 `15000007` / `[15000005]`），其余字段（隐私政策、AI 声明等）省略不会被清。
- CLI 的 `publish submit --remark "…"` 在本机实测直接回 HTTP 400（不带 body 也一样是 CLI 报 400），
  但直接 `POST /api/publish/v3/app-submit?appId=<id>` 带 `{}` 能拿到 `ret.code=0`。
  给审核员看的说明写进 `app-info` 的**备注栏**（`appRemark`）更可靠。

**审核用测试账号**：`testUserName` / `testUserPassword` 是同一串
`DSH1:<base64url>` 的**两段**（`[1/2]DSH1:…` + `[2/2]…`），中间不能丢字符。
隧道地址会变（quick tunnel 每次重启换域名），提交前必须实测：
`POST <隧道地址>/api/v1/pairings/exchange` 换出新令牌，再 `GET /api/v1/chat/sessions` 验通。

**2026-12-08 正式审核驳回（预审通过、上架审核不通过），鸿蒙上架暂停**：

- 状态码口径（AppInfo `releaseType=1/7`）：`0` 已上架、`1` 上架审核不通过、`2` 已下架、
  `3` 待上架、`4` 审核中、`5` 升级审核中、`6` 申请下架、`7` 草稿、`8` 升级审核不通过、
  `9` 下架审核不通过、`10` 被开发者下架、`11` 撤销上架、**`12` 预审中**、`13` 预审不通过。
  别把 `12` 当「审核中」（本次 12→1，就是预审过后被正式审核驳回）。
- 驳回 5 条：①缺《安全评估报告》+ 平台「审核通过」截图（路径是「版本信息 > 版权信息」）；
  ②缺 AI 显式标识材料；③名称与「DeepSeek Harness」相似（DSH 正是其缩写）需授权或改名；
  ④不联网不可用却勾了「单机 APP」（`appNetType=1`），需正确填 APP 核准/备案；
  ⑤提供合成内容前未做真实身份认证（手机号/身份证核验）。
- ①② 属资质任务尚未审完（`qual-query` 的 `state=1` 即审核中），资质生效前版本审核只能按缺材料驳回。
- ③④⑤ 是产品与合规决策，不是材料问题：改名要重出 `.app` 与素材；改联网要填工信部 App 备案
  （与公安联网备案不是一回事）；实名认证要新增核验链路。
- **决定（2026-12-08，用户拍板）：暂不上架鸿蒙端**，资质任务与 1.0.50 版本留在 AGC 不动，
  先维护 Android 侧；复上架时从 ①② 的资质结果接着做。

## 6. 排障速查

| 现象 | 原因与解法 |
|---|---|
| `LicenceNotAcceptedException ... ndk;28.2.13676358` | 没 source `tools/env.sh`，用到了系统 Android SDK |
| `Error: There's no constant named 'ohos' in 'TargetPlatform'` | 用了上游 Flutter SDK；必须 `tools/flutter-oh`（CI 也要跟着改） |
| `Auto-signing: AGC login required` | HAP 构建默认要签名；本机一律 `--no-codesign`，要签名用 `scripts/sign-hap.sh` |
| `00303116 ... storePassword or keyPassword ... less than 32` | `build-profile.json5` 里写了明文口令；用 skill 的 `provision encrypt-pwd` 换 hex（见 §5） |
| `00308018 ENOENT ... /harmony/signing/material` | 缺 material 目录；`harmony/signing/material` 要链到 `$DEVECO_HOME/hvigor/hvigor-ohos-plugin/res/material` |
| `204144743 app state can not be modified!` | 应用已在架，正式通道不能换包；走测试分发（公开测试）通道，见 §5 |
| `204144692 ... publicTestInstallLimit is necessary for public test` | `version-update` 少字段；见 §5 的「公开测试提交成功的必要条件」表 |
| `204144692 ... [AppGalleryConnectAppMetaInfoService]no main tag` | `app-info-update` 把 `kindMainTag`/`kindSubTags` 冲掉了；带 `parentType/harmonyChildType/kindMainTag/kindSubTags` 重发，见 §5.1 |
| `204144696 ... harmony kind main tag need to belong to second harmony kind` | 同上，`kindMainTag` 必须配 `harmonyChildType: 10000000` + `parentType: 13` |
| `204144788 qualification file type illegal` | 资质文件不接受 PDF；渲染成 JPG/PNG 再传，见 §5.1 |
| `204144855 ... modify qualification review task` | 任务 `state=1`（审核中）不能改；`qual-cancel` 退回 `state=0` 再 `qual-update` |
| `204144692 ... registeredIdType and registeredIdNumber can not be null` | 公开测试要实名信息；`appInfo` 里一起给实名与配额 |
| skill CLI 报 `Missing AGC credentials` | 在工作区根 `/media/wangke/OFFICE/workspace` 下运行（`.env` 与 SA 凭据在那儿） |
| `Invalid kernel binary format version (expected 130, found 141)` | `gen_snapshot` 与 patched SDK 的 Dart 版本不配；1.4.3 起 SDK 自带 linux-x64 AOT gen_snapshot（Dart 3.14.0），干净环境重跑 `scripts/ci/setup-flutter-oh.sh` 即可；1.3.x 才需要 CPF 覆盖 |
| `dartaotruntime: Syntax error: Unterminated quoted string` | 1.3.x 历史坑：`bin/cache/dart-sdk-ohos/bin/dartaotruntime` 是 macOS Mach-O；1.4.3 起 Linux x64 运行时随 Release 发布，删掉 `bin/cache/dart-sdk-ohos` 重新引导即可 |
| `dart:async is not available on this platform` / `Type 'Color' not found` | release 构建缺 `flutter_patched_sdk_product`；下载 URL **不带 `common/` 这一层** |
| `Member not found: 'ohosArm'` | SDK 缓存里的 Dart SDK 不是 ohos 定制版；换 SDK 前先 `rm -rf` 旧目录（`cp -a` 进已存在目录会嵌套） |
| Gitee Release 建出来 40001 | `access_token` 放进了 JSON body；必须挂 query |
| AtomGit Release 明明发了却查不到 | 该接口按创建时间**升序**返回，别取首项 |
| Gitee 附件传不上去 | `attach_files` 用 `-F file=@<路径>`，不是 `-F file=<base64>` |

更多坑见 `AGENTS.md` §11。
