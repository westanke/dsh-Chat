// 权限档位 chip：拉清单 → 底部弹层选档 → 需要时二次确认 → 调 setPermission。
// 从 composer.dart 拆出（宪法 §7 单文件 ≤500 行）；同为 composer.dart 的 part，
// 同库 part 可访问 ComposerState 私有成员，所以用 extension 承载。
part of 'composer.dart';

/// 权限档位与选图——两项都是输入条上的次级交互，放一起便于守 §7 行数。
extension _ComposerPermission on ComposerState {
  /// 「+」圆钮：弹附件面板（2026-11-22，对齐 dsh-Go `plus_panel.dart`）。
  /// 面板里选「相册」再走回 [_pickImage]、「文件」走 `@` 提及插入。
  Future<void> _openPlusPanel() async {
    // 「智能体团队动作」开关行只在桥支持 team-mode-set 帧时出现（能力位
    // team-mode-v1；老桥没有该帧，宁可不显示也不给点了没反应的假开关）。
    // 当前值：有会话现场读 agent-team 投影的 enabled，读不到按关；无会话用草稿。
    final gw = widget.gateway;
    final sid = widget.sessionId;
    final supportsTeamMode = gw != null && gw.supportsTeamMode;
    bool? teamModeOn;
    if (supportsTeamMode) {
      if (sid != null && sid.isNotEmpty) {
        try {
          teamModeOn = (await gw.agentTeam(sid)).enabled;
        } on RequestException {
          teamModeOn = false;
        }
      } else {
        teamModeOn = widget.pendingTeamMode ?? false;
      }
    }
    if (!mounted) return;
    final action = await showPlusPanel(
      context,
      colors: c,
      sessionId: widget.sessionId,
      permissionLabel: () => _plusPermissionValue,
      onPickPermission: _pickPermission,
      onPlanChanged: _setPlanMode,
      modelLabel: widget.modelLabel ?? L10n.tr('composer.s31'),
      presetLabel: widget.presetLabel,
      onPickModel: widget.onPickModel == null
          ? null
          : () async {
              widget.onPickModel!();
            },
      onPickPreset: widget.onPickPreset == null
          ? null
          : () async {
              widget.onPickPreset!();
            },
      planOn: widget.pendingPlan ?? false,
      teamModeOn: teamModeOn,
      onTeamModeChanged: supportsTeamMode ? _setTeamMode : null,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case PlusAction.album:
        await _pickImages();
      case PlusAction.files:
        await _pickFile();
    }
  }

