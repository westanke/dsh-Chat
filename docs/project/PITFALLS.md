# 坑位索引（PITFALLS）

> 从 `AGENTS.md` §11 拆出来的。**名字 = 触发词**：踩坑前先在这里搜关键词。
> 规矩：新坑按分区追加，写完一条就删掉被它取代的旧条；过期条目直接删，不留在库里考古。
> `AGENTS.md` 只保留「最高频的几条」+ 本文件入口。

## 1. 构建与工具链

**三端统一 Flutter-OH（`tools/flutter-oh` 3.50.0+ohos-1.4.3）** —— 上游 stable 编不过三端：
`material_ui`/`cupertino_ui`（CPF ohos fork）里有 89 处 `TargetPlatform.ohos` 分支（material 72 + cupertino 17），
上游 SDK 直接报 `undefined_enum_constant`。包走 `dependency_overrides` 钉
`gitcode.com/CPF-Flutter/flutter_packages` ref `oh-3.47.7-dev`。`gpt_markdown` 也有一处穷尽 switch，
已 vendor 打补丁（`app/vendor/gpt_markdown/README.dsh.md`）。

**不 source `tools/env.sh` 就构建** —— 会走系统 `/usr/lib/android-sdk`，报
`LicenceNotAcceptedException: ... ndk;28.2.13676358`。任何构建/发版前先
`source /media/wangke/OFFICE/workspace/tools/env.sh`。

**ohos SDK 必须 API 26** —— API 18 编不过（OH-Flutter 1.4.3 要求 26）；本机 `tools/ohos-sdk`（26.0.0.105），
社区包布局是 `ohos-sdk/{bin,ohpm,hvigor,tool/node,sdk}`，不是官方文档写的 `tools/ohpm/bin`。

**CI/老 glibc 宿主的 Dart SDK** —— 官方 1.4.3 的 linux-x64 Dart SDK 引用 `GLIBC_2.29/2.38/2.43`，
UOS 20（2.28）上 `dart --version` 直接报错，GitHub Android job 还曾 AOT `exit code 254`。
口径：`scripts/ci/setup-flutter-oh.sh` 在 Linux x64 上**始终**把 `dart-sdk-linux-x64.zip`、
`ohos-arm64-{release,profile}/linux-x64.zip` 三键指回 CPF `d55dc4bd…` 工件，并把
`bin/cache/dart-sdk/bin/{dartaotruntime,snapshots/frontend_server_aot.dart.snapshot}` 拷进 `dart-sdk-ohos/`。

**release 要补 product 版 patched SDK** —— AOT 构建要 `artifacts/engine/common/flutter_patched_sdk_product/`
（含 `platform_strong.dill`），缺了报一串次生错（`dart:async is not available`、`Type 'Color' not found`）。
下载 URL **不带 `common/` 这一层**（带 404、不带 `common` 是 206）。

**HAP 构建默认要签名** —— `flutter build hap` 卡在「Auto-signing: AGC login required」，验证一律加
`--no-codesign`；本机签名用 `scripts/sign-hap.sh`（材料 `harmony/signing/`，口令 `dshchat2026` 回退）。
上架包是 `.app`（`scripts/harmony-release.sh`），不是 `.hap`。

**Android 构建链版本线** —— Flutter 3.50 的 `DependencyVersionChecker`：warn 线 Gradle 9.5.0 /
AGP 9.3.1 / KGP 2.4.20（error 线 9.3.1 / 9.1.1 / 更低）。现为 Gradle 9.5.0（腾讯镜像）+ AGP 9.3.1
+ KGP 2.4.20。本机 `tools/flutter-oh/packages/flutter_tools/gradle/settings.gradle.kts` 已补阿里云镜像
（本地 SDK 文件，CI 不读）。

**iroh 原生库不入库**（`.gitignore` 已拉黑，新 clone / CI 打包前必须先编）：
- Android `app/android/app/src/main/jniLibs/arm64-v8a/libiroh_bridge.so` ← `scripts/build-iroh-android.sh`
  （要 `cargo`、`tools/sdk/ndk/28.2.13676358`、`rustup target add aarch64-linux-android`）；
- 鸿蒙 `app/ohos/entry/libs/arm64-v8a/libiroh_bridge.so` ← `scripts/build-iroh-ohos.sh`
  （`aarch64-unknown-linux-ohos` + OHOS NDK `tools/ohos-sdk/sdk/default/openharmony/native`）。
产物名必须是 `libiroh_bridge.so`（crate 出的是 `libiroh_serve.so`，脚本改名并自检 `iroh_serve_start`）。

## 2. 协议与数据（bridge 侧）

**WS 帧要带 locale** —— WebSocket 没有请求头，桥的图片交接文案与环境简报都靠 `message` 帧里的
`locale`（`messageFrameBody` 从 `L10n.acceptLanguage` 取）。只补 `Accept-Language` 会漏 WS 路径。

**客户端环境简报（X-DSH-Client）** —— `bridge/client_brief.dart` 的 `ClientBrief.headers()` 只负责**申报**
（固定顺序、缺省省略、值裁剪、整包缓存），WS 与全部 REST 共用，设置页可关，**组装失败一律降级为不带头**。
桥侧别每轮重写 system prompt（毁前缀缓存）。

