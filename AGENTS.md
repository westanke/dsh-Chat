# AGENTS.md — dsh-Chat 工程宪法

> 本文件是每次会话**必然读到**的那份约定。本工程由 AI 自主开发，规矩写在前面，
> 谁（包括未来的 AI 会话）动手前先读完这条。与 `dsh-remote-bridge` / `dsh-companion`
> 的宪法同源同制度，按客户端特色裁剪——**各边职责不同，不要互相照抄**。
> 本仓现含两个客户端形态：`app/`（Flutter 一套代码，Android + iOS + **鸿蒙**，Android 已发版）
> 与 `app/ohos/`（Flutter-OH 鸿蒙宿主工程，2026-11-25 起步）。
> 旧 ArkUI 原生版 `harmony/` 已于 2026-11-27 移除，只保留本机签名材料 `harmony/signing/`（不入库）。

---

## 0. 一分钟上手

| 我想… | 先读 |
|---|---|
| 知道设计基准（颜色/字号/布局怎么来的） | `docs/design-tokens.md` |
| 知道协议怎么接 | `dsh-remote-bridge/docs/api/openapi.yaml` + `asyncapi.yaml` + `docs/project/API.md` |
| 知道某目录干什么 | 本文件 §3 + `docs/STRUCTURE.md` |
| 复刻得像不像 | `ref/md-shot-*.png`（官方 6 屏基准）、`ref/official-*.png`（空态/深色/抽屉）与装机截图对比 |
| 离屏看渲染（不装机） | `flutter test test/render_md_test.dart` / `render_mark_test.dart` |

## 1. 本项目是什么（边界）

- **一句话**：本仓承载 DSH Chat 客户端——`app/`（Flutter 一套代码，Android + iOS + 鸿蒙），
  复刻官方 DeepSeek App 的**界面**，
  对话内容由本机的 `dsh-remote-bridge`（REST `/api/v1` + WS `/ws/mobile`）提供。
- **上游依赖**：`dsh-remote-bridge` ≥ 2.10.0（协议 v3）。本仓**只消费协议**，不改协议。
- **不是什么**：不是官方客户端的分支；不接官方服务器；不逆向官方 APK 的代码/资源。

## 2. 法律红线（用户 2026-11-02 定，起步就不得违犯）

1. **产物标识符零 DeepSeek**：applicationId / bundle id / bundleName / 类名 / 资源名 /
   应用显示名 / About 文案，一律不含 `deepseek`（不区分大小写）。当前注册名：
   `com.dsh.dshchat`，显示名 `DSH Chat`（Android applicationId、鸿蒙 bundleName
   —— `app/android` 与 `app/ohos/AppScope/app.json5` —— 同名同源，改包名两平台一起改，
   先改本条再动 `app/android`、`app/ohos/AppScope/app.json5` 与 `app/ios`）。
2. **不复用官方资产**：官方 APK 里的图标、字体、so、混淆资源一个都不拷贝；
   图标自绘或用开源图标集（Material Symbols / 自绘 path）。
3. **仿界面不冒品牌**：布局、间距、配色对齐官方是工程要求；但启动页 logo、
   关于页、客服/官网链接等品牌触点必须用本工程自己的。
4. 本仓原名 `dsh-flutter-deepseek`（改名纪律：旧名仅此行留档），2026-11-03 已整体改名为
   **`dsh-Chat`**（目录、文档、测试路径、设备 ID 前缀全部同步，`ref/daemon-stack.txt` 等历史快照除外）。
   现在**仓库名、目录名、产物标识符里都没有 `deepseek`**，可以公开源码。
   改名纪律：任何新增文件/文档不得再出现旧名（`scripts/ci/docs-check.sh` 会拦住）。

## 3. 目录与嵌套

```
dsh-Chat/
  AGENTS.md            ← 本文件（工程根 = 宪法所在）
  docs/                ← design-tokens.md / STRUCTURE.md（平铺，不加子目录）
  ref/                 ← 官方基准材料（css/apk/截图），只读，不参与构建
  app/                 ← flutter 工程根（Android+iOS+鸿蒙，Android 已发版）
    lib/
      design/          ← tokens.dart（设计 token 单一来源）
      bridge/          ← gateway.dart（WS）/ models.dart（协议模型）/ credentials.dart / device.dart / dlog.dart
      ui/              ← chat_page / chat_state / composer / connect_page / md_view /
                         md_code_block / md_table / message_actions / process_group /
                         sessions_drawer / brand_mark
    android/ ios/      ← 平台壳（改动要在提交说明里点名）
    ohos/              ← 鸿蒙宿主工程（Flutter-OH 生成，2026-11-25 起）
      AppScope/        ← 应用级配置 app.json5（bundleName=com.dsh.dshchat）
      entry/src/main/  ← ets 插件源码（entryability/pages/plugins）+ module.json5 + 资源
      hvigor/          ← hvigor 工程配置（json5/ts）
    vendor/            ← 本仓打补丁的第三方包（gpt_markdown，见 README.dsh.md）
  harmony/signing/     ← 仅本机保留的鸿蒙签名材料（.gitignore 已拉黑，不入库；2026-11-27 起）
```

铁律：
- **目录嵌套 ≤ 3 层**（用户长期规矩）；`lib/` 下子目录只许 `design/`、`bridge/`、`ui/` 三个。
- **平台豁免（用户已批，2026-11-25）**：`app/ohos/` 的 ArkTS 工程结构由 DevEco/hvigor 约定死，豁免嵌套限制
  （`AppScope/`、`entry/src/main/ets/{entryability,pages,plugins,platform}`、`hvigor/`）。
- 严禁 `/tmp`（用户长期规矩）；临时文件进 `app/build/` 或用户家目录。
- `ref/` 只进参考材料，**绝不**被 `app/` 的 Dart/gradle 或 `app/ohos/` 的 ets/hvigor 引用。

## 4. 设计 token 纪律（「严格对称」怎么落地）

- 单一来源：`docs/design-tokens.md`（由 `ref/main.pretty.css` 官方 Web token +
  真机 6 屏像素实测合成）。**改样式先改 token 文档，再改 `lib/design/tokens.dart`，再改 UI**。
- UI 代码里禁止出现裸颜色/裸字号（`Color(0xFF3964FE)`、`fontSize: 24` 这类）；
  一律引用 `DsColors` / `DsTypography` / `DsSpacing`。review 时 grep `Color(0x` 兜底。
- 官方 Web 与 App 实测不一致时，**以 App 实测为准**（我们复刻的是 App）。

## 5. 协议纪律

- bridge 协议的事实来源是 bridge 仓 `docs/api/`（openapi/asyncapi）与 `docs/project/API.md`；
  kotlin-sdk `MobileGatewayClient.kt` 是参考实现。
- 发现协议文档与 bridge 实际行为不符：**去 bridge 仓开 issue**，本仓不许私自兼容魔改。
- 关键常量（子协议 `dsh-mobile-v1`、hello.protocol=3、close 4001=鉴权失败）
  只写在 `lib/bridge/gateway.dart` 一处，加注释指向 bridge 文档锚点。
- 推送流（`chat.message.delta`/`committed`/`resyncRequired`）必须处理背压与重连；
  重连退避 1s→2s→4s→8s→16s 封顶 30s（与 kotlin-sdk 一致）。

## 6. 命令（本地唯一可信口径）

```sh
# 工具链一次性引入（2026-11-25 起，tools/ 统一口径）
source /media/wangke/OFFICE/workspace/tools/env.sh

cd app
flutter pub get          # 依赖变更后必跑
flutter analyze          # 提交前必绿
flutter test             # 有测试后提交前必绿
flutter build apk --debug          # Android 真机验证前
flutter build hap --debug --no-codesign   # 鸿蒙 HAP（本机无签名，走 unsigned）
flutter build apk --release --target-platform android-arm64   # 发版 APK（只 arm64）
flutter build hap --release --no-codesign  # 发版 HAP（AOT；需先补 product 版 patched SDK，见 §11）
```

文档与 Git 门禁（仓库根执行）：

```sh
bash scripts/ci/docs-check.sh   # STRUCTURE.md 契约机检（CI 第一道闸门）
bash scripts/setup-remotes.sh   # 配三远端（幂等）
bash scripts/push-all.sh        # 推 Gitee 主 + AtomGit 备（**须用户同意**，见 §10）
```

