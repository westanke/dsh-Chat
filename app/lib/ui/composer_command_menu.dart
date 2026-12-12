/// 斜杠面板的二级菜单（`/model` 选模型、`/permission` 选权限档）。
///
/// 背景：`bridge/command_frames.dart` 早就实现了 `command-options` /
/// `command-select` 两组帧，但输入条一直把整行 `/model` 交给
/// `command-execute`，没有可选项列表。这里把两级菜单接上：
///
/// - 输入 `/model` 或 `/permission` 后面板从「命令目录」切换成「选项列表」；
/// - 继续输入即过滤：本地立刻过滤，同时带 `query` 防抖（150ms）重查一次；
/// - 选中一行发 `command-select`，成功后清空输入框并 toast「已切到 xxx」。
///
/// 门控：`commands-v1` 能力位（或它要求的 `commands` 帧）缺失时整段逻辑
/// 不生效，面板与发送维持原行为（不新增入口、不报错）——与
/// `chat_page_composer.dart` / `capability_gate.dart` 的写法一致。
///
/// 状态放在 [ComposerState] 上的 Expando 里：`composer.dart` 是冻结文件
/// （本轮只允许加 import/part 两行），而 Dart 扩展不能声明实例字段。
part of 'composer.dart';

/// 合成候选行的 `definitionId` 标记：面板据此把命令行画成选项行/提示行。
const String _kCommandMenuOptionMark = 'dsh-command-menu-option';
const String _kCommandMenuLoadingMark = 'dsh-command-menu-loading';
const String _kCommandMenuEmptyMark = 'dsh-command-menu-empty';
const String _kCommandMenuNoMatchMark = 'dsh-command-menu-no-match';
const String _kCommandMenuFailedMark = 'dsh-command-menu-failed';

/// 子菜单选项行（[SlashCommand] 是面板的通用行模型，这里借用：
/// `name`=optionId、`label`=选项名、`description`=分组/说明、`builtin`=是否当前值）。
bool _isCommandMenuOptionRow(SlashCommand cmd) =>
    cmd.definitionId == _kCommandMenuOptionMark;

/// 子菜单提示行（加载中 / 无匹配 / 失败），不可点。
bool _isCommandMenuNoticeRow(SlashCommand cmd) =>
    cmd.definitionId == _kCommandMenuLoadingMark ||
    cmd.definitionId == _kCommandMenuEmptyMark ||
    cmd.definitionId == _kCommandMenuNoMatchMark ||
    cmd.definitionId == _kCommandMenuFailedMark;

/// 一次打开（从 `/model` 到选完或关掉）的子菜单状态。
class _CommandMenuState {
  _CommandMenuState({
    required this.wire,
    required this.sessionId,
    required this.query,
  });

  /// 子菜单名（`CommandSubmenu.wire`，即 'model' / 'permission'）。
  final String wire;
  final String sessionId;

  /// 当前输入里的过滤词（本地实时过滤用）。
  String query;

  /// 最近一次真正发出去（或即将发出）的 query，用来判断要不要重查。
  String requestedQuery = '';

  List<CommandOption> options = const [];
  bool loading = false;
  bool failed = false;
  bool selecting = false;

  /// 防抖/在途请求的代号：一变化，旧回调与旧应答全部作废。
  int generation = 0;

  bool get requested => generation > 0;

  /// 本地过滤：桥当前不一定读 `query`（见 ws-commands.ts），客户端再滤一遍，
  /// 网络结果没回来之前输入也不卡。
  List<CommandOption> get visible {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return options;
    return [
      for (final o in options)
        if (o.label.toLowerCase().contains(q) ||
            (o.detail?.toLowerCase().contains(q) ?? false) ||
            (o.description?.toLowerCase().contains(q) ?? false) ||
            o.id.toLowerCase().contains(q))
          o,
    ];
  }

  CommandOption? optionById(String id) {
    for (final o in options) {
      if (o.id == id) return o;
    }
    return null;
  }
}

/// 子菜单状态挂在输入条 State 上（原因见文件头注释）。
final Expando<_CommandMenuState> _commandMenuStates =
    Expando<_CommandMenuState>('command-menu');

/// 错误帧 → 一句给用户看的失败原因。
String _commandMenuErrorText(Object? error) {
  if (error is RequestException) {
    if (error.message.isNotEmpty) return error.message;
    if (error.code.isNotEmpty) return error.code;
  }
  return L10n.tr('composer.s5');
}