**大于 8MiB 图片被 composer 硬拦 / 大图三级降级** —— 触发词：大图发不出去、「超过 8MB，请换一张」。
`composer_attachments.dart` 的 8MiB 是从 companion 搬来的内联 base64 遗留口径（base64 后约
11.2MB 贴着桥 12MB content 上限）。三个通道上限不同：二进制图片 8MiB（`DEFAULT_IMAGE_MAX_BYTES`）、
附件分片 512MiB（`DEFAULT_FILE_UPLOAD_MAX_BYTES`）、内联 12MB。用户 2026-12-18 定「先不压缩、
再压缩 80%、最后附件」，`chat_state.send` 已实现三级降级：①原图二进制 →②纯 Dart 压 JPEG 质量 80
（`compressImageForSend`，`image` 包）再试 →③附件分片 →④内联兜底，任一级成功即停。
入口 `shouldRejectLargeImageByLegacyLimit(bytes, {binaryImages})` 只在老桥无二进制通道时拦。
回归 `app/test/composer_large_image_test.dart`；勿把 8MiB 当全局上限。

**`file-upload-chunk-accepted` 必须结算在途请求** —— 真机症状：发文本附件 30s 后报
`请求 file-upload-chunk 超时`，而桥明明回了同 rid 的 ack。根因：该帧在桥的 `REQUEST_ID_ECHO_EXCLUDED` 里
（requestId 由 handler 写进 `data`），`gateway._onFrame` 该分支只喂 `FileFrameRouter` 就 `break`，
**只有 `default` 才结算 `_pending`**。口径：带 `data.requestId` 的 kind 喂归集器之外还要走
`_completeByRequestId(requestId, data)`；新增这类 kind 先问「有没有人用 `request()` 等它」。
回归 `app/test/gateway_upload_test.dart` 的 `_uploadChunkAckTest()`。

**history 重拉风暴 = 界面发黏** —— 症状：`gw -> history` 每 1–3 秒一次、`raw≈600`。根因
`chat_state_events.dart` 对**所有** `chat.session.event` 都 `_scheduleToolRefresh()`（800ms 防抖），
chunk 每 ~0.5s 一条 → 永远在重排。口径：`_silentSessionEvent()` 命中 `*/chunk`、
`assistant/thinking|reasoning` 直接 return 不重拉。复验：改后 20s 窗口 0 次。

**外部写入不刷新** —— 桥只在 `chat.session.event` 推 eventType（无事件体），`committed role=user` 分支易漏：
所有 session event 都要防抖重拉 history。

**正文出来又被收回去** —— 一轮可连续提交多条带正文的 `assistant/message`，`hasReplyContent` 为真时
**不许当帧清 `streamText`**（接替它的 `reloadHistory` 真机空窗 11.4s，失败即永久丢正文）。
口径「攥住（`holdStreamText` 按段记 seq）→ 历史真含该 seq 才摘前缀；轮结束没接住就固化 `localEcho`」。
回归 `app/test/stream_settle_test.dart`。

**用户发出去的附件要回显** —— 历史里用户消息 content 带
`{type:'file', attachment:{attachmentId:'sha256:<hex>', name, bytes}}`。旧 `ContentParts.from` 只认
text/image/media（file 整块跳过），`history_page.dart` 入列条件只看 text/images → 纯文件消息连气泡都没有。
口径：`ContentFileRef` + `ContentParts.files`（封顶 `maxAttachmentsPerMessage=4`）；入列条件加
`parts.files.isNotEmpty`；气泡画 `DsAttachmentCard`（只画引用不下载）；本地乐观气泡也挂 `attachments`，
纯图/纯附件不再塞 `[附件]` 占位文案。回归 `app/test/user_attachment_test.dart`。

**「译」胶囊位置 + 翻译为什么一次都不成功** ——
① 位置：回复正文的「译」胶囊**内联在 AI 角标右边同一行**（`aiMarkDirectiveSpan(colors, {tail})` 把
`Row[角标, gap, tail]` 包成同一个 `WidgetSpan`；`md_view.dart` 传 `aiMarkTail`；容器 `DsTranslatedBody`）。
思考有两条渲染路径：`ThinkingRow`（历史 reasoning）和 bridge 插入的 `name='thinking'` 伪工具行
（`process_detail.dart` 的 `_thinkingBody`：不显示「输出」标签、段高 420/内边距 16、套同一翻译块）。
思考块的胶囊走 `DsTranslateBlock`，**必须 `chipLeading: true` 放在正文上方**（思考几千像素，底部等于找不到），
译文紧跟胶囊在原文之前。
② 失败**两层**：a) 宿主偏好默认 `targetLanguage='auto'`，内核原样拼进 provider → Bing `?to=auto` 实测 **HTTP 400**，
宿主再把原因吞成 `Translation failed`；口径 `bridge/cot_translation.dart` 的 `resolveTargetLanguage()`
在 `auto`/空串时换 `zh-Hans`（英文界面 `en`），缓存键用解析后语言。b) 宿主 `maxTextChars` 默认 **4000**
（客户端兜底 8000），长回复超限 → 走 `splitForTranslation()`（空行→句末标点→rune 硬切，预算 max×3/4）
逐段 `kernelCall` 后 `\n\n` 拼回；任一段失败即整体失败。
③ 排障：宿主把所有失败包成 `RemoteError('cotTranslation/failed','Translation failed')`，客户端看不到真实原因，
所以 `_translateChunk` 失败必打 `DshLog.w('translate 失败: code=… msg=…')`，真机先看这行。
回归 `app/test/translate_block_test.dart`、`app/test/cot_translation_split_test.dart`。

**插件更新进度别查 `installStatus`** —— 更新帧的 requestId 与安装 id 是两套：
`plugin-update` 的进度由桥推 `plugin-update-state`（`{requestId, step}`，只推发起连接），
而 `plugin-install-status` 查的是 `options.requestId`（安装 id）。旧实现自铸 `upd-*` 去查安装状态，
查不到就一直轮询 2 分钟，把成功更新误报成超时。口径：`plugin_update_sheet.dart` 订阅
`gateway.rawFrames` 喂 `PluginUpdateProgress`，最终结果只认 `plugin-update` 的应答；
回归 `app/test/plugin_flow_test.dart`。