- **工具链根目录（2026-11-25 起，AGENTS.md §7 用户要求「正式使用的非源码类工具统一放 tools/」）**：
  `/media/wangke/OFFICE/workspace/tools/`
  - `env.sh` —— 唯一入口，先 `source` 它再跑任何构建命令。里面设了
    `FLUTTER_ROOT=$DSH_TOOLS/flutter-oh`（**Flutter-OH 3.50.0+ohos-1.4.3，三端统一 SDK**）、
    `JAVA_HOME=$DSH_TOOLS/jdk17`、`ANDROID_HOME=$DSH_TOOLS/sdk`、
    `GRADLE_USER_HOME=$DSH_TOOLS/gradle-home`、`DEVECO_SDK_HOME=$DSH_TOOLS/ohos-sdk/sdk`、
    `HOS_SDK_HOME`、`HDC_HOME`、`DEVECO_HOME`、`DEVECO_NODE_HOME`、
    `FLUTTER_OHOS_STORAGE_BASE_URL=https://flutter-ohos.obs.cn-south-1.myhuaweicloud.com`，
    并把 ohos-sdk 的 bin/ohpm/hvigor/tool/node 与 hdc 加进 PATH。
  - `flutter-oh/` —— Flutter-OH SDK（atomgit.com/oh-flutter/flutter_flutter，tag `3.50.0+ohos-1.4.3`）。
    **只能用这一个 SDK 跑三端**：material_ui/cupertino_ui 已切 CPF ohos fork（§11 `material_ui 穷尽 switch`），
    上游 Flutter 编译不过 `case TargetPlatform.ohos:`。
  - `ohos-sdk/` —— HarmonyOS SDK **API 26**（26.0.0.105）。**API 18 不够**，OH-Flutter 1.4.3 要求 26。
  - `sdk/`（Android）、`jdk17/`、`gradle-home/`、`npm-cache/`、`dsh-home/`。
  - gradle 依赖走国内镜像（腾讯 gradle wrapper 镜像），pub 走 flutter-io.cn。
  - ⚠️ **不 source `tools/env.sh` 就构建会踩**：用系统 `/usr/lib/android-sdk` 报
    `LicenceNotAcceptedException: Failed to install the following Android SDK packages ... ndk;28.2.13676358`。
- 真机：vivo V2080A（serial 9540718532001JR），`adb` 在
  `…/tools/sdk/platform-tools/adb`。vivo 装机拦截页需勾风险确认再点继续安装。

**鸿蒙（`app/ohos/`，2026-11-25 起口径，全部实跑验证过）**：

```sh
source /media/wangke/OFFICE/workspace/tools/env.sh   # 含 hvigorw/ohpm/hdc/node
cd app
flutter build hap --debug --no-codesign    # 产物 app/build/ohos/hap/entry-default-unsigned.hap（不入库）
```

- 鸿蒙签名与 AGC 上架材料保留在本机 `harmony/signing/`（**绝不入库**，.gitignore 已拉黑）；
  旧的 `harmony/docs/RELEASE.md` 已随 ArkTS 工程移除，签名步骤见 `docs/project/RELEASE.md`。
- `app/ohos/local.properties` 由本机路径生成（hwsdk.dir / flutter.sdk），**不入库**；
  换机器要重跑 `flutter create --platforms ohos` 或手改这两行。
- 真机：HarmonyOS 6.0 手机（API 26）。2026-11-25 起步时 `hdc list targets` 为空、尚未装机；
  之后 Flutter-OH 版已完成真机验证（配对、聊天、会话、分享、TTS、选图、通知与点击回跳，
  截图见 README「实际效果」）。release HAP 仍需 AGC 正式签名。

## 7. 代码纪律

- **单文件 ≤ 500 行**（Dart 心智负担高于 TS？低于 Kotlin，折中取 500）。超了拆文件，不许 `// ignore` 糊弄。
- 禁 `print`（用 `debugPrint`）；禁 `dynamic` 满天飞（协议模型必须显式 `fromJson`/`toJson`，字段可空性如实声明）。
- 每个 bridge 帧模型要有 JSON round-trip 单元测试（构造 → toJson → fromJson → 字段相等）。
- 样式值必须有 token 依据（§4）；新 UI 元素先在 `design-tokens.md` 登记。
- `flutter analyze` 的 warning 不许积压；info 级要注释理由才能留着。

**ArkTS（`app/ohos/` 插件）追加条目**：

- 单文件 ≤ 500 行；禁 `any`/`unknown` 满天飞，协议与通道数据结构显式定义 class + `fromJson`。
- ArkTS 不是 TypeScript：禁结构化破坏性赋值、禁运行时改对象 shape、禁对象 interface 联合 type 判别；
  import 不带 `type` 修饰符。
- 日志统一走插件里的 Dlog/AppLog 封装，不直调 `hilog`；插件只做通道转发，业务状态机放 `app/lib/`。

## 8. 文档同步（同提交）

| 改动 | 同一提交内必须同步 |
|---|---|
| 新增/移动/删除 `lib/` 下文件 | `docs/STRUCTURE.md` 的清单表 |
| 新增/修改设计 token | `docs/design-tokens.md` + `lib/design/tokens.dart` 一起 |
| 协议用法变更（新增帧/字段） | 在 `docs/STRUCTURE.md` 的 bridge 章节登记引用的协议版本 |
| 依赖变更 | pubspec 注释说明用途；新增重量级依赖（>10 传递依赖）先在本文件登记 |

门禁靠人肉 + grep：提交前自查「文档改了吗」；AI 会话开场先读本文件。

## 9. 对外表述纪律（同源三仓共守）

- 「仿官方界面」表述只用于工程内部沟通；对外（README、release notes）写
  「DSH Chat — client for dsh-remote-bridge（Android / iOS / HarmonyOS）」，
  不写「DeepSeek 克隆」。
- 未装机验证过的功能不许写「已完成」；真机截图是验收证据。
- 推送/发布类远端动作未经用户明确同意不做（同源规矩）。

## 10. Git 渠道与推送纪律（与 dsh-remote-bridge / dsh-companion 同制度）

**三远端拓扑**（2026-11-03 起，与姊妹仓完全一致）：

| remote | 平台 | 地址 | 角色 |
|---|---|---|---|
| `gitee` | Gitee | `git@gitee.com:westanke/dsh-Chat.git` | **主站**，日常唯一推送目标 |
| `atomgit` | AtomGit | `git@atomgit.com:westanke163/dsh-Chat.git` | **备站**，与主站同批推 |
| `origin` | GitHub | `git@github.com:westanke/dsh-Chat.git` | **从站**，不手工推 |

- GitHub 是**镜像从站**：由 `.github/workflows/mirror-sync.yml` 每 3 小时从 Gitee 单向同步，
  **refs（`push --mirror`，含 tag）与 Release 元数据/正文都同步** —— 后者由仓库脚本
  `scripts/ci/sync-releases.py` 回填（幂等：Release 缺则建、正文差异则更新；**不搬任何二进制资产**）。
  **GitHub 侧的 APK / IPA / HAP 全部由 `release.yml` 的 Actions 自己构建并上传**（用户 2026-12-11 口径：
  本机不上传任何包到 GitHub），源码包交给 GitHub 自动生成。
  本机到 github.com:443 长期被阻断，所以默认不推 GitHub；确有需要手工补推用
  `INCLUDE_GITHUB=1 bash scripts/push-all.sh`。
- 本机也可手工跑同一脚本回填 Release 元数据（`api.github.com` 本机可达）：
  `GH_TOKEN=<~/.git-credentials 里的 github token> GITHUB_REPOSITORY=westanke/dsh-Chat \
   python3 scripts/ci/sync-releases.py`（加 `DRY_RUN=1` 只打印）。
- 三远端一律走 **SSH**（`~/.ssh/id_ed25519_{gitee,atomgit,github}`），本机没有
  PAT（`~/.config/dsh-git/tokens.conf` 为空），不要改成 HTTPS —— 那会要求 token。
- 首次配远端：`bash scripts/setup-remotes.sh`（幂等，可反复跑）。

**推送纪律（铁律）**：

- **禁止**：推送（push / release / tag / 上传产物）未经用户**明确同意**。
  本地 commit、构建、测试、清理、写文档可直接做。
- 推送唯一入口是 `bash scripts/push-all.sh`，它会先推分支、再**逐个**推 tag
  （不用 `git push --tags` —— 远端有任意同名旧 tag 会整条被拒）。
- 分支与 tag 必须分开推，不许写成 if/else 互斥（历史上因此「只推了一半」）。
- 历史分叉时脚本会提示，确认内容一致才可用 `FORCE=1`（--force-with-lease），
  **绝不允许**裸 `--force`。

**提交纪律**：

- 提交信息用 `<type>(<scope>): <中文摘要>`，如 `feat(bridge): 心跳 25s 可配`。
- 一次提交只做一件事；改了 `lib/` 就必须同提交改 `docs/STRUCTURE.md`（§8），
  `bash scripts/ci/docs-check.sh` 是这条的机检。
- 不提交构建产物：`app/build/`、`app/.dart_tool/`、`ref/apk-extract/`、
  `ref/deepseek.apk`、`ref/apk-resources.txt` 已在 `.gitignore`（§3 的 ref/ 例外）。
- **绝不提交凭证**：`ref/probe-token.json`、`ref/pairing.json`、`ref/math-session.txt`
  含真实 token/配对码/会话 id，已在 `.gitignore` 拉黑。往 git 历史里塞一次就得改写历史。
- **绝不提交上架资质与主体材料**：《安全评估报告》、`DSH-CHAT自评估.pdf`、标识说明函、
  `审核报告/` 等含**主体实名**与资质办理细节的材料，只在仓库外保管（`.gitignore` 已拉黑）。
  这类文件一旦入库，光 `git rm` 治不了远端历史 —— 按 §11「历史里的隐私文件」清理。

