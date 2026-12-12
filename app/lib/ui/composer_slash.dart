/// 斜杠命令补全的取数 / 过滤 / 点选 / 发送解析（composer.dart 的 part）。
///
/// 单独成文件是为了守住「单文件 ≤500 行」的工程纪律；面板数据三层：
/// 客户端功能（bridge/slash_commands.dart 的 appSlashCommands）
/// + 宿主命令（`commands` 帧，中文化并隐藏 export）+ 会话技能（内核 `skills/list`，
/// 走 kernel-call；桥没放行或内核没装技能就自动没有技能行，不报错）。
part of 'composer.dart';

extension on ComposerState {
  // ---- 斜杠命令补全（真机反馈 2026-11-04 第 3 项）----
  // 状态字段（_palette / _paletteSid / _commandsLoading）留在 composer.dart 主类里
  // —— Dart 扩展不能声明实例字段。

  /// 当前面板该显示什么：三态（候选 / 参数提示 / 不显示）由
  /// bridge/slash_commands.dart 的 paletteContentOf 判定，与 dsh-go 同判据。
  PaletteContent get _paletteContent {
    if (!widget.enabled) return const PaletteNone();
    // 用户主动关掉过（点外部/返回键/Esc），文本没变就别再弹。
    if (_dismissedSlashText != null) return const PaletteNone();
    // 二级菜单优先：`/model`、`/permission` 后面板换成可选项列表
    // （commands-v1 缺失时 _commandMenuContent 恒为 null，落回旧逻辑）。
    final menu = _commandMenuContent;
    if (menu != null) return menu;
    final palette = _palette;
    // 新对话也放面板（只有客户端功能那四条）：命令要挂会话才能执行，
    // 但面板先能看见、先能选，回车由 _trySendCommand 建会话（IKX5MV）。
    if (palette == null) return const PaletteNone();
    return paletteContentOf(
      commands: palette,
      text: _controller.text,
      caret: _controller.selection.isValid
          ? _controller.selection.end
          : _controller.text.length,
    );
  }

  /// 关掉面板（点外部 / 返回键 / Esc），记下当前文本；与 dsh-go
  /// `_dismissSlashPalette` 同判据：已经关过或当前不是斜杠输入就什么都不做。
  void _dismissSlashPalette() {
    if (_dismissedSlashText != null) return;
    if (parseSlashInput(_controller.text) == null) return;
    _refresh(() => _dismissedSlashText = _controller.text);
  }

  /// 输入变化后复位关闭标记（dsh-go `_resetSlashDismissal`）：离开斜杠输入、
  /// 或重新敲成裸 `/` 就重新允许弹出。
  void _resetSlashDismissal() {
    if (_dismissedSlashText == null) return;
    _dismissedSlashText = resetSlashDismissal(
      _dismissedSlashText,
      _controller.text,
    );
  }

  /// 候选行（仅候选态非空；参数提示态与不显示态都是空表）。
  List<SlashCommand> get _slashMatches {
    final content = _paletteContent;
    return content is PaletteMatches ? content.matches : const [];
  }

