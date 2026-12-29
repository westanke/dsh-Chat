# DeepSeek 官方设计基准（Web CSS + App 6.2" 实测）

> 来源：`ref/main.pretty.css`（官方 Web 权威 token）+ `ref/md-shot-*.png`（vivo V2080A 1080x2400 density 3.0 实测取色）。
> App 与 Web 数值一致处直接采用；不一致处以 App 实测优先（我们复刻的是 App）。
>
> 注：文中标注 `harmony/...` 的落点属于已移除的 ArkTS 原生版（2026-11-27 移除），
> 仅作历史记录；Flutter 三端（Android/iOS/鸿蒙）当前落点见 `app/lib/design/`。

## 1. 色彩

### neutral-bluish 静态色阶
| 档 | 值 | 档 | 值 |
|---|---|---|---|
| 00 | #ffffff | 750 | #43454a |
| 50 | #f9fafb | 800 | #353638 |
| 60 | #f5f6f7 | 850 | #2c2c2e |
| 75 | #f1f3f5 | 875 | #232324 |
| 100 | #ebeef2 | 900 | #1b1b1c |
| 150 | #e9ecf2 | 950 | #151517 |
| 200 | #e1e5ee | 1000 | #0f1115 |
| 300 | #cfd3d6 | 400 | #adb2b8 |
| 500 | #979da6 | 600 | #81858c |
| 700 | #61666b | | |

### deepseek 品牌色（实测 + CSS）
- brand-primary 浅 #3964fe（deepseek-500）/ 暗 #5686fe（deepseek-450）
- 用户气泡 bubble 浅 **#edf3fe**（App 实测，即 deepseek-50）/ 暗 neutral-850
- 气泡高亮 highlight 浅 deepseek-200 / 暗 750
- App 端正文链接实测 **#426efe**（1000px 采样）；Web 链接用 brand-text #3964fe。Flutter 用 #426efe。

### 语义别名（浅 / 暗）
| alias | 浅 | 暗 |
|---|---|---|
| bg-base | 00 #fff | 950 #151517 |
| bg-layer-1 | 00 | 875 #232324 |
| bg-layer-2 | 00 | 850 #2c2c2e |
| bg-layer-3 | 00 | 800 #353638 |
| bg-overlay | 150 | 750 |
| bg-mask-1 | rgba(0,0,0,.24) | rgba(0,0,0,.5) |
| border-l1 | rgba(0,0,0,.04) | rgba(255,255,255,.06) |
| border-l2 | rgba(0,0,0,.10) | rgba(255,255,255,.12) |
| border-l3 | rgba(0,0,0,.12) | rgba(255,255,255,.16) |
| border-l4 | rgba(0,0,0,.16) | rgba(255,255,255,.20) |
| label-primary（正文） | 1000 #0f1115 | 50 #f9fafb |
| label-secondary | 700 #61666b | 300 #cfd3d6 |
| label-tertiary | 600 #81858c | 400 #adb2b8 |
| label-caption（blockquote 线） | 400 #adb2b8 | 600 #81858c |
| markdown-inline-code bg | 100 #ebeef2 | 850 #2c2c2e |
| markdown-code-block bg | 50 #f9fafb | 900 #1b1b1c |
| markdown-code-block-banner bg | 50 #f9fafb | 850 #2c2c2e |
| markdown-citation bg | 100 #ebeef2 | 800 #353638 |
| placeholder | 60 #f5f6f7 | 850 |
| specific-input-major | 00 | 850 |
| specific-sidebar-fill | 50 | 900 |

- App 实测正文墨色 #191b23 ≈ 抗锯齿后的 1000；取 1000。
- App 代码块语法高亮 = **Atom One Light**：keyword #a626a4、string #50a14f、function/entity #e45649、number/literal #4078f2、comment #a0a1a7、plain #383a42。
- 代码块暗色文字 #e3eaf2、暗选区 #3c526d。
- 表格边框 App 实测 #dcdcdc ≈ border-l2（rgba(0,0,0,.1) on #fff）。
- blockquote 竖线：App 实测 4px 物理宽 ≈ 1.3dp→取 2dp、色 #e5e5e5 实测（Web 用 label-caption 400 #adb2b8）；App 更浅 → 用 #e5e5e5。

## 2. 字体（Web 权威 + App density 3.0 实测验证）
| 用途 | 字体 |
|---|---|
| 正文 family | "quote-cjk-patch","Inter",system-ui,… → Flutter 用系统默认 + Inter 优先 |
| code family | Menlo, Monaco, Consolas, "Cascadia Mono", "Ubuntu Mono", "DejaVu Sans Mono", monospace → Flutter 用 monospace |

| token | 值 |
|---|---|
| md-h1 | 700 24/34 |
| md-h2 | 700 22/32 |
| md-h3 | 700 20/30 |
| md-h4 | 600 16/28 |
| md-base | 400 16/28（strong 600 16/28） |
| md-table | 400 15/25（head 500 15/25） |
| md-small（思考流） | 400 14/24（strong 600 14/24） |
| md-code（行内） | 400 14/22 mono（.875em） |
| md-code-block | 400 13/22 mono |

App 实测墨迹高（density 3.0）：H1 71px、H2 61px、H3 57px、正文 45px —— 与上表完全吻合（24/22/20/16 sp）。

## 3. Markdown 布局（Web 权威）
- h1-h3 margin: 32px 0 16px；思考流内 h* margin 12px 0。
- p 段落 margin：默认 0（.ds-markdown-paragraph 自身无 margin，块间距由 line-height + 相邻 margin 决定）；li:not(:first-child) margin-top 6px；li>ul/ol margin-top 4px；li::marker color label-secondary。
- pre margin: 16px 0。
- 行内 code：radius 6px、padding 0 5px、font .875em、bg inline-code(100/850)。
- 表格：th 下边框 border-l3、td border-l2、padding 10px 16px、min-width 100px、max-width min(30vw,320px)、cell font 15/25。
- blockquote：左 2px 线 + padding-left 14px、margin 16px 0 0（App 实测 padding-left ≈ 14dp ✓、线宽 2dp、margin-top 16dp ✓）。
- cite 引用角标：11px/14px、radius 6px 6px 6px 0、bg markdown-citation、top -5px。
- .md-code-block margin 16px 0。
- 代码块 banner：语言标签 13px + 右侧「复制」按钮（App 实测 banner 与 body 同色 #fafafa ≈ 50）。

### 3.1 代码块 / 表格 App 像素精测（ref/md-shot-3-code.png、md-shot-4-table.png @1080x2400 / 3.0x）
| 项 | 实测 px | 换算 dp | 说明 |
|---|---|---|---|
| 代码块左边界 | x=66 | 22 | 与 MD 内容左边距一致 |
| 代码块右边界 | x=1018 | 339.3 | 宽 317dp |
| 代码块顶部 | y=274 | — | 与上文间距 16dp |
| banner 分隔线 | y=395–396 | 1px | 色 **#ebebeb**（banner 与 body 之间那条线） |
| banner 文字左起 | x=109 | 14.3 | 「python」灰字 #7d7f85，13px |
| 代码左起 | x=112 | 15.3 | 代码首墨，正文 #191b23 |
| banner 右内边距 | x=969 | 16 | 复制图标右缘 |
| 代码块圆角 | — | 8 | |
| 表格左右边框 | x=66 / x=1017 | 22 / 339 | 与代码块同宽 |
| 表头行高 | y=651–776 | 41.7 | 15sp/25 行高 + 上下 10dp |
| 表头背景 | (250,250,250) | — | **#fafafa**（同代码块，非白非粉） |
| 表头文字色 | (125,127,133) | — | ≈ #7d7f85（label-secondary） |
| 数据行文字色 | (25,27,35) | — | #191b23 |
| 表格线色 | (220,220,220) | 1px | **#dcdcdc** |
| 列分隔线 | x=383 / x=701 | — | **仅数据行有**，表头通栏 |
| 表格 banner | 左上「表格」+ 右侧 复制/下载/展开 三图标 | — | 灰 #7d7f85，底色 #fafafa |

> 表格 banner 与表头之间也有一条 1px #dcdcdc 分隔线；官方任务列表**无圆点**（勾选框与无序列表同起点 x=68–74，文字 x≈99–112）。

## 4. 聊天页 App 实测布局（1080x2400 / 3.0x → dp = px/3）
- 顶栏：侧边栏按钮 x24dp y52dp 高 44dp；标题居中 16sp；右侧自动朗读 + 新对话。
- 消息区左右 padding：MD 内容左起 x68px = **22.7dp**（`screenPad = 22`）；右侧因用户气泡右缘到屏右仅 **15dp**（`contentPadRight = 15`）。
- 用户气泡：右对齐，bg #edf3fe，radius 约 16dp（视觉），文字 #0f0f0f→1000；宽度 = 可见内容区 × **0.864**（`userBubbleMaxFraction`，官方 279dp ÷ 内容区 323dp，360dp 屏 ≈ 279dp；宽屏/平板分栏随可见宽度自适应，不再固定 280dp）。
- 底部输入条（终版实测）：白浮层圆角容器（左右外边距 12dp、圆角 26dp、顶部 10dp、底部 0）+ 纯白底 + 柔和投影；占位文字 16sp（墨高 44px vs 官方 43px）、相对 chip 行再内缩 5dp（首墨 x83 vs 官方 82）；chip 高 29dp、chip 行左缘 x100px vs 官方 101px；选中 chip 淡蓝底 #edf3fe + 前景 #426efe；右侧加号/语音圆按钮 24dp、间距 17dp；容器下方「回答由 AI 生成，仅供参考」caption + c400。
- 底部提示「回答由 AI 生成，仅供参考」11-12sp tertiary 居中。
- HITL 挂起卡面板（提问/审批，无官方基准，App 自定）：整面板最大高度 = 屏高 × **0.5**（`hitlPanelMaxFraction`），超高部分面板内上下滚动（2026-11-15 用户反馈：题目/选项过多时提交按钮被推出屏幕不可见）。
  - 再叠一层「body 实际高度 × **0.7**（`hitlPanelBodyFraction`）」：卡片是 `Column` 非 flex 子项、拿无界约束，软键盘弹出把 body 压矮时只按屏高定上限会撑破布局（2026-12-13 真机 `BOTTOM OVERFLOWED BY 159 PIXELS`），取两者较小值。
  - 审批卡里的命令预览（`reason`/`detail`，桥侧已截 1200 字）收起高度上限 **96**（`approvalDetailMaxHeight`），超出给「展开全文」；否则长命令把卡片撑高，「拒绝 / 允许一次」两个按钮会被面板上限裁掉（2026-12-13 用户反馈「工具审批都没显示完整」）。
- 空态（官方 `ref/official-chat-home.png` 基准）：官方用其鲸形标记（116x88px，#426efe），本工程 2026-12-07 起换成自有「对话气泡+闪电」标记 34×34dp、青绿 `#12B8A6`（用户要求不得再用鲸形，故此项偏离官方）；标记底到问候语顶仍为 **22dp**（`brandMarkGap`）。问候语 **18sp** 墨宽 524px（我们 522px）。
- 消息底部操作条：复制/喜欢/不喜欢/朗读/分享/重新生成 图标 40dp 间隔 20dp，颜色 tertiary。

## 4.1 深色模式 App 实测（ref/official-dark-1.png，PIL 取色）

官方 App 深色与 Web CSS token **有偏差**，以 App 实测为准（已固化进 `lib/design/tokens.dart` 的 `DsPalette.appDark*`）：

| 元素 | 实测色值 | token |
|---|---|---|
| 页面底色 | (15,15,15) | `DsPalette.appDarkBg` ← 比 Web 950 `#151517` 更黑 |
| 输入条 / 未选中 chip 底 | (36,36,36) | `DsPalette.appDarkSurface` |
| 未选中 chip 描边 | (71,72,73) | `DsPalette.appDarkChipBorder` |
| 「智能搜索」选中 chip 底 | (40,49,66) | `chipSelectedDark` = deepseek-900 `#283142` |
| 选中 chip 前景（图标+文字） | (103,153,254) | `chipSelectedFgDark` = deepseek-400 `#679efe` |
| 顶栏图标 | (248,248,248) | labelPrimary → c50 |

