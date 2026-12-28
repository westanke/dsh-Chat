/// 底部输入条：官方结构——白浮层容器：输入框 + 权限档位 chip +
/// 「+」「语音」圆钮；容器下方居中免责提示。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../bridge/capabilities.dart';
import '../bridge/capability_gate.dart';
import '../bridge/command_frames.dart';
import '../bridge/gateway.dart';
import '../bridge/image_media_type.dart';
import '../bridge/image_transfer.dart';
import '../bridge/models.dart';
import '../bridge/permissions.dart';
import '../bridge/platform.dart';
import '../bridge/slash_commands.dart';
import '../bridge/speech.dart';
import '../bridge/team_frames.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';
import 'composer_status.dart';
import 'image_viewer.dart';
import 'composer_drafts.dart';
import 'composer_paste.dart';
import 'plus_panel.dart';
import 'window_class.dart';

part 'composer_widgets.dart';
part 'composer_build.dart';
part 'composer_panels.dart';
part 'composer_palette.dart';
part 'composer_at_sessions.dart';
part 'composer_bar.dart';
part 'composer_images.dart';
part 'composer_rows.dart';
part 'composer_attachments.dart';
part 'composer_editor.dart';
part 'composer_permission.dart';
part 'composer_slash.dart';
part 'composer_command_menu.dart';
part 'composer_speech.dart';

/// 待发送图片：选图后暂存，随下一条消息一起发（2026-11-21 起支持多张）。
/// 字段与草稿模型 [ComposerDraftImage] 同构（见 composer_drafts.dart）。
typedef _PendingImage = ComposerDraftImage;

/// 发送键三态（对照 companion 的 ComposerSendPolicy）。
enum _SendKeyState { send, stop, disabled }

class Composer extends StatefulWidget {
  const Composer({
    super.key,
    required this.colors,
    required this.onSend,
    required this.onSendWithImages,
    this.onSendWithAttachments,
    required this.onCancel,
    required this.onCommand,
    this.enabled = true,
    this.streaming = false,
    this.sessionId,
    this.gateway,
    this.currentPermission,
    this.sessions = const [],
    this.answering = false,
    this.onAppCommand,
    this.onPickModel,
    this.modelLabel,
    this.showSchedule = false,
    this.onOpenSchedule,
    this.presetLabel,
    this.onPickPreset,
    this.pendingPermissionLabel,
    this.onPendingPermission,
    this.pendingPlan,
    this.onPendingPlan,
    this.pendingTeamMode,
    this.onPendingTeamMode,
    this.topGap = DsSpacing.blockGap,
    this.hideDisclaimer = false,
  });

  /// 与上方组件（活动条 / 任务条）的间距；有 dock 时传小值，避免叠成一大块空白。
  final double topGap;

  /// 收起「回答由 AI 生成，仅供参考」那行（2026-12-13 用户口径：软键盘弹出时
  /// 整个栏目都可以不显示，键盘收起再出来）。
  ///
  /// 为什么由上层传、不在这里读 `MediaQuery.viewInsets`：输入条挂在 `Scaffold`
  /// 的 body 里，`Scaffold` 会 `resizeToAvoidBottomInset` 把 body 的 bottom inset
  /// **去掉**（它自己已经缩过高度），所以这里读到的永远是 0。判定要在 Scaffold
  /// 之上做（`ChatPage._buildChatScaffold`）。
  final bool hideDisclaimer;

  final DsColors colors;
  final ValueChanged<String> onSend;

  /// 带图发送（2026-11-04 单图 / 2026-11-21 多图）：文本可空、图片 part 必带。
  final void Function(String text, List<PromptPart> images) onSendWithImages;

  /// 带附件发送：图片 part 与「粘贴转附件」的原始字节。
  ///
  /// 附件要先上传换 receiptId（`file-upload-*` 帧）才能进 message，所以
  /// 交给上层（ChatState.send）而不是在这里拼 PromptPart。
  final void Function(
    String text,
    List<PromptPart> images,
    List<TextAttachment> files,
  )?
  onSendWithAttachments;