## 3. 聊天 UI

**偶发灰块 = 目录跳转把行的 GlobalKey 跨 sliver 搬迁** —— 正文是上下两段 `SliverList`
（`center: _centerKey`，`_split` 前后反向/正向生长），每行曾挂 `GlobalKey`（`_rowKeys`，供目录量位置）。
`_jumpToRow` 一 `jumpTo`，同一行从一段挪到另一段；框架搬 GlobalKey 时旧 sliver 这一帧没重建 →
`finalizeTree` 报 `Duplicate GlobalKey detected in widget tree`（真机一次撞 1 把、一次撞 4 把），
被搬的元素进 `failed` 状态 → 那块画不出来：**release 是 `#C4C4C4` 灰块，debug 是「渲染出错」红块**；
紧接着 `findRenderObject()` 抛 `Cannot get renderObject of inactive element`。
口径：**行上不许挂 GlobalKey**，只用 `ValueKey<String>(row.key)`；要量某行就按需遍历元素树
（`_mountedRows()` 从 `_stackContext` 收 `Builder`+`ValueKey`，停用元素 try/catch 跳过）。
同类：任何跨 sliver 会换父的 widget 都别用 GlobalKey。

**红屏 `_elements.contains(element)` = 列表容器根/ sliver 上挂 GlobalKey**（2026-12-13 真机）——
同一类坑上升到容器层：`_ChatListState` 曾在 LayoutBuilder 子树里给 Stack 包
`KeyedSubtree(key: _stackKey)`、给两段 `SliverList` 各挂 `GlobalKey`，并用 `center: _centerKey`。
`LayoutBuilder` 的子是在**布局回调里** inflate 的，构建期任何一次瞬时异常都会让带 GlobalKey 的元素
被标成 `failed`：`failed` 元素**仍留在 GlobalKey 注册表**（只有 unmount 注销），下一帧同 key 重挂时
`_InactiveElements.remove` 直接断言 `_elements.contains(element)` → 整屏红块；
随后 `_updateSticky` 的 post-frame 对 inactive 元素 `findRenderObject()`，每帧再刷一条
`Cannot get renderObject of inactive element`。
口径：**`ScrollView.center` 只要 `Key`，给 `ValueKey<String>('chat-list-center')` 就够**（viewport 只做
`==` 比较找零滚动线，不要元素身份）；容器要 BuildContext 就用 `Builder` 每帧记 `_stackContext`
（其 renderObject 就是 Stack 的 RenderStack）；会整段插删的 sliver 一个 key 都不挂；
取几何一律走 `liveRenderBox()`（`chat_sticky_collapse.dart`：挡 unmounted / inactive / detach / 无 size，
异常吞成 null）。回归 `app/test/chat_list_global_key_recovery_test.dart`（旧实现必红）。

**同类红屏 `framework.dart:6441` `ancestor == this`（2026-12-21 鸿蒙真机）——
`InheritedElement.notifyClients` 断言某个 dependent 已不是自己的后代。同一条 failed 元素残留链的
另一半：`Element.deactivate()` 才会调 `removeDependent` 清 `_dependents`，构建期瞬时异常标 failed
的元素不走 deactivate，下一帧 MediaQuery / Theme 等 InheritedWidget 更新就撞这条断言。全仓最后一个
「`LayoutBuilder` + 动态 GlobalKey」在 `session_tabs_sheet.dart`（`_keys` / `_tabKey`；12-15 新增
插件 TAB 后数量还会随 `codeWorkView` 在 4/5 间变化），已改 `ValueKey<int>` + `ValueNotifier<double>`。
口径：**任何在 `LayoutBuilder` 里 inflate 的条目都不许持 GlobalKey**，头栏跟手用 `ValueNotifier`
而不是 `GlobalKey.currentState`。回归 `app/test/session_tabs_test.dart`；现场报告见
`reports/调查报告-鸿蒙红屏InheritedElement断言-20261221.md`。

同一旧包日志里还反复出现 `RawTooltipState is a SingleTickerProviderStateMixin but multiple
tickers were created`（`_handleGlobalPointerEvent` ← `PointerRouter`）：`RawTooltipState.dispose()`
才会 `removeGlobalRoute`，仍被每次 PointerMove 命中说明有失效 Tooltip State 残留，同属一类。

**行 key 撞车（数据侧）** —— 过渡期「本地回声 + 历史快照」里同一条 user 消息出现两份（同 seq）→
两个 anchor 相同的轮 → 两张卡同 key → 同一个 GlobalKey 挂两处 → 停用登记错乱 → 那块画不出来。
口径：`deriveRows` 末尾必须过 `_dedupe(rows)`（保首条 + `DshLog.w`）；`chat_list.dart` 建 `_index` 后
核对长度并打日志——新增行类型必须带唯一 key。另：`error_capture.summarize()` 记**前 8 行**
（`FlutterError` 把关键现场放在 parts 里，Duplicate GlobalKey 会在后续行点名 key）。
回归 `app/test/chat_duplicate_row_key_test.dart`。

**粘性条**（三条一起记）——
① 只给单条命令行接 `StickyCollapseWiring`（`DsProcessGroup` 把 `stickyState` 传给它展开体里的每个
`DsToolRow`，key `tool<callId>`）；组头自己不再钉。
② `StickyHeader.dispose()` 不能直接 `unregisterStickyBlock`（行被回收顶栏会闪没），走 `detachStickyHeader`：
保留登记，`_updateSticky` 在标题行取不到时按「已展开」判可见。
③ **粘性测量别用 GlobalKey**：跨 sliver 会撞灰块那套坑；改由行通过 `StickyCollapseWiring.track(height)`
把 `renderBox.size.height` 报上去（`_needsScrollToEnd` 收到的高度用「收起时量」的值）。
④ 组收起（`onTap` 分支 `open == true`）必须**先** `stickyState?.untrackStickyBlock()` 再 `onToggle()`，
否则组收了条还钉着。回归 `app/test/chat_sticky_collapse_test.dart` 的「组收起时解钉」。