**CI 口径**（`.github/workflows/ci.yml`，三道闸门）：

| 闸门 | 命令 | 说明 |
|---|---|---|
| 文档 | `bash scripts/ci/docs-check.sh` | STRUCTURE.md 覆盖全部 lib/、app/ohos ets/ts 文件、无死链、无旧仓名 |
| 代码（Android/iOS/鸿蒙） | `flutter analyze` → `flutter test` | 在 `app/` 下跑；**用 Flutter-OH SDK**（`3.50.0+ohos-1.4.3`，CI 里 clone 自 atomgit；CI 与 release.yml 都用 `scripts/ci/setup-flutter-oh.sh` 引导，Linux x64 会覆盖成 CPF 工件，见 §11）。**不能用上游 stable**：material_ui/cupertino_ui 的 ohos fork 里 `TargetPlatform.ohos` 有 89 处引用，上游 SDK 直接报 `undefined_enum_constant` |

刻意不跑 `flutter build apk` 与 `hvigorw assembleHap`：产物不入库，验收在本机真机，
CI 构建没人用（理由见 ci.yml 头注释）；鸿蒙构建需 DevEco 工具链，runner 上没有
（发版口径见 `docs/project/RELEASE.md`）。

**发版全流程（两段式，v1.0.17 实测定稿，照做不出错）**：

- 阶段 A（本机 APK）：版本 bump（pubspec versionName+versionCode，版本号构建期注入）
  → analyze/test/docs-check 全绿 → `SKIP_CHECK=1 bash scripts/release.sh`
  （产出 `artifacts/dsh-Chat-v<ver>.apk` + README/SHA256SUMS 回填 + commit）。
- 阶段 B（双站 Release）：`SKIP_CHECK=1 bash scripts/release.sh --publish`
  （PUSH_TAGS=1 推分支+tag；建 Gitee Release 传 APK/SHA256SUMS；AtomGit 由
  `.gitcode/workflows/release-android.yml` 在 tag 上自动出 APK 并建 Release/传附件，
  本机脚本兜底建 Release 并用「tag 维度 upload_url + PUT」补传，幂等；回读验证 SHA 一致，
  AtomGit 附件缺失只提示不失败。详见 `docs/project/RELEASE.md` §3.5）。**推送须用户明确同意**（见上）。
- 阶段 C（GitHub 三端包，本机 Linux 打不了 iOS，包只在 GitHub Actions）：
  1. API 触发镜像立即同步（别等 3h cron）：
     `POST https://api.github.com/repos/westanke/dsh-Chat/actions/workflows/mirror-sync.yml/dispatches -d '{"ref":"main"}'`
  2. 等 main 就位（约 45s；GitHub main HEAD == 本地 HEAD 才继续）→ tag 随 mirror 上去后
     release.yml（on: push tags v*）自动跑：ubuntu 用 `scripts/ci/setup-flutter-oh.sh` 装
     Flutter-OH 后打 APK；macos-15（arm64）用同一脚本打未签名 IPA；HAP 是可选 job
     （`vars.BUILD_HAP=true` + self-hosted `[linux, harmonyos]` runner）→ workflow artifact。
     **2026-12-11 用户口径：GitHub 侧所有包都由 Actions 自己构建，本机上传的一个都不要。**
     三个 job 构建完都调 `scripts/ci/attach-release-asset.sh` 把产物附到 GitHub Release
     （等 mirror-sync 建 Release，最多 5 分钟，等不到就自建；幂等跳过已存在资产）。
  3. **iOS IPA 只保留在 GitHub Release**（用户 2026-12-11 定）：不再同步到 Gitee / AtomGit；
     `scripts/sync-gitee-release.sh` 降为历史工具，只在明确要求临时同步时才用。
- 阶段 D（GitHub Release + CI 绿检查）：**Release 元数据由 mirror-sync 同步，包由 release.yml 构建**
  （`mirror-sync.yml` 的 `releases` job 调 `scripts/ci/sync-releases.py`；每次 `workflow_dispatch`
  或 3h cron 只补齐 Gitee 上已有、GitHub 上缺的 Release 元数据与正文，**不搬二进制资产**）。
  要立刻补一次就 `POST /actions/workflows/mirror-sync.yml/dispatches -d '{"ref":"main"}'`，或本机直接跑同一脚本
  （命令见 §10）。历史上需手工 `POST /releases` 的那段已废弃，保留本机脚本仅作兜底。
  最后查 Actions 全绿（ci.yml 门禁 + release.yml 的 Android / iOS job；HAP job 启用时也要绿）。
  release.yml Android job 曾因 runner 走阿里云 maven 镜像超时失败——gradle 仓库段已改为
  `GITHUB_ACTIONS=true`（GitHub 自动注入）时跳过国内镜像直连官方源；本机与 AtomGit 国内
  runner 仍走阿里云镜像（settings.gradle.kts / build.gradle.kts）。
- token 口径：GitHub API 用 `~/.git-credentials` 里的 token（`tokens.conf` 的 github 行已 401 失效勿用）；
  Gitee/AtomGit 用 `~/.config/dsh-git/tokens.conf`。api.github.com 可达，github.com:443 被阻断。
- 错位 tag 修法：`DELETE /git/refs/tags/<tag>` 后再 `POST /git/refs`（annotated tag 的
  object.sha 是 tag 对象非 commit，核对时看 workflow head_sha）。

---

## 11. 坑位索引（名字 = 触发词；新坑加这里）

- `界面语言三档（中/英）` —— 2026-12-12 用户口径：跟随系统 / 简体中文 / English 三档，连接页一行下拉 + 设置页分段。
  文案单一出口是 `L10n.tr('key')` + `assets/l10n/{zh,en}.json`（**中文原文即 zh 表**，所以「断言中文」的测试仍成立）；
  插值写 `{name}`，调用 `L10n.tr(key, {'name': v})`。新增文案必须**同时**补 zh/en 两个键，key 形如 `<bucket>.sNNN`。
  切语言由根 `ListenableBuilder(Listenable.merge([appSettings, LocaleController.instance]))` 整树重建，
  所以**不要**把 `L10n.tr` 塞进 `const`/顶层 `final`（会冻结首次取值），要放 build 里或改 getter。
  桥侧 `Accept-Language` 由 `L10n.acceptLanguage` 注入（gateway/gateway_http/gateway_rest）。
  **测试引导坑**：`test/flutter_test_config.dart` 只 `L10n.debugLoadFromDisk()`，**绝不**调
  `TestWidgetsFlutterBinding.ensureInitialized()` —— 那会把 HttpClient 换成「一律回 400」的假实现，
  探活/直连/413 这类真起本地 HttpServer 的用例会全挂（widget 用例自己会初始化 binding）。


- `WS 帧要带 locale` —— WebSocket 没有请求头，桥侧的图片交接文案与客户端环境简报都靠
  `message` 帧里的 `locale`（`messageFrameBody` 里从 `L10n.acceptLanguage` 取，2026-12-12 起）。
  别只补 `Accept-Language`：那只覆盖 REST 与握手，漏了帧内这一份，WS 路径会一直回中文。
- `客户端环境简报（X-DSH-Client）` —— 2026-12-12 用户口径：客户端把「谁在驱动这一轮」申报给桥
  （名称/版本/平台/系统/屏幕/语言/主题/字号），桥可据此注入一行 client-brief 做窄屏与语言适配。
  口径：`bridge/client_brief.dart` 的 `ClientBrief.headers()` 只管**申报**，字段固定顺序、缺省省略、
  值裁剪、整包缓存；WS 握手与全部 REST 共用；设置页可关（关掉后一个字节都不带）；**组装失败一律
  降级为不带头**，绝不能因为它让连接失败（纯 Dart 单测没有 binding 走的就是这条路）。
  注意别每轮重写 system prompt 去注入（会毁前缀缓存）：桥侧只在「驱动客户端变化」时注一行。

- `自动配对不走 iroh` —— 连接页的会合路径先拿桥上报的直连地址逐条 `auto-pair`；桥只开了 iroh
  （局域网/公网入口都不可达）时全部失败，界面停在「地址拿到了，但自动配对失败（已试 N 条）」。
  根因：这一步发生在**还没有设备令牌**之前，`connectHost` 的 iroh 分支要求已有 token，用不上。
  口径（2026-12-10）：`autoPairOverIroh` 用会合点的 ticket 起隧道，在回环上打
  `POST /api/v1/devices/auto-pair`；设置开关只决定**优先顺序**，地址全灭时关着也要兜底。
  新建主机的 id 用桥上报的那条地址做种子 —— iroh 回环端口每次启动都变，拿它当 id 会每次都新建记录。

