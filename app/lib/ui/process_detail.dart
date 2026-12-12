part of 'process_group.dart';

/// 文案取值简写（本文件调用密集，避免每处写全 `L10n.tr`）。
String _t(String key, [Map<String, Object?>? params]) => L10n.tr(key, params);

/// read 结果开窗的默认行数（官方 read.window）。
const int _readWindowLines = 8;

/// diff 详情默认渲染行数，超出收起为「… 其余 N 行」（官方 diff 视图）。
const int _diffMaxLines = 9;

/// 单条工具的完整详情（官方 tool detail 逆向）：
/// - edit/write → 行级差异块（复用 lib/ui/code_diff.dart，默认 9 行 +
///   「… 其余 N 行」展开）+ 结果（失败信息保留）；
/// - commands → BASH 代码块（command 字段）+ 结果正文；
/// - read → 结果正文按行开窗（默认 8 行 + 展开，顶部「显示 M / N 行」）；
/// - code（run_code）→ code 字段代码块 + 结果；
/// - web_search / web_fetch → 结果正文（完成且无结果 →「未找到结果」）；
/// - questions → 逐问卡 / verdict + 问题列表（官方 AskQuestionRow 特化）；
/// - 其余 → 输入 JSON（美化）+ 输出/错误 + 耗时；完成且无结果 →「无结果」。
class _ToolDetail extends StatelessWidget {
  const _ToolDetail({
    required this.call,
    required this.colors,
    this.answerable,
    this.translator,
    this.sessionId,
  });

  final ToolCallInfo call;
  final DsColors colors;

  /// 翻译器（思考伪工具行要能翻译，2026-12-12 用户口径）。
  final CotTranslator? translator;

  /// 付费翻译源要的会话 id。
  final String? sessionId;

  /// ask_user_question 的 answerable 查询（挂起表里还有同 callId 提问）。
  final bool Function(String callId)? answerable;

  String? _duration() {
    final ms = call.durationMs;
    if (ms == null || ms < 0) return null; // 负值（时钟倒退）不显示
    if (ms < 1000) return '${ms}ms';
    if (ms < 60000) return '${(ms / 1000).toStringAsFixed(1)}s';
    return '${ms ~/ 60000}m${(ms % 60000) ~/ 1000}s';
  }