extension _ComposerCommandMenu on ComposerState {
  /// 当前输入是否落在子菜单入口上；null = 走旧的面板逻辑。
  ({String wire, String query})? get _commandMenuSpec {
    if (!widget.enabled) return null;
    final gw = widget.gateway;
    final sid = widget.sessionId;
    // 选项帧都挂会话；新对话先建会话，建好后 didUpdateWidget 触发重拉。
    if (gw == null || sid == null) return null;
    final text = _controller.text;
    if (text.contains('\n')) return null;
    final draft = parseSlashInput(text);
    if (draft == null) return null;
    final wire = draft.token.trim().toLowerCase();
    if (wire != CommandSubmenu.model.wire &&
        wire != CommandSubmenu.permission.wire) {
      return null;
    }
    // 与旧面板同口径：命令后再敲带空白的正文 = 在写消息，不在选值。
    final query = draft.rest?.trim() ?? '';
    if (query.contains(RegExp(r'\s'))) return null;
    // commands-v1 缺失：不新增入口（`/model` 仍走旧的 pickSessionModel）。
    if (!CapabilityGate.enabled(gw, DsCapabilities.commands)) return null;
    return (wire: wire, query: query);
  }

  _CommandMenuState _commandMenuStateFor(({String wire, String query}) spec) {
    final sid = widget.sessionId!;
    final current = _commandMenuStates[this];
    if (current != null &&
        current.wire == spec.wire &&
        current.sessionId == sid) {
      return current;
    }
    final next = _CommandMenuState(
      wire: spec.wire,
      sessionId: sid,
      query: spec.query,
    );
    _commandMenuStates[this] = next;
    return next;
  }

  /// 子菜单态的候选行；null = 当前不是子菜单入口（调用方回退到旧面板）。
  PaletteMatches? get _commandMenuContent {
    final spec = _commandMenuSpec;
    if (spec == null) {
      // 关掉或退出子菜单即丢状态：下次重新打开会重新拉一遍选项。
      _commandMenuStates[this] = null;
      return null;
    }
    final st = _commandMenuStateFor(spec);
    if (!st.requested) {
      // 面板可能由草稿预填/会话切换带出来（这条路没有 onChanged 钩子）：
      // 首次渲染补一次拉取。此刻在 build 里不能 setState，交给 delayed 回调刷新。
      _scheduleCommandMenuLoad(st, refreshNow: false);
    }
    final visible = st.visible;
    return PaletteMatches(
      matches: [
        if (st.failed)
          _commandMenuNotice(_kCommandMenuFailedMark, L10n.tr('composer.s6'))
        else if (st.options.isEmpty)
          st.loading
              ? _commandMenuNotice(
                  _kCommandMenuLoadingMark,
                  L10n.tr('composer.s7'),
                )
              : _commandMenuNotice(
                  _kCommandMenuEmptyMark,
                  L10n.tr('composer.s8'),
                )
        else if (visible.isEmpty)
          _commandMenuNotice(_kCommandMenuNoMatchMark, L10n.tr('composer.s9'))
        else
          for (final o in visible) _commandMenuOptionRow(o),
      ],
      typed: false,
      hasSuffix: false,
      query: st.query,
    );
  }

  SlashCommand _commandMenuOptionRow(CommandOption option) {
    final detail = [
      if (option.detail != null && option.detail!.isNotEmpty) option.detail!,
      if (option.description != null && option.description!.isNotEmpty)
        option.description!,
    ].join(' · ');
    return SlashCommand(
      name: option.id,
      label: option.label,
      description: detail,
      definitionId: _kCommandMenuOptionMark,
      builtin: option.selected,
    );
  }

  SlashCommand _commandMenuNotice(String mark, String text) => SlashCommand(
    name: mark,
    label: text,
    description: '',
    definitionId: mark,
  );

  /// 输入变化时调用（挂在 `_ensureCommands` 最前面，因为后者可能命中缓存早退）。
  void _ensureCommandMenu() {
    final spec = _commandMenuSpec;
    if (spec == null) return;
    final st = _commandMenuStateFor(spec);
    st.query = spec.query;
    if (st.requested && st.requestedQuery == spec.query) return;
    _scheduleCommandMenuLoad(st);
  }

  /// 150ms 防抖后再拉：连着打字只发最后一次（与面板 150ms 动画同节奏）。
  void _scheduleCommandMenuLoad(
    _CommandMenuState st, {
    bool refreshNow = true,
  }) {
    final generation = ++st.generation;
    st.loading = true;
    st.failed = false;
    if (refreshNow) _refresh(() {});
    Future<void>.delayed(const Duration(milliseconds: 150), () async {
      final current = _commandMenuStates[this];
      if (!mounted || current != st || st.generation != generation) return;
      await _loadCommandMenu(st, generation);
    });
  }