  /// 运行中且输入为空时，发送键变成「停止」并回调这里（session-cancel）。
  final VoidCallback onCancel;

  /// 斜杠命令执行回调（整行 `/xxx args` 发送时走这里；chat_state.runCommand）。
  final ValueChanged<String> onCommand;
  final bool enabled;

  /// 是否有回合在跑（对照 companion 的 ComposerSendPolicy 三态）。
  final bool streaming;

  /// 权限档位 chip 需要：当前会话 id 与网关（拉 permission-options / 切档位）。
  final String? sessionId;
  final GatewayClient? gateway;

  /// 当前档位 value（来自会话投影 values.permissions.currentValue；可空）。
  final String? currentPermission;

  /// 历史会话（@ 面板「对话」分组的数据源：抽屉同一份 List）。
  final List<DshSession> sessions;

  /// 挂着一条「单题」待答提问：输入条文字直接当它的答案（hint 随之切换）。
  final bool answering;

  /// 客户端自带命令（new/model/export/features）点选后的本地动作。
  /// 这些名字服务端不认识，走 [onCommand] 会被桥 404，所以单独回调。
  final ValueChanged<String>? onAppCommand;

  /// 点输入条上的模型 chip：上层打开模型选择（null = 不显示 chip）。
  final VoidCallback? onPickModel;

  /// 输入条模型 chip 显示的模型名（由 ChatState 持有；空 = 不显示 chip）。
  final String? modelLabel;

  /// 定时任务入口：收进输入条右侧的小时钟（只有会话存在时才显示）。
  final bool showSchedule;
  final VoidCallback? onOpenSchedule;

  /// 「+」面板「模式」行显示的名字（没有会话时是待应用的那个）。
  final String? presetLabel;

  /// 「+」面板「模式」行：上层打开模式选择（null = 不显示该行）。
  final VoidCallback? onPickPreset;

  /// 「+」面板「权限」行在没有会话时显示的待应用档位（null = 显示当前档位）。
  final String? pendingPermissionLabel;

  /// 「+」面板「权限」行在没有会话时选了档位：交给上层存进草稿
  /// （会话维度才有 permission 帧，建会话后补应用）。
  final void Function(PermissionOption option)? onPendingPermission;

  /// 「+」面板「计划模式」开关在没有会话时的待应用值（null = 没选过）。
  final bool? pendingPlan;

  /// 「+」面板「计划模式」开关在没有会话时切换：交给上层存进草稿
  /// （`/plan` 是命令帧，要会话号，建会话后补发）。
  final ValueChanged<bool>? onPendingPlan;

  /// 「+」面板「智能体团队动作」开关在没有会话时的待应用值（null = 没选过）。
  final bool? pendingTeamMode;

  /// 「+」面板「智能体团队动作」开关在没有会话时切换：交给上层存进草稿
  /// （`team-mode-set` 帧要会话号，建会话后补应用）。
  final ValueChanged<bool>? onPendingTeamMode;

  @override
  State<Composer> createState() => ComposerState();
}

/// 公开是为了让 ChatPage 用 GlobalKey 在返回键时先关面板
/// （dsh-go PopScope：面板开着时返回只收面板，不退页面）。
/// 嵌套 PopScope 在真机上不生效，所以改由外层页面统一分发。
class ComposerState extends State<Composer> {
  /// 斜杠面板当前是否可见。
  bool get paletteOpen => _paletteContent is! PaletteNone;

  /// 关掉斜杠面板（返回键路径）。
  void dismissPalette() => _dismissSlashPalette();

  /// 把一段文字填进输入框并聚焦（空态建议卡点一下就走这条路）。
  ///
  /// 只填不发：dsh-go 的建议卡也是把 prompt 放进输入框，用户还能改。
  /// 填完同步存进当前会话草稿，切会话时不会丢。
  void fillDraft(String text) {
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    composerDrafts.setDraftText(widget.sessionId, text);
    _focus.requestFocus();
    notifyUiChanged();
  }

  /// 输入内容变化后的刷新入口（供 fillDraft 这类外部写入触发重绘）。
  void notifyUiChanged() => _refresh(() {});