  String? _prettyArgs() {
    final raw = call.rawArguments;
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final parsed = jsonDecode(raw);
      if (parsed is Map) {
        final out = <String>[];
        parsed.forEach((k, v) {
          var vText = '$v';
          if (vText.length > 200) vText = '${vText.substring(0, 200)}…';
          out.add('$k: $vText');
        });
        return out.isEmpty ? null : out.join('\n');
      }
    } on FormatException {
      return raw;
    }
    return raw;
  }

  /// bash / tools.bash 的 command 字段（真机反馈 2026-11-04 第 6 项）。
  String? _bashCommand() {
    if (call.name != 'bash' && call.name != 'tools.bash') return null;
    return _argField('command');
  }

  /// 参数 JSON 里某个字符串字段的值（run_code 的 code / bash 的 command）。
  String? _argField(String key) {
    final raw = call.rawArguments;
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final parsed = jsonDecode(raw);
      if (parsed is Map) {
        final v = parsed[key];
        if (v is String && v.trim().isNotEmpty) return v;
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  Widget _caption(String text) => Text(
    text,
    style: DsTypography.caption.copyWith(color: colors.labelTertiary),
  );
  Widget _captionColored(String text, Color color) =>
      Text(text, style: DsTypography.caption.copyWith(color: color));

  Widget _gap() => const SizedBox(height: DsSpacing.liGap);

  Widget _resultSection(DsColors c, String result) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _captionColored(
          call.failed ? _t('chatrender.s171') : _t('chatrender.s172'),
          call.failed ? c.danger : c.labelTertiary,
        ),
        const SizedBox(height: 2),
        Text(
          result,
          maxLines: 24,
          overflow: TextOverflow.ellipsis,
          style: DsTypography.codeBlock.copyWith(
            color: call.failed ? c.danger : c.labelSecondary,
          ),
        ),
      ],
    );
  }

  Widget _resultSectionOrEmpty(DsColors c) {
    final result = call.resultText;
    if (result != null) return _resultSection(c, result);
    if (!call.failed && call.durationMs != null) {
      return _caption(_t('chatrender.s173'));
    }
    return const SizedBox.shrink();
  }

  /// 思考伪工具行的正文块。
  ///
  /// 与工具 ioCard 的差别（用户 2026-12-12 口径）：不显示「输出」标签；上下内边距
  /// 与段高上限都更大（思考是给人看的正文，不该被 150px 的窗口夹住）；
  /// 有翻译器时外面套「译」胶囊，胶囊与译文都在正文上方。
  Widget _thinkingBody(DsColors c) {
    final text = (call.resultText ?? '').trim();
    final card = Container(
      margin: const EdgeInsets.only(
        top: DsSpacing.ioCardGap,
        left: DsSpacing.ioCardGap,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpacing.ioSectionPadH,
        vertical: DsSpacing.thinkCardPadV,
      ),
      decoration: BoxDecoration(
        color: c.mdCodeBlockBg,
        borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
        border: Border.all(color: c.borderL1, width: 0.5),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxHeight: DsSpacing.thinkCardMaxHeight,
        ),
        child: SingleChildScrollView(
          child: Text(
            text,
            style: DsTypography.codeBlock.copyWith(color: c.labelSecondary),
          ),
        ),
      ),
    );
    final t = translator;
    if (t == null || !shouldOfferTranslation(text)) return card;
    return DsTranslateBlock(
      translator: t,
      text: text,
      colors: c,
      sessionId: sessionId,
      compact: true,
      chipLeading: true,
      child: card,
    );
  }

  /// 通用输入/输出卡（官方 ioCard：markdown-code-block 底 + border-l1
  /// 圆角 radius-lg；分段 [label|content]，每段最高 ioSectionMaxHeight
  /// 内滚，段间 0.5px 分隔线；label sticky → Flutter 用左列近似）。
  List<Widget> _inputOutput(DsColors c) {
    final out = <Widget>[];
    final args = _prettyArgs();
    final result = call.resultText;
    final rows = <Widget>[];
    final sections = <(String, String?, bool)>[
      (_t('chatrender.s174'), args, false),
      (_t('chatrender.s172'), result, call.failed),
    ];
    for (final (label, text, failed) in sections) {
      if (text == null || text.isEmpty) continue;
      if (rows.isNotEmpty) rows.add(_divider(c));
      rows.add(_ioSection(c, label, text, failed));
    }
    if (rows.isEmpty) {
      out.add(_resultSectionOrEmpty(c));
      return out;
    }
    out.add(
      Container(
        margin: const EdgeInsets.only(
          top: DsSpacing.ioCardGap,
          left: DsSpacing.ioCardGap,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpacing.ioSectionPadH,
          vertical: DsSpacing.ioSectionPadV,
        ),
        decoration: BoxDecoration(
          color: c.mdCodeBlockBg,
          borderRadius: BorderRadius.circular(DsSpacing.codeBlockRadius),
          border: Border.all(color: c.borderL1, width: 0.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: rows,
        ),
      ),
    );
    return out;
  }

  Widget _divider(DsColors c) => Container(height: 0.5, color: c.borderL2);

  Widget _ioSection(DsColors c, String label, String text, bool failed) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpacing.ioSectionPadV),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: DsTypography.caption.copyWith(color: c.labelTertiary),
          ),
          const SizedBox(width: DsSpacing.ioColumnGap),
          Expanded(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: DsSpacing.ioSectionMaxHeight,
              ),
              child: SingleChildScrollView(
                child: Text(
                  text,
                  style: DsTypography.codeBlock.copyWith(
                    color: failed ? c.danger : c.labelSecondary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// ask_user_question 详情（官方 AskQuestionRow 特化，替换通用 IN/OUT）：
  /// - 已回答（resultText 有 answers）→ 逐问卡：问题文本（主色）+ 答案行
  ///   （selected/custom；无答案 → 灰字「未回答」）；
  /// - 未回答 → verdict 行（pending 且挂起表可答 →「已继续工作，仍可回答」，
  ///   否则「已结束」（ask.closed））+ 问题列表；
  /// - 参数不可解析 → 通用 IN/OUT 兜底。
  /// 偏差：答题面板 HitlPanel 常驻消息列表上方（官方是 composer 上方面板 +
  /// reopen 入口），交互保持现状。
  List<Widget> _askSections(DsColors c) {
    final questions = askQuestions(call.rawArguments);
    if (questions == null) return _inputOutput(c);
    final result = askResultOf(call.resultText);
    final answers = result?.answers;
    final out = <Widget>[];
    if (answers != null) {
      for (final q in questions) {
        out.add(
          Padding(
            padding: const EdgeInsets.only(top: DsSpacing.liGap),
            child: Text(
              q.question,
              style: DsTypography.smallStrong.copyWith(color: c.labelPrimary),
            ),
          ),
        );
        final matched = answers.where((a) => a.id == q.id).toList();
        final entry = matched.isEmpty ? null : matched.first;
        if (entry == null || !entry.answered) {
          out.add(
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: _caption(_t('chatrender.s175')),
            ),
          );
        } else {
          final parts = [...entry.selected];
          final custom = entry.custom?.trim();
          if (custom != null && custom.isNotEmpty) parts.add(custom);
          out.add(
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                parts.join('、'),
                style: DsTypography.small.copyWith(color: c.labelSecondary),
              ),
            ),
          );
        }
      }
      return out;
    }
    final pending = result?.pending == true;
    if (pending) {
      final answerable = this.answerable?.call(call.callId) ?? false;
      out.add(
        _captionColored(
          answerable ? _t('chatrender.s176') : _t('chatrender.s177'),
          c.labelTertiary,
        ),
      );
    }
    for (final q in questions) {
      out.add(
        Padding(
          padding: const EdgeInsets.only(top: DsSpacing.liGap),
          child: Text(
            q.question,
            style: DsTypography.small.copyWith(color: c.labelSecondary),
          ),
        ),
      );
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final kind = activityKind(call.name);
    // 「思考」伪工具行（bridge 在过程组里插入 name='thinking'）：正文是思考原文，
    // 不是工具输出 —— 不画「输出」标签、给更高的段高上限，并支持翻译。
    if (kind == ToolActivityKind.thinking) return _thinkingBody(c);
    final dur = _duration();
    final children = <Widget>[];
    if (dur != null) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: _caption(_t('chatrender.s178', {'duration': dur})),
        ),
      );
    }
    if (kind == ToolActivityKind.edit || kind == ToolActivityKind.write) {
      final diff = codeDiffOfCall(call.name, call.rawArguments);
      if (diff != null) {
        children
          ..add(_DiffBlock(diff: diff, colors: c))
          ..add(_gap());
        final result = call.resultText;
        if (result != null) children.add(_resultSection(c, result));
      } else {
        children.addAll(_inputOutput(c));
      }
    } else if (kind == ToolActivityKind.commands) {
      final cmd = _bashCommand();
      if (cmd != null) {
        children
          ..add(DsCodeBlock(name: 'BASH', code: cmd, colors: c))
          ..add(_gap());
      } else {
        final args = _prettyArgs();
        if (args != null) {
          children
            ..add(_caption(_t('chatrender.s174')))
            ..add(const SizedBox(height: 2))
            ..add(
              Text(
                args,
                style: DsTypography.codeBlock.copyWith(color: c.labelSecondary),
              ),
            )
            ..add(_gap());
        }
      }
      children.add(_resultSectionOrEmpty(c));
    } else if (kind == ToolActivityKind.read) {
      final result = call.resultText;
      if (result == null) {
        if (!call.failed && call.durationMs != null) {
          children.add(_caption(_t('chatrender.s173')));
        }
      } else if (call.failed) {
        children.add(_resultSection(c, result));
      } else {
        final lines = result.split('\n');
        if (lines.length <= _readWindowLines) {
          children.add(_resultSection(c, result));
        } else {
          final shown = _t('chatrender.s179', {
            'shown': _readWindowLines,
            'total': lines.length,
          });
          children
            ..add(_caption(shown))
            ..add(const SizedBox(height: 2))
            ..add(_ReadLines(lines: lines, shown: _readWindowLines, colors: c));
        }
      }
    } else if (kind == ToolActivityKind.code) {
      final code = _argField('code');
      if (code != null) {
        children
          ..add(DsCodeBlock(name: 'CODE', code: code, colors: c))
          ..add(_gap());
      }
      children.add(_resultSectionOrEmpty(c));
    } else if (kind == ToolActivityKind.webSearch ||
        kind == ToolActivityKind.webFetch) {
      final result = call.resultText;
      if (result != null) {
        children.add(_resultSection(c, result));
      } else if (!isToolRowLive(call)) {
        // preparing/running 不出兜底；ok/failed/stopped/cancelled 无结果 → 未找到。
        children.add(_caption(_t('chatrender.s180')));
      }
    } else if (kind == ToolActivityKind.questions) {
      children.addAll(_askSections(c));
    } else {
      children.addAll(_inputOutput(c));
    }
    // dsh-go StreamThread：展开体左侧一条 1px 竖线（outlineVariant α0.8），
    // 内容从 streamIndent(32) 起排，上下各留 4/8。
    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 8),
      padding: const EdgeInsets.only(left: DsSpacing.streamIndent - 1),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: c.borderL1.withValues(alpha: 0.8), width: 1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