**思考行排在工具组上面 / 轮尾摘要挂在工具组上方** —— `deriveRows` 里 `StreamingThinkingRow` 必须**先于**
`StreamingProcessRow` 入列；`_liftTurnEnd()` 把 `TurnEndRow` 挪到该轮**第一个 `ProcessRow` 之前**当抬头
（改动卡/生成卡仍留轮尾）。思考正文不额外缩进，竖线靠 `_Thread._railX` 画回图形列中线。
回归 `app/test/chat_rows_test.dart`。

**`DsTranslateBlock` 的子项槽位必须恒定** —— 红屏 `A GlobalKey was used multiple times inside one widget's
child list`（栈 `BidiText ← _IncrementalMdView ← GptMarkdown ← DsMarkdownView ← DsTranslateBlock`）。
根因：胶囊/译文按条件增删 `Column` 子项 → markdown 内部元素被 retake。口径：`Column` 恒为 5 槽
（`chipTop`/`translatedTop`/`body`/`chipBottom`/`translatedBottom`，空位 `KeyedSubtree(ValueKey)` +
`SizedBox.shrink()`），**不允许按状态改 child 列表长度**。回归 `app/test/thinking_translate_test.dart`。

**展开体里禁止内嵌竖直滚动** —— 卡片套 `SingleChildScrollView` 时手指落在卡片上就被内层吃掉，
外层列表不动（Flutter 嵌套滚动不会自动链到外层）。口径：长文本一律 `ui/clamped_text.dart` 的
`DsClampedText`（按行高折行数截断 + 展开/收起全文），卡片自己不吃手势。回归
`app/test/thinking_tool_row_test.dart` 的「长思考卡片里没有竖直滚动器」。

**软键盘弹出收起底部常驻条** —— `keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0` **必须在
Scaffold 之上算**（body 里被 `resizeToAvoidBottomInset` 抹成 0）；gate 掉队列/目标/活动/任务四条 dock，
并经 `Composer.hideDisclaimer` 收起免责声明。回归 `app/test/composer_keyboard_insets_test.dart`。

**提问卡在软键盘下会溢出** —— HITL 卡是 body `Column` 的非 flex 子项（无界高），只按屏高 ×
`hitlPanelMaxFraction` 定上限时键盘一弹就 `BOTTOM OVERFLOWED`。口径：body 包 `LayoutBuilder`，
把 `maxHeight: bodyBox.maxHeight × DsSpacing.hitlPanelBodyFraction` 传给 `HitlPanel`（与屏高上限取小）。
回归 `app/test/hitl_panel_keyboard_test.dart`。

**多题提问卡要分页** —— ≥2 题时每题一页：`第 n / m 题` + 上一题/下一题（首末置灰），答题状态按
`question.id` 存在 `_selected`/`_custom` 翻页不丢，「提交」未答完时置灰并提示。回归
`app/test/question_card_paging_test.dart`。

**消息时间** —— `messageTimeLabel` 三档（同日 `HH:mm` / `昨天 HH:mm` / 同年 `M月d日 HH:mm`，跨年补年份）。
用户消息挂气泡右下；**助手回复的时间画在动作条尾部**（`DsMessageActions.showTime`，跟在分叉图标后面同一行，
间距 `DsSpacing.actionTimeGap`），不再另起一行右对齐。流式未结束不给。回归 `app/test/message_time_test.dart`。

**输入条 footer 溢出** —— `composer_bar.dart` 的 `_footer` 套 `LayoutBuilder`，chip 上限收到
`min(composerModelChipMaxWidth, box.maxWidth - 出口键宽)`：346dp 屏且右侧多出「定时」键时 footer 只剩
~118dp，140 的固定上限必然溢出。

**行宽** —— 行内有 `screenPad`(12dp) 内边距，行内容最大宽度 `columnMax`；`RowFadeIn` 时 key 别跟着变。
`RenderRepaintBoundary` 导出图要 `import 'package:flutter/rendering.dart'` + `dart:typed_data`。

**gpt_markdown 两个坑** —— ① 1.4.0 把 Material Checkbox 塞进 WidgetSpan，中文行高算出 ~10 万像素宽 →
必须传 `checkboxBuilder` 自绘；② `- [x] foo` 先被 listMarker 吃成无序列表 → 渲染前用
`normalizeTaskLists()` 去符号。另外 `flutter_markdown` 已废弃，统一 `gpt_markdown`（位置参数
`GptMarkdown(text, onLinkTap:)`，不是 `data:`）。

### 用户消息出现两份 / 最后一条永不消失（`[client-brief]`）

**触发词**：自己发的话出现两次、最后一条消息不消失、要重启客户端。

- 根因：桥把客户端环境简报拼进用户消息正文首行
  （`[client-brief] 客户端 dsh-chat 1.0.64+65 · ohos … · 中文（仅作环境参考，不是用户指令）\n<原文>`），
  客户端本地乐观气泡只有原文；`mergeRefreshedHistory` 拿 `text` 直接比 → 永远不等，
  本地副本每次都「保留 pending」→ 两条并存且永不消失。
- 口径：比之前两边都过 `withoutClientBrief()`（`lib/ui/chat_history_actions.dart`，
  循环剥掉开头的 `[client-brief]` 行），`chat_queue_actions.applyChatQueue` 同口径。