- `局域网优先，iroh 只兜底` —— 2026-12-10 用户口径：「在局域网下，走 iroh 和之前的要求不一致」。
  旧实现是「设置里开着 iroh 且记录带 ticket 就先起隧道」，于是手机明明和桥同网段也绕中继打洞
  （抽屉底部会显示 `iroh 隧道` 而不是局域网地址）。口径：`connectHost` 先按候选表探活并连直连地址，
  **只有直连全灭**（探活或握手都失败）才尝试 iroh；鉴权类失败（`TOKEN_INVALID`/令牌/401）不再起隧道
  白等 20s。设置开关语义随之改为「允许在地址全灭时兜底」，关掉时错误文案会提示去打开。
  回归用例：`app/test/host_connect_iroh_test.dart` 的 `shouldFallbackToIroh` 组。

- `连接面板卡住 / IPv6 地址截断 / 候选地址越连越多`（2026-12-12 真机反馈，三处一起修）——
  ① 切换主机面板停在「建立安全通道」：`_retry` 每条候选要等 connect+hello 预算（10s/20s+8s/15s），
     旧记录里堆着失效隧道与 iroh 回环，单次切换能拖 1–3 分钟；`ConnectProgressHost.close()` 若
     早于 bottom sheet 的 builder 执行会 pop 空、面板永久卡住。口径：`close()` 等 `open()` 的
     completer（2s 上限）再 pop；`_connectWithProgress` 给 `run` 加 90s 超时、`loadSessions` 加 12s；
     `_retry` 换址时把「换 X 再试」回传给面板。
  ② 抽屉底部 IPv6 只显示 `[2409`：`_statusText` 按 `:` 切字符串。口径：`Uri.tryParse`（无 scheme
     补 `http://`），IPv6 压成 `[首段:…:末段]`。
  ③ 每重连一次地址就多一条：`applyRendezvous`/`_withGiteeAccount` 无条件并回旧候选，
     `pairDiscoveredBridge` 还把 iroh 回环写进 endpoints。口径：统一走 `hosts.dart` 的
     `mergeEndpointTable` —— 回环一律不落库；清单里有隧道地址时丢弃旧隧道地址；其余旧地址兜底、封顶 6 条。

- `思考行排在工具组上面` —— 2026-12-10 用户口径：「思考过程中调用的命令要排在思考下面，思考完自动收缩，没思考就别一直挂着」。
  行序由 `ui/chat_rows.dart` 的 `deriveRows` 决定：`StreamingThinkingRow` 必须**先于** `StreamingProcessRow` 入列，
  否则运行中的工具组会盖在思考上面。思考结束（`answerStarted`）由 `ThinkingRow` 收成一行摘要，没有思考文本时不出这一行。
  思考正文不再额外缩进 `thinkBodyIndent`（那样宽屏下比正文窄一截），竖线靠 `_Thread._railX` 画回图形列中线。

- `粘性收起条要覆盖单条命令行` —— 2026-12-10 用户反馈「思考内容或命令超出屏幕后没有钉住」。根因两条：
  ① 原来只有过程组/思考/流式正文接了 `StickyCollapseWiring`，单条命令行的详情展开后没有顶栏；
  **用户 2026-12-10 口径：单条命令也接粘性条，过程组可以不接**。现在 `DsProcessGroup` 只把
  `stickyState` 传给它展开体里的每个 `DsToolRow`（key `tool<callId>`），组头自己不再钉；
  行展开时 `track()`、顶栏「收起」回调自己折回。
  ② `StickyHeader.dispose()` 里直接 `unregisterStickyBlock`，行一旦滑出缓存区被回收，顶栏就闪没；
  现在改 `detachStickyHeader`：被跟踪的块保留登记，`_updateSticky` 在标题行取不到时按「已展开」判可见。
  回归用例：`app/test/chat_sticky_collapse_test.dart` 的「标题行被回收后仍保持跟踪」。

- `多题提问卡要分页` —— 2026-12-11 用户口径：「回答问题的卡片问题大于等于 2 个时分页显示，下一题、上一题」。
  `ui/question_card.dart` 的 `_QuestionCard` 现在每题一页：顶部「第 n / m 题」+ 上一题/下一题（首/末题按钮置灰），
  只有一题时不显分页条。答题状态按 `question.id` 存在 `_selected` / `_custom`，翻页不丢；
  「提交」仍在页脚、未答完时置灰并提示「还有 N 题未选择」。回归用例 `app/test/question_card_paging_test.dart`。

- `iroh 探活超时` —— 隧道起来后要先经公网中继建 QUIC 再打洞，首字节实测 1.5–5.4s（同网段 direct 10–20ms）。
  `IrohLauncher` 原来单次探活 3s（`_defaultProbe(..., Duration(seconds:3))`）必然判死、
  拖到 `probeTimeout` 20s 后回落地址表，表现为「界面一直停在『正在建立 iroh 隧道…』、桥侧一条
  `/ws/mobile` 都没有」。口径：单次探活 12s、总预算 45s，网关预算单独给 20s/15s
  （`host_connect.dart` 的 iroh 分支，别用 `timeoutsFor()` 的 lan 档 10s/8s）。
- `iroh JNI 库不入库` —— `app/android/app/src/main/jniLibs/arm64-v8a/libiroh_bridge.so`
  是 `scripts/build-iroh-android.sh` 从姊妹仓 `dsh-remote-bridge/iroh-serve`（`[lib] cdylib`）
  编出来的 7.2 MB 产物，`.gitignore` 已拉黑。**新 clone / CI 打 APK 前必须先跑那个脚本**，
  否则 `System.loadLibrary("iroh_bridge")` 直接失败、设置页开关永远是「隧道起不来」；
  脚本要 `cargo`（`~/.cargo/env`）+ `tools/sdk/ndk/28.2.13676358` +
  `rustup target add aarch64-linux-android`，三者缺一会明确报错而不是静默出坏包。
  产物名必须叫 `libiroh_bridge.so`（crate 出的是 `libiroh_serve.so`，脚本负责改名）。
- `iroh 鸿蒙走 FFI 不是 sidecar` —— 鸿蒙沙箱**不允许 fork+exec 自带可执行文件**，能进进程的只有 `.so`；
  所以鸿蒙端和 Android 一样是进程内，但入口不同：Android 是 JNI（netdev 要从 JVM 拿 Application
  context），鸿蒙是纯 C ABI（`iroh_serve_start`，OHOS 的 netdev 走标准 socket/ifaddrs，不需要 context），
  由 `bridge/iroh_ffi.dart` 用 `dart:ffi` 直接调，**不走 ArkTS 中转**。`irohPlatformSupported` 里
  `TargetPlatform.ohos` 为真、`DshPlatform.irohBinaryPath()` 对它返回 null 是预期行为
  （鸿蒙没有 sidecar 路径），别据此判「平台不支持」。
- `iroh 鸿蒙库不入库` —— `app/ohos/entry/libs/arm64-v8a/libiroh_bridge.so` 是
  `scripts/build-iroh-ohos.sh` 交叉编译的 7.2 MB 产物（`aarch64-unknown-linux-ohos`），
  `.gitignore` 已拉黑。打 HAP 前必须先跑它，否则 `DynamicLibrary.open` 直接失败、
  开关打开也只回落地址表；脚本要 `cargo` + `rustup target add aarch64-unknown-linux-ohos`
  + OHOS NDK（`tools/ohos-sdk/sdk/default/openharmony/native`，可用 `OHOS_NDK_NATIVE` 覆盖），
  缺一个会明确报错而不是静默出坏包。产物名必须叫 `libiroh_bridge.so`（crate 出的是
  `libiroh_serve.so`，脚本负责改名并自检 `iroh_serve_start` 是否导出）。
- `iroh 必须进程内跑（Android）` —— iroh 的 netdev / n0-dns-resolver 要走 JNI 拿 Application context。
  **子进程方案（`Process.start` 拉 `libiroh_bridge.so`）在 Android 上永远建不起连接**：它起来后会打印
  `panicked at ndk-context/src/lib.rs:72: android context was not initialized`（netdev 自己 catch 了，
  所以进程还活着、端口也在听），但 serve 侧一条「连接建立」都没有。实测连 Wi-Fi 同网段也一样，
  与 UDP/运营商无关。口径：Android 走 `MethodChannel('dsh/iroh')` + Rust JNI（`bridge/iroh_native.dart`、
  `android/.../IrohBridge.kt`、`sidecar/src/jni_bridge.rs`），桌面才用随包 sidecar 可执行文件。
  真机验证过：`[jni] 启动隧道` → `建连完成 11ms` → 桥侧 `/ws/mobile` 101 → 进聊天页。
- `ndk-context 只能注入一次` —— `ndk_context::initialize_android_context` 内部
  `assert!(previous.is_none())`，第二次调用直接 panic；而 panic 穿过 `extern "system"` 会 abort 整个 App
  （tombstone 里 pc 落在 `Java_..._startNative`）。口径：JNI 入口用 `Once` 只初始化一次，
  整个函数体再包一层 `catch_unwind`，任何情况都只返回负数、不炸 App。
- `侧车进程的 ndk-context panic 是噪声` —— 设备侧跑 dial 会打印
  `panicked at ndk-context/src/lib.rs:72: android context was not initialized`（portmapper/netdev
  在无 JVM 的 shell 进程里取 Android context）。netdev 用 `catch_unwind` 兜住了，**不是**侧车退出的原因；
  别据此以为侧车起不来。真断连要看桥/serve 侧有没有建立连接。
