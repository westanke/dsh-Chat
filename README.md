# dsh-Chat

<p align="center">
  <strong>手机远程操控 DeepSeek Harness：看会话、继续聊、点审批、管文件，无需公网 IP。</strong><br>
  原生客户端，Android / iOS / 鸿蒙一套 Flutter 代码；连上你自己的
  <a href="https://github.com/westanke/dsh-remote-bridge">dsh-remote-bridge</a>，
  对话、会话、文件都留在本机。
</p>

<p align="center">
  <img src="assets/promo-16x9.png" alt="dsh-Chat 客户端主界面与设置页（示意）" width="100%">
</p>

<p align="center">
  <a href="https://gitee.com/westanke/dsh-Chat/releases/tag/v3.4.0"><code>下载 v3.4.0 · APK / HAP</code></a>
</p>

<p align="center">
  <a href="./README.en.md">English</a> ·
  <img alt="Version" src="https://img.shields.io/badge/version-3.4.0-087f8c">
  <img alt="License" src="https://img.shields.io/badge/license-AGPL--3.0-2da44e">
  <img alt="Platforms" src="https://img.shields.io/badge/platform-Android%20%7C%20iOS%20%7C%20HarmonyOS-586069">
  <img alt="Built with Flutter" src="https://img.shields.io/badge/built%20with-Flutter-02569B">
  <a href="https://github.com/westanke/dsh-Chat/actions/workflows/ci.yml"><img
     alt="CI" src="https://github.com/westanke/dsh-Chat/actions/workflows/ci.yml/badge.svg"></a>
</p>