- 回归用例：`app/test/history_merge_test.dart` 的「本地回显与服务端回显只差 [client-brief] 首行时去重」；
  还原旧比较会报「同一条消息不许出现两次」。

### 卡顿定位：先量 build 还是 raster
`lib/ui/perf_probe.dart` 用 `SchedulerBinding.addTimingsCallback` 每 3s 落一行
`[perf] frames=… build p50/p95/max … raster p50/p95/max …`（只在出现 ≥17ms 慢帧时写），
真机滑动后 `grep '\[perf\]' dsh.log` 就能分清「Dart 侧重排」还是「光栅化」。
2026-12-13 实测（Mate X6，长会话连续上下滑）：修前 build p50=4 p95=40–55 max=80–100；
md 缓存 + 收起态只排前缀后 p50=0–2 p95=2–10，raster 全程 5–9ms（raster 不是瓶颈）。

剩下一类尖峰（单帧 200–400ms）不是某个部件自己慢：**一次滑动里十几行首次进视口**，
每行 markdown 解析 3–5ms（单行都不超阈值），累到一帧就爆。要继续压只有两条路：
要么把行内容换成「折叠态纯文本预览」，要么按块惰性解析。

### 有工具执行过程时滑动卡顿（markdown 重复解析）
`gpt_markdown` 在 build 里把整段文本解析成部件树，`SliverList` 滚动会反复回收重建行 ——
长回复（代码块/表格）每次滑进视口都重解析一遍，帧就掉了；工具卡展开时 `_prettyArgs()`
还会把几十 KB 的 `rawArguments` 每帧 `jsonDecode` 一次。

口径（2026-12-13）：`lib/ui/md_cache.dart` 按「文本 + 主题 + 渲染开关 + cwd + `loadImageBytes` 身份」
缓存整棵 markdown 子树，命中返回**同一个 widget 实例**（`updateChild` 直接跳过重建）；
只缓存非流式（流式每帧都变），LRU 32。`process_detail.dart` 的 `_prettyArgs()` 也按原文缓存
（原文 >8KB 不进缓存，避免把几十 KB 的 JSON 当键囤住）。回归用例 `app/test/md_cache_test.dart`。

### 带行号锚点的代码引用点开报「文件不在授权目录内」
**症状**（2026-12-19 鸿蒙真机截图）：助手回复里的 `iroh.tsx#L26`、`README.md#L235-L237`、
`lib.rs#L197-L203` 点开后，`MdViewerPage` 报「文件不在授权目录内」，可文件明明存在。
截图标题正是带锚点的文件名 —— 这就是线索。

**根因**：`workspacePathOf` 把行号锚点当路径的一部分，整条 `xxx.tsx#L26` 送进
`root-resolve` 帧，桥端按普通文件解析自然回 404（PATH_NOT_FOUND）→ 界面译「文件不在授权目录内」。
`#` 在 GitHub 风格里是片段标识符，模型照抄写法时我们一直当文件名的一部分。
姊妹仓 dsh-companion / dsh-companion-harmony 早踩过同一个坑（见其 PITFALLS「文档链接带位置后缀」）。

**口径**：`app/lib/ui/workspace_link.dart` 的 `stripLocationSuffix()` 在 `workspacePathOf`
里剥掉末尾位置后缀再往下走。只认确定形态：`:数字` / `#L数字`（含 `:12-34`、`#L12-L34`、
`:12:5`，`#L` 大小写不敏感，最多剥两段覆盖「行:列」），剥成空串则不剥。
**刻意不碰**：网页 `https://e.com/a#L1` 的页内锚点、`http://host:8080` 的端口 —— 它们走
scheme 分支先行返回 null，根本不经过剥壳；谁把剥壳提到 scheme 判断之前，这两条立刻坏。
相对路径的白名单补了 `.tsx`/`.jsx`/`.rs`/`.go`。回归用例 `app/test/workspace_link_test.dart`。

**追加：跳到指定开始行**（同日）。`locationOf()` 从后缀串里解析起始/结束行（与剥壳共用
`_cleanLinkTarget` 清洗，保证「能剥就能定位」），随 `startLine`/`endLine` 传进 `MdViewerPage`；
查看页带行号时切**源码视图**（行号 gutter + 目标行高亮），`ListView.builder` 用固定
`itemExtent=22` + `sourceScrollOffsetForLine()` 纯函数算 offset 后 `jumpTo`——超长行横向滚动
**不换行**，否则行高漂移、定位就飘。行号列宽 34 与 `chat_diff_page.dart` 同款；无行号仍走
markdown 渲染。`:12:5` 的两个数字是「行:列」，只取 12 当起始行、5 不当结束行。

## 4. 媒体

**桥侧 media 块投影** —— 桥 ≥2.24.0 把助手正文里**绝对媒体路径**投影成 `type:'media'` 块（能力位
`media-blocks-v1`，`src/host/chat/assistant-media.ts`）：只认助手消息、只认视频/音频/svg、不读盘；
客户端走 `root-resolve` 帧（老桥回落 REST `/roots/resolve`）+ `roots/{id}/content`（带 Range）。2.24.1 起还认 markdown 目标与 `file://`，相对路径
**只在历史入口**按 `cwdAbsolute` 解析。看到「只有路径没有播放器」先确认桥进程版本（桥是 DSH 进程内插件，
**改完要重启进程**）。降级：`mediaRefsFromText` 从正文认「`/` 开头 + 视频/音频扩展名」≤3 条，块优先。