- `ss 看不到别的 uid 的监听端口` —— `adb shell ss -ltn` 只有 shell 自己的 socket，侧车的 127.0.0.1 端口
  不在列表里会被误判成「没在听」。要看全量用 `cat /proc/net/tcp`（十六进制端口）或
  `adb forward tcp:X tcp:<port>` 再 curl。
- `卸载应用后的残留侧车` —— 侧车是独立进程，`pm uninstall` 不会杀它；跨 uid `kill` 一律
  `Operation not permitted`（无 root 时只能等它自己退出）。测完记得先在应用里关掉 iroh 再卸载。
- `vivo 装机拦截` —— 安装后出现 PackageInterceptActivity：先点 checkbox「已了解应用的风险检测结果」再点「继续安装」。
- `剪贴板注入` —— vivo 拒绝后台读剪贴板，中文输入走 ADBKeyboard 或输入法直发；自动化测试用 ASCII。
- `官方 flutter_markdown 已废弃` —— 用 `gpt_markdown`；它的 API 是位置参数 `GptMarkdown(text, onLinkTap:)` 不是 `data:`。
- `FLUTTERTELEMETRY` —— 首跑 `flutter --version` 输出被遥测提示盖住，先 `--disable-analytics`。
- `nohup 会被会话回收` —— 长任务别指望 nohup 跨轮次存活，要么当轮等完，要么 job 系统。
- `gradle wrapper 下载慢` —— distributionUrl 用 `mirrors.cloud.tencent.com/gradle/`。
- `空快照树` —— Flutter 自绘界面 uiautomator 树可能没文字：`adb_ui` 自动 OCR 兜底，或 `adb_ocr`。
- `adb install 互相卡死` —— 多个 `adb install` 并存会全部挂住（设备 `mCurrentFocus=null`、应用装不上也起不来）：`ps -ef | grep "adb .*install" | awk '{print $2}' | xargs kill` 后 `adb kill-server && adb start-server`。
- `adb 单版本`（2026-12-09 起）—— 系统包 `adb`（1.0.39，`/usr/bin/adb`）已 `apt remove`；
  本机只剩 `tools/sdk/platform-tools/adb`（1.0.41 / 37.0.1），并在 `~/.local/bin/adb` 建了软链，
  裸 `adb` 即为 41。旧坑（v41 segfault、两版本互杀 server、39 连 Android 13 无线调试恒
  `offline`、39 无 `pair` 子命令）随卸载一并消失；**别再装回系统 adb**。换 server 后
  `for p in $(pgrep -x adb); do kill $p; done` 再 `adb start-server` + 重 `adb connect` 即可
  （别用 `pkill -f`，会误杀自己的 shell）。
- `Android 缺 filesDir` —— 原生通道只给鸿蒙实现了 `filesDir`（`DshDevicePlugin.ets`），Android
  的 `DshDevice.filesDir` 恒为 null，`AssetCache.init` 永远拿不到目录、设置页显示「未启用」。
  口径：`DshLog.androidFilesDir = '/data/data/com.dsh.dshchat/files'`（改名包名时同步），
  `main.dart` 里 Android 兜底这条；`run-as com.dsh.dshchat ls files/asset_cache` 可验落盘。
- `媒体块桥侧投影` —— 桥从 v2.24.0 起把助手正文里的**绝对媒体路径**投影成
  `type:'media'` 块（能力位 `media-blocks-v1`，bridge `ADR-0012` 与
  `src/host/chat/assistant-media.ts`）：只认助手消息、只认视频/音频/svg、不读盘；
  客户端 `bridge/media.dart` 按块解析后走 `roots/resolve` + `content`（带 Range）取字节。
  2.24.1 起桥还认 markdown 目标（`[录屏](clip.mp4)`）与 `file://`，相对路径**只在历史入口**
  按会话 `cwdAbsolute` 解析（实时泵/子会话历史不猜基准）。
  看到「回复里只有路径、没有播放器」先确认桥进程是不是旧版本（桥是 DSH 进程内插件，
  **改完要重启进程才生效**），别在客户端补第二套文本解析。
- `video_player 鸿蒙实现走 CPF 分支` —— 2026-12-09 起三端内嵌播放都走 `video_player`：
  鸿蒙由 CPF 维护的 `packages/video_player/video_player_ohos`（Flutter Texture）接管，
  `pubspec.yaml` 的 `dependency_overrides` 钉 `video_player` + `video_player_ohos`
  到 `gitcode.com/CPF-Flutter/flutter_packages` 的 `video_player-v2.11.1-ohos-1.0.1`
  （**2.9.2 分支不导出 `VideoViewType`**，`media_player.dart` 的 Android 兜底要用，会编译失败）。
  `lib/ui/media_player.dart` 的 `inlineVideoSupported` 三端都开，加平台就改这一处。
  **文件行仍要真的可点**：降级行接 `openWorkspaceFile`（整份字节 → 原生写 cacheDir →
  `startAbility(viewData)`），上限 `maxSystemMediaOpenBytes = 64 MiB`；系统「打开方式」
  在沙箱文件上不稳，鸿蒙播放器对 MIME 只认 UT 类型（`general.mpeg-4` 等），插件已按扩展名映射。
- `HiSilicon 纹理解码失败` —— HarmonyOS 兼容层的华为机（JEF-AN20 / HJE-AN20 实测）上
  `video_player` 纹理路径报 `setPortMode DynamicANWBuffer failed` → MediaCodec 初始化即失败。
  口径（2026-12-09 起）：**Android 内嵌先纹理、失败自动重试 `viewType: platformView`**，
  两条路都在 `DsVideoTile._start()` 里；Android 的 platformView 走 TLHC，随列表正常滚动
  （真机滚动复验过），所以内嵌用它是安全的。两条都失败才降级提示「点按全屏播放」
  （全屏页 `FullscreenVideoPage` 也是 platformView）。鸿蒙（Flutter-OH）上 platformView
  不随列表滚动，那里仍只能纹理或全屏兜底。
- `媒体路径正文降级` —— 桥没投影 `type:'media'` 时，`bridge/media.dart` 的
  `mediaRefsFromText` 从助手正文认「以 / 开头 + 视频/音频扩展名」的路径（≤3 条），
  `DsInlineMediaFromText` 先 `roots/resolve` 再渲染，解析不到静默跳过。桥投影上线后块优先，
  这条只作兜底；别把它扩成通用文本解析器。
- `RenderRepaintBoundary 导出图` —— 要 `import 'package:flutter/rendering.dart'` 与 `import 'dart:typed_data'`，否则编译报 "isn't a type"。
- `gpt_markdown 任务列表溢出` —— 1.4.0 把 Material Checkbox 塞进 WidgetSpan，中文行高算出 ~10 万像素宽 → RenderFlex 溢出（debug 红底黄黑斜纹）：必须传 `checkboxBuilder` 自绘。
- `gpt_markdown 任务列表圆点` —— 源码 `- [x] foo` 会先被 listMarker 吃掉成无序列表项：渲染前用 `normalizeTaskLists()` 去掉列表符号。
- `外部写入不刷新` —— bridge 只在 `chat.session.event` 推 eventType（无事件体），且 `committed role=user` 分支容易漏：所有 session event 都要防抖重拉 history。
- `正文出来又被收回去` —— 一轮可连续提交多条带正文的 `assistant/message`（工具前一句、工具后一句），`hasReplyContent` 为真时**不许当帧清 `streamText`**：接替它的 `reloadHistory` 是一次网络往返（真机实测空窗 11.4s），失败/裁剪/归档 404 时正文永远接不回来。口径是「攥住（`holdStreamText` 按段记 seq）→ 历史真含该 seq 才摘前缀；轮结束没接住就固化成 `localEcho` 消息」。回归用例 `app/test/stream_settle_test.dart`。
- `releases/latest 不是版本号最高` —— Gitee 的 `releases/latest` 取**最后创建**的那条，不是语义化版本最高的。2026-12-04 为腾附件配额重建了 v1.0.23–v1.0.28 六个旧 Release，`latest` 立刻变成 v1.0.28（且没有 APK），客户端据此判「已是最新」，更新检查静默失效、界面无异常。口径：客户端先拉**发布列表**、按语义化版本挑最高且有 APK 的那条（`release_check.dart` 的 `_newestWithApk`），`latest` 只作列表失败时的退路；服务端重建旧 Release 后必须**再把最新版本也重建一次**，让它重新成为「最后创建」。
- `鸿蒙发版版本未同步` —— `scripts/harmony-release.sh` 把 `AppScope/app.json5` 的 `versionCode`/`versionName` 与 `pubspec` 的一致性当**硬闸门**（AGC 会拒收同版本号），版本 bump 后忘了同步会直接报「AppScope/app.json5 版本(…) 与 pubspec(…) 不一致，先同步」并中止 `.app` 打包。**发版阶段 A 之前先同步 `app/ohos/AppScope/app.json5`**（上一个版本也是在发版提交里同步的）；跑 `scripts/release.sh` 前必须 `source tools/env.sh`，否则走系统 `/usr/lib/android-sdk` 报 `LicenceNotAcceptedException: ndk;28.2.13676358`。