`dsh-Chat` 是 [`dsh-remote-bridge`](https://github.com/westanke/dsh-remote-bridge) 的手机客户端：
同网段直连、出门走中继或隧道，不用公网 IP，也不用开路由器端口；看会话、接着聊、点审批、管文件，
流式输出与工具调用实时同步。会话、历史与文件元数据全部走 WS `/ws/mobile` 帧（`dsh-mobile-v1` 子协议，
`hello.protocol=3`），只有少量字节路由（`/roots/{id}/content`、`/attachments/{id}`、`/image-handoff`、
`/roots/{id}/entries` 目录页）仍是 REST 例外；本仓**只消费协议**，协议事实来源在 bridge 仓的 `docs/api/`。

**它适合谁**：把 DSH 当主力工具、又不想被“必须坐在电脑前”绑住的人。手机只负责显示和输入，
会话、工作区与文件都留在你自己的机器上；bridge 默认只监听回环地址，不会因为装了客户端就暴露机器。

**边界**：本工程是独立的客户端实现，不连接任何官方服务器，不复用官方图标、字体或二进制资源；
品牌触点（启动页标记、显示名、包名）全部是本工程自己的。设计基准见
[`docs/design-tokens.md`](docs/design-tokens.md)。

## 实际效果

<p align="center">
  <a href="assets/screenshots/chat.png"><img src="assets/screenshots/chat.png" width="270" alt="新会话：工作目录、建议卡片与输入条"></a>
  <a href="assets/screenshots/sessions.png"><img src="assets/screenshots/sessions.png" width="270" alt="会话抽屉：搜索、分组、运行中/待确认/未读筛选与已归档开关"></a>
  <a href="assets/screenshots/settings.png"><img src="assets/screenshots/settings.png" width="270" alt="设置页：六类折叠分区"></a>
</p>

左：新会话页，工作目录、建议卡片与输入条；中：会话抽屉，搜索、日期分组与筛选；右：设置页六类折叠分区。
三张均为整屏等比缩放，未裁切；截图来自 HarmonyOS 真机（API 26），未验证的功能不会被写成“已完成”。

## 它能做什么

- **流式对话**：`chat.message.delta` 增量渲染 → `committed` 后重拉历史；外部端写入也会防抖刷新。
- **Markdown**：标题、嵌套/任务列表、代码块（Atom One Light 高亮 + 语言标签 + 复制）、表格、
  引用、行内与块级公式、链接角标，全部按 token 映射。
- **工具调用与过程组**：官方口径的工具行标题、参数摘要、五态与专属详情视图；连续调用收成一行，
  四档展示由设置驱动；轮尾一行 `已完成 · 用时 X` / `处理失败`。
- **思考流**：呼吸光点环 + 三行实时窗口，正文开始后收成首行摘要，点一下展开全文。
- **改动与产出**：每轮结束补「改动了 N 个文件」（逐文件 `+N −M`，点开进 diff 页）与
  「生成了 N 个文件」（缩略图 + 类型说明，可复制路径/分享）。
- **输入条**：一次最多 6 张图片、`@` 引用工程文件与历史会话、`/` 斜杠命令、常驻任务条；
  **草稿按会话各自保留**，切走再切回来还在。
- **上下文注入可见**：模型收到的 runtime-context / skill-catalog 等注入上下文显示为默认折叠的
  「上下文 · <kind>」块，点开看正文。
- **等待与重试可见**：首 token 前三个跳动的点；内核重试时出现可展开的「已重试模型请求（1/5）」行。
- **连接与重连择优**：局域网 / 虚拟网（Tailscale 等）/ Cloudflare 隧道 / IPv6 直连都可作候选端点，
  重连前逐个探活选最快的；退避 1→2→4→8→16s 封顶 30s。**iroh 隧道**（实验性）打洞直连，打不通经中继。
- **多服务端与设备能力**：同一 Gitee 账号下多台桥可列出、切换主机；本地通知、TTS、系统分享、
  相册选图、打开文件、深色模式与抽屉；Android 支持 App 内下载更新。

## 支持的平台与当前状态

| 平台 | 现在到哪一步 |
|---|---|
| **Android** | **已真机验证**：配对（含 Gitee 令牌自动发现服务端）、自动重连、流式对话、Markdown、工具行五态与详情、过程组四档、思考预览、提问卡、抽屉、深色模式、分享；比扬云虚拟网与 iroh 均实测 |
| **iOS** | 原生桥已补齐 IANA 时区、私有目录、通知、TTS、分享、选图、打开文件、设备工具通道；CI 已构建出未签名 IPA。**未在 iPhone 真机验证**；安装/更新走 App Store |
| **HarmonyOS** | **Flutter-OH 版已真机验证**（API 26，HUAWEI Mate X6）：配对、聊天、会话、分享、TTS、选图、通知与点击回跳均通过；比扬云虚拟网与 iroh 进程内隧道已打通。正式 release HAP 需 AGC 正式签名 |

当前版本：`app/pubspec.yaml` 为 `3.4.0+86`，tag `v3.4.0`（minor：适配 DSH 0.4.0-rc.1 与 bridge 4.5.2 —— 环境三帧 / roots 帧消费、上下文折叠块、删除 6 条退役 REST 回落；配合桥 ≥ 4.5.2，旧桥可连但新能力按能力位隐藏）。

协议基线：**bridge ≥ 3.0.0**（子协议 `dsh-mobile-v1` / `hello.protocol=3`），DSH 内核下限 **`0.3.0-rc.1`**；
DSH 0.4.0 内核需 bridge ≥ 4.5.2。内核仍低于 `0.3.0-rc.1` 的部署建议使用上一版本 `v1.0.64`，旧版本回退与
兼容性说明见 [`docs/project/HISTORY.md`](docs/project/HISTORY.md)。协议与内核门槛的权威说明见 bridge 仓 README。

未验证的功能不会被写成“已完成”。真机截图是唯一验收证据。

## 下载安装

最新版 **v3.4.0**（Gitee 主站；GitHub 镜像同步同一 tag）：

| 产物 | 大小 | SHA-256 |
|---|---|---|
| [APK](https://gitee.com/westanke/dsh-Chat/releases/download/v3.4.0/dsh-Chat-v3.4.0.apk) | 18,752,363 字节 | `ff7fe7d33c8112ce0e2e9a21d88fa43556c6d83ecc0cbad85193d64c7d71fe90` |
| [HAP](https://gitee.com/westanke/dsh-Chat/releases/download/v3.4.0/dsh-Chat-v3.4.0-unsigned.hap) | 46,480,558 字节 | `b28627ed3aad60768f485ec728a15fdf36027772b5e8e096c3d9d86912f4fd7b`（未签名，本机验证用） |
| [APP](https://gitee.com/westanke/dsh-Chat/releases/download/v3.4.0/dsh-Chat-v3.4.0-harmony.app) | 21,748,663 字节 | `bedc5d3f3e4e8701b532840cd61f95c3826f7f113cbcda24112577522466e0cd` |

- Android：直接安装 APK；部分机型会弹风险拦截页，勾选确认后继续。
- HarmonyOS：`.app` 是上架包（发布证书签名，AppGallery 侧发布）；`.hap` 是安装包，需设备信任的签名，
  开发机可用 `scripts/sign-hap.sh` 生成 debug 签名包。
- iOS：暂不提供 App Store 包；可按下方“从源码构建”在 macOS / GitHub Actions 出未签名 IPA。
- 历史版本与全部 SHA 见 [Gitee Releases](https://gitee.com/westanke/dsh-Chat/releases)
  与 [GitHub Releases](https://github.com/westanke/dsh-Chat/releases)。

> 版本号以 [`app/pubspec.yaml`](app/pubspec.yaml) 的 `version` 为准。

## 第一次使用

1. 在桌面端安装并启用 [`dsh-remote-bridge`](https://github.com/westanke/dsh-remote-bridge)
   （协议基线 **≥ 3.0.0**，子协议 `dsh-mobile-v1` / `hello.protocol=3`；DSH 0.4.0 内核需 bridge ≥ 4.5.2），
   打开「手机设置 → 远程访问」。
2. 手机打开 dsh-Chat，进入「连接到 DSH Bridge」页，填 bridge 地址
   （局域网形如 `http://<主机地址>:3090`，IPv6 写成 `http://[<IPv6>]:3090`；Android 也可用
   `adb reverse tcp:3090 tcp:3090` 后填 `http://127.0.0.1:3090`）。
3. 粘贴桌面端生成的一次性配对码，点「配对并连接」。配对成功后凭证落本地，之后自动重连。
4. 如果桌面端开了「会合服务」（`手机设置 → 公网服务 → 会合服务`），也可以第 2、3 步一起省掉：
   点「用 Gitee 账号自动获取地址」，登录同一个 Gitee 账号，App 自己拉地址、自己配对；账号下有多台桥时
   会先让你选一台。

## iroh 隧道（实验性，不需要公网 IP）

IPv6 直连、Cloudflare 隧道、端口映射都要求「外面能进来」。iroh 反过来：两边都主动往外打洞。
手机只有 4G/5G、家里宽带是运营商 CGNAT、又没有公网 IPv6 时用它。

1. 电脑侧：DSH WebUI「手机设置 → iroh 隧道」打开开关（桥会自动确保 `iroh-serve` 就位并校验）。
2. 手机侧：「设置 → 连接与设备 → iroh 隧道」打开开关，**不用填任何东西**；连接时 App 在进程内起隧道，
   把 `127.0.0.1:<port>` 当作桥地址 —— 之后 WS/REST 全部走这条隧道，协议层没变。
3. 判断走没走隧道：设置页「已连接」后是 `127.0.0.1:<port>` 就是隧道；隧道起不来自动回落地址表。

三种中继模式：公共中继（默认，n0 托管、海外节点为主）／自建中继（必须 `https://`）／关闭中继（只走直连）。
Android 走 JNI、鸿蒙与 iOS 走 `dart:ffi`，三端都是**进程内**；iOS 由 `scripts/build-iroh-ios.sh` 编出静态库。

## 远程访问：IPv6 直连（可选）

手机不在家里局域网时，有两条路进 bridge：`dsh-remote-bridge` 自带的 Cloudflare 隧道，或**家宽 IPv6 直连**。
要点：光猫上网连接须为 **IPv4/IPv6 双栈**；光猫只放行 bridge 的 TCP 3090 并保持 **IPv6 防火墙启用**；
把电脑 IPv6 后缀固定下来；连接页填 `http://[<电脑 IPv6>]:3090`（带方括号）。
完整的操作步骤、光猫菜单对照表与安全提醒见 [`docs/project/IPV6.md`](docs/project/IPV6.md)。

## 从源码构建

需要 Flutter-OH `3.50.0+ohos-1.4.3`、Android SDK、JDK 17；构建鸿蒙包还需要 HarmonyOS SDK API 26。仓库不附带这些 SDK。

```sh
cd app
flutter pub get             # 依赖变更后必跑
flutter analyze             # 提交前必绿
flutter test                # 全量 flutter test

flutter build apk --release --target-platform android-arm64
flutter build hap --release --no-codesign   # 鸿蒙 HAP（未签名）
```

- Flutter 必须用 **Flutter-OH**。上游 stable 没有 `TargetPlatform.ohos`，material_ui/cupertino_ui 的 ohos fork 编不过。
- iOS 在 macOS 上：`flutter build ios --release --no-codesign`，再把 `Runner.app/Payload` 压成未签名 IPA；
  CI 的 `macos-15` job 已走通。

## 文档

| 文件 | 记的是 |
|---|---|
| [`AGENTS.md`](AGENTS.md) | 工程宪法，改任何东西之前先读 |
| [`docs/STRUCTURE.md`](docs/STRUCTURE.md) | 目录与文件清单、协议引用、踩过的协议坑 |
| [`docs/design-tokens.md`](docs/design-tokens.md) | 颜色/字号/间距的唯一事实来源 |
| [`docs/project/README.md`](docs/project/README.md) | 项目文档索引与待建清单 |
| [`docs/project/RELEASE.md`](docs/project/RELEASE.md) | 三端构建、签名、发布与回读流程 |
| [`docs/project/PITFALLS.md`](docs/project/PITFALLS.md) | 坑位台账（触发词即标题） |
| [`docs/project/HISTORY.md`](docs/project/HISTORY.md) | 版本里程碑、旧版本回退与兼容性演进 |
| [`docs/project/IPV6.md`](docs/project/IPV6.md) | IPv6 直连完整操作指南 |

## 已知限制

- **iOS 未真机验收**：原生桥与设备工具通道已实现、CI 构建通过，但通知点击、TTS 音质、相册/日历/定位等仍需
  iPhone 实机确认；iOS 不允许 App 内安装，更新只提示 App Store。
- **鸿蒙正式签名**：release HAP 用发布证书签名时，部分设备会报
  `signature verification failed due to not trusted app source`；正式分发需 AGC 证书/Profile。
- **工具链锁定**：三端共用 Flutter-OH SDK；不要用上游 stable 替换，否则 ohos fork 依赖编译失败。
- **更新方式**：只有 Android 支持 App 内下载安装；iOS / 鸿蒙走各自应用商店。

## 仓库地址

| 站点 | 地址 | 说明 |
|---|---|---|
| Gitee | <https://gitee.com/westanke/dsh-Chat> | 主站 |
| AtomGit | <https://atomgit.com/westanke163/dsh-Chat> | 备站 |
| GitHub | <https://github.com/westanke/dsh-Chat> | 自动镜像从站，不手工推送 |

## 姊妹仓库

- [`dsh-remote-bridge`](https://github.com/westanke/dsh-remote-bridge) —— 本仓的上游，桌面端插件
  （WS 帧 + 少量 REST 字节路由 + 手机设置面板）；协议与最低版本要求以它为准（协议基线 ≥ 3.0.0 / `hello.protocol=3`，
  DSH 0.4.0 内核需 ≥ 4.5.2）。
- [`dsh-companion`](https://github.com/westanke/dsh-companion) —— 同生态的 Kotlin/Compose 客户端，
  与本仓共用同一套 bridge 协议；**已停止维护更新**，仅作历史参考。

## 许可证

[GNU Affero General Public License v3.0](LICENSE)。