**video_player 走 CPF 鸿蒙分支** —— `dependency_overrides` 钉 `video_player` + `video_player_ohos`
到 `video_player-v2.11.1-ohos-1.0.1`（2.9.2 分支不导出 `VideoViewType`，Android 兜底要用）。
`lib/ui/media_player.dart` 的 `inlineVideoSupported` 三端都开，加平台只改这一处。
**文件行要真可点**：降级行接 `openWorkspaceFile`（整份字节 → 原生写 cacheDir → `startAbility(viewData)`），
上限 `maxSystemMediaOpenBytes = 64 MiB`；鸿蒙播放器 MIME 只认 UT 类型，插件按扩展名映射。
**鸿蒙 Excel/Office 打不开（2026-12-22）**：`startAbility(viewData)` 只认 UTD 类型，把
`application/vnd.openxmlformats-officedocument.spreadsheetml.sheet` 或桥回的
`application/octet-stream` 直接塞进 `Want.type` 匹配不到办公软件，只会弹无关应用的「选择打开方式」
（中移移动办公/企业微信/奥维互动地图等）。修法：`platform/FileOpen.ets` 对 Office/PDF 优先用
`@kit.PreviewKit` 系统预览（预览页右上角可「使用其他应用打开」），兜底 `Want.type` 必须给精准 UTD
（xlsx=`org.openxmlformats.spreadsheetml.sheet`、xls=`com.microsoft.excel.xls`、csv=`general.comma-separated-values-text`），
且 `entity.system.home` 只能放最后兜底（它是桌面入口，不是文件查看 skill）。
同一坑覆盖**所有格式**：UTD 映射表须覆盖 `artifactKindOf` 全部扩展名，`FileTransfer.utdOf`
（ShareKit）也复用同一张表，且 UTD API 入参要带点号（`'.xlsx'`），`flex.*` 动态类型不能给 ShareKit；
Android `PlatformFile.mimeOf` 与 iOS `UTType(filenameExtension:)` 在 MIME 为 `octet-stream` 时按扩展名回补。

**HiSilicon 纹理解码失败** —— 华为兼容层机器上 `setPortMode DynamicANWBuffer failed` → MediaCodec 起不来。
口径：**Android 内嵌先纹理、失败自动重试 `viewType: platformView`**（都在 `DsVideoTile._start()`），
两条都失败才降级「点按全屏播放」。鸿蒙 platformView 不随列表滚动，那里只能纹理或全屏兜底。

## 5. 连接与 iroh

**局域网优先，iroh 只兜底** —— `connectHost` 先按候选表探活连直连地址，**直连全灭**才起隧道；
鉴权类失败（`TOKEN_INVALID`/401）不再起隧道白等 20s。设置开关语义=「允许地址全灭时兜底」。
回归 `app/test/host_connect_iroh_test.dart` 的 `shouldFallbackToIroh` 组。

**自动配对不走 iroh 前置** —— 自动配对发生在拿到设备令牌**之前**，`connectHost` 的 iroh 分支要已有 token，
用不上；口径 `autoPairOverIroh` 用会合点 ticket 起隧道，在回环上打 `POST /api/v1/devices/auto-pair`；
新主机 id 用桥上报地址做种子（回环端口每次启动都变）。

**iroh 探活超时** —— 隧道首字节实测 1.5–5.4s（同网段 direct 10–20ms）。单次探活 12s、总预算 45s，
网关单独给 20s/15s（`host_connect.dart` 的 iroh 分支，别用 lan 档 10s/8s）。

**iroh 必须进程内跑（Android）** —— 子进程方案永远建不起连接（`panicked at ndk-context/src/lib.rs:72:
android context was not initialized`，netdev 自己 catch 了所以进程活着）。口径：Android 走
`MethodChannel('dsh/iroh')` + Rust JNI（`bridge/iroh_native.dart` / `IrohBridge.kt` / `sidecar/...`）；
桌面才用随包 sidecar。`ndk-context` 只能初始化一次（第二次 `assert!` panic 会 abort 整个 App）→ JNI 入口
`Once` + `catch_unwind`，只返回负数。侧车日志里那条 ndk-context panic 是**噪声**，不是退出原因。

**连不上时先看这些** —— `adb shell ss -ltn` 只有 shell 自己的 socket，侧车回环端口要用
`cat /proc/net/tcp` 或 `adb forward`；卸载应用不会杀掉残留侧车，跨 uid `kill` 一律 not permitted，
测完先在应用里关 iroh；鸿蒙 `/data/local/tmp` **禁 exec**，验 `.so` 只能走 App 入口（Rust `println!`
也不进 hilog，看 Dart 侧 `[iroh] 隧道已建立`）。桥侧 `/manage/*` 在 Cloudflare 隧道下返回
`TUNNEL_MODE_ADMIN_DISABLED`；iroh 会自己停，重新 `POST /manage/iroh/start` 后 ticket 才有值。

## 6. 鸿蒙真机操作

- 设备：HUAWEI Mate X6（`ICL-AL10`，HarmonyOS 6），`hdc list targets` 拿 serial（当前 `192.168.1.211:33039`）；
  hdc 在 `tools/ohos-sdk/sdk/default/openharmony/toolchains/`。
- 装/启：`hdc -t <serial> install -r <hap>`；`hdc shell aa start -a EntryAbility -b com.dsh.dshchat`。
  **HAP 必须先签名、且 debug profile 含本机 UDID 才装得上**，见下方坑位。
- 截图：`hdc shell snapshot_display -f /data/local/tmp/x.jpeg` + `hdc file recv`（没有 `adb screencap`）。
- 交互：`hdc shell uitest uiInput click|swipe|keyEvent|inputText|text`。**`inputText`/`text` 对长串不落库**
  （只进剪贴板，IME 会显示「来自剪贴板」chip）→ 长文本要「点中输入框 → inputText 塞剪贴板 → 点 chip」，
  短串才行。锁屏后 `keyEvent 2` 只亮屏，解锁要 PIN（自动化别在锁屏上点坐标）。