浅色对照：选中 chip 前景实测 (66,110,254) = `#426efe`（`chipSelectedFgLight`）；输入条容器为**纯白浮层** (255,255,255) + 柔和投影，不是灰块。

主题切换（`ui/settings_page.dart` 落地后）：`MaterialApp.themeMode` 由 `AppSettings.themeMode`（system/light/dark 三档）受控，`theme`/`darkTheme` 仍是 `DsColors(false)/DsColors(true)` 两套；`DsColors(dark)` 由 `Theme.of(context).brightness` 决定并下传给各页面，全部样式走语义别名，UI 层零裸色（宪法 §4，`grep -rn "Colors\.\|Color(0x" app/lib/ui` 应无输出）。默认 `ThemeMode.system` 与加机制前逐字段一致。

## 4.2 侧边抽屉 App 实测（ref/official-drawer.png vs app-drawer8.png）

官方抽屉 = 顶部**胶囊搜索框** + 日期分组（今天/昨天/更早，右侧 `tune` 图标）+ **纯文字会话条目**（无 card、无分割线，选中蓝字）+ 底部账号栏（头像 + 号码 + 三点）。我们按像素对齐：

| 元素 | 官方实测 | 我们的 token / 实现 |
|---|---|---|
| 抽屉宽度 | 右缘 x864px = 288dp（屏宽 80%） | `DsSpacing.drawerWidth = 288` |
| **推挤式打开** | 抽屉滑入时**聊天页整体（含顶栏）被推向右侧屏外**，页面右缘与抽屉右缘对齐后停在屏外，浅色模式无灰幕；非 Flutter `Scaffold.drawer` 的覆盖式（页面不动） | 自绘 `AnimationController` + `Transform.translate`：页面位移 = `drawerWidth × Curves.easeOutCubic(t)`，抽屉同曲线滑入；**无 scrim**（浅色 `drawerScrim` 本就是全透明），点击页面残条或系统返回关闭 |
| 搜索框 | y117..248（顶 39dp、高 44dp）、x44..852（左 15dp、**右距仅 4dp**） | `drawerSearchPadTop = 11`、`drawerSearchHeight = 44`、`drawerSearchPadH = 15`、`drawerSearchPadRight = 4` |
| 搜索框底色 | (245,245,245) 全圆角胶囊 | `DsColors.drawerSearchFill`（浅 `#F5F5F5` / 深 `c800`）、`drawerSearchRadius = 22` |
| 搜索图标 | 墨 x84..131 y159..206（20dp） | `Icons.search size: 20`、`drawerSearchInset = 11`、`drawerSearchIconGap = 6` |
| 搜索占位文字 | 墨 x156..451、墨高 13dp（14sp） | `DsTypography.small` + `drawerGroupLabel` |
| 分组标题 | 「昨天」墨 y310..344、x64..136；右侧 tune 图标右距 22.7dp | `drawerGroupPadH = 21`、`drawerGroupPadV = 15`、`Icons.tune size: 16` |
| 会话条目 | 墨 y415..448（顶 138.3dp）、x65..、纯文字无 card | `drawerItemPadH = 20`、`drawerItemPadV = 12`、`DsTypography.base` + 行高 `drawerLineHeight = 24` |
| 工作区小节标题（2026-11-16 反馈：时间优先分组） | 桶内同工作区聚簇、首个会话上方显示工作区名（「未分组」兜底），左距复用条目左距 | `drawerSectionPadTop = 8`、`drawerSectionPadBottom = 2` + `DsTypography.caption` 染 `drawerGroupLabel`（安卓用 12sp caption，鸿蒙 11 号，PORT-MAP 记差异） |
| 「更早」折叠组标题（2026-11-16 反馈：超 2 天收缩） | 标题右侧「N 条 · 展开/收起」，整行可点切换；搜索时该组自动展开 | `DsTypography.caption` 染 `DsColors.labelTertiary`，padding 沿用 `drawerGroupPadH/PadV/Gap` |
| 底部账号栏 | 头像 x44..131（左 14.7dp、直径 29.3dp）+ 号码 x162..814 + 三点 x770..814 | `drawerFooterPadH = 15`、`drawerAvatarSize = 29`、`drawerAvatarGap = 10` |

## 4.3 终验结论（官方 6 屏逐项）

| 区域 | 结论 | 对照截图 |
|---|---|---|
| 空态（品牌标记 + 问候语） | 逐像素对齐（标记 ±1px、问候语墨宽 ±2px、中心 ±2.7dp） | official-chat-home.png / app-empty-final.png |
| 顶栏（汉堡 / 标题 16sp / 静音 / 加圈） | 对齐（标题墨高 32px、图标位置一致） | md-shot-1-headings.png / app-md-1.png |
| 用户气泡（#edf3fe / 右缘 15dp / 行高 24dp） | 对齐（宽 = 内容区 × 0.864 自适应，360dp 屏 ≈ 279dp，官方 279dp） | md-shot-1-headings.png / app-md-1.png |
| 助手消息 / 思考折叠条 | 对齐（`已深度思考` 可展开，14sp c400） | app-md-1.png |
| 代码块（#fafafa / banner 语言名 + 复制 / Atom One Light） | 对齐（分隔线 #ebebeb、padding 15/10） | md-shot-3-code.png / app-md-H.png |
| 表格（整块 #fafafa、表头通栏、列线仅数据行、线 #dcdcdc） | 对齐（自绘 `DsTable`，banner「表格 + 复制/下载/展开」） | md-shot-4-table.png / app-md-H.png |
| 公式（行内 `$\frac{a}{b}$` / 块级积分式） | 对齐（`useDollarSignsForLatex: true`） | md-shot-6-math-link.png / app-math-1.png |
| 列表（有序 / 无序 / 嵌套 / 任务列表） | 对齐（任务列表无圆点，勾选框 18dp brand） | md-shot-2-lists.png / app-md-H-task-zoom.png |
| 操作条（复制/喜欢/不喜欢/朗读/分享 + 重新生成） | 对齐（图标 17dp、间距 20dp） | md-shot-3-code.png / app-actions3.png |
| 输入条（白浮层 / chips / 圆按钮 / 免责提示） | 对齐（chip 左缘 100 vs 101px、chip 顶 2202 vs 2207px） | md-shot-2-lists.png / app-composer8.png |
| 侧边抽屉（搜索框 / 分组 / 条目 / 账号栏） | 对齐（搜索框 y117..248、x45..851 完全一致） | official-drawer.png / app-drawer9.png |
| 深色模式（底色 #0f0f0f / 输入条 #242424 / 选中 chip #283142+#679efe） | 对齐 | official-dark-1.png / app-night5.png |
| 工具调用折叠（「执行了命令，读取了文件，已写入文件」一行） | 对齐（点开展开 3 条明细，去重正确） | app-tool-5.png |
| turn 失败提示（模型限流 / 额度耗尽） | 对齐（danger 底 8% + danger 文字，`role=error`） | app-error-banner2.png |

已知未覆盖：iOS 侧**未编译验证**（本机无 macOS/Xcode 工具链，代码已就位）；chip 宽度 64.3dp vs 官方 67.7dp（3.4dp 微差，来自中文字形宽度差异）。

## 4.4 设置页（本工程自定义，非官方截图实测）

设置页是 dsh-Chat 新增功能（对照 dsh-companion `ui/SettingsScreen.kt`，但全部为纯本地偏好，不照抄官方 App 视觉）。此处色值/spacing 无官方截图依据，故单独登记、不与 §4 官方实测混列；宪法 §4 要求「新 UI 元素先在本文档登记」，以下为 `lib/design/tokens.dart` 中 `DsColors` / `DsSpacing` 新增条目的唯一依据。

| 元素 | 取值 | token |
|---|---|---|
| 分区卡片底 | 浅 `#F9FAFB`(c50) / 深 `#232324`(c875) | `DsColors.settingsSurface` |
| 只读信息行 / 权限药丸底 | 浅纯白(c00) / 深 `#2C2C2E`(c850) | `DsColors.settingsField` |
| 明文 HTTP 警告条底 | `#F5A623` 10% 透明（浅/深通用） | `DsColors.settingsWarnBg` |
| 警告条文字 | 浅 `#8A5A00` / 深 `#FFC24B` | `DsColors.settingsWarnFg` |
| 内容列宽 | 随窗口：≤720dp 铺满，更宽按 0.9 缩放（§4.16） | `readableColumnWidth()` |
| 根外边距 | 左右 20 / 上下 28（仿 companion `padding(h20,v28)`） | `settingsPadH=20` / `settingsPadV=28` |
| 分区间距 | 22dp | `settingsSectionGap` |
| 卡片圆角 / 内边距 | 14dp / 左右 16、上下 6 | `settingsCardRadius` / `settingsCardPadH` / `settingsCardPadV` |
| 行最小高度 | 52dp（仿官方 56dp 触控行） | `settingsRowMinHeight` |
| 图标-文字 / 药丸间距 | 14dp / 7dp | `settingsIconGap` / `settingsChipGap` |
| 药丸内边距 / 圆角 | 左右 10、上下 6 / 16dp | `settingsChipPadH` / `settingsChipPadV` / `settingsChipRadius` |
| 分段药丸最小高度 | 40dp（四档拆两行等分，2026-12-12） | `settingsPillHeight` |
| 分类头图标边长 | 20dp（设置页分类折叠，2026-12-12） | `settingsIconSize` |
| 分类头与展开体间距 | 14dp（设置页分类折叠，2026-12-12） | `settingsCategoryBodyGap` |

字号 / 主题 / 发送模式等行为偏好见 `lib/design/app_settings.dart`（对照 companion `AppPreferences`）：`normalizeFontScale` 夹 0.8–1.5 且 NaN/Inf→1.0，`effectiveFontScale` 与系统字号相乘（对齐 `AppFontScale.kt` 的 `base.fontScale * appScale`，Flutter 侧用自定义 `TextScaler` 包装 `MediaQuery` 平台 scaler，不覆盖系统无障碍字号）。

## 4.5 聊天页新增交互（本工程自定义，复用既有 token）

提交 B 的聊天页新增元素全部**复用 §4 既有语义 token，无新增色值/字号/间距**（宪法 §4 单一来源）。登记其来源与对照实现：

| 新增元素 | 对照 companion | 取值 / 协议 |
|---|---|---|
| 顶栏「会话统计」入口 | `ChatHeader.kt` ⋯ 菜单 → `ChatStatsSheet.kt` | 静音图标改为可点；Sheet 用 `DsColors.bgLayer1/labelPrimary/labelSecondary`、`DsTypography.h4/small/smallStrong`，`showModalBottomSheet`；统计由 `chatStatsOf(messages)` 本地计算，零请求 |
| 双击复制整条消息 | `ChatMessageItems.kt` `combinedClickable onDoubleClick` | `GestureDetector(onDoubleTap)` 包气泡/正文，**刻意不挂 onLongPress**（否则选词手柄不出），`Clipboard.setData` + SnackBar |
| 发送键三态 | `ChatComposer.kt` `ComposerSendPolicy.resolve` | `enum _SendKeyState { send, stop, disabled }`：有正文→`Icons.arrow_upward`、运行中且空→`Icons.stop` 发 `session-cancel`、其余→`+`/`graphic_eq` 占位；复用 `DsSpacing.composerButtonSize` / `_RoundIconButton` |
| 待发送图片缩略图边长 | `DsSpacing.composerImageThumb` | 76.0 | 2026-12-03 真机反馈「预览图太小了」。待发图原是文件名 chip（2026-11-17 的 `composerImageChipMaxWidth=128` 就是为它封顶的），chip 看不见图；改缩略图后先取 56 仍嫌小，76 才够看清「拍的是哪张截图」。360dp − 2×`composerMargin`(12) = 336dp，一张 76 + `tabChipGap`(8) ⇒ 一行 4 张（4×76+3×8=328），第 5 张起横滑 |
| 待发送图片缩略图圆角 | `DsSpacing.composerImageThumbRadius` | 10.0 | 与代码块同量级；放大到 76 后从 8 放宽到 10，避免大图上显得太方 |
| 缩略图删除键直径 | `DsSpacing.composerImageRemoveSize` | 18.0 | 2026-12-03「预览不好点，一点就删除了」：缩略图点击改为看大图，删图只认这枚叉，故从 20 收小一档，把图面留给预览 |
| 缩略图删除键命中区 | `DsSpacing.composerImageRemoveHit` | 24.0 | 原来补到 32，在 56dp 缩略图上等于盖住右上大半个方块，想点图预览却落在叉上。收成 24（Material 最小可点尺寸），只占角落一块 |
| 「重新生成 / 失败重试」 | `ChatRetry.kt`（重发最后一条有正文用户消息） | 协议无 regenerate 帧、未接 fork → 采用「重新提问」语义；`lastUserTextBefore()` 纯函数跳过空正文，`regenerateAt(int)` / `retryLast()` |
| 媒体块间距（图/视频/文件） | `DsSpacing.mediaGap` | 8.0 | 2026-12-08 视频内嵌批次：单条助手消息里多个媒体块（同轮抽的多帧）之间的竖向间距，与 `tabChipGap` 同档；视频控件行内间距也复用它 |
| 停止运行 | `ChatHeader.kt` → WS `session-cancel` | `GatewayClient.cancelTurn(sessionId)` → `request('session-cancel', {'sessionId'})`；应答 `session-cancelled` 会回显 requestId（不在排除表）可 await |
| 朗读 / 分享 | companion 无对应能力（全仓 grep 核实） | 官方 App 像素图标保留视觉，但明确 SnackBar「暂不支持」，不留 `() {}` 空实现 |