  /// 拉一次面板清单并缓存：宿主命令走 `commands` 帧，技能走内核 `skills/list`
  /// （kernel-call；桥没放行/内核没装就自动没有技能行，不报错）。
  Future<void> _ensureCommands() async {
    // 二级菜单有自己的生命周期：这里可能命中下面的缓存早退，所以钩子放最前。
    _ensureCommandMenu();
    final gw = widget.gateway;
    final sid = widget.sessionId;
    if (gw == null) return;
    if (_palette != null && _paletteSid == sid) return;
    if (sid == null) {
      // 新对话拉不到宿主命令（`commands` 帧要 sessionId），先只放客户端功能；
      // 会话建好后 didUpdateWidget 会按新 sid 重拉一次（IKX5MV）。
      _refresh(() {
        _palette = mergePaletteCommands(host: const []);
        _paletteSid = null;
      });
      return;
    }
    if (_commandsLoading) return;
    _commandsLoading = true;
    try {
      // commands-v1 缺失时宿主命令整段不拉：面板只留客户端功能，
      // 不弹「加载命令失败」，也不给一条发出去就 404 的命令行。
      final host = CapabilityGate.enabled(gw, DsCapabilities.commands)
          ? paletteHostCommands(await _loadHostCommands(gw, sid))
          : const <SlashCommand>[];
      final skills = await _loadSkillCommands(gw, sid);
      if (mounted) {
        _refresh(() {
          _palette = mergePaletteCommands(host: host, skills: skills);
          _paletteSid = sid;
        });
      }
    } on RequestException {
      // 宿主命令都拉不到就只留客户端功能（发送路径仍可整行 execute，服务端会报错）。
      // 失败不落缓存（_paletteSid 不置），下次 onChanged 还会重试——m04149。
      if (mounted) {
        _refresh(() => _palette = mergePaletteCommands(host: const []));
      }
    } finally {
      _commandsLoading = false;
    }
  }

  /// 宿主命令：目录以 typed 的 `commandsCatalog()` 为准；解析为空或失败时
  /// 退回裸 `commands` 帧的宽容解析（老桥 / 形状不兼容仍能出面板）。
  ///
  /// typed 目录的 `input` 只声明了 String，而桥 v2.11+ 发的是对象
  /// `{hint}`（`CommandDescriptorView.input`），解析后提示恒为 null；
  /// 带参命令（/goal、/plan、/feedback）若丢了提示，点选会直执行而不是
  /// 插入文本。所以这里再用裸帧的同名行补一次——目录管「有哪些、什么顺序」，
  /// 裸帧管「参数提示是什么」。
  Future<List<SlashCommand>> _loadHostCommands(
    GatewayClient gw,
    String sid,
  ) async {
    var catalogRows = const <SlashCommand>[];
    try {
      final catalog = await gw.commandsCatalog(sid);
      catalogRows = [for (final d in catalog.commands) _hostCommandOf(d)];
    } on RequestException {
      // 老桥/不支持 typed 目录：直接走下面裸帧。
    }
    if (catalogRows.isEmpty) {
      return SlashCommandList.from(await gw.listCommands(sid)).commands;
    }
    try {
      final rawRows = SlashCommandList.from(await gw.listCommands(sid)).commands;
      final byName = <String, SlashCommand>{for (final c in rawRows) c.name: c};
      return [for (final row in catalogRows) byName[row.name] ?? row];
    } on RequestException {
      // 裸帧拉不到就只用目录行（参数提示缺失，但面板仍可用）。
      return catalogRows;
    }
  }

  /// 会话技能（内核 `skills/list`）：失败一律当「没有技能」，不影响命令面板。
  Future<List<SlashCommand>> _loadSkillCommands(
    GatewayClient gw,
    String sid,
  ) async {
    if (!gw.kernelCallsEnabled ||
        gw.kernelEndpoint(kSkillsListEndpoint) == null) {
      return const [];
    }
    try {
      final res = await gw.kernelCall(
        kSkillsListEndpoint,
        args: {
          'request': {'sessionId': sid},
        },
      );
      return res.ok ? paletteSkillCommands(res.value) : const [];
    } on RequestException {
      return const [];
    }
  }