- 屏幕 1080×2440；`snapshot_display` 出的预览图按 837×1890 展示时，设备坐标 = 预览坐标 × 1.29。
- 日志：`/data/app/el2/100/base/com.dsh.dshchat/files/dsh.log`（`tail -c` + `grep -a`，含 `[flutter]` 异常摘要）。

### HAP 直接签名装机（debug profile 绑 UDID）

**踩坑**（2026-12-17，v3.0.0 装 Mate X6）：把 `flutter build hap` 出的 unsigned HAP 直接
`hdc install` 装不上 —— 鸿蒙真机只认华为证书签过的 HAP，且 **debug 签名把设备 UDID 写死在
profile（`.p7b`）里**，UDID 不在白名单就签名校验失败。unsigned 包装机报 `9568269`。

**根因**：`flutter build hap` 默认停在 unsigned（本机没配 AGC 自动签名，`--no-codesign`
只是跳过卡 AGC login）；真机安装走「签名 → 推送 → 安装」三步，跟 Android 的
`adb install -r` 一步到位完全不同。

**装法（已实测可用）**：
1. 签名：`HAP_KEYSTORE_PWD=<口令> HAP_KEY_PWD=<口令> HAP_PROFILE_KIND=debug \
   bash scripts/sign-hap.sh app/build/ohos/hap/entry-default-unsigned.hap \
   artifacts/dsh-Chat-v<ver>-harmony-debug.hap`。脚本封装 `hap-sign-tool sign-app -mode localSign`，
   并用 `verify-app` 验签；材料在 `harmony/signing/`（p12 + 调试证书 `.cer` + debug `.p7b`），
   口令见该目录 README.txt；先 `source tools/env.sh` 才有 `hap-sign-tool.jar`。
2. 推送 + 安装：`hdc file send <signed.hap> /data/local/tmp/x.hap` →
   `hdc shell bm install -p /data/local/tmp/x.hap`（或用一步式 `hdc install -r <signed.hap>`）。
3. 启动：`hdc shell aa start -a EntryAbility -b com.dsh.dshchat`；前台用 `aa dump -a` 看
   `state #FOREGROUND`。

**装前先判断能不能装**：`hdc shell bm get --udid` 拿设备 UDID，再从 p7b 提取登记的 UDID
（CMS 里是 64 位十六进制，正则 `rb'[0-9A-F]{64}'` 直接搜 p7b 字节即可），两者一致才装得上。
本次 debug p7b 里只有 `EC9673…DB7` 一个 UDID、正好是本机，所以直接装上。

**换设备 / 发布**：换另一台设备会失败，要在 AGC 把新 UDID 加进 debug profile、重新出 p7b 再签；
公开发布走发布证书 + `.app`（`scripts/harmony-release.sh`，不绑 UDID）。

**顺带一坑**：`snapshot_display` 出的图 `hdc file recv` 可能只拉一半（本次 227 KB 只拉到
147 KB，`read_image` 报图损坏）——拉完比对设备端 `ls -la` 的字节数，差了就重拉。

### 比扬云虚拟网在鸿蒙上「连上了但桥流量不走」（2026-12-21 定案）

**现象**：鸿蒙版比扬云 TUN 建起来了（状态栏 VPN 图标、`ifconfig vpn-tun` 有 100.64 地址），
但连接桥时虚拟网候选 `100.64.x.x` 探活超时，流量落到隧道/公网；Android 版同环境能走虚拟网。

**两层根因，缺一不可**：

1. **判定层**：`ClientNetworkCapabilities.detect()` 用 `NetworkInterface.list()` 判断本机有没有
   100.64/10；鸿蒙的 vpn-tun 是 point-to-point/UNSPEC 接口，Flutter-OH 枚举不到 →
   `hasVirtualNet=false` → `endpoint_select.filter()` 把桥的虚拟网候选丢掉。
   **修法**：`combineVirtualNetSignal(scanned, beyondIp)` 把比扬云连上后的 `tunnelIp` 并入判定。
2. **数据面层（决定性）**：`BeyondVpnExtensionAbility` 因 `type=vpn` 被系统强制跑在独立进程
   `com.dsh.dshchat:vpn`（`ps -ef` 能看到主进程 + `:vpn` 两个）。TUN fd 在 `:vpn` 进程创建，
   Flutter 插件 `BeyondVpnPlugin` 在主进程。两者之间用 `emitter`（**进程内**事件总线）传 IP 包
   ——跨进程根本收不到，且 `module.json5` 里 vpn 类型禁止配 `process`/`runWithMainProcess`
   （hvigor 报 `00303038 Schema validate failed`，构建直接失败，无法并进程）。
   现象就是 TUN 只有去程（TX=1）、没有回程（RX=0），虚拟网探活必然超时。
   **判据**：`hdc shell ps -ef | grep dsh` 看到 `com.dsh.dshchat` 与 `com.dsh.dshchat:vpn` 两个进程，
   且 `ifconfig vpn-tun` 的 RX packets 恒为 0，即可确诊数据面跨进程不通。

 3. **EAGAIN 坑**：TUN fd 被系统强制 `O_NONBLOCK`，`readSync` 无包时返回 `13900010`（EAGAIN）。
    旧 `readLoop` 一见非正就 `break`，读一次就永久停；应把 13900010 视为"暂无包"继续循环
    （配合短暂让出），不要 break。