### 4.5.1 鸿蒙发送键禁用态：**禁用视觉不得依赖 `.enabled(false)`**

真机反馈 2026-11-17「鸿蒙发送键是灰色的，不明显」。排查结论与口径：

| 项 | 取值 / 结论 |
|---|---|
| 禁用底色 `sendDisabledBg` | 亮 `c100` / 暗 `c800`（沿用既有） |
| 禁用前景 `sendDisabledFg` | **亮 `c700` / 暗 `c300`**（原亮 `c500` / 暗 `c400`；c500 在 c100 上仅 2.35:1） |
| 实测对比度（修前） | **1.91:1** —— 圆内填充 `#F7F8FA`、箭头 `#B5B6B8` |
| 实测对比度（修后） | **6.95:1** —— 圆内填充 `#EDEEF2`、箭头 `#4F5054` |
| 可用态对照 | 品牌蓝底 + 白箭头，4.74:1（未改动） |

**关键机制（历史记录，ArkUI 原生版）**：ArkUI 对 `.enabled(false)` 的组件会整层叠加大约 0.4 的透明度，把 token 颜色与背景一起混白 —— 这也是当初把禁用态前景调深的由来；Flutter 侧无此叠层，禁用色仍沿用下表 token。




## 4.6 跳转最新 FAB 与滚动跟随（本工程自定义，新增布局/动效 token）

提交 C 对照 companion `ChatDetail.kt:443-450 / 691-717`、`ChatScrollDiag.kt:254-273`、`ChatScrollFreeze.kt:42-82`。**新增的是尺寸与动效常量（本工程自定义，非官方截图实测），颜色全部复用 §1 语义别名**（宪法 §4）：

| 元素 | token | 取值 | 对照 companion / 依据 |
|---|---|---|---|
| 圆形 FAB 直径 | `DsSpacing.fabSize` | 48.0 | `ChatDetail.kt:697` `size 48.dp` |
| FAB 到右下角间距 | `DsSpacing.fabMargin` | 16.0 | `ChatDetail.kt:697` `padding 16.dp` |
| FAB 内箭头图标 | `DsSpacing.fabIconSize` | 24.0 | 常规 Icon 尺寸 |
| FAB 底色 / 描边 / 图标 | `DsColors.bgLayer2` / `borderL2` / `brand` | 语义别名 | 屏内浮层，无裸色 |
| FAB 渐显时长 / 目标不透明度 | `DsMotion.fabFade` / `DsMotion.fabOpacity` | 140ms / 0.88 | `ChatDetail.kt:693` 0.88f、`:696` `tween(140)`（`AnimatedOpacity`，刻意不用 `AnimatedVisibility` 避重载歧义） |
| 滚动停止后解冻延迟 | `DsMotion.freezeSettle` | 80ms | `ChatScrollFreeze.kt` `delay(80)` |
| 非流式自动贴底时长 | `DsMotion.scrollSettle` | 140ms | 与 FAB 渐显同节奏 |

行为判据（纯函数，`ui/scroll_follow.dart`，可单测）：`computeAtBottom`（容差 `kAtBottomTolerance=48`）、`shouldAutoFollow`（**唯一守卫是粘性 `wantsBottom`，刻意不用瞬时 atBottom**，避 `PITFALLS.md:574-616` 自锁）、`shouldAnimateFollow`（流式 jumpTo、非流式 animateTo）、`shouldShowFab`（`!atBottom && !scrolling`）、`freezeSnapshot`（空表返回 null，避 companion 固化空表事故）、`isUserScrollGesture`（**只认 `dragDetails != null`，不认 `UserScrollNotification`**，因程序滚动也发后者）。会话切换重置 `kInitialWantsBottom=true`。

## 4.7 运行轨迹 / 智能团队 / 待办任务面板（本工程自定义，复用既有 token）

提交 D 的三个面板全部**复用 §4 既有语义 token，无新增色值/字号/间距**（宪法 §4 单一来源），入口收进顶栏 ⋯ 溢出菜单（对照 companion `ChatHeader.kt` ⋯ 菜单）：

| 面板 | 对照 companion | 数据来源 | 样式 / 协议 |
|---|---|---|---|
| 运行轨迹 Sheet | `ChatTrajectorySheet.kt:56-176` + `Trajectory.kt:98-127` | `ChatState.rawEvents` 客户端按 `data.turn` 分组（组内按 seq 升序），零请求；点节点展开 `prettyJson(data)` 原始事件 | `DsColors.bgLayer1/labelPrimary/labelSecondary/brand/mdCodeBlockBg/mdCodeBlockText`、`DsTypography.h4/small/smallStrong/caption/codeBlock`、`DsSpacing.*`；无新 token |
| 智能团队 Sheet | `TeamPanelSheet.kt:79-198` + `AgentTeamProjection.kt:100-151` | 服务端 `projections.values.{agentTeam,subagentCatalog}` 只读展示；三枚指挥 chips 只发普通用户消息 | `ActionChip` 用 `DsColors.chipSelectedBg`；投影缺席显示空态，不隐藏入口 |
| 待办任务 Sheet | `ChatAttachments.kt:371-450` + `ChatPresentation.kt:77-85` | 服务端 `projections.values.todos`（只认 `{content,status}`）；空列表显示空态 | 三态图标 `Icons.check_circle_outline/timelapse/radio_button_unchecked`，颜色取 `brand/labelPrimary/labelTertiary` |
| ⋯ 溢出菜单 | `ChatHeader.kt:144-304` | 收纳会话统计 / 轨迹 / 团队 / 待办四个入口 | `PopupMenuButton`，`color: DsColors.settingsSurface`，图标 `Icons.more_vert` |

数据契约约束（bridge `API.md:165,167,766`）：`projections` 可选、内核没给基线时整个字段缺席（不是空对象）、只在 `history` 首屏应答带、翻页不带。三个面板对 null/缺席一律显示「本会话暂无数据」空态，**不把「读不到投影」当成「没有这个功能」**（v2.2.44 真机踩过）。纯函数 `trajectoryOf/todoItems/agentTeamProjectionOf/prettyJson` 在 `bridge/projections.dart`，零 Flutter 依赖，单测覆盖。

## 4.8 连接页历史主机删除入口（本工程自定义，复用既有 token）

连接页「历史主机」卡片右侧删除按钮 + 二次确认对话框 + 直连失败后的「删除这条失效记录」入口，全部**复用 §4 既有语义 token，无新增色值/字号/间距**（宪法 §4 单一来源）：

| 元素 | token | 取值 | 依据 |
|---|---|---|---|
| 卡片底色 / 描边 | `DsColors.inputFill` / `borderL2` | 语义别名 | 沿用原 `_HostCard`，无裸色 |
| 删除图标 / 失效记录按钮图标 | `Icons.delete_outline` + `DsColors.labelTertiary` / `danger` | 语义别名 | 常规危险/弱化操作色 |
| 失效记录文字按钮 | `DsTypography.small` + `DsColors.danger` | 语义别名 | 与错误文本同色同字号 |
| 卡片显示名 / 地址 | `DsTypography.base` / `small` + `DsColors.labelPrimary` / `labelTertiary` | 语义别名 | 沿用原卡片 |
| 按钮 / 卡片内距 | `EdgeInsets.symmetric(horizontal:16, vertical:12)` 等 | 常规尺寸 | 沿用原卡片，未新增 DsSpacing 常量 |
| 删除确认 | `AlertDialog` + `TextButton('取消'/'删除')` | Material 默认 | 系统组件，未自定义样式 |

命中区约束：删除按钮是卡片 `Row` 里独立的 `IconButton`（`minWidth/minHeight:40`），`InkWell` 只包左侧 `Expanded` 区域，**两者不重叠**——点删除不会触发「点击直连」（避免误连）。删除若命中 `DshCredentials.baseUrl`，顺手 `DshCredentials.clear()`，避免下次启动拿过期 token 静默直连失败。

## 4.9 代码工作视图 · diff 行色（本工程自定义，取官方 Web diff 配色）

「显示代码工作视图」开启后，聊天页 ⋯ 菜单出现「代码工作视图」抽屉；其中「本轮代码差异」把 edit/write 工具参数渲染成 +/- 行色代码块。取色实测官方 Web CSS（`ref/main.pretty.css`）：inserted 行前景浅 `#50a14f`（行2334）/ 深 `#91d076`（行2310），deleted 行前景浅 `#e45649`（行2333）/ 深 `#cd6660`（行2282）；深色 diff 行另铺 12% 前景透明度底色（行2310-2311），浅色无行底。

| 元素 | token | 取值 | 依据 |
|---|---|---|---|
| diff 新增行（+）前景 | `DsColors.diffAdd` | 浅 `#50A14F` / 深 `#91D076` | 官方 Web `.hljs-addition`/inserted fg 实测 |
| diff 删除行（-）前景 | `DsColors.diffRemove` | 浅 `#E45649` / 深 `#CD6660` | 官方 Web `.hljs-deletion`/deleted fg 实测 |
| diff 新增行底色 | `DsColors.diffAddBg` | 深：`#91D076` @12%；浅：透明 | 官方 Web rgba(145,208,118,.12) |
| diff 删除行底色 | `DsColors.diffRemoveBg` | 深：`#CD6660` @12%；浅：透明 | 官方 Web rgba(205,102,96,.12) |

同一抽屉的轨迹段（复用 §4.7 运行轨迹面板）、Agent 预设列表（名称/描述/默认标记/当前勾选）与底部说明，全部复用既有语义 token（`bgLayer1`/`labelPrimary`/`labelSecondary`/`labelTertiary`/`brand`/`settingsSurface`/`chipSelectedBg`），无新增色值/字号/间距。diff 代码块沿用 `DsTypography.codeBlock`/`codeBlockPad`/`codeBlockRadius`，仅行前景/底色按上表。

## 4.10 工具调用展示与审批卡 · 复用既有 token（2026-11-17 官方 Web 对齐批次，无新增色值）

工具行五态（`DsToolRow`）、聚合标题、详情特化（`process_detail.dart`）与审批卡 strip/verdict 全部复用既有语义 token：