  final _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_watchPaste);
    _catalogGateway = widget.gateway;
    _catalogGateway?.kernelCatalogListenable.addListener(_onKernelCatalogChanged);
  }

  GatewayClient? _catalogGateway;

  void _onKernelCatalogChanged() {
    if (!mounted) return;
    if (parseSlashInput(_controller.text) == null) return;
    // 内核端点目录是 hello 之后异步到达的（重连还会先清空）。面板在目录到达前
    // 打开时会缓存一份「无技能」清单；目录一变就清缓存重拉，技能行才不会出现。
    _palette = null;
    _paletteSid = null;
    _ensureCommands();
  }

  final _focus = FocusNode();
  bool _loadingOptions = false;

  bool _commandsLoading = false; // 命令清单拉取防抖（m04149）
  bool _atFailed = false; // @ 目录页拉取失败过（面板显示错误态+重试，m04149）

  /// 候选面板当前高亮行（键盘上下键移动；-1=无高亮）。
  int _panelHighlight = -1;

  /// 当前面板里可见的 @ 条目（按草稿 `/` 后的片段过滤）。
  List<GatewayEntry> get _visibleAtEntries {
    final q = _atLeafQuery.toLowerCase();
    return _atMatches
        .where((e) => q.isEmpty || e.name.toLowerCase().contains(q))
        .toList();
  }

  /// 面板条目总数（命令或 @ 文件，随面板类型切换重置高亮）。
  int get _panelCount => (_atDraft != null && _slashMatches.isEmpty)
      ? _visibleAtEntries.length
      : _slashMatches.length;

  /// 键盘事件：面板可见时上下键移动高亮、回车选中；否则交还输入框。
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final at = _atDraft;
    // Esc 先关面板（dsh-go chat_screen.dart 同口径），再让位给默认行为。
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _paletteContent is! PaletteNone) {
      _dismissSlashPalette();
      return KeyEventResult.handled;
    }
    return panelKeyEvent(
      node,
      event,
      count: _panelCount,
      panelOpen: _slashMatches.isNotEmpty || at != null,
      highlight: _panelHighlight,
      onHighlight: (i) => setState(() => _panelHighlight = i),
      onActivate: _activateHighlight,
    );
  }

  /// 回车选中当前高亮项（@ 条目或斜杠命令）。
  void _activateHighlight() {
    final at = _atDraft;
    if (at != null && _slashMatches.isEmpty) {
      final visible = _visibleAtEntries;
      if (_panelHighlight < visible.length) {
        _applyAtEntry(visible[_panelHighlight]);
      }
    } else if (_panelHighlight < _slashMatches.length) {
      _applyCommand(_slashMatches[_panelHighlight]);
    }
  }

  /// 待发送图片（选图后暂存，随下一条消息一起发）。
  final List<_PendingImage> _pendingImages = [];

  /// 待发送附件（粘贴长文本转来的）。只在内存里活到发出/切会话。
  final List<TextAttachment> _pendingAttachments = [];

  /// 每次 controller 变化后的上一次全文：用来识别「这次是粘贴插入」。
  // 写入发生在 part 扩展 `composer_attachments.dart`，分析器看不到写而误报 final。
  // ignore: prefer_final_fields
  String _lastText = '';
  // ignore: prefer_final_fields
  bool _absorbingPaste = false;

  /// 一次消息最多带几个粘贴附件。
  static const _maxAttachments = 5;

  /// 每份粘贴附件上限（字节）；超过直接提示，不静默截断。
  static const _maxAttachmentBytes = 2 * 1024 * 1024;

  /// 供 part 文件的扩展刷新界面：setState 是 protected，扩展里不能直接调。
  void _refresh(VoidCallback fn) => setState(fn);

  /// 一条消息最多带几张图（companion 没有硬上限；这里给个界面可控的数）。
  static const _maxImages = 6;

  DsColors get c => widget.colors;

  /// 权限 chip 的显示标签：有当前值显示其本地化标签，否则「权限」。
  String get _permissionLabel {
    final v = widget.currentPermission;
    if (v == null || v.isEmpty) return L10n.tr('composer.s37');
    return permissionLabelOf(v);
  }

  bool get _hasText => _controller.text.trim().isNotEmpty;
  bool get _hasImage => _pendingImages.isNotEmpty;

  /// 输入框 onChanged（_ComposerBar 回调）：刷新面板 + 按需拉命令/目录
  ///（m04149：失败不落缓存，下次输入自动重试）。
  void _onChanged(String _) {
    setState(() {});
    // 输入变化即存草稿（chat-demo setDraftText 口径：随输入增量更新，
    // 切会话时拿到的就是最新文字）。
    composerDrafts.setDraftText(widget.sessionId, _controller.text);
    _resetSlashDismissal();
    if (parseSlashInput(_controller.text) != null) _ensureCommands();
    final at = _atDraft;
    if (at != null) {
      _ensureAtEntries(_atQueryDir);
    }
  }

  // ---- 斜杠命令补全（真机反馈 2026-11-04 第 3 项）----
  // 取数/过滤/点选/发送解析都在 composer_slash.dart 的 _ComposerSlash 扩展里
  //（拆文件守住单文件 ≤500 行纪律）；这里只留它们要用的状态字段。

  /// 面板全量清单（客户端功能 + 宿主命令 + 会话技能，见 bridge/slash_commands.dart）。
  /// null = 还没拉过；切会话由 _paletteSid 失效重拉。
  List<SlashCommand>? _palette;
  String? _paletteSid;

  /// 面板被用户主动关掉（点面板外 / Esc / 返回键）时的输入快照：文本不变就
  /// 不再弹，与 dsh-go `_dismissedSlashText` 同口径（输入变化由
  /// `_resetSlashDismissal` 复位）。
  String? _dismissedSlashText;

  // ---- @ 文件补全（第六轮反馈 m03878）----

  /// 当前 @ 草稿（光标前有未完结的 `@片段` 才有）。
  ({String query, int start, int end})? get _atDraft {
    if (!widget.enabled) return null;
    return parseAtMentionDraft(
      _controller.text,
      _controller.selection.baseOffset,
    );
  }

  /// @ 面板条目：目录 + 文件混合列表（懒加载一次根列表，随后按目录翻页）。
  List<GatewayEntry> _atMatches = const [];
  List<GatewayRoot> _atRoots = const [];
  String? _atLoadedDir; // 已加载条目对应的 WirePath（''=根）
  bool _atLoading = false;

  /// 拉取 [dir]（WirePath，''=根）的目录页；query 过滤交给面板渲染侧。
  /// m04149 修复：失败不落缓存（_atLoadedDir 不置），下次 onChanged 自动重试；
  /// 失败置 _atFailed 供面板显示错误态；多根逐根拉取合并（此前只取第一个根，
  /// 若它恰好是空目录（如 default-workspace）面板就永远为空）。
  Future<void> _ensureAtEntries(String dir) async {
    final gw = widget.gateway;
    if (gw == null || _atLoading) return;
    if (_atLoadedDir == dir && !_atFailed) return;
    _atLoading = true;
    try {
      if (_atRoots.isEmpty) {
        _atRoots = await gatewayListRoots(gw);
      }
      final merged = await fetchAtEntries(gw, _atRoots, dir);
      if (mounted) {
        setState(() {
          _atMatches = merged;
          _atLoadedDir = dir;
          _atFailed = false;
        });
      }
    } on RequestException {
      if (mounted) {
        setState(() {
          _atMatches = const [];
          _atFailed = true;
        });
      }
    } finally {
      _atLoading = false;
    }
  }

  /// @ 草稿里 `/` 之前的目录（根内相对路径，''=根）。输入 `@src/li` 时列 `src`
  /// 的内容并用 `li` 过滤——面板只拉当前这一层，不做全树扫描。
  String get _atQueryDir {
    final q = _atDraft?.query ?? '';
    final i = q.lastIndexOf('/');
    return i < 0 ? '' : q.substring(0, i);
  }

  /// @ 草稿里 `/` 之后的片段（面板过滤用的名字片段）。
  String get _atLeafQuery {
    final q = _atDraft?.query ?? '';
    final i = q.lastIndexOf('/');
    return i < 0 ? q : q.substring(i + 1);
  }

  /// 当前查询命中的历史会话（@ 面板「对话」分组）。
  List<DshSession> get _atSessionMatches {
    final id = widget.sessionId;
    final draft = _atDraft;
    if (id == null || draft == null) return const [];
    return sessionMatches(widget.sessions, id, draft.query);
  }

  /// 点选历史会话：插入内核会话引用 `@[标题](dsh-session:<id>)`。
  void _applySessionEntry(DshSession session) {
    final draft = _atDraft;
    if (draft == null) return;
    final r = insertSessionMention(
      _controller.text,
      draft.start,
      draft.end,
      session.title ?? session.id,
      session.id,
    );
    _setDraftText(r.text, r.offset);
  }

  /// 点选 @ 条目：目录→`@dir/` 并继续下钻；文件→`@path`（含空白加引号）。
  void _applyAtEntry(GatewayEntry e) {
    final draft = _atDraft;
    if (draft == null) return;
    final r = insertFileMention(
      _controller.text,
      draft.start,
      draft.end,
      e.path,
      directory: e.isDirectory,
    );
    _setDraftText(r.text, r.offset);
    if (e.isDirectory) {
      _atLoadedDir = null; // 触发按新目录重拉
      _ensureAtEntries(e.path);
    }
  }

  void _setDraftText(String text, int offset) {
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: offset),
    );
    setState(() {});
  }

  /// 待发送图片变化后同步进当前会话草稿（切会话不丢图）。
  void _syncImageDraft() {
    composerDrafts.setDraftImages(
      widget.sessionId,
      List<_PendingImage>.of(_pendingImages),
    );
  }

  @override
  void dispose() {
    _controller.removeListener(_watchPaste);
    _catalogGateway?.kernelCatalogListenable.removeListener(_onKernelCatalogChanged);
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// 调系统选择器选图 → 核对真实 mediaType → base64 暂存。
  /// 真实类型由原生侧按字节魔数判定并回传（HEIC 等已转码），这里不再按文件名
  /// 扩展名猜类型（华为 DISPLAY_NAME 常无扩展名）。
  /// 解析逻辑在 composer_widgets.dart 的 resolvePickedImage（同库顶层函数）。
  /// 会话从「新对话」变成有 id 后，命令面板要换一份带宿主命令的清单
  /// （IKX5MV：新对话里斜杠命令派发完会话才建出来）。
  ///
  /// 切会话时先把当前输入存进旧会话草稿，再载入新会话草稿
  /// （对照 chat-demo drafts.ts：草稿按会话各自保留，不串台）。
  @override
  void didUpdateWidget(covariant Composer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(_catalogGateway, widget.gateway)) {
      _catalogGateway?.kernelCatalogListenable.removeListener(_onKernelCatalogChanged);
      _catalogGateway = widget.gateway;
      _catalogGateway?.kernelCatalogListenable.addListener(_onKernelCatalogChanged);
    }
    final oldSid = oldWidget.sessionId;
    if (oldSid != widget.sessionId) {
      // null 也要存：新对话的草稿同样保留（chat-demo 的 null 键口径）。
      composerDrafts.setDraftText(oldSid, _controller.text);
      composerDrafts.setDraftImages(
        oldSid,
        List<_PendingImage>.of(_pendingImages),
      );
      final draft = composerDrafts.draftOf(widget.sessionId);
      _controller.value = TextEditingValue(
        text: draft.text,
        selection: TextSelection.collapsed(offset: draft.text.length),
      );
      _pendingImages
        ..clear()
        ..addAll(draft.images);
      // 会话变了命令清单也要换（IKX5MV），且载入草稿后若仍是斜杠命令
      // 需要立刻刷新面板数据源。
      if (parseSlashInput(_controller.text) != null) {
        _ensureCommands();
      }
    } else if (parseSlashInput(_controller.text) != null) {
      _ensureCommands();
    }
  }

  @override
  Widget build(BuildContext context) => buildComposer(context);
}