  /// 点选一行（面板点击 / 键盘回车选中 / 发送时自动选中第一行都走这里）。
  ///
  /// 与 dsh-go `_pick` 一致：能插入的插入（保留光标后的文本），不能插入的
  /// 直接执行——无参宿主命令点一下就跑，不必再让用户敲回车。
  void _applyCommand(SlashCommand cmd, {bool atCaret = true}) {
    // 子菜单行：选项走 command-select，提示行（加载中/失败）什么都不做。
    if (_isCommandMenuOptionRow(cmd)) {
      _selectCommandOption(cmd);
      return;
    }
    if (_isCommandMenuNoticeRow(cmd)) return;
    // 一级面板里点 `/model`、`/permission`：交给二级选项面板（不再执行旧动作）。
    if (_applyCommandMenuEntry(cmd)) return;
    final text = _controller.text;
    final caret = atCaret && _controller.selection.isValid
        ? _controller.selection.end
        : text.length;
    final completion = slashPickCompletion(
      _palette ?? const [],
      cmd,
      text,
      caret,
    );
    if (completion == null) {
      _runSlash(cmd, '/${cmd.name}');
      return;
    }
    _controller.value = TextEditingValue(
      text: completion.text,
      selection: TextSelection.collapsed(offset: completion.caret),
    );
    _focus.requestFocus();
    _refresh(() {});
  }

  /// 真正执行一条命令（已确定不插入输入框）。
  void _runSlash(SlashCommand cmd, String line) {
    switch (cmd.kind) {
      case SlashCommandKind.app:
        // 客户端功能：清掉草稿，本地执行，绝不发给桥（服务端会 404）。
        _controller.clear();
        _refresh(() {});
        widget.onAppCommand?.call(cmd.name);
      case SlashCommandKind.skill:
        // 技能行本该插入文本让用户补参数；走到这里说明调用方要求直接执行，
        // 与 dsh-go 的 `case skill: _pick(command)` 一样退回插入。
        _applyCommand(cmd);
      case SlashCommandKind.host:
        _controller.clear();
        _refresh(() {});
        widget.onCommand(line);
    }
  }

  /// 回车发送时的分流：普通消息 / 吃掉回车 / 执行整行 / 选中第一行。
  ///
  /// 返回 true 表示这次回车已被命令面板消费，调用方不要再当消息发出去。
  bool _trySendCommand() {
    if (_pendingImages.isNotEmpty) return false;
    // 二级菜单开着时回车只用来选中高亮项（没高亮就什么都不发），
    // 绝不把 `/model` 整行当命令执行。
    if (_commandMenuSpec != null) {
      final matches = _slashMatches;
      final index = _panelHighlight;
      if (index >= 0 && index < matches.length) {
        _applyCommand(matches[index], atCaret: false);
      }
      return true;
    }
    final text = _controller.text;
    final draft = parseSlashInput(text);
    if (draft == null) return false;
    final sessionId = widget.sessionId;
    // 新对话没有 sessionId 也要走命令派发：命令卡先上屏，ChatState
    // ensureSessionOpen 建好会话后 execute（IKX5MV——老逻辑在这里直接
    // return false，斜杠命令被当正文发给了模型）。新对话面板里还没有
    // 宿主命令（`commands` 帧要 sessionId），用客户端功能兜底判定。
    final palette = _palette ??
        (sessionId == null ? appSlashCommands() : const <SlashCommand>[]);
    switch (classifySlashSend(palette, text)) {
      case SlashSendMessage():
        if (sessionId != null || draft.token.trim().isEmpty) return false;
        // 面板里没有、但形如 `/x`：仍按命令派发（服务端不认识会回错误卡，
        // 比静默降级成「发给模型」更诚实，也符合 issue 的验收）。
        _controller.clear();
        _refresh(() {});
        widget.onCommand(text.trim());
        return true;
      case SlashSendSwallow():
        // 只敲了一个 `/`：面板开着，等人挑一行。
        return true;
      case SlashSendRun(:final command, :final line):
        _runSlash(command, line);
        return true;
      case SlashSendPick(:final command):
        _applyCommand(command, atCaret: false);
        return true;
    }
  }
}

/// `commands` 帧的描述符 → 面板行（host 命令走中文化/去隐藏项那一层）。
SlashCommand _hostCommandOf(CommandDescriptor d) => SlashCommand(
  name: d.name,
  description: d.description,
  inputHint: d.input,
  definitionId: d.definitionId,
  builtin: d.builtin ?? false,
);