- `AtomGit Release 正文改不了` —— AtomGit 的 Release 列表**不返回 id**，`PATCH /releases/tags/<tag>` 回 405，
  所以发布后再想补「变更要点」只能改 Gitee/GitHub（这两家都有 id 或允许按 tag PATCH）。发版脚本生成的正文
  里只有产物字节数与 SHA，要写人话的变更说明得在**建 Release 之前**准备（或接受 AtomGit 那站只有产物清单）。
  2026-12-11 v1.0.58 实测：Gitee `PATCH /releases/<id>` 还必须同时带 `tag_name` + `name`，只传 `body` 报 400。

- `历史里的隐私文件` —— 含真名/资质的材料一旦进过库，`git rm` 只治 HEAD 不治历史，
  而 GitHub 从站的 `push --mirror` 会把老 ref 原样搬过去。清理口径：仓库外备份（文件 + `git bundle --all`）
  → `git filter-branch --prune-empty --tag-name-filter cat --index-filter 'git rm --cached --ignore-unmatch -q -- <路径>' -- --all`
  → `rm -rf .git/refs/original` → `git reflog expire --expire=now --all` → `git gc --prune=now`
  → 三个远端逐个 `--force-with-lease=<ref>:<远端旧SHA>` 强推（**改写会重写 tag 对象，不用裸 `--force`**）。
  坑：`filter-branch` 前工作区必须干净（有 unstaged 改动会直接拒跑）；`git stash` 出来的改动要记得取回。
  跑完用 `git log --all --find-object=<旧blob>` 与 `git cat-file -e <旧blob>` 双查是否真的没了；
  fork 网络里旧对象仍可能被他人 fork 保留，只能删掉自仓引用、无法回收别人的。

- `展开思考 + 流式追加时布局期 setState` —— 2026-12-12 用户报「思考中展开全文、上下滑，正文整块变灰」。
  上游 asulada/dsh-Chat `496c202` 的探针复现出两处框架违规（本仓同一份代码，已照修）：
  ① `_ChatListState._onScrollNotification` 在内容尺寸变化引发的 `beginActivity` 里直接 `setState`
  → `Build scheduled during frame`（`ScrollStartNotification` 不只手势会发，布局阶段也会）；
  ② `StickyCollapseState.unregisterStickyBlock` 被 `StickyHeader.dispose()`/`didUpdateWidget` 调到，
  树还锁着就 `notifyListeners` → `setState called when widget tree was locked`。
  口径：列表侧统一走 `_markListDirty()`（`SchedulerPhase.persistentCallbacks` 期间转 `addPostFrameCallback`），
  粘性注销的通知也推到帧末。**注意两条都是 `assert` 里的检查**：debug 才抛，release 编译掉——
  所以它们能解释 debug 下的红框/日志噪音，**不能解释 release 包里的 `#C4C4C4` 灰块**
  （灰块另见 `调查报告-偶发灰块-20261212.md`，release 版 `RenderErrorBox` + 异常被吞）。
  回归用例 `app/test/thinking_expand_scroll_test.dart`（还原 ① 即红）。

- `用户发出去的附件要回显（2026-12-12）` —— 用户口径三连：「我发出去文件了，我自己看不到；
  学上游的时间戳，但只加在我发的消息里；取消你回复消息后面的重试」。
  ① 附件：历史里用户消息 content 带 `{type:'file', attachment:{attachmentId:'sha256:<hex>', name, bytes}}`。
  旧 `bridge/content.dart` 的 `ContentParts.from` 只认 text/image/media，**file 块被整个跳过**；
  且 `bridge/history_page.dart` 用户消息入列条件只看 text/images → 纯文件消息连气泡都没有。
  口径：`ContentFileRef` + `ContentParts.files`（封顶 `maxAttachmentsPerMessage=4`）；
  入列条件加 `parts.files.isNotEmpty`；气泡里画 `ui/message_attachment.dart` 的 `DsAttachmentCard`
  （图标 + 名字 + 大小，只画引用不下载）；本地乐观气泡也挂 `attachments`（`chat_state.send`），
  纯图/纯附件不再塞 `[附件]` 占位文案（那会让人以为发失败）。回归 `app/test/user_attachment_test.dart`。
  ② 时间：`ui/message_time.dart` 的 `messageTimeLabel` 三档（同日 `HH:mm` / `昨天 HH:mm` /
  同年 `M月d日 HH:mm`，跨年补年份，未来时间按今天）；**用户与助手两条消息都挂**
  （最初只挂用户消息，用户 2026-12-12 追加「给你回复的消息也加上」→ 去掉 `!message.isUser` 短路；
  流式未结束不给），数据用已有的 `startedAt`（助手取自 `assistant/message` 的 `event.time`，
  本地回声发出时补 `DateTime.now()`）。回归 `app/test/message_time_test.dart`。
  ③ 助手操作条右侧的「重新生成」图标已删（`ui/message_actions.dart` 的 `onRegenerate` 一并摘除，
  失败重试仍在错误条），`quote_preview_test.dart` 守着 `find.byTooltip('重新生成') findsNothing`。
  ④ 顺带修输入条 footer 溢出（真机 `OVERFLOWED BY 18 PIXELS`）：`composer_bar.dart` 的 `_footer`
  套 `LayoutBuilder`，chip 上限收到 `min(composerModelChipMaxWidth, box.maxWidth - 出口键宽)` ——
  346dp 屏且右侧多出「定时」键时 footer 只剩 ~118dp，140 的固定上限必然溢出。

- `展开体里禁止内嵌竖直滚动` —— 2026-12-13 用户口径：「这个模式上滑下拉有时候就不动，只有展开的动」。
  卡片里套 `SingleChildScrollView`（思考正文、io 卡输出段）时，手指落在卡片上就被内层滚动吃掉，
  外层会话列表一动不动（Flutter 的嵌套滚动不会自动链到外层）。口径：长文本一律走
  `ui/clamped_text.dart` 的 `DsClampedText` —— 按行高折行数截断 + 「展开全文/收起全文」，
  卡片自己不吃手势。**别再用 maxHeight+内滚**去夹长文本；真要夹，先想想这个手势归谁。
  回归用例 `app/test/thinking_tool_row_test.dart` 的「长思考卡片里没有竖直滚动器」。

- `DsTranslateBlock 的子项槽位必须恒定` —— 2026-12-13 00:15 鸿蒙真机红屏：
  `A GlobalKey was used multiple times inside one widget's child list`，栈是
  `BidiText ← _IncrementalMdView ← GptMarkdown ← DsMarkdownView ← DsTranslateBlock`。
  根因：胶囊/译文按条件增删 `Column` 子项，markdown 内部 `SelectableText` 的元素被 retake
  （新旧两个元素同 key）。口径：`Column` 恒为 5 个槽（`t.chipTop`/`t.translatedTop`/`t.body`/
  `t.chipBottom`/`t.translatedBottom`，空位用 `KeyedSubtree(ValueKey)` + `SizedBox.shrink()`），
  **不允许按状态改 child 列表长度**。回归用例 `app/test/thinking_translate_test.dart` 的
  「胶囊/译文显隐不改变子项数量」。