| 元素 | token |
|---|---|
| 工具行标题 / 摘要 / 状态字「运行中」 | `labelPrimary` / `codeBlockLabel` / `labelTertiary` + `DsTypography.small/caption` |
| 失败图标与「失败」状态字、错误输出、diff 后缀 `-M` | `DsColors.danger` / `DsColors.diffRemove` |
| diff 后缀 `+N`、diff 详情行色 | `DsColors.diffAdd` / `DsColors.diffRemove`（+ 对应 *Bg，见 §4.9） |
| 审批卡 strip 圆点与「等待审批」 | `DsColors.settingsWarnFg`（黄底沿用 `settingsWarnBg`） |
| kind 图标 / 折叠行箭头 / 耗时与「显示 8 / N 行」 | `labelSecondary` / `labelTertiary` + `DsSpacing.processIconSize/processRowHeight` |
| 代码块（BASH/CODE/read 正文/diff 行） | `DsTypography.codeBlock` + `mdCodeBlockBg`/`mdCodeBlockText`/`codeBlockRadius` |


## 4.11 官方展示细节批 · 轮尾行/思考行/ioCard（2026-11-17 task-5，全部复用既有色值无新增色）

官方 Web 尺寸/间距实测值（token 已登记 `design/design_tokens_layout.dart`）：

| 元素 | token | 值（官方） | 依据 |
|---|---|---|---|
| 轮尾行高 / 底部留白 | `DsSpacing.turnRowHeight` / `turnRowPadBottom` | 33 / 8 | TurnProcessNodeView height calc(33px+delta)、padding 0 0 8px |
| 思考行高 | `DsSpacing.thinkRowHeight` | 24 | ReasoningRow .root:not([data-expanded]) |
| 标题-摘要分隔圆点 / 间距 | `DsSpacing.sepDot` / `sepGap` | 2 / 8 | .sep 2×2、margin 0 8px、radius 1px、label-caption |
| 退出徽标红点 / 点-文间距 / 左间距 | `DsSpacing.exitBadgeDot` / `exitBadgeGap` / `exitBadgeGapLeft` | 4 / 5 / 8 | ExitCodeBadge |
| diff 后缀与摘要间距 | `DsSpacing.diffStatGap` | 10 | .diffStat margin-left |
| ioCard 外边距 / 段落最大高 | `DsSpacing.ioCardGap` / `ioSectionMaxHeight` | 4 / 150 | margin 4px 0 4px 4px、ioSection max-height |
| ioCard 标签-正文列间距 / 段内边距 | `DsSpacing.ioColumnGap` / `ioSectionPadV`+`ioSectionPadH` | 14 / 12+16 | column-gap 14、ioSection padding 12px 16px |
| 过程组标题稳定窗口 / shimmer 周期 | `DsMotion.processTitleMinimum` / `shimmerCycle` | 150ms / 900ms | PROCESS_TITLE_MINIMUM_MS（shimmer 本工程未做动画，仅登记周期） |

ioCard/轮尾行/思考行全部复用既有语义色（mdCodeBlockBg/borderL1/borderL2/labelTertiary/labelSecondary/danger 等），无新增色值；分段布局 [label\|content] 在 Flutter 侧用 Row+Expanded 近似官方 grid（label sticky 偏差：App 侧标签随内容滚动）。


## 4.12 会话页整页移植 · dsh-go 结构（2026-11-20 task-6）

会话页的**结构**移植自 dsh-go（App 侧 `chat_screen.dart` 的 `_ChatLayout` 分槽外壳、
`chat_header.dart` 的标题+状态顶栏、`chat_rows.dart` 的行模型、`chat_list.dart` 的
居中锚定列表）。**颜色配方、既有组件与文案仍用本仓 token**，不复刻 dsh-go 的玻璃自绘顶栏；
本节只登记移植带来的新布局/动效/状态色。

外壳分槽（`ui/chat_shell.dart`）：`header`（顶栏）/ `body`（正文列表）/ `composer`（输入条）/
`veil`（底部渐隐带）。输入条先量高度，正文区因此从顶栏下沿开始、伸到输入条上沿以下
`chatListOverlap`；渐隐带盖住正文与输入条交界处，文字滑到输入条后面时淡出而不是被裁一刀。

列表两端各留一段呼吸空间（`ui/chat_list.dart`）：顶部是 `chatListTopGap`，底部是
`chatListBottomPad`——后者与 `anchor` 用同一个值（`chatListOverlap + chatVeilFeather`），
所以「滚到底时最后一条消息停在哪」与「零滚动线在哪」是同一处几何，不会一处改了一处没跟上。
没有这段尾部留白时，最后一条消息会紧贴渐隐带，被吃掉一截。

| 元素 | token | 取值 | 依据 |
|---|---|---|---|
| 正文列基准宽度 | `DsSpacing.readableBaseWidth` | 720 | 屏宽 ≤ 此值用满；更宽按 `readableScale` 缓增（§4.16，**不是上限**） |
| 浮层控件离阅读列两边距离 | `DsSpacing.chatFloatInset` | 14 | 手机态边距 22，浮层比正文窄 4（各边 2） |
| 浮层控件列宽 | `floatingColumnWidth(页宽)` | 可读列 − 2×floatInset；没有富余时铺满 | 手机上 360（原 692 也比屏宽，效果相同） |
| 正文伸到输入条上沿以下的距离 | `DsSpacing.chatListOverlap` | 6 | dsh-go `_ChatLayout.overlap` |
| 正文与顶栏之间的呼吸位 | `DsSpacing.chatBodyTopGap` | 8 | 本仓独有：dsh-go 顶栏浮在内容上、靠渐隐过渡；我们是分槽布局，留 8 才能让首行不贴死胶囊 |
| 底部渐隐带高度（羽化） | `DsSpacing.chatVeilFeather` | 14 | dsh-go `BackdropVeil.feather` |
| 列表底部留白（末尾 spacer，与 anchor 同值） | `DsSpacing.chatListOverlap` + `DsSpacing.chatVeilFeather` | 20 | dsh-go `chat_list.dart` 末尾 `SliverToBoxAdapter(SizedBox(height: bottomPad))`，其 bottomPad 同时喂给 anchor |
| 输入条底部安全区余量 | `DsSpacing.chatComposerBottomPad` | 2 | composer 槽 SafeArea minimum；2026-11-30 由 8 收到 2，让底部免责声明贴住屏幕下沿，把空白让给会话列表 |
| 粘性收起条垂直内距 | `DsSpacing.stickyBarPadV` | 6 | 顶部粘性条（展开块收起快捷条，2026-11-30） |
| 粘性条「收起」按钮水平内距 | `DsSpacing.stickyBarBtnPadH` | 8 | 同上 |
| 粘性条「收起」按钮垂直内距 | `DsSpacing.stickyBarBtnPadV` | 2 | 同上 |
| 顶栏状态点直径 | `DsSpacing.chatStatusDot` | 6 | dsh-go `chat_header.dart` `_dot` |
| 状态点与文字间距 | `DsSpacing.chatStatusDotGap` | 5 | dsh-go `_dotGap` |
| 顶栏状态行高 | `DsSpacing.chatStatusRowHeight` | 20 | 本工程自定（官方单行顶栏 44 + 状态行） |
| 换轮竖向间距 | `DsSpacing.chatGapNewTurn` | 24 | dsh-go page-design 组间 24 |
| 同轮内部间距 | `DsSpacing.chatGapSameTurn` | 8 | 本工程自定 |
| 相邻过程行间距 | `DsSpacing.chatGapProcess` | 0 | 过程行成组，不额外拉开 |
| 卡片与上下内容间距 | `DsSpacing.chatGapCard` | 12 | 本工程自定 |
| 脚注行上方间距 | `DsSpacing.chatGapFootnote` | 4 | 本工程自定 |
| 列表行入场淡入 | `DsMotion.rowFadeIn` | 160ms | 本工程自定 |
| 视口尺寸变化后的滚动校正上限 | `DsMotion.viewportCorrectionLimit` | 240 | dsh-go `_glideReach` 同量级 |
| 状态点呼吸周期（busy） | `DsMotion.statusPulse` | 1200ms | dsh-go `StatusDot` 呼吸 1200ms |
| 状态点颜色（正常 / 进行中 / 警告 / 错误 / 空闲） | `DsColors.chatStatusOk` / `brand` / `DsColors.chatStatusWarn` / `danger` / `labelTertiary` | 浅 #337250 / #3964FE / #936123 / #D93F3F / #ADB2B8；深 #8BCCA6 / #5686FE / #E6BD7C / #CFD3D6 / #81858C | dsh-go `semantic_colors.dart`（success/warning）+ 本仓 danger/brand |

顶栏状态机（`ui/chat_header_status.dart`）：未连接→idle「未连接」；连接中→busy「连接中」；
已断开/鉴权失败→error「已断开」；等待审批→warn「等待审批」；等待回答→warn「等待回答」；
生成中→busy「生成中」；正常→ok（显示主机名）。颜色只是辅助，状态一律带文字。


### 4.12.1 鸿蒙落点（2026-11-21 移植）

> 历史：ArkTS 工程已于 2026-11-27 移除，现由 Flutter-OH 的同一套 Dart UI 承担。

鸿蒙没有 Flutter 的 `CustomMultiChildLayout`，落点改为「Column + 绝对定位渐隐带」：
`Column[TopBar, MessageList(layoutWeight 1), Composer]`，Stack 末尾叠一条
`chatVeilFeather + chatListOverlap` 高的 `LinearGradient`（`bgBase` α0 → 实心，
`hitTestBehavior: None`），列表尾部再加与 `chatListOverlap + chatVeilFeather` 等高的留白。
行距不走 `List.space`（统一值做不到「换轮 24 / 同轮 8 / 过程 0 / 卡片 12」），
改为每个 `ListItem` 按 `chatRowGapBefore` 自己加 `padding.top`。

`ui/theme.ets` 的 `DsSpacing` 对应常量：

| token | 值 | 说明 |
|---|---|---|
| `chatListOverlap` | 6 | 列表底边压进 composer |
| `chatVeilFeather` | 14 | 渐隐羽化高 |
| `chatListBottomPad` | 20 | = overlap + feather |
| `chatListTopPad` | 8 | 列表顶部留白 |
| `chatComposerBottomPad` | 2 | composer 底部最小安全区（2026-11-30 由 8 收到 2，免责声明贴底） |
| `chatGapNewTurn` | 24 | 新轮首行 |
| `chatGapSameTurn` | 8 | 同轮消息 |
| `chatGapProcess` | 0 | 过程组贴同轮消息 |
| `chatGapCard` | 12 | 改动卡 / 生成卡 |
| `chatGapFootnote` | 4 | 脚注 / 轮尾行 |
| `chatStatusDot` / `chatStatusGap` / `chatStatusRow` | 6 / 6 / 20 | 顶栏状态行（安卓 gap 5 → R003 就近 6） |
| `stickyBarPadV` / `stickyBarBtnPadH` / `stickyBarBtnPadV` | 6 / 8 / 2 | 顶部粘性收起条（2026-11-30） |
| `changeCardRadius` / `changeCardIcon` / `changeCardThumb` | 16 / 16 / 40 | 两张卡与 diff 页（§4.17） |

## 4.13 会话页思考行 · dsh-go 形态（2026-11-20 task-7）

思考行的**结构**移植自 dsh-go（`app/lib/ui/chat/widgets/thinking_pill.dart` +
`stream_row.dart`）：图形列 + 标签 + 实时窗口 + 展开全文，过程行与工具行同一套解剖。
**颜色仍用本仓 brand 配方**（`DsColors.brand`），图标与光点环为本工程自绘，
不复用官方素材、不搬 dsh-go 的 orb 引擎。