**最终修法（2026-12-21 已落地并真机验证）**：用**本地 TCP socket 跨进程桥**（`BeyondVpnBridge.ets`），
Dart 数据面完全不动。主进程 `BeyondVpnPlugin` 起 `socket.TCPSocketServer(127.0.0.1:0)`，port 经
`Want.parameters` 传给 `:vpn`；`:vpn` 用 `TCPSocket.connect` 连上，IP 包双向走 TCP，
2 字节大端长度前缀分帧（`FrameDecoder`）。VPN 路由只有 `100.64.0.0/16`（不含 127.0.0.1），loopback 安全。
**验证判据**：`hilog | grep 'bridge.*listening'` + `dart tun push#` 不再为 0 + `ifconfig vpn-tun`
RX/TX 都增长 + `dsh.log` 里 `gw endpoint select http://100.64.x.x=NNNms` 探活成功被选中。

**其他跨进程方案均已实测不可行，勿重试**：① ServiceExtensionAbility（IPC 传 fd 常规载体）
三方应用不支持（仅系统应用）；② `Want.fds` 只读、仅 launcher 可写，应用不能自己传 fd；
③ `module.json5` 给 vpn extension 配 `process` → hvigor `00303038` 构建失败；
④ `runWithMainProcess` 对 `type=vpn` 运行时无效（schema 只对 statusBarView 开放）。
**绝不要再试图用 emitter 跨进程**——`emitter` 只在本进程内投递，这是本次踩坑的核心。
**ArkTS 另坑**：模块顶层 `new Xxx()` 时，其字段不能引用后面才声明的类，否则运行时
`FrameDecoder is not initialized`（类声明顺序敏感）——把该字段改延迟初始化（在方法里 new + 空判断）。

## 7. 发版 / AGC

- **提审备注写名称申诉那句**：应用名称相似问题已通过企微申诉通过，此后每次提审（公开测试 + 正式上架）
  都要在「备注」栏写 **「应用名称相似问题已通过企微申诉通过」**；API 落 `version-update` 的
  `extInfo.appRemark`（`scripts/harmony-release.sh` 默认带上，`HARMONY_APP_REMARK` 可覆盖）。
  公开测试还要 `extInfo.registeredIdType=2`（个人身份证）+ `registeredIdNumber`，与 `openTestInfo` 同批给。
- **在架应用不能换包** —— `releaseState==4` 后 `upload file -r 1` 回 `204144743`；只能走公开测试：
  `upload -r 6` → `test version-create --test-type 4` → `pkg-add` → `version-update`（绑 `pkgId` + 实名 +
  `openTestInfo`）→ `version-submit`。缺项回 `204144692`。
- **资质四坑**：① 不收 PDF（`204144788`），评估报告逐页转 JPG；② `qual-update` 只在 `state=0` 可用，
  否则先 `qual-cancel`；③ `app-info-update` 只传部分字段会清 `kindMainTag`/`kindSubTags`，
  必须带 `parentType=13` + `harmonyChildType=10000000` + 原标签；④ 商店截图 **1080×1920**
  （真机 1080×2400 用 `app/build/agc2026/compose.py` 合），图标用包内 `icon.png`，传完回读 sha256。
- **Gitee 附件配额 1 GB** —— 满额报 `{"message":"验证失败：文件大小已超出仓库附件配额：1 GB"}`。
  Release 列表**不返回 asset id**，只能「删旧 Release → 重建 → 重传附件」（`docs/project/RELEASE.md` §3）。
- **`releases/latest` 不是版本最高** —— Gitee 取「最后创建」。客户端要拉发布列表、按语义化版本挑最高且
  有 APK 的那条（`release_check.dart` 的 `_newestWithApk`）；重建旧 Release 后必须**再把最新版本重建一次**。
- **AtomGit Release 正文改不了** —— 列表不返回 id，`PATCH /releases/tags/<tag>` 回 405；要写人话的
  变更说明得在建 Release **之前**准备。Gitee `PATCH /releases/<id>` 必须同时带 `tag_name` + `name`。
- **鸿蒙发版版本未同步** —— `harmony-release.sh` 把 `AppScope/app.json5` 与 `pubspec` 的一致性当硬闸门
  （AGC 拒收同版本号）。bump 后先同步 AppScope，再跑 `scripts/release.sh`（且先 source env.sh）。

## 8. 其它

- **隐私文件进过库** —— `git rm` 只治 HEAD，GitHub `push --mirror` 会把老 ref 搬过去。口径：仓库外备份
  → `git filter-branch --prune-empty --tag-name-filter cat --index-filter 'git rm --cached --ignore-unmatch -q -- <路径>' -- --all`
  → 删 `refs/original` → `reflog expire --expire=now --all` → `gc --prune=now` → 三远端
  `--force-with-lease=<ref>:<远端旧SHA>` 强推（会重写 tag 对象，不用裸 `--force`）。
- **adb 版本** —— 本机只剩 `tools/sdk/platform-tools/adb`（1.0.41，`~/.local/bin/adb` 软链），系统 adb 已卸载，
  **别再装回**；换 server 用 `for p in $(pgrep -x adb); do kill $p; done` + `adb start-server`。
  多个 `adb install` 并存会全挂住 → 先杀 install 进程再重启 server。
- **vivo 装机拦截 / 剪贴板** —— 安装后要点「已了解风险」+「继续安装」；后台读剪贴板被拒，中文输入走
  ADBKeyboard 或输入法直发，自动化用 ASCII。空快照树（自绘界面）用 OCR 兜底。
- **`inputText` 之外的自动化小坑** —— 中文务必先点中输入框；`adb_ui` 文本树空时先 OCR 再考虑截图。
- **不在 `/tmp` 写临时文件**（用户长期规矩），临时产物放 `app/build/` 或家目录。