- `「译」胶囊挪到 AI 角标后面 + 长文分段翻译` —— 2026-12-12 用户口径：「把翻译的两个图标移动到红色的 AI 后面；
  另外翻译我没一次成功过」。
  ① 位置：回复正文原来在正文下方另起一行画「译」胶囊（图标 + 译字），现在**内联在 AI 角标右边同一行** ——
  `ui/ai_origin_mark.dart` 的 `aiMarkDirectiveSpan(colors, {tail})` / `aiMarkDirective(colors, {tail})` 把
  `Row[角标, gap, tail]` 包成同一个 `WidgetSpan`；`ui/md_view.dart` 传 `aiMarkTail`；
  `ui/chat_message_items.dart` 的 `_withTranslation` 改成 builder 形式（`Widget Function(Widget? aiTail)`），
  容器是 `ui/translate_block.dart` 的 `DsTranslatedBody`（译文/错误仍渲染在正文下方，错误点一下重试）。
  思考有**两条渲染路径**，都要照顾到：`ThinkingRow`（历史 reasoning 字段）和 **bridge 插入的
  `name='thinking'` 伪工具行**（过程组里那条「思考 · …」，正文是 ioCard）——后者的卡片由
  `process_detail.dart` 的 `_thinkingBody` 画：不显示「输出」标签、段高 420/内边距 16，并套同一个翻译块
  （2026-12-12 用户口径「取消输出两个字、展示的内容区域大点、把翻译加上、上下区域也大点」，
  回归用例 `app/test/thinking_tool_row_test.dart`）。`DsToolRow`/`DsProcessGroup` 为此带 `translator`/`sessionId`。
  思考块的胶囊走 `DsTranslateBlock`（那里没有 AI 角标），**但要 `chipLeading: true` 放在正文上方** ——
  思考全文动辄几千像素，胶囊在底部等于「找不到」（2026-12-12 用户追加「我还想看思考的翻译」），
  译文也紧跟胶囊渲染在原文之前，点完不用往下翻。回归用例 `app/test/thinking_translate_test.dart`。
  ② 翻译为什么一次都不成功（**两层**，2026-12-12 真机 + 本机 curl 定死）：
  a) 宿主偏好默认 `targetLanguage = 'auto'`，内核把它原样拼进 provider 请求 →
     Bing 的 `?to=auto` 实测 **HTTP 400**，宿主再把原因吞成 `Translation failed`。
     官方的语义是「auto 由客户端按界面语言展开」，所以 `bridge/cot_translation.dart` 的
     `resolveTargetLanguage()` 在 `auto`/空串时换成本 `zh-Hans`（英文界面 `en`），
     缓存键也用解析后的语言（切界面语言不复用旧译文）。**别再照抄 `auto` 往下发**。
  b) 宿主 `maxTextChars` 默认 **4000**（客户端兜底常量是 8000），长回复普遍超限 → 旧实现直接回「太长」。
     现在超限时走 `splitForTranslation()`（空行分段 → 句末标点 → rune 硬切，预算取 max×3/4），
     逐段 `kernelCall` 后按 `\n\n` 拼回、缓存整段；任一段失败即整体失败。
  ③ 排障要点：宿主把**所有**失败都包成 `RemoteError('cotTranslation/failed', 'Translation failed')`，
  真实原因（provider/language 没选、网络、超限）到不了客户端 —— 所以 `_translateChunk` 里失败必打
  `DshLog.w('translate 失败: code=… msg=…')`，真机复现先看 dsh.log 这行。
  回归用例：`app/test/translate_block_test.dart` 的「行内胶囊」组、`app/test/cot_translation_split_test.dart`
  （分段 + `resolveTargetLanguage`）。

- `偶发灰块真因：目录跳转把行的 GlobalKey 跨 sliver 搬迁` ——（2026-12-12 21:55/21:56 真机日志定死，
  报告 §12）聊天页正文是**上下两段 `SliverList`**（`center: _centerKey`，`_split` 前后反向/正向生长），
  而每行曾挂一个 `GlobalKey`（`chat_list.dart` 的 `_rowKeys`，供目录跳转量位置）。`_jumpToRow` 一 `jumpTo`，
  同一行就会从一段挪到另一段；框架搬 GlobalKey 时旧 sliver 这一帧没重建 → `finalizeTree` 报
  `Duplicate GlobalKey detected in widget tree`（真机上一次撞 1 把、一次撞 4 把），
  被搬的元素进 `failed` 状态，**那一块就画不出来**：release 是 `#C4C4C4` 灰块，debug 是「渲染出错」红块；
  紧接着 `_jumpToRow` 再对 failed 元素 `findRenderObject()` 抛 `Cannot get renderObject of inactive element`。
  口径：**行上不许挂 GlobalKey**，只用 `ValueKey<String>(row.key)`；要「量得到」某一行就按需遍历元素树
  （`_mountedRows()` 从 `_stackKey` 往下收 `KeyedSubtree`+`ValueKey`，停用元素 try/catch 跳过），
  `_jumpToRow`/`_nearestBuiltIndex` 都走它。同类坑：任何跨 sliver 会换父的 widget 都别用 GlobalKey。

- `偶发灰块（数据侧）：行 key 撞车` —— 2026-12-12 真机（鸿蒙 + 安卓同现）：
  聊天页某块内容偶发变灰（release `#C4C4C4`，debug 是带「渲染出错」文字的红块），滑一下/重开恢复，
  重开还不好只能重启。日志里的**第一条**异常是
  `Duplicate GlobalKey detected in widget tree.`（`while finalizing the widget tree`），
  之后每帧撞 `_InactiveElements.remove … '_elements.contains(element)'` 与
  `Cannot get renderObject of inactive element`。
  机制：`ChatList` 用**行级 GlobalKey** 做目录跳转（`chat_list.dart` 的 `_rowKeys.putIfAbsent(row.key, GlobalKey.new)`），
  而行 key 由 anchor 拼出来（`'ch$anchorSeq'` / `'ar$anchorSeq'` / `'te${turn.start}'`）；
  过渡期「本地回声 + 历史快照」里同一条 user 消息出现两份（同 seq）→ `turnsOf` 切出两个 anchor 相同的轮
  → 两张卡同 key → 同一个 GlobalKey 挂到两处 → 元素停用登记错乱 → 那块画不出来。
  口径（两层）：
  ① `ui/chat_rows.dart` 的 `deriveRows` 末尾必须过 `_dedupe(rows)`（保首条 + `DshLog.w`），
  `ui/chat_list.dart` 建 `_index` 后核对 `_index.length == rows.length` 否则打日志——**新增行类型必须带唯一 key**，
  别用「轮起始 seq」这类可能重复的锚点之外再拼一份；
  ② `bridge/error_capture.dart` 的 `summarize()` 记**前 8 行**（`maxLoggedLines`），
  不能只记首行：`FlutterError` 把关键现场放在 parts 里（Duplicate GlobalKey 会在后续行点名具体 key），
  真机上就是靠这条才拿到唯一线索。
  回归用例 `app/test/chat_duplicate_row_key_test.dart`（还原 `_dedupe` 即红）。

- `file-upload-chunk-accepted 必须结算在途请求` —— 2026-12-12 真机（鸿蒙）：发**文本附件**一直失败，
  界面 30s 后报 `发送失败：请求 file-upload-chunk 超时`，而设备日志里桥明明回了
  `gw <- kind=file-upload-chunk-accepted rid=r141-…`（同一 rid）。
  根因：这帧在桥的 `REQUEST_ID_ECHO_EXCLUDED` 里（注入层不覆盖），requestId 由 handler 自己写进 `data`；
  客户端 `gateway._onFrame` 的该分支只把帧喂给 `FileFrameRouter` 就 `break`，**只有 `default` 才结算 `_pending`**
  → `gateway.request('file-upload-chunk')` 永远等到超时、附件一个都发不出去。
  口径：帧里带 `data.requestId` 的 kind（`file-upload-chunk-accepted`、`file-download-chunk` 一类）
  除了喂归集器，必须再走 `_completeByRequestId(requestId, data)` 结算在途请求；
  新增这类 kind 时先问一句「有没有人用 `request()` 等它」。
  回归用例 `app/test/gateway_upload_test.dart` 的 `_uploadChunkAckTest()`（用 `debugExpect`/`debugIngestFrame` 钩子，
  删掉那行调用即 1s 超时）。

**鸿蒙真机验证（2026-12-10 实跑口径）**：

- 签名：`HAP_KEYSTORE_PWD=dshchat2026 HAP_PROFILE_KIND=debug bash scripts/sign-hap.sh \`
  `app/build/ohos/hap/entry-default-unsigned.hap artifacts/dsh-Chat-<ver>-harmony-debug.hap`
  （p12 口令默认值见 `scripts/harmony-release.sh` 的 `dshchat2026` 回退）；装机
  `hdc -t <serial> install -r <hap>`，启动 `hdc shell aa start -a EntryAbility -b com.dsh.dshchat`。
- 真机当前是 HUAWEI Mate X6（`ICL-AL10`，HarmonyOS 6，`hdc list targets` 的 `3AX0225103005398`）。
- 截图：`hdc shell snapshot_display -f /data/local/tmp/x.jpeg` + `hdc file recv`（没有 `adb screencap`）。
- 交互：`hdc shell uitest uiInput click|swipe|keyEvent|inputText|text`。
  **`inputText`/`text` 对长串不落库**（只进了剪贴板，IME 里会出现「来自剪贴板」chip）——
  长文本（如 `DSH1:` 配置）要「先点中输入框 → `inputText` 把内容塞进剪贴板 → 点 IME 的剪贴板 chip」，
  短串（几十字符）才能直接 `text`。坐标按截图 1080×2440 与预览等比换算。
- **`/data/local/tmp` 禁 exec**：往那儿推自己编的 ELF 会 `Permission denied`，
  所以「用 shell 跑一个小 harness 验 `.so`」这条路在鸿蒙上不通；验 FFI 只能走 App 自己的入口。
- **Rust 的 `println!` 不进 hilog**：鸿蒙端 `[ffi] ...` 日志看不到，判断隧道有没有起来要看
  Dart 侧（`[iroh] 隧道已建立` / 设置页「已连接 http://127.0.0.1:<port>」，端口落在回环上就是走隧道）。
- 鸿蒙 iroh 整链已验证（2026-12-10）：DSH1 带 ticket → 设置开关打开 → 连接页显示
  `已连接 http://127.0.0.1:43777`（回环 = 隧道），会话列表/桥版本都从隧道取到。
- 桥侧对齐：`/manage/*` 在 Cloudflare 隧道运行时会返回 `TUNNEL_MODE_ADMIN_DISABLED`；
  临时造配对码可直接写 `workspace.sqlite` 的 `pairings` 表（`code_hash = sha256(去非字母数字并大写)`，
  `roots_json` 必须是 `roots.id`）再 `POST /api/v1/pairings/exchange`。