| 元素 | token | 取值 | 依据 |
|---|---|---|---|
| 图形列宽度 | `DsSpacing.thinkLeadWidth` | 24 | dsh-go `StreamRow.lead` |
| 图形列与文字列间距 | `DsSpacing.thinkColumnGap` | 8 | dsh-go `StreamRow.gap` |
| 展开正文左缩进 | `DsSpacing.thinkBodyIndent` | 32 | 仅用来把竖线定位到图形列中线（`_Thread._railX`）；正文本身**不再**缩进，宽度跟正文列一致（2026-12-10 用户口径：思考按页面宽度比例，不要固定值） |
| 展开正文上下留白 | `DsSpacing.thinkBodyPadTop` / `thinkBodyPadBottom` | 4 / 8 | dsh-go ThinkingPill body padding |
| 展开内容左侧细线宽 | `DsSpacing.thinkRailWidth` | 1 | dsh-go `_RailPainter` |
| 实时窗口行数 | `DsSpacing.thinkTickerRows` | 3 | dsh-go `ThinkingTicker.rows` |
| 静止图标直径 | `DsSpacing.thinkGlyphSize` | 15 | dsh-go `ThinkGlyph` size 15 |
| 呼吸光点环直径 | `DsSpacing.thinkOrbSize` | 18 | dsh-go `ThinkingOrb` displaySize 18 |
| 图形底色 | `DsColors.thinkGlyphBg` | brand 浅色 10% / 深色 18% | dsh-go ThinkingPill 图形底 |
| 实时窗口滚动时长 | `DsMotion.thinkingTicker` | 160ms | dsh-go `AppMotion.quick` |
| 标签扫光时长 / 周期 / 首次延迟 | `DsMotion.thinkingSweep` / `thinkingSweepPeriod` / `thinkingSweepLead` | 1000ms / 4000ms / 600ms | dsh-go `ThinkingLabel` |
| 呼吸光点环周期 | `DsMotion.thinkingBreath` | 2400ms | dsh-go `AppMotion.breath` |

思考行三态（`ui/chat_thinking.dart`）：

- **思考中**（助手正文还没开始）：图形列是呼吸光点环，标签「思考中」带横向扫光；
  下方是**三行恒高实时窗口**——写满一行整段匀速上滑一行，块高从头到尾不变，
  列表不会一行一行地追底。
- **正文开始后**：思考行收成一行摘要（正文首行），点行展开全文。
- **轮结束**：思考过程并进这一轮的助手消息，思考行折叠、只留首行预览，点行展开全文。

展开态左侧有一条 1px 细线走图形列中线，正文从缩进 32 起——与工具行展开同一套解剖。
颜色只是辅助，状态一律带文字。

## 4.14 会话内容搜索 · 抽屉正文命中（2026-11-20 task-8）

抽屉搜索框原先只按**标题**本地过滤；本轮接上内核端点 `session/search`（走
`dshrb-v1` 通用调用面，`hello.protocol` 由 hello 帧携带并在 `app/lib/bridge/gateway.dart` 校验），正文命中单独成节。

| 元素 | token | 取值 | 依据 |
|---|---|---|---|
| 命中条目标题与片段间距 | `DsSpacing.drawerItemSubtitleGap` | 2 | 片段是标题的注脚，比条目上下内边距（12）小一档，行不被撑成两段等重内容 |
| 片段字体 | `DsTypography.caption` 染 `labelSecondary` | 12 | 比标题（`DsTypography.small` / `labelPrimary`）轻一级——它回答「为什么命中」，不抢标题 |
| 节标题 | `DsTypography.caption` 染 `drawerGroupLabel` | 12 | 与时间分组标题、工作区小节标题同一套（抽屉里所有小节标题一个样式） |
| 行尾角标 | `DsTypography.small` 染 `brand` | 14 | 复用既有会话条目的「待回答/待审批」角标位置与样式，正文命中写「正文」、已归档写「已归档」 |

**三件套**（接入一个能力的成本，缺一不可）：
- **入口**：搜索框输入即搜，300ms 防抖（`SessionSearchController.debounce`）。
- **降级**：桥不提供 `dshrb-v1`、或内核没装该端点 ⇒ `supported == false` ⇒ 整节不出现，
  列表退回原来的标题本地过滤——行为与接这条之前逐字相同。
- **空态**：三种结局分开写——「搜索中…」/「搜索不可用：<原因>」/「没有匹配」。
  **不承诺索引可用**：本机部署可能把内核会话索引设成 `openAt "never"`，
  那时端点调得通、结果必然为空，所以空态文案只说「没有匹配」，不写「该会话不存在」。

> 能力位判据是 `kernel-call-v1` + 目录里有 `session/search`，不是「我声明了子协议」。
> 参数键名以 `kernel-endpoints` 的 `wires` 为准（内核 strict codec 既拒缺键也拒多键）。


## 4.15 宽窗适配 · 手机与平板同一套布局（2026-11-20 task-9）

会话页从手机（360dp 宽）搬到平板（横屏 1181×738dp）后暴露的问题不是「控件太小」，
而是**同一条几何在两种窗口上说了两种话**：正文被 720 的读宽居中限宽，
顶栏却横铺整屏；抽屉按手机的 80% 屏宽写死 288、推挤位移也写死 288。所以适配的
落点不是给平板另做一套，而是**先把窗口分成尺寸类，再让既有几何按类取参数**——
手机上的每一个数值都不变。

尺寸类照 Material 3 断点，外加 dsh-go 的一条规则（app/lib/ui/shell/adaptive/adaptive_layout.dart）：
**高度 < [compactHeight] 一律紧凑**。手机横屏是 915×412——够宽，但状态栏、顶栏、
输入条一去只剩几行，键盘再吃掉一半，分栏后每条列就剩下一条缝；一根居中的列反而
把宽度全留给代码和表格。这也是 Android 一直以来按最短边分手机和平板的理由。

| 元素 | token | 取值 | 依据 |
|---|---|---|---|
| 中等窗起（宽） | `DsSpacing.windowMediumMin` | 600 | M3 medium 断点；dsh-go `WindowClass.mediumMin` |
| 扩展窗起（宽） | `DsSpacing.windowExpandedMin` | 840 | M3 expanded 断点；dsh-go `WindowClass.expandedMin` |
| 紧凑窗高上限 | `DsSpacing.windowCompactHeight` | 480 | M3 compact height；手机横屏（412 高）因此仍是紧凑类 |
| 平板抽屉宽 | `DsSpacing.drawerSidebarWidth` | 320 | dsh-go `AdaptiveMetrics.sidebarWidth`；比手机抽屉（288）宽一档，会话标题多显示几个字 |
| 顶栏 / 输入条内容列宽 | `floatingColumnWidth(页宽)` | 可读列（§4.16）两侧各再窄 `chatFloatInset`；手机 = 屏宽 | 三者共用一列：≡ 与正文左缘对齐，⊕/⋮ 与右缘对齐；宽窗按可读屏宽缩放 |
| 页面让出距离 | `DsWindowClass.pageInsetFor(窗口宽)` | = 抽屉宽 | 让路距离必须跟抽屉走：手机上让 288 剩 72（官方残条），平板横屏让 320 剩 861，会话页整页可见 |

**三档行为（三档共用同一套抽屉）**：

1. **紧凑**（宽 < 600 或高 < 480）——就是今天手机上的样子：抽屉式推挤，
   正文、顶栏、输入条都按屏宽排（≤720 时 `readableColumnWidth` 返回屏宽，
   与改动前逐字相同）。
2. **中等**（600 ≤ 宽 < 840）——抽屉改用 `drawerSidebarWidth`；正文列按
   §4.16 的 `readableColumnWidth` 缩放（738 宽时是 720），顶栏与输入条
   再窄两侧各 `chatFloatInset`。
3. **扩展**（宽 ≥ 840）——同上，抽屉宽 320。**页面只让出抽屉那一条**，
   右侧剩下的整页宽（横屏 1181 − 320 = 861）给会话页，不会被推出屏外；
   正文列在这 861 里按可读屏宽算（775），两侧只留少量余量，不再二次居中收窄。

> **为什么不常驻侧栏**：真机反馈 2026-11-20——平板横屏要的是「显示完整」，
> 抽屉式会话列表够方便；常驻侧栏白占 320dp，换来的只是少点一次。所以三种窗口
> 一律抽屉式，尺寸类只决定「抽屉多宽」和「页面让出多少」。
>
> **让路的距离为什么不能写死 288**：手机的 288 是屏宽的 80%，推完只剩一条残条；
> 平板上若还让 288，抽屉宽 320 就比页面让出的多 32，右侧错出一条——所以
> `pageInsetFor` 直接取抽屉宽，让出多少就占多少，两边严丝合缝。
>
> **宽窗为什么不再收在 720**：真机反馈 2026-11-21——平板横屏把正文居中收在 720，
> 两侧各空出 230dp，看着像一列邮票贴在白纸上。用户口径（2026-11-21）：
> 整个 App 所有界面都不再限制 720 宽，按可读屏宽缩放少量——尺子见 §4.16。
>
> **手机上「推走」、宽窗上「缩窄」**：紧凑窗整页 `Transform.translate` 推走，
> 页面宽度不变，右边露出残条（官方 official-drawer.png 的样子）；中等 / 扩展窗
> 改为 `Padding(left:)` 把页面**缩窄**到剩余宽度。真机反馈 2026-11-20：
> 平板横屏若整页推 320，顶栏右侧的 ⊕/⋮ 会越出右缘被裁掉。


## 4.16 全 App 可读列宽 · 不再固定 720（2026-11-21 task-11）

§4.15 定外壳怎么分槽、抽屉怎么让路；这一节管**内容列到底多宽**。会话页正文、
HITL 卡片、设置、Markdown 阅读、子会话历史、目录浏览，以及所有模态 sheet，
全部走同一条尺（`lib/ui/window_class.dart`）：

```text
readableColumnWidth(可用宽)
  = 可用宽                                   （可用宽 ≤ 720）
  = min(可用宽, 可用宽 × readableScale)        （可用宽 > 720，readableScale = 0.9）
```

| 窗口宽 | 列宽 | 两侧各留 |
|---|---|---|
| 360（手机） | 360 | 0 |
| 738（平板竖屏） | 720 | 9 |
| 861（横屏 · 抽屉打开后） | 775 | 43 |
| 1181（平板横屏） | 1063 | 59 |
| 1600 | 1440 | 80 |

- **手机上列宽就是屏宽**，与改动前逐字相同（旧值 720 / 692 都比 360 大，
  经 `ConstrainedBox` 后一样铺满，所以手机不需要回归新数值）。
- **超过 720 后按 0.9 跟着屏宽长，没有第二道上限**。用户口径（2026-11-21）：
  「整个 App 所有都不应该限制 720 宽，应该按照可读屏幕视图缩放少量」。
  这是对 dsh-go 的有意偏离（`app/lib/ui/theme/shapes.dart:83` 仍是 720 硬上限）。
- 浮层控件（顶栏、输入条）比正文列再窄两侧各 `chatFloatInset`（14）：
  `floatingColumnWidth`。屏幕上没有富余时（手机）直接铺满，不缩。

| 位置 | 取值 | 说明 |
|---|---|---|
| 正文行（会话页） | `readableColumnWidth(LayoutBuilder 实际宽)` | 抽屉缩窄页面时跟着收，不看向整窗宽 |
| 顶栏 / 输入条 | `floatingColumnWidth(同宽)` | 比正文窄 14/侧；手机 = 屏宽 |
| HITL 卡（审批 / 提问） | `readableColumnWidth(同宽)` | 与正文同轴，卡片右缘对得上消息 |
| 二级页 | `readableColumnWidth(MediaQuery 窗宽)` | 全屏路由，没有抽屉，直接用窗宽 |
| 模态 sheet | `modalSheetConstraints(context)` | 覆盖 M3 默认的 `maxWidth: 640` |

> **为什么不直接写 0.9 × 屏宽**：屏宽 360 时 0.9 只剩 324，手机反而更窄。
> 先「不足 720 用满」再缩放，手机逐字不变，平板才开始长。
>
> **为什么不是 `double.infinity`**：上一轮 WIP 曾用无穷大直接铺满，
> 一行 1181dp 读起来要来回摆头；0.9 正是用户要的「缩放少量」。
>
> **sheet 为什么要显式传 constraints**：M3 的模态 bottom sheet 默认
> `BoxConstraints(maxWidth: 640)`（`bottom_sheet.dart` 的 `_BottomSheetDefaultsM3`），
> 宽窗下比正文列还窄；不覆盖就会在平板中间留一条比正文窄的「浮岛」。
>
> **二级页为什么也用同一条尺**：设置、Markdown、子会话历史、目录浏览都从会话页
> 推出去，翻进翻出若横向跳宽，观感像两个 App。同一个函数各页各算，得到的是同一个数。