  /// 「+」面板「文件」：选手机本地文档（原生 pickFile）→ 读字节 → 加进待发送
  /// 附件条，随下一条消息走 `file-upload-*` 分片上传（上限 512MB）。
  ///
  /// 2026-12-18 前这一格走 `@` 工作区提及（只引用电脑上工作区里的文件，
  /// 手机上根本选不了本地文件）——用户报「文件发不出来」的根因就在这。
  /// 工作区文件引用仍可从输入框手敲 `@` 唤起，不再占这一格。
  Future<void> _pickFile() async {
    if (_pendingAttachments.length >= ComposerState._maxAttachments) {
      _toast(L10n.tr('composer.s64', {'count': ComposerState._maxAttachments}));
      return;
    }
    final picked = await DshPlatform.pickFile();
    if (picked == null || !mounted) return;
    final error = picked['error'];
    if (error != null && error.isNotEmpty) {
      _toast(error);
      return;
    }
    final path = picked['path'];
    if (path == null || path.isEmpty) return;
    final name = picked['name'] ?? path.split(RegExp(r'[\\/]')).last;
    try {
      final bytes = await File(path).readAsBytes();
      if (!mounted) return;
      // 分片上传上限 512MB；这里守一道更保守的本地闸，避免一次读爆内存。
      const maxFileBytes = 512 * 1024 * 1024;
      if (bytes.length > maxFileBytes) {
        _toast(L10n.tr('composer.s82'));
        return;
      }
      _refresh(() => _pendingAttachments.add(
            TextAttachment(name: name, bytes: bytes),
          ));
      _toast(
        '${L10n.tr('composer.s66', {'name': name})}（${attachmentSizeLabel(bytes.length)}）',
      );
    } on FileSystemException catch (_) {
      if (mounted) _toast(L10n.tr('composer.s83'));
    }
  }
  /// 「智能体团队动作」开关：会话维度走 team-mode-set 帧；没有会话时存草稿
  /// （帧要会话号，建会话后由 applyChatSetup 补应用）。真值以服务端回帧为准，
  /// 失败还原面板初值并给明确提示（面板内已即时切了本地值，这里不回滚 UI，
  /// 只提示，避免用户以为点中了）。
  Future<void> _setTeamMode(bool on) async {
    final sid = widget.sessionId;
    if (sid == null || sid.isEmpty) {
      widget.onPendingTeamMode?.call(on);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              L10n.tr(on ? 'composer.s77' : 'composer.s78'),
            ),
          ),
        );
      }
      return;
    }
    final gw = widget.gateway;
    if (gw == null) return;
    try {
      await gw.teamModeSet(sid, on);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              L10n.tr(on ? 'composer.s79' : 'composer.s80'),
            ),
          ),
        );
      }
    } on RequestException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              L10n.tr('composer.s81', {'message': e.message}),
            ),
          ),
        );
      }
    }
  }

  /// 面板「权限」行的取值：还没取到当前档位时写「默认」（否则读成「权限 权限」）。
  /// 没有会话时显示的是「待应用」的那一档（草稿），不是上一个会话的。
  String get _plusPermissionValue {
    if ((widget.sessionId ?? '').isEmpty) {
      final pending = widget.pendingPermissionLabel;
      if (pending != null && pending.isNotEmpty) return pending;
      return L10n.tr('composer.s31');
    }
    return (widget.currentPermission ?? '').isEmpty
        ? L10n.tr('composer.s31')
        : _permissionLabel;
  }

  /// 面板「计划模式」开关：命令走 `ChatState.runCommand`（`/plan` / `/plan off`，
  /// 与 dsh-Go `plus_panel.dart:285` 同一对内核命令，桥不拦截、整行透传）。
  ///
  /// 本仓 ChatState 还没折叠 `plan/mode` 投影（只有 `currentPermission`），读不回
  /// 服务端当前档位，所以开关的界面口径记在面板侧（plus_panel.dart 的
  /// `_planMemoValue`）：真实结果以命令卡（✓/✗）为准。
  ///
  /// 还没有会话时 `/plan` 发不出去（命令帧要会话号）：这时把选择交给上层存进
  /// 草稿，建会话后由 `applyChatSetup` 补发一次（问题1：新建会话时模式也要
  /// 能选）。
  void _setPlanMode(bool on) {
    if ((widget.sessionId ?? '').isEmpty) {
      final onPending = widget.onPendingPlan;
      if (onPending == null) return;
      onPending(on);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(on ? L10n.tr('composer.s39') : L10n.tr('composer.s40')),
        ),
      );
      return;
    }
    widget.onCommand(on ? '/plan' : '/plan off');
  }

  /// 相册：多选（2026-12-08）——按剩余空位传 limit，一次选到的图按勾选顺序
  /// 追加；单张失败只提示、不影响同批其它张。
  Future<void> _pickImages() async {
    final remaining = ComposerState._maxImages - _pendingImages.length;
    if (remaining <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L10n.tr('composer.s41', {'count': ComposerState._maxImages}),
          ),
        ),
      );
      return;
    }
    final picked = await DshPlatform.pickImages(limit: remaining);
    if (picked == null || !mounted) return;
    final added = <ComposerDraftImage>[];
    String? firstError;
    for (final one in picked) {
      final resolved = await resolvePickedImage(one);
      if (!mounted) return;
      if (resolved.error != null) {
        firstError ??= resolved.error;
        continue;
      }
      final img = await pickComposerImage(one, resolved.mediaType!);
      if (img != null) added.add(img);
      if (added.length >= remaining) break;
    }
    if (added.isEmpty) {
      if (firstError != null && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(firstError)));
      }
      return;
    }
    _refresh(() {
      _pendingImages.addAll(added);
      _syncImageDraft();
    });
    if (picked.length > added.length && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L10n.tr('composer.s41', {'count': ComposerState._maxImages}),
          ),
        ),
      );
    }
  }

  /// 拉取权限档位清单并弹出选择菜单（服务端是权威；失败给明确提示）。
  Future<void> _pickPermission() async {
    final gw = widget.gateway;
    if (gw == null || _loadingOptions) return;
    _refresh(() => _loadingOptions = true);
    List<PermissionOption> options;
    try {
      final raw = await gw.permissionOptionsRaw();
      options = parsePermissionCatalog(raw).switchable;
    } on RequestException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(L10n.tr('composer.s42', {'message': e.message})),
          ),
        );
      }
      return;
    } finally {
      if (mounted) _refresh(() => _loadingOptions = false);
    }
    if (!mounted || options.isEmpty) return;
    final selected = await showModalBottomSheet<PermissionOption>(
      context: context,
      constraints: modalSheetConstraints(context),
      backgroundColor: c.bgLayer1,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(DsSpacing.settingsCardRadius),
        ),
      ),
      builder: (context) => _PermissionSheet(
        colors: c,
        options: options,
        current: widget.currentPermission,
      ),
    );
    if (selected == null || !mounted) return;
    final sid = widget.sessionId;
    if (sid == null || sid.isEmpty) {
      // 还没有会话：会话维度才有 permission 帧（bridge ws-commands.ts），
      // 所以先把选中的档位交给上层存成草稿，建会话后补应用
      // （问题1：新建会话时权限也要能选）。
      final onPending = widget.onPendingPermission;
      if (onPending != null) {
        onPending(selected);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(L10n.tr('composer.s43', {'label': selected.label})),
          ),
        );
      } else {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(L10n.tr('composer.s44'))));
      }
      return;
    }
    if (selected.needsConfirm) {
      final ok = await confirmFullPermission(context, c);
      if (ok != true || !mounted) return;
    }
    try {
      await widget.gateway!.setPermission(sid, selected.value);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(L10n.tr('composer.s45', {'label': selected.label})),
          ),
        );
      }
    } on RequestException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(L10n.tr('composer.s17', {'message': e.message})),
          ),
        );
      }
    }
  }
}

