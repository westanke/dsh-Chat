# 版本历史与旧版说明（HISTORY）

> 回答：**以前哪个版本做了什么、旧内核/旧桥怎么回退、哪些历史细节已从 README 迁出**。
> 面向当前版本的安装与使用看仓库根 [`README.md`](../../README.md)；发版流程看 [`RELEASE.md`](RELEASE.md)。

## 版本里程碑

| 版本 | 日期 | 要点 |
|---|---|---|
| 3.4.0+86 | 2026-12-29 | 适配 DSH 0.4.0-rc.1 与 bridge 4.5.2：消费环境三帧（`workspace-environments-v1`）、`roots-list` / `root-resolve` 帧（仅老桥回退 REST）；删除 6 条退役 REST 死回落（questions / subagent-history / renameWorkspace / agent-presets / select-agent-preset / plugin-inventory）；手机端 `user/message` 注入上下文改为默认折叠块（`context_source.dart` + `context_message_item.dart`）；`kernel_compat.dart` 增加 4.5.2 / 0.4.0-rc.1 判定 |
| 3.3.1+85 | 2026-12-28 | iOS 设备工具通道与 iroh 进程内隧道补齐；修复 `@` 目录失效根与 `/skill` 技能行不加载 |
| 3.3.0+84 | 2026-12-27 | 接入补齐矩阵 ①–⑦：手机端 Git / GitHub PR 设置页与六项能力协议层 |
| 3.2.2 | 2026-12-25 | 404 按 `error.code` 区分并清理 3.0 过期授权文案 |
| 3.2.1+82 | 2026-12-22 | 全端文件打开/分享按扩展名回补类型 |
| 3.2.0+81 | 2026-12-22 | 设置页全量展示能力位并支持用户开关 |
| 3.1.1+80 | 2026-12-21 | 连接路径 IPv6 优先于 VPN；会话面板移除残留 GlobalKey |
| 3.1.0+79 | 2026-12-21 | 比扬云虚拟网 TUN（Android 真机实测完成；鸿蒙同版打通） |
| 3.0.8+78 | 2026-12-20 | 比扬云四轮真机排障闭环（节点解析、记住账号、TUN 字段、鸿蒙虚拟网流量） |
| 3.0.0+70 | 2026-12-17 | major：要求 bridge 3.0.0 / DSH 0.3.0-rc.1；移除权限 scope 展示（配对即全权限） |
| 2.0.0+66 | 2026-12-13 | 协议适配 bridge 3.0.0 线（`hello.protocol=3`） |
| 1.0.36 | 2026-11-25 | 三端 Flutter-OH 落地、iOS 原生桥起步 |
| 1.0.0 | 2026-11-04 | 首个发布版本 |

更细的逐版本提交记录见 Gitee Releases 与仓库标签（`v1.0.0` … `v3.4.0`）。

## 旧版本回退建议

- **DSH 内核 < `0.3.0-rc.1`**：本版（3.4.0）要求协议基线 bridge 3.0.0，其下界即内核 `0.3.0-rc.1`；
  仍低于该内核的部署**建议使用上一版本 `v1.0.64`**，不要升级到本版。
- **DSH 内核 0.2.x + bridge 2.29.0**：桥 2.29.0 起 `engines.dsh` 抬到 `>=0.3.0-rc.1 <0.4.0`，
  内核 0.2.x 必须留在桥 2.28.0（`kernelTooOldForBridge` 会提示，并给出回退目标 `2.28.0`）。
- **DSH 内核 0.4.0+ + bridge < 4.5.2**：桥 4.5.0 之前把 `engines.dsh` 钉死 `<0.4.0`，会被内核预检拒绝加载；
  需升级桥或回退内核（`kernelTooNewForBridge` 提示，最小桥版本 `4.5.2`）。
- 协议与内核门槛的权威说明以 bridge 仓 README 为准。

## 兼容性演进（背景）

- 最早的客户端对接 bridge 2.10.0 / 协议 v3；bridge 3.0.0 起 REST 大面积退役（工作区写、Agent 预设、
  插件清单、提问清单、子会话历史、大消息发送等全部改为 `/ws/mobile` 帧），客户端 2.0.0 起按
  协议基线 bridge ≥ 3.0.0 对齐。
- 3.4.0 起消费 bridge 4.5.2 的环境三帧与 roots 帧（能力位 `workspace-environments-v1` 门控），
  删掉 6 条退役 REST 死回落；旧桥仍可连接，新能力按能力位/帧清单隐藏。
- 剩余 REST 例外只有少量字节与目录路由（`/roots/{id}/content`、`/attachments/{id}`、
  `/image-handoff`、`/roots/{id}/entries` 目录页），以及老桥（<3.0）时 `roots-list` /
  `root-resolve` 帧不认才回退的 `/roots`、`/roots/resolve`。

## 比扬云（BeyondTunnel）虚拟网时间线

从研究包解析到 v3.0.8 打通的完整时间线见
[`比扬云接入日志.md`](比扬云接入日志.md)：连接页可建 100.64 网段 TUN，桥的虚拟地址参与同样的
探活择优；Android 在 v3.1.0 安卓实测完成，鸿蒙同版真机打通。

## 多服务端（≥ 2.27.0）

同一 Gitee 账号下挂多台桥时，连接页会列出全部机器（名字 / 桥版本 / 地址数 / 更新时间）。
**要看到账号下全部机器，每台桥都需要 ≥ 2.27.0**；没升级的桥仍走老的单文件路径，客户端会自动去重。

## 应用名与平台历史

- v1.0.36 及更早的 HAP 桌面名仍是 `dshchat`；v1.0.37 起已改为 `DSH Chat`。
- iOS 原生桥与设备工具通道已实现、CI 构建未签名 IPA 通过，但**未在 iPhone 真机验收**；
  iOS 不允许 App 内安装，更新只提示 App Store。
- 鸿蒙 release HAP 用发布证书签名时，部分设备会报
  `signature verification failed due to not trusted app source`；正式分发需 AGC 证书/Profile。
  旧的 ArkUI 原生版 `harmony/` 已于 2026-11-27 移除，只保留本机签名材料（不入库）。