## 4.17 本轮改动卡 · 生成文件卡 · 查看改动（2026-11-21 task-12）

会话页轮尾在「已完成，用时 N 秒」之后追加两类卡（正在跑的一轮不出卡，计数会跳）：

| 卡 | 触发 | 结构 |
|---|---|---|
| 改动了 N 个文件 | 本轮有成功的 edit/write | 标题 + 多文件时合计 `+N −M`；最多 3 行（文件名 / 弱化目录 / `+N −M`）；底栏「查看改动」+「还有 N 个文件」 |
| 生成了 N 个文件 | 本轮 write 新建了文件，或回复里有 markdown 图片/文件链接 | 最多 4 行（40×40 缩略图 / 文件名 / 「图片 · PNG」）；超出收进「全部 N 个文件 ⌄」；行尾 ⋯ 开复制路径 / 分享 |

两张卡都复用既有视觉：`bgLayer1` 底、`bubbleRadius` 圆角、`borderL2` 描边、
`DsTypography.smallStrong/small/codeBlockLabel`，**不新增颜色与字号**；
行间距走 `chatGapCard`（与交付文件卡同一档）。

**「查看改动」页**：顶栏（返回 / 「本轮改动」/ 合计 / 复制路径）、横向文件 chips、
正文文件绝对路径 + `+N −M 修改 K 次`、每个 hunk 标「第 i 次修改」并画红绿行
（`diffAdd`/`diffRemove`/`mdCodeBlockText`，等宽字体）。

**数据从哪来**（桥没有 workspace-changes 查询面，客户端自己推导）：

```text
turnChangesOf(messages, turn)
  只认成功的 edit/write（failed 跳过）
  meta.diffs[{path, oldText, newText}]      ← tool/result 的 data.meta，桥原样透传
  拿不到 → 参数 file_path / old_string / new_string / content
  write 且 meta.operation=create（或 oldText 空）→ created
  同文件多次编辑：合并 +N/−M，逐次留 hunk（「第 i 次修改」）
```

- 行级差异用 `diffLinesOf`（`code_diff.dart`）：先裁公共前后缀再做 LCS，
  中间的公共行也标 ctx——只做前后缀会把改一行算成「后半段全删全加」；
  表超过 40 万格的大文件退回前后缀裁剪，不拿内存换精度。
- 「生成文件」里 markdown 相对路径按**本轮最后一次 bash 的 `meta.cwd`** 拼绝对；
  没有 cwd 就跳过，不猜路径。
- 正在跑的轮次不出卡（`input.streaming && identical(turns.last, turn)`）。
- 这是对 dsh-go 的对齐实现（dsh-go 的 change_card / artifact_card / turn_summary），
  **已接** `workspace-changes-v1`（`app/lib/bridge/workspace_changes.dart`、
  `app/lib/ui/workspace_change_source.dart`），摘要/diff 全走 `workspace-changes-summary` /
  `workspace-changes-diff` 帧；能力位缺失或请求失败时回退本地推导，REST 无等价端点。

## 4.18 输入条：多图 · @ 引用 · 任务条（2026-11-21 工单 1–5）

**多图（工单 2）**：待发送图片从单个字段改成列表，最多 6 张；每张单独删。2026-12-03
起改版：不再是输入条第二行的文件名 chip，而是输入条**上方**一条缩略图带
（`ui/composer_images.dart`）——撑满一行再横滑、正向排布、单张也贴左边缘；点缩略图
看大图（复用 `openImageViewer`），删图只认右上角那枚 18dp 的叉（命中区 24）。发送时逐张校验 8 MiB（companion `MAX_SOURCE_IMAGE_BYTES` 口径），
一帧里多张 `PromptPart.image`，文本可空。

**「+」与文件夹常驻（工单 5）**：两个圆钮不再跟发送键三态联动（旧实现
`showAddImage: sendKey != stop` 会让运行中空输入时整排消失），改为常驻、
只在「未连接」时置灰。文件夹钮点一下聚焦输入框并插入 `@`（官方「选择项目中的内容」
同一路径）。

**@ 面板（工单 3、4）**：

| 分组 | 数据源 | 插入文本 |
|---|---|---|
| 对话 | `ChatState.sessions`（抽屉同一份，最多 6 条、去掉当前会话） | `@[标题](dsh-session:<id>)` |
| 文件与文件夹 | 授权根目录页（`gatewayListEntries`） | `@path`；含空白 `@"path"`；目录以 `/` 结尾 |

- 目录下钻：草稿里的 `/` 之前当目录、之后当过滤片段，按父目录拉一层，不再全树扫。
- mention 语法以内核为准：文件 `@path`（官方 `formatFileMention`）、会话
  `@[label](dsh-session:id)`（`renderSessionMention`）。桥的 kernel 白名单没有
  `fileReferences/list` 与 `sessionReferenceResolver/candidates`，所以客户端自己拼。
- 多根合并时 `path` 保持根内相对路径（以前拼了 label 前缀，导致 mention 与下钻都错）。

**任务条（工单 6，移植 dsh-go 的 dock/todo_bar（ArkTS 无关的 Flutter 参考实现））**：输入条上方一行摘要
「2/4 · 正在：跑测试」+ 2px 进度线，点一下原地展开清单（卡内滚动，最高 168vp）。
全完成显示「全部完成」；运行中且当前项进行中显示「正在：…」；否则「下一步：…」。
数据走既有投影 `todoItems(state.projections)`，不额外请求内核；无清单时不占位。
视觉复用 `bgLayer1` / `borderL2` / `brand` / `diffAdd` / `settingsCardRadius`，
不新增颜色字号。

**斜杠面板（2026-11-21）**：三态（候选 / 参数提示 / 不显示）与关闭语义（点外部 ·
返回键 · Esc 只关面板、文本不变不重弹）固定为实现与测试口径；视觉全部走新增的
`DsSpacing.palette*` 与
`DsColors.paletteRowHighlight`，无裸值：

| 位置 | token | 值 | 说明 |
|---|---|---|---|
| 容器圆角 | `DsSpacing.paletteRadius` | 28 | `AppShape.xl` |
| 容器最大高 | `DsSpacing.paletteMaxHeight` | 308 | 行高 56 × 5.5 行 |
| 行内缩 | `DsSpacing.paletteRowInset` | 6 | 左右各 6，同时是列表上下 padding |
| 行圆角 | `DsSpacing.paletteRowRadius` | 22 | `paletteRadius − paletteRowInset` |
| 行最小高 | `DsSpacing.paletteRowMinHeight` | 52 | 两行文字 + 上下 8 |
| 行内边距 | `paletteRowPadLeft/Right/Top/Bottom` | 2/12/8/8 | 图标槽左缘 2 |
| 图标槽 / 图标 | `paletteIconSlot` / `paletteIconSize` | 32 / 20 | 槽宽 32 居中 20 号图标 |
| 图标/文字间距 | `paletteIconGap` | 10 | 图标槽与文字列 |
| 回车提示 | `paletteEnterSize` / `paletteEnterGap` | 16 / 8 | 只在「已输入名字且是第一行」显形 |
| 选中底色 | `DsColors.paletteRowHighlight` | 黑 6% / 白 6% | dsh-go `onSurface.withAlpha(0.06)` |
| 空态内边距 | `paletteEmptyPadTop/Left/Right` | 14 / 14 / 18 | 「没有匹配的指令，按普通消息发送」 |

第二行文案口径（dsh-go `activitySlash*`）：`命令 · 执行` / `命令 · 填入` / `技能 · 填入`，
再拼 ` · <description>`；参数提示态写 `<description> · 输入参数后发送`。

**历史加载错误条（工单 1）**：断链（`NOT_CONNECTED`）不再写成「加载历史失败」红条
（顶栏已有连接态，重连成功会自动重拉）；重拉成功后会把残留的「加载历史失败」清掉。

## 4.19 「+」附件面板 · 彩色宫格 + 本对话分组（2026-11-22 task-13）

结构对照 dsh-Go `app/lib/ui/chat/widgets/plus_panel.dart`（`PlusPanelMetrics`：
side=16 / gap=8 / square=60），**不 import 其组件**，尺寸与配色全部落本仓 token。
落点：`app/lib/ui/plus_panel.dart`（面板）+ `app/lib/design/design_tokens_plus.dart`
（`DsPlusPanel` 尺寸与 `DsPlusTileColors` 宫格配色，同为 `tokens.dart` 的 part ——
`design_tokens_layout.dart` 已 501 行，再加就破宪法 §7 的单文件 500 行）。

**格子取舍（宁缺勿假）**：只留本仓真有能力的「相册」（`DshPlatform.pickImage`，
Android 侧 `ACTION_GET_CONTENT`）与「文件」（输入条既有 `@` 提及插入）。
dsh-Go 的「拍照」（本仓原生通道无相机 Intent）、「生成」「语音通话」整格删除；
「手机操控 · 确认方式」是 dsh-Go 的原生 `setPolicies`，本仓没有，整块删除。

| 位置 | token | 值 | 说明 |
|---|---|---|---|
| 面板左右边距 | `DsPlusPanel.side` | 16 | 宫格首/末格与分组卡片对齐（dsh-go side） |
| 格间距 | `DsPlusPanel.gap` | 8 | 两格之间（dsh-go gap） |
| 彩色方块 | `DsPlusPanel.tileSize` | 60 | dsh-go `square` |
| 方块图标 | `DsPlusPanel.tileIconSize` | 26 | dsh-go `Icon(size: 26)` |
| 方块圆角 | `DsPlusPanel.tileRadius` | 18 | dsh-go `AppShape.lg` Squircle 同值圆角 |
| 单格上下内距 | `DsPlusPanel.tilePadV` | 10 | dsh-go `symmetric(vertical: 10)` |
| 方块↔文字 | `DsPlusPanel.tileLabelGap` | 8 | dsh-go `SizedBox(height: 8)` |
| 宫格上内距 | `DsPlusPanel.tilesTop` | 4 | dsh-go `fromLTRB(16, 4, 16, 0)` |
| 宫格↔卡片 | `DsPlusPanel.cardGap` | 16 | dsh-go `SizedBox(height: 16)` |
| 分组标题左缩/下距 | `cardTitlePadH` / `cardTitleGap` | 4 / 8 | 比卡片左缘再进 4 |
| 行标题↔取值 | `DsPlusPanel.rowGap` | 12 | 行内弹性空隙 |
| 行尾 › | `DsPlusPanel.chevronSize` | 18 | 与设置页行尾同观感 |
| 面板底部留白 | `DsPlusPanel.bottomPad` | 20 | dsh-go 末尾 `SizedBox(20)` |
| 拖拽把手 | `handleWidth` / `handleHeight` / `handleTop` / `handleBottom` | 36 / 4 / 8 / 6 | 纯装饰把手，sheet 本身可下拉 |
| 相册格底色/图标 | `DsColors.plusAlbumBg` / `plusAlbumFg` | `brand` 淡染 10%（深 18%）/ `brand` | 无新色值，取品牌语义色 |
| 文件格底色/图标 | `DsColors.plusFilesBg` / `plusFilesFg` | `chatStatusOk` 淡染 12%（深 18%）/ `chatStatusOk` | 与相册格区分开的第二色 |
| 卡片底/圆角/行高 | `DsColors.settingsSurface` / `DsSpacing.settingsCardRadius` / `settingsRowMinHeight` | 复用 | 与设置页分区同一套 |
| 文字 | `DsTypography.smallStrong`（分组标题）/ `base`（行标题）/ `small`（取值、格名） | 复用 | 无新增字号 |

「本对话」卡片两行：`权限 → <当前档位> ›`（叠一层既有 `_PermissionSheet`，
换完重读当前档位）、`计划模式 → Switch`（`/plan` / `/plan off`）。本仓 ChatState
尚未折叠 `plan/mode` 投影，开关读不回服务端当前值，只记本会话最近一次发出的命令
（`plus_panel.dart` 的 `_planMemoValue`），真实结果以命令卡 ✓/✗ 为准。