/// 权限档位选择底部弹层（真机反馈 2026-11-04 第 4 项）。
/// 服务端是权威：options 里没有的档位不出现；当前档位打勾。
class _PermissionSheet extends StatelessWidget {
  const _PermissionSheet({
    required this.colors,
    required this.options,
    required this.current,
  });

  final DsColors colors;
  final List<PermissionOption> options;

  /// 当前档位 value（可空=尚未设置，无一打勾）。
  final String? current;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(DsSpacing.settingsCardPadH),
            child: Text(
              L10n.tr('composer.s46'),
              style: DsTypography.baseStrong.copyWith(
                color: colors.labelPrimary,
              ),
            ),
          ),
          for (final o in options)
            ListTile(
              leading: Icon(
                o.value == current ? Icons.check_circle : Icons.circle_outlined,
                size: 20,
                color: o.value == current ? colors.brand : colors.labelTertiary,
              ),
              title: Text(
                o.label,
                style: DsTypography.base.copyWith(color: colors.labelPrimary),
              ),
              subtitle: o.descriptionLabel == null
                  ? null
                  : Text(
                      o.descriptionLabel!,
                      style: DsTypography.small.copyWith(
                        color: colors.labelTertiary,
                      ),
                    ),
              onTap: () => Navigator.pop(context, o),
            ),
          const SizedBox(height: DsSpacing.settingsCardPadV),
        ],
      ),
    );
  }
}