  Future<void> _loadCommandMenu(_CommandMenuState st, int generation) async {
    final gw = widget.gateway;
    final submenu = _commandMenuSubmenu(st.wire);
    if (gw == null || submenu == null) return;
    st.requestedQuery = st.query;
    final query = st.query;
    try {
      // 用裸 request 而不是 typed helper：typed 版不带 query 字段，
      // 而面板要支持「继续打字带过滤重查」；应答仍走 typed 解析。
      final data = await gw.request('command-options', {
        'sessionId': st.sessionId,
        'command': submenu.wire,
        // 桥当前不读 query（ws-commands.ts），先带上让协议演进后自动生效；
        // 现阶段由 visible 的本地过滤兜底。
        if (query.isNotEmpty) 'query': query,
      });
      final reply = CommandOptionsReply.fromJson({
        'sessionId': st.sessionId,
        'command': submenu.wire,
        ...data,
      });
      if (!mounted ||
          _commandMenuStates[this] != st ||
          st.generation != generation) {
        return;
      }
      st.options = reply.options;
      st.loading = false;
      st.failed = false;
      _refresh(() {});
    } on Object {
      if (!mounted ||
          _commandMenuStates[this] != st ||
          st.generation != generation) {
        return;
      }
      st.loading = false;
      st.failed = true;
      _refresh(() {});
    }
  }

  CommandSubmenu? _commandMenuSubmenu(String wire) {
    for (final v in CommandSubmenu.values) {
      if (v.wire == wire) return v;
    }
    return null;
  }

  /// 一级面板里点 `/model`、`/permission`：把命令名填进输入框，由二级面板接管，
  /// 不再走旧的 `onAppCommand('model')` / 整行执行。返回 true 表示已接管。
  ///
  /// 新对话（还没有 sessionId）或 commands-v1 缺失时返回 false，维持旧路径。
  bool _applyCommandMenuEntry(SlashCommand cmd) {
    if (cmd.kind == SlashCommandKind.skill) return false;
    final wire = cmd.name;
    if (wire != CommandSubmenu.model.wire &&
        wire != CommandSubmenu.permission.wire) {
      return false;
    }
    final gw = widget.gateway;
    if (gw == null ||
        widget.sessionId == null ||
        !CapabilityGate.enabled(gw, DsCapabilities.commands)) {
      return false;
    }
    _controller.value = TextEditingValue(
      text: '/$wire ',
      selection: TextSelection.collapsed(offset: wire.length + 2),
    );
    _focus.requestFocus();
    final st = _commandMenuStateFor((wire: wire, query: ''));
    st.query = '';
    _dismissedSlashText = null;
    if (!st.requested) _scheduleCommandMenuLoad(st);
    _refresh(() {});
    return true;
  }

  /// 选中一行选项（面板点击 / 键盘回车）：发 `command-select`。
  void _selectCommandOption(SlashCommand row) {
    final st = _commandMenuStates[this];
    final gw = widget.gateway;
    if (st == null || gw == null) return;
    final submenu = _commandMenuSubmenu(st.wire);
    final option = st.optionById(row.name);
    if (submenu == null || option == null || st.selecting) return;
    st.selecting = true;
    _refresh(() {});
    _runCommandSelect(gw, st, submenu, option);
  }

  Future<void> _runCommandSelect(
    GatewayClient gw,
    _CommandMenuState st,
    CommandSubmenu submenu,
    CommandOption option,
  ) async {
    try {
      await gw.commandSelect(
        sessionId: st.sessionId,
        command: submenu,
        optionId: option.id,
      );
      _finishCommandSelect(option);
    } on Object catch (error) {
      _finishCommandSelect(null, error);
    }
  }

  void _finishCommandSelect(CommandOption? option, [Object? error]) {
    final st = _commandMenuStates[this];
    if (st != null) {
      st.selecting = false;
      // 作废在途的选项刷新，避免选完又弹回旧列表。
      st.generation++;
    }
    if (!mounted) return;
    if (option == null) {
      _refresh(() {});
      _showCommandMenuToast(
        L10n.tr('composer.s10', {'reason': _commandMenuErrorText(error)}),
      );
      return;
    }
    _commandMenuStates[this] = null;
    _controller.clear();
    _focus.requestFocus();
    _refresh(() => _panelHighlight = -1);
    _showCommandMenuToast(L10n.tr('composer.s11', {'label': option.label}));
  }

  void _showCommandMenuToast(String text) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(text)));
  }
}