## 4.20 会话页控件尺寸 · 按 dsh-go 源码逐值复刻（2026-11-22 task-14）

数据来源：`dsh-go-src/dsh-Go/app/lib/ui/chat/`（`widgets/stream_row.dart`、`widgets/user_bubble.dart`、
`widgets/message_actions.dart`、`widgets/turn_footnote.dart`、`composer.dart`、`chat_header.dart`、
`theme/shapes.dart`）。**颜色仍用本仓 token**，只搬位置/尺寸/处理方式。

| token | 值 | 出处 / 用途 |
|---|---|---|
| `DSpace.screenPad` | 12 | dsh-go `AppSpace.floatInset`：页面左右边距，顶栏与输入条同款 |
| `DSpace.topBarHeight` | 56 | `chat_header.dart:89 barHeight`（不含状态栏） |
| `DSpace.chatListOverlap` | 6 | 列表视口伸到输入条上沿下方 6dp（`_ChatLayout.overlap`） |
| `DSpace.userBubbleMaxFraction` | 0.82 | 用户气泡最大宽 = 可用宽 × 0.82 |
| `DSpace.bubbleRadius` | 20 | 用户气泡圆角（`AppShape.bubble`） |
| `DSpace.messageTimeGap` | 4 | 用户气泡与其下方时间戳的间距（2026-12-12，只用户消息有） |
| `DSpace.attachmentCardPad` / `attachmentCardMaxWidth` | 8 / 240 | 用户气泡里附件卡的内边距 / 最大宽（长文件名省略） |
| `DSpace.streamLead` / `streamGap` / `streamIndent` | 24 / 8 / 32 | 过程行图形列宽 / 图形→文字 / 文字列起点 |
| `DSpace.streamMinHeight` / `streamBleed` | 32 / 8 | 过程行最小高 / 点按高亮左右出血 |
| `DSpace.toolGlyphSize` / `toolGlyphRadius` / `toolGlyphIconSize` | 24 / 7.68 / 14.4 | 过程行图形底块（圆角 = lead × 0.32） |
| `DSpace.turnRowHeight` | 36 | 轮尾汇总行最小高（`turn_footnote.dart`），无分隔线 |
| `DSpace.composerRadius` / `composerRadiusOpen` | 28 / 20 | 输入条玻璃圆角（双行展开 28→20） |
| `DSpace.composerKeySize` / `composerKeyGap` | 36 / 6 | 输入条圆键直径 / 键与文字间距 |
| `DSpace.composerFontSize` / `composerLineHeight` | 15 / 1.45 | 输入条字号与行高 |
| `DSpace.composerTextInset` | 8 | 文字区左右内缩（双行模式 `_inset`） |
| 动作栏 | 36×36 格、图标 20、整条左出血 8 | `message_actions.dart` |
| 思考行摘要 | 常规体 13 / 1.3 / textTertiary | `thinking_pill.dart`（思考预览不是等宽体，工具行摘要才是） |
| 展开体缩进 / 竖线 | left 32 / 1px `borderL1` α0.8、上下 4/8 | `StreamThread` |
| 卡片（改动 / 产物） | 标题行 (16,16,16,8)、底栏 (16,4,12,4) 且最小高 44、圆角 20 | `chat_card.dart` / `ChatCardFooter` |
| 回到底部圆钮 | 44 圆 / 图标 20 / 右 12 / 下 12 | `chat_list.dart` 的 `_jumpToLatest`（dsh-go 同款 44 + floatInset 12） |
| 会话面板 TAB | 胶囊等宽 78、间距 8；两端各留半屏 padding，选中项滚到正中（偏移 = i×(78+8)） | `session_tabs_sheet.dart` |
| 贴底判定容差 | 24 | `kAtBottomTolerance`：离底 ≤24 算贴底（跟随/圆钮显隐同口径） |

## 4.21 输入条开合 · 超长编辑（2026-11-27）

对照 dsh-Go `app/lib/ui/chat/composer.dart`（`_ComposerRows` / `_RenderComposerRows` /
`Composer.linesFor`）重做本仓输入条，**内容驱动**而不是焦点驱动：

- **两态**：空输入（无文字、无待发图）单行——`+` / 文字 / 上下文环 + 发送键；有文字或
  待发图 → 280ms `easeInOutCubic` 展开第二行，文字跨整行，第二行放模型 chip / 图片 chip /
  「展开编辑」，尾部仍是环 + 发送键；清空文字并删光图后自动收回。圆角随之 28 → 20
  （`composerRadius` / `composerRadiusOpen`，见 §4.20）。
- **几何**：`composer_rows.dart` 的 `_ComposerRows` 是自定义 RenderObject（children 顺序
  `[text, leading, footer, trailing]`），单行文字宽 = 总宽 −（leading + 8）− 8 − trailing，
  展开时插值到 总宽 − 2×`composerTextInset`；键行始终贴底，`footer` 在开合进度 ≤ 0.5 时不
  接命中与语义（`_footerLive`）。
- **可见行数**：`_maxLines = clamp(可用高 × 0.4 / (15 × 1.45), 2, 6)`，可用高 = 屏高 −
  键盘 inset，与 dsh-Go `Composer.linesFor` 同式；超出时 `TextField` 内部滚动。
- **超长处理**：`TextPainter` 估算行数 > `_maxLines` 时，第二行尾部出现「展开编辑」圆钮
  （`Icons.open_in_full`，tooltip「展开编辑」），点开 90% 屏高底部弹层
  `showComposerLongEditor`（`composer_editor.dart`）：头部「编辑消息 · N 字 · 完成」，
  正文 `TextField(expands: true)`，`完成` 把文字写回输入条 controller 并同步草稿
  （`composerDrafts`），再把焦点交还输入条。
- **动效 token**：`DsMotion.composerExpand = 280ms`、`composerExpandCurve =
  Curves.easeInOutCubic`（对齐 dsh-Go `AppMotion.collapse` / `collapseCurve`）。
- **测试**：`test/composer_expand_test.dart`（空输入单行 / 有文字展开 / 清空收回 / 8 行出现
  展开钮并走完弹层写回 / 短文本无展开钮）。注意 `AnimationController.forward()` 后第一帧
  只对齐 ticker 起始时间，测试要 `pump()` 再 `pump(400ms)`。

## 4.22 顶栏 chip 带 · 后台任务 · 抽屉组织（2026-11-28 P0，全部复用既有 token）

对齐 dsh-go 会话页外围信息（`chat_header.dart` / `job_*` / `drawer`），本批不新增色值，
只登记新组合的尺寸与语义：

- **顶栏单行**：高 56dp。会话列表菜单固定在标题胶囊前面；标题胶囊吃掉剩余宽度；成员、
  新建、更多排在右侧。后台任务与定时任务都不再占顶栏：
  - 定时任务收进输入条右侧、上下文环之前：24dp 浅黄圆形时钟（`composerScheduleSize = 24`，
    `chatStatusWarn` 16% 底 + 同色 `schedule_outlined`），点开定时任务面板。
  - 详情页顶部把 `job.label` 当命令全文显示（可换行、可长按复制），框高上限
    `DsSpacing.jobCommandMaxHeight` = 160（约 10 行 12 号等宽字），超出在框内滚动；
    列表标题放宽到两行 —— 命令常常长过一屏宽，只露一行等于只看到解释器路径
  - 后台任务胶囊高 20dp、左右内边距 8dp（`jobsPillHeight` / `jobsPillPadH`），浅绿底
    `chatStatusOk` 16%（`statusTintAlpha`）+ 同色文字，留在活动条右端。
  - 有后台任务时活动条上下内边距收到 4dp、左右各减 2dp；只有后台任务、没有活动文案时
    不画整条底色，只留右对齐的胶囊。
- **状态点（2026-11-28 二次收口）**：模型/上下文/子代理/在线文字都已在输入条或面板有入口，
  顶栏不再重复；连接状态改成标题胶囊前的一枚 `chatStatusDot` 色点：绿常亮=已连接，
  绿呼吸=生成中（工作中），黄常亮=连接中/重连，红常亮=断开/鉴权失败，蓝常亮=等审批/回答，
  灰常亮=未连接。
- **智能团队圆钮（2026-11-29）**：36dp 圆形，成员数 >0 时浅绿底
  `chatStatusOk` 16%（`statusTintAlpha`）+ 同色 `groups_outlined`，并在图标人头上方用
  `DsTypography.citation`（9px，w700）显示成员数，>99 显示 `99+`；有成员正在工作
  （phase=provisioning 或对应会话 running）时图标 900ms 呼吸（透明度 0.35↔1），
  读屏追加「工作中」。
- **后台任务面板**：行高与定时任务面板一致（`scheduleRow` 口径），运行中状态点用
  `chatStatusBusy`，失败用 `chatStatusError`；输出等宽字体 `DsTypography.mono`，长文本在
  sheet 内滚动，truncated 时顶部给「更早输出已省略」提示。
- **输入条上方 dock 栈**：排队 / 目标 / 活动 / 任务四条 dock 与输入框之间统一用
  `dockStackGap = 4dp`（此前 16 / 6 混用），彼此紧贴，最后一层紧挨输入框上沿。
  有后台任务时活动条上下内边距收到 4dp、左右各减 2dp，右侧放「后台 N」绿色胶囊；
  没有活动但有任务时不再画整条底色，只显示右对齐的胶囊。
- **上下文环内百分比（2026-11-29）**：22dp 圆环（stroke 2.6dp）内居中显示百分比数字，
  用 `DsTypography.citation`（9px）同环色、w600；不再在环右侧另起「上下文 / N%」文字。
  环本身仍同时是点击区与会话语义（`上下文 N%`）。
- **抽屉组织**：置顶分组标题与时间组标题同字号（`DsTypography.caption`，`labelTertiary`）；
  未读圆点 6dp，取 `brand`；多选勾选框行高 +0，复用 `SessionOrgRow` 的 44dp 点击区；底部
  多选操作条高 56dp，归档主按钮用 `brand`，计数文案带成功/失败数。
- **产物卡菜单**：底部 sheet 三项（打开/预览、复制路径、分享文件），行高 48dp，图标
  `labelSecondary`；「分享文件」失败回退路径分享时用 SnackBar 明说，不静默。

## 4.23 AI 显式标识角标与首启同意页（2026-11-29 上架合规，2026-12-01 改为行内挂正文末尾）

| token | 值 | 依据 |
|---|---|---|
| `DsSpacing.aiMarkPadH` | 4.0 | 字号 9 的「AI」两侧各 4，视觉像上标而不是按钮 |
| `DsSpacing.aiMarkPadV` | 1.0 | 压到 1，不让角标撑高正文首行 |
| `DsSpacing.aiMarkRadius` | 4.0 | 与 `inlineCodeRadius` 同档，小尺寸下不显生硬 |
| `DsPalette.aiMarkFgLight` | `#C0453F` | **行内浅红**（2026-12-01）：白底上可辨又不过艳 |
| `DsPalette.aiMarkFgDark` | `#B08A84` | 深色底上的浅红，不发闷 |
| `DsPalette.aiMarkBgLight` | `#FBEEEB` | 浅红淡染底，像一层极浅的红 |
| `DsPalette.aiMarkBgDark` | `#3A2322` | 深红淡染底，与深色界面一致 |
| `DsPalette.aiMarkBorderLight` | `#F2C9C4` | 极淡红描边，让角标在底色上有轮廓 |
| `DsPalette.aiMarkBorderDark` | `#4A2E2C` | 深色主题的描边 |

`DsColors` 侧三个语义别名：`aiMarkFg` / `aiMarkBg` / `aiMarkBorder`，按 `dark` 取上表两套值
（UI 代码只许走这三个别名，不许裸写色值）。