- `iroh` 隧道在桥侧会自己停（`/manage/iroh/status` 的 `running=false`），
  重新 `POST /manage/iroh/start` 后 ticket 才有值（第一次读可能还是 null，再读一次）。

**Flutter-OH 构建坑位（`app/ohos/`，2026-11-25 实跑踩出，全部已修）**：

- `ohos SDK 必须 API 26` —— API 18 编不过；本机装 `tools/ohos-sdk`（HarmonyOS 26.0.0.105）。
  社区包布局是 `ohos-sdk/{bin,ohpm,hvigor,tool/node,sdk}`，**不是**官方文档写的 `tools/ohpm/bin`。
- `OH-Flutter 没有 linux-x64 定制 Dart SDK`（**1.3.x 及更早的历史坑，1.4.3 起已解决**）——
  旧版 `bin/internal/dart-sdk-url.ohos` 只发 darwin-arm64 / windows-x64 / linux-arm64，官方
  Release 上 `dart-sdk-linux-x64-ohos.zip` 全 404，本机 x86_64 Linux 只能把 `dart-sdk-linux-x64.zip`
  条目改指 CPF engine 的
  `https://flutter-ohos.obs.cn-south-1.myhuaweicloud.com/flutter_infra_release/flutter/d55dc4bdf08dd31de6cb88fd8e56c8bccea7656b/dart-sdk-linux-x64.zip`
  （含 `Abi.ohosArm*`，否则编译 flutter_tools 报 `Error: Member not found: 'ohosArm'`）。
  **1.4.3 的 Release 直接提供 `dart-sdk-linux-x64-ohos.zip` 与 `dart-sdk-ohos-linux-x64.zip`，
  清单和 `update_dart_sdk.sh` 都已适配 Linux x64，新版宿主不再需要改清单或手拷运行时。**
  **但 CI 与老 glibc 宿主仍要覆盖**：官方 1.4.3 的 linux-x64 Dart SDK 由较新工具链构建
  （实测引用 `GLIBC_2.29/2.38/2.43`），UOS 20（glibc 2.28）上 `dart --version` 直接报
  `version 'GLIBC_2.43' not found`；而且 v1.0.60 的 GitHub Android job 用官方工件时
  AOT 报 `gen_snapshot ... exit code 254`。口径（2026-12-11）：`scripts/ci/setup-flutter-oh.sh`
  在 Linux x64 上**始终**把 `dart-sdk-linux-x64.zip`、`ohos-arm64-{release,profile}/linux-x64.zip`
  三键指回 CPF `d55dc4bd…` 工件（与本机验证一致），macOS arm64 走 SDK 自带地址；
  这类机器还要把 `bin/cache/dart-sdk/bin/{dartaotruntime,snapshots/frontend_server_aot.dart.snapshot}`
  拷到 `bin/cache/dart-sdk-ohos/`（1.4.3 的 `dart-sdk-ohos-linux-x64.zip` 已含 Linux 运行时，缺时再拷）。
- `cp -a 进已存在目录会嵌套` —— 换 dart-sdk 前先 `rm -rf`，否则变成 `dart-sdk/dart-sdk`，bootstrap 仍报
  `Member not found: 'ohosArm'`。
- `dart-sdk-ohos 是 macOS 二进制`（1.3.x 历史坑；1.4.3 起 Linux x64 用 Release 里的
  `dart-sdk-ohos-linux-x64.zip`，不再需要手拷）—— 旧版 `bin/cache/dart-sdk-ohos/bin/dartaotruntime` 是 Mach-O arm64，
  在 Linux 上当脚本执行报 `Syntax error: Unterminated quoted string` → `Target kernel_snapshot_program failed`。
  解法：把 `bin/cache/dart-sdk/bin/dartaotruntime`（Linux x64 ELF）拷过去覆盖。
  `bin/cache/dart-sdk-ohos/bin/snapshots/frontend_server_aot.dart.snapshot` 同理（macOS 版报
  `Architecture mismatch`），也要从 `bin/cache/dart-sdk/bin/snapshots/` 拷 Linux 版。
- `release 要补 product 版 patched SDK` —— AOT 构建要 `artifacts/engine/common/flutter_patched_sdk_product/`
  （含 `platform_strong.dill`），缺了报一串次生错（`dart:async is not available`、`Type 'Color' not found`）。
  下载 URL **不带 `common/` 这一层**（带 404、不带 206）。
- `HAP 构建默认要签名` —— `flutter build hap` 会卡在「Auto-signing: AGC login required」。
  验证一律加 `--no-codesign`（产物 unsigned，不上架）；本地签名用
  `scripts/sign-hap.sh`（备用流程，材料在 `harmony/signing/`）。
- `上架用 .app 不是 .hap` —— 上架包是 `.app`。**主流程**：`scripts/harmony-release.sh`
  （skill `hmos-connect-api-cli-skill` v1.1.4 + hvigor `assembleApp`，出发布证书签名的 .app，
  可 `--upload` 上传 AGC、`--submit` 提交审核）；旧 `scripts/sign-hap.sh` 降为备用。
  坑：`build-profile.json5` 口令必须用 skill 的 `provision encrypt-pwd` 换 hex
  （明文 → `00303116 ... less than 32`）；`harmony/signing/material` 缺失 → `00308018 ENOENT`；
  skill CLI 要在**工作区根** `/media/wangke/OFFICE/workspace` 下跑（凭证在那儿）；
  `-p buildMode` 必须**驼峰** `release`。
- `AGC 在架应用不能换包` —— 应用已上架（`app-info.releaseState == 4`）后，正式通道
  `upload file -r 1` 会回 `204144743 app state can not be modified!`；只能走**测试分发
  （公开测试）**：`upload -r 6`（只传 OBS）→ `test version-create --test-type 4`
  → `test pkg-add` → `test version-update`（绑 `pkgId` + `appInfo.{registeredIdType,
  registeredIdNumber}` 实名 + `openTestInfo.{startTime,endTime,testTaskInfo.publicTestInstallLimit}`）
  → `test version-submit`。少给实名或配额会被 `204144692` 挡下（错误文案见
  `docs/project/RELEASE.md` §5 的对照表）。
- `AGC 资质与素材的四个坑`（2026-12-08 实跑，详见 `docs/project/RELEASE.md` §5.1）：
  ① 资质文件**不收 PDF**（`204144788`），《安全评估报告》要逐页渲染成 JPG 再传；
  ② `qual-update` 只在任务 `state=0` 可用，`state=1` 先 `qual-cancel` 退回再改；
  ③ `app-info-update` 只传部分字段会把 `kindMainTag`/`kindSubTags` 清成 `-1`/`[]`，
  必须带 `parentType=13` + `harmonyChildType=10000000` + 原分类标签（`15000007`/`[15000005]`），
  否则提交报 `204144692 ... no main tag`；
  ④ 商店截图要 **1080×1920**（真机 1080×2400 用 `app/build/agc2026/compose.py` 合成），
  图标用包内 `app/ohos/entry/.../media/icon.png`，传完回读 sha256 校验。
- `上游 Flutter 编不过 ohos fork` —— `TargetPlatform.ohos` 只在 Flutter-OH SDK 里有；
  用上游 SDK 编 material_ui 的 ohos fork 会挂在 `case TargetPlatform.ohos:` → **三端必须统一用 `tools/flutter-oh`**。
- `material_ui 穷尽 switch` —— pub.dev 的 material_ui 1.11.1 / cupertino_ui 1.1.7 有 89 处
  `TargetPlatform.ohos` 引用缺口（material_ui 72 + cupertino_ui 17，都是穷尽
  `switch (platform)` 里缺的分支；与 §10 的 89 处是同一口径）→ 鸿蒙端编译失败。已切 CPF ohos fork
  （`gitcode.com/CPF-Flutter/flutter_packages.git` ref `oh-3.47.7-dev`，走 `dependency_overrides`）。
  gpt_markdown 也有一处穷尽 switch，已 vendor 打补丁（`app/vendor/gpt_markdown/README.dsh.md` 记了原因）。

- `Android 构建链版本线` —— Flutter 3.50 的 `DependencyVersionChecker` 校验三件套：warn 线
  Gradle 9.5.0 / AGP 9.3.1 / KGP 2.4.20（error 线分别是 9.3.1 / 9.1.1 / 更低）。2026-12-11 已升到
  Gradle 9.5.0（`app/android/gradle/wrapper/gradle-wrapper.properties`，腾讯镜像）+ AGP 9.3.1
  + KGP 2.4.20（`app/android/settings.gradle.kts`）；Kotlin 2.4.10 的警告即来自这里。
  **本机 `tools/flutter-oh/packages/flutter_tools/gradle/settings.gradle.kts` 已补阿里云镜像**
  （mavenCentral / plugins.gradle.org 直连慢或 TLS 被切断；这是本地 SDK 文件，CI 不读、不受影响）。