/// edit/write 的行级差异块（官方 diff 视图）：路径 + +/- 行色
/// （DsColors.diffAdd/diffRemove + diffAddBg/diffRemoveBg 行底），默认
/// [_diffMaxLines] 行，超出收起为「… 其余 N 行」，点击展开全部。
class _DiffBlock extends StatefulWidget {
  const _DiffBlock({required this.diff, required this.colors});

  final CodeDiff diff;
  final DsColors colors;

  @override
  State<_DiffBlock> createState() => _DiffBlockState();
}

class _DiffBlockState extends State<_DiffBlock> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final lines = widget.diff.lines;
    final shown = _expanded ? lines : lines.take(_diffMaxLines).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.diff.path,
          style: DsTypography.caption.copyWith(color: c.labelTertiary),
        ),
        const SizedBox(height: 2),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final l in shown) _line(l)],
          ),
        ),
        if (!_expanded && lines.length > _diffMaxLines)
          InkWell(
            onTap: () => setState(() => _expanded = true),
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                _t('chatrender.s181', {'count': lines.length - _diffMaxLines}),
                style: DsTypography.caption.copyWith(color: c.labelSecondary),
              ),
            ),
          ),
      ],
    );
  }

  Widget _line(CodeDiffLine l) {
    final c = widget.colors;
    final (prefix, fg, bg) = switch (l.type) {
      CodeDiffLineType.add => ('+ ', c.diffAdd, c.diffAddBg),
      CodeDiffLineType.del => ('- ', c.diffRemove, c.diffRemoveBg),
      CodeDiffLineType.ctx => ('  ', c.mdCodeBlockText, c.none),
    };
    return Container(
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: DsSpacing.liGap),
      child: Text(
        prefix + l.text,
        softWrap: false,
        style: DsTypography.codeBlock.copyWith(color: fg),
      ),
    );
  }
}

/// read 结果正文开窗：默认前 [_readWindowLines] 行，「… 其余 N 行」点击展开
/// 全部（官方 read.window + read.expandRest）。
class _ReadLines extends StatefulWidget {
  const _ReadLines({
    required this.lines,
    required this.shown,
    required this.colors,
  });

  final List<String> lines;
  final int shown;
  final DsColors colors;

  @override
  State<_ReadLines> createState() => _ReadLinesState();
}

class _ReadLinesState extends State<_ReadLines> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final lines = widget.lines;
    final visible = _expanded ? lines : lines.take(widget.shown).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          visible.join('\n'),
          style: DsTypography.codeBlock.copyWith(color: c.labelSecondary),
        ),
        if (!_expanded && lines.length > widget.shown)
          InkWell(
            onTap: () => setState(() => _expanded = true),
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                _t('chatrender.s182', {'count': lines.length - widget.shown}),
                style: DsTypography.caption.copyWith(color: c.labelSecondary),
              ),
            ),
          ),
      ],
    );
  }
}