- **位置（2026-12-01 变更，用户要求）**：助手消息正文**最后一个字的后面**，行内跟随正文；
  不再放右上角。实现走 `ui/ai_origin_mark.dart` 的 `injectAiMarkDirective()`——先在正文末尾
  插入一段私有区哨兵 `\u{E020}\u{E021}`（避开引擎自用的 `\u{E010}`–`\u{E013}`），再由
  `gpt_markdown` 的 `InlineDirective` 在渲染时换回角标控件（`inline_directive.dart` 的
  mask/expand 两段式）。插入位置做围栏感知：**末尾停在未闭合的代码块里时不插**（哨兵会被
  引擎当代码原样保留），等围栏闭合后再挂；**末尾是表格行 / 分隔线 / 围栏收尾行时另起一行**，
  避免角标钻进单元格或代码块。流式回复同样出角标，正文为空不出。
- **字色/底色**：`aiMarkFg` + `aiMarkBg` + `aiMarkBorder`，字号 `DsTypography.citation`（9）
  字重 w600、字距 0.5——遵守 50104 §12.17「显式标识须可被用户明显感知」，同时不抢正文注意力。
  用户要求「浅浅红色，不影响主题」，故两主题各取一套红，不随品牌色。
- **无障碍**：`Semantics(label)` 与 `Tooltip` 均为「内容由人工智能生成，请注意核实」，读屏可读。
- **首启同意页（`ui/consent_gate.dart`）**：全部复用既有 token——标题 `h2`、正文 `small`、
  链接按钮 `OutlinedButton`（边框 `inputBorder`、字色 `brand`、最小高 44）、
  主按钮 `FilledButton`（`brand` 底 + `onBrand` 字、最小高 48）；页面边距 `settingsPadH/V`，列宽 `readableColumnWidth`。
  不加新色值。
- **用户协议第四条**写明「每条 AI 回复正文的末尾、最后一个字的后面显示 AI 角标」，
  改样式/改位置必须同步改 `ui/legal_docs.dart`（隐私政策第四节同源）。



## 4.24 品牌标记 · 启动闪屏 · 应用图标（2026-12-07）

品牌标记由「官方空态鲸形复刻」改为**自绘「对话气泡 + 闪电」**（用户 2026-12-07 反馈：
不能再用鲸形，换个方向/颜色自己画）。几何唯一来源是 `scripts/brand-icons.py`
的 `mark_mask()`（归一化坐标），Flutter 侧 `lib/ui/brand_mark.dart` 用同一套坐标重绘；
改比例时两边一起改，再跑 `python3 scripts/brand-icons.py` 出全部位图。

- 标记：圆角对话气泡（`0.07..0.93 / 0.05..0.75`，圆角 `0.24`）+ 左下尾巴（到 `0.94`），
  中间镂空闪电负形。颜色 `markLight=#12B8A6` / `markDark=#2DD4BF`（`DsPalette.markLight /
  markDark`，`DsColors.brandMark`）。空态尺寸 34×34dp（`DsSpacing.brandMarkWidth/Height`）。
  抽屉品牌区 0.4×工具栏高（22dp），同一绘制。
- 启动闪屏：底色 `#0B1220`（品牌墨色，浅/深色一致，`res/values/colors.xml`
  `splash_background`），居中 160×122dp 标记（青绿，`res/drawable-*/splash_logo.png`），
  由 `res/drawable/launch_background.xml` 的 layer-list 画；`LaunchTheme` 设
  `windowTranslucentStatus`，状态栏呈深色叠加。
  **Android 12+ 的 `windowSplashScreenBackground/AnimatedIcon` 在华为/HarmonyOS 上
  只认底色不画图标**，所以必须不用这些属性、走 activity 的 `windowBackground`。
- 应用图标：青绿底 + 白色标记。Android 遗留图标 `mipmap-*/ic_launcher.png`
  （48..192，圆角 22%），自适应图标 `mipmap-anydpi-v26/ic_launcher{,_round}.xml`
  + `mipmap-*/ic_launcher_foreground.png`（108dp 画布，标记占 62%），
  底色 `@color/ic_launcher_background=#12B8A6`；iOS `AppIcon.appiconset` 全尺寸
  （RGB，无 alpha）；鸿蒙 `app/ohos/.../media/icon.png` 1024。
- iOS 启动屏：`LaunchScreen.storyboard` 底色 `#0B1220`，`LaunchImage*.png` 为
  透明青绿标记（120/240/360，contentMode=center）。
- 鸿蒙启动窗口：`module.json5` 的 `startWindowBackground=@color/start_window_background`
  （`entry/.../element/color.json` = `#0B1220`）、`startWindowIcon=$media:start_icon`
  （透明青绿标记 512，系统启动窗不画方底，直接落在墨色上）。

## 4.25 思考/回复「译」按钮（2026-12-11，全部复用既有 token）

按需翻译的入口与译文块（`lib/ui/translate_block.dart`，协议见 bridge issue #33）。
**没有新增任何色值/字号**：按钮用 `labelTertiary`、译文底用 `bgOverlay`、
圆角用 `inlineCodeRadius`、内边距用 `inlineCodePadH/V`，都是既有 token。

- 「译」胶囊：高约 20dp（`codeBlockLabel` 13/20 + 上下 2dp），左图标 `Icons.translate`
  13dp，图标与文字间距 4dp。默认无底色，展开时底 `bgOverlay`（与展开态一致），
  忙碌时图标位置换 10dp 转圈（`labelTertiary`，描边 1.5）。
- 译文块：按钮下方 `thinkBodyPadTop` 间距，底 `bgOverlay` + `inlineCodeRadius` 圆角，
  内边距 `inlineCodePadH`/`codeBlockPadV`；正文 `base`（思考行用 `codeBlockLabel`），
  文字色 `labelPrimary`，`SelectableText`（可复制）。
- 失败原因：同一行按钮右侧，`codeBlockLabel` + `labelTertiary`，不占新行。
- 出不出按钮的判据（`shouldOfferTranslation`）：trim 后 rune 数 ≥ 8；
  纯空白 / 一个词（`ok`）不出。
- 位置：思考行**展开全文**下方（收起摘要时不显示，免得每行都多一颗按钮）；
  助手正文（含流式）末尾、操作条之前。

## 4.x DS Bot 团队页（2026-12-16 观感重做）

DS Bot 的 Bot/群聊列表与聊天页对齐主聊天页的卡片语言，全部走既有 token，
不新引入裸色/裸字号。以下为新增的布局 token（登记在 `design_tokens_layout.dart`）：

- `dsBotCardPadH` / `dsBotCardPadV` = 14 / 12：Bot/房间卡内边距，比通用设置卡略紧。
- `dsBotCardRadius` = 14：卡片圆角，与 `settingsCardRadius` 同档。
- `dsBotCardGap` = 10：卡片之间的竖向间距。
- `dsBotBadgeRadius` = 6：状态徽章圆角（主 Bot / 置顶 / 等待 / 暂停）。
- `dsBotBadgePadH` / `dsBotBadgePadV` = 8 / 2：徽章内边距。
- `dsBotAvatarSize` = 44：列表卡头像直径（比默认 40 大一档，突出主体）。
- `dsBotBubbleRadius` = 14：聊天气泡圆角（Bot 左气泡带 4dp 尖角，参考主聊天页）。
- `dsBotBubbleMaxWidthFrac` = 0.82：气泡最大宽度占可用列宽比例，与主聊天页用户气泡同档。
- `dsBotSkeletonRows` = 4：加载骨架屏行数。

配色与字号全部复用：`bgLayer1`（卡底）、`borderL2`（卡描边）、`brand`（主 Bot/强调）、
`chatStatusOk`（在线/等待）、`chatStatusWarn`（暂停/受阻）、`labelPrimary/Secondary/Tertiary`（三级文字）、
`DsTypography.baseStrong`（卡片标题）、`small`（副信息）、`caption`（徽章/时间）。

## 4.y 发送者身份色 · DS Bot 群聊按 bot.color 着色（2026-12-16）

官方 DS Bot 群聊里**每个 bot 按自身 color 给作者名/头像着色**，人 vs 机器人一眼可分。
桥下发的每条聊天消息带 `color`（ink id 或 `#rrggbb`），本仓把它落进 token 层统一解析，
登记在 `design/design_tokens_inks.dart`（`part of tokens.dart`），不新增裸色值：

- **色表 `DsInks.palette`**：name → [浅色, 深色] 一对，逐值照搬上游
  `ds-bot/src/shared/inks.js` 的 INKS（deepseek/rose/sky/blue/violet/gray… 共 19 个）。
  这是**数据契约**——桥下发的 color 就是这些 id，两端必须同值，不是官方视觉资产复制。
- **`DsInks.legacy`**：改名过的旧 id（kimi→charcoal、qwen→cobalt…）先映射新名（上游 LEGACY_INKS）。
- **`DsInks.resolve(color, dark)`**：`#rrggbb` 原样（归一化 `#RRGGBB`）；命名色按明暗取对应档；
  旧名走 legacy；未知/空一律回落 `gray`，绝不抛异常（容错对齐上游 `resolveInkColor`）。
- **`DsColors.inkOf(color)`**：UI 层唯一入口，`inkOf` 已带当前主题明暗，UI 不碰裸色。

落点（`ds_bot_bubble.dart` / `ds_bot_avatar.dart`）：
- Bot 消息作者名 = `inkOf(item.color)`（无 color 回落 `labelSecondary`）。
- Bot 头像首字母圈 = 身份色淡染底（浅 15% / 深 28%）+ 本色字；有头像图则不变。
- Bot 气泡描边 = 身份色淡染（浅 30% / 深 42%）；无 color 回落 `borderL2`。
- **用户消息不动**：仍走 `userBubble` / `userBubbleText` 右气泡，与机器人气泡左右+配色双区分。

## 4.z 注入上下文折叠块（2026-12-29，全部复用既有 token，无新增色值/字号/间距）

手机端显示 `user/message` 且 `data.source.kind != 'user'` 的注入上下文（runtime-context /
skill-catalog / time-context 等），默认折叠成一行、点开看正文（`ui/context_message_item.dart`）：

| 元素 | token |
|---|---|
| 折叠头（chevron + 「上下文 · <kind>」） | `Icons.expand_more/less` 14dp 染 `labelSecondary` + `DsTypography.small` 染 `labelSecondary`；行高 `DsSpacing.processRowHeight`、箭头-文字间距 `chipIconGap` |
| 展开正文块 | `DsTypography.codeBlock` + `fontFamily: DsTypography.codeFamily` 染 `mdCodeBlockText`；底色 `mdCodeBlockBg`、圆角 `settingsCardRadius`、内边距 `codeBlockPad`、左右外距 `thinkHMargin` |
| 超长正文 | `DsClampedText`，`maxHeight: ioSectionMaxHeight`，动作色 `brand`（卡片内不嵌滚动） |

## 5. 截图资产（ref/）
- official-login-page.png 登录页（+86 152 1388 0002 / 验证码输入 / 发送验证码按钮）
- official-welcome.png 欢迎引导页（开启对话主按钮）
- official-chat-home.png 空聊天主页（问候语 + 底部输入）
- md-shot-1-headings.png H1-H3/粗斜删/有序+嵌套列表
- md-shot-2-lists.png 列表续
- md-shot-3-code.png python 代码块+表格+blockquote
- md-shot-4-table.png 表格
- md-shot-5-blockquote.png 引用/分割线
- md-shot-6-math-link.png 行内公式+链接+操作条
- official-dark-1.png 官方 App 深色空态（输入条深色基准）
- app-night5.png 本工程深色 MD 会话（验收对照）
- app-composer8.png 本工程输入条终版（chip 左缘 100px vs 官方 101px）
- official-drawer.png 官方 App 侧边抽屉（搜索框 + 分组 + 纯文字条目 + 账号栏）
- app-drawer8.png 本工程抽屉终版（搜索框 y117..248 与官方逐像素一致）
- captcha-screen.png 数美点选验证码（3D 球体）
- captcha-crop.png 验证码裁剪版
- app-empty-final.png 本工程空态终版（与官方逐像素对齐）
- app-md-1.png 本工程 MD 会话首屏（公式/嵌套列表/思考折叠）
- app-chat-final.png 本工程对话页（气泡/公式/操作条/输入条）
- md-preview.png 离屏渲染的 MD 全家福（`flutter test test/render_md_test.dart`）
- compare-official-vs-app.png 官方 vs 本工程 2×2 对比图
