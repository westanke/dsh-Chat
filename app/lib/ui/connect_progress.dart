/// 连接／切换主机时的进度面板：四步走完才算连上。
///
/// 真机反馈（2026-12-10）：切换主机只弹一个转圈对话框，用户不知道卡在哪一步、
/// 也不知道是不是在等 iroh 打洞。这里把 `connectHost` 真实触发的阶段画成
/// 纵向步骤条（验证设备 → 选择连接路径 → 建立安全通道 → 读取工作区），
/// 每步带一句当下的细节（探活几条、命中的地址、iroh 隧道…）。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bridge/host_connect.dart';
import '../design/tokens.dart';
import '../design/l10n.dart';

/// 一条进度：`phase` 由 bridge 层在真实动作处推进。
class ConnectProgress extends ChangeNotifier {
  ConnectProgress({required this.hostName});

  /// 面板标题里的主机名（设备名或主机名）。
  final String hostName;

  ConnectPhase phase = ConnectPhase.verifyDevice;
  String? detail;

  /// 桥报上来的版本行（`DSH 2.27.0 · 插件 0.6.9`）；拿不到就空着。
  String versionLine = '';

  bool finished = false;
  Object? error;

  /// 面板被关掉后，调用方那条连接异步链可能还在往下走（用户点了 X，
  /// 但 connectHost 没被取消）。此时所有状态写入都作废，避免 notifyListeners
  /// 打到已 dispose 的 ChangeNotifier 上。
  bool _disposed = false;

  bool get failed => error != null;

  bool isDone(ConnectPhase p) => finished || p.index < phase.index;

  bool isCurrent(ConnectPhase p) =>
      !finished && !failed && p.index == phase.index;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void go(ConnectPhase p, [String? text]) {
    if (_disposed) return;
    phase = p;
    if (text != null && text.isNotEmpty) detail = text;
    notifyListeners();
  }

  void setVersionLine(String line) {
    if (_disposed) return;
    if (line == versionLine) return;
    versionLine = line;
    notifyListeners();
  }

  void allDone() {
    if (_disposed) return;
    finished = true;
    detail = null;
    notifyListeners();
  }

  void fail(Object e) {
    if (_disposed) return;
    error = e;
    notifyListeners();
  }
}

/// 四个阶段的文案（顺序 = 展示顺序）。
final List<({ConnectPhase phase, String title, String hint})> connectStepSpecs =
    [
      (
        phase: ConnectPhase.verifyDevice,
        title: L10n.tr('sessions.s153'),
        hint: L10n.tr('sessions.s154'),
      ),
      (
        phase: ConnectPhase.pickRoute,
        title: L10n.tr('sessions.s155'),
        hint: L10n.tr('sessions.s156'),
      ),
      (
        phase: ConnectPhase.secureChannel,
        title: L10n.tr('sessions.s157'),
        hint: L10n.tr('sessions.s158'),
      ),
      (
        phase: ConnectPhase.loadWorkspace,
        title: L10n.tr('sessions.s159'),
        hint: L10n.tr('sessions.s160'),
      ),
    ];

/// 面板：状态行 + 主机名 + 版本 + 步骤条。
class ConnectProgressSheet extends StatelessWidget {
  const ConnectProgressSheet({
    super.key,
    required this.colors,
    required this.progress,
    this.title,
    this.onCancel,
  });

  final DsColors colors;
  final ConnectProgress progress;

  /// 面板标题：从「切换主机」入口进来显示切换主机，从连接/登录页进来显示连接主机。
  /// 不传时退回「切换主机」（兼容旧调用与单测）。
  final String? title;

  /// 右上角的关闭（只关面板，不打断已发出的连接）。
  final VoidCallback? onCancel;

  String get _statusText {
    if (progress.failed) return L10n.tr('sessions.s161');
    if (progress.finished) return L10n.tr('sessions.s162');
    return L10n.tr('sessions.s163');
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: progress,
      builder: (context, _) {
        final statusColor = progress.failed
            ? const Color(0xFFFF3B30)
            : progress.finished
            ? const Color(0xFF34C759)
            : colors.brand;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Spacer(),
                    Text(
                      title ?? L10n.tr('sessions.s72'),
                      style: DsTypography.baseStrong.copyWith(
                        color: colors.labelPrimary,
                      ),
                    ),
                    const Spacer(),
                    if (onCancel != null)
                      IconButton(
                        tooltip: L10n.tr('sessions.s164'),
                        onPressed: onCancel,
                        icon: Icon(Icons.close, color: colors.labelSecondary),
                      )
                    else
                      const SizedBox(width: 48),
                  ],
                ),
                const SizedBox(height: 8),
                Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        progress.failed
                            ? Icons.error_outline
                            : progress.finished
                            ? Icons.check_circle
                            : Icons.circle,
                        size: 12,
                        color: statusColor,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _statusText,
                        style: DsTypography.small.copyWith(color: statusColor),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Center(
                  child: Text(
                    progress.hostName,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.h1.copyWith(color: colors.labelPrimary),
                  ),
                ),
                if (progress.versionLine.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Center(
                    child: Text(
                      progress.versionLine,
                      textAlign: TextAlign.center,
                      style: DsTypography.caption.copyWith(
                        color: colors.labelTertiary,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                for (var i = 0; i < connectStepSpecs.length; i++)
                  _step(
                    connectStepSpecs[i],
                    last: i == connectStepSpecs.length - 1,
                  ),
                if (progress.failed) ...[
                  const SizedBox(height: 8),
                  Text(
                    '${progress.error}',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.caption.copyWith(
                      color: const Color(0xFFFF3B30),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _step(
    ({ConnectPhase phase, String title, String hint}) spec, {
    required bool last,
  }) {
    final done = progress.isDone(spec.phase);
    final current = progress.isCurrent(spec.phase);
    final nodeColor = done || current ? colors.brand : colors.labelTertiary;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: [
              SizedBox.square(
                dimension: 26,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: done || current
                        ? colors.brand
                        : colors.chipSelectedBg,
                  ),
                  child: Center(
                    child: done
                        ? Icon(Icons.check, size: 16, color: colors.bgLayer1)
                        : current
                        ? SizedBox.square(
                            dimension: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.bgLayer1,
                            ),
                          )
                        : Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: colors.labelTertiary,
                            ),
                          ),
                  ),
                ),
              ),
              if (!last)
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 2),
                    color: done ? colors.brand : colors.borderL2,
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: last ? 0 : 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    spec.title,
                    style: DsTypography.baseStrong.copyWith(color: nodeColor),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    current && progress.detail != null
                        ? progress.detail!
                        : spec.hint,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: DsTypography.caption.copyWith(
                      color: current
                          ? colors.labelSecondary
                          : colors.labelTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 打开进度面板并返回控制器；调用方在连接结束后 `close()`。
class ConnectProgressHost {
  ConnectProgressHost(
    this._context,
    this.colors, {
    required String hostName,
    this.title,
  })
    : progress = ConnectProgress(hostName: hostName);

  final BuildContext _context;
  final DsColors colors;
  final String? title;
  final ConnectProgress progress;
  BuildContext? _sheet;
  bool _closed = false;

  /// 面板真正推到第一帧后完成。连接极快时 `close()` 可能早于它，
  /// 那时 `_sheet` 还是 null，直接 pop 会被丢掉、面板永久停在中间步骤
  /// （真机反馈 2026-12-12：会话都拉完了，面板还卡在「建立安全通道」）。
  final Completer<void> _opened = Completer<void>();

  Future<void> open() {
    if (_closed) return Future<void>.value();
    unawaited(
      showModalBottomSheet<void>(
        context: _context,
        isDismissible: false,
        enableDrag: false,
        // 四步 + 主机名在 2440px 竖屏上正好比半屏高一点，默认半屏会把
        // 「读取工作区」的提示切掉；放开高度上限但它仍可滚动。
        isScrollControlled: true,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(_context).size.height * 0.86,
        ),
        backgroundColor: colors.bgLayer1,
        showDragHandle: true,
        builder: (ctx) {
          _sheet = ctx;
          if (!_opened.isCompleted) _opened.complete();
          return ConnectProgressSheet(
            colors: colors,
            progress: progress,
            title: title,
            onCancel: () {
              // 用户点 X 是唯一的手动取消入口：不靠任何定时器，
              // 走 close() 统一收面板并释放 progress（后续异步链写入会被守卫拦下）。
              unawaited(close());
            },
          );
        },
      ),
    );
    return _opened.future;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    // 等面板真的建起来（最多 2s）：快连接下 pop 不会丢，慢连接不额外拖延。
    // 这里的 timeout 只兜「面板还没建起来」，不是靠时间决定面板何时消失——
    // 消失只由两件事触发：拿到桥版本（成功）或用户点 X（取消）。
    await _opened.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    final sheet = _sheet;
    if (sheet != null && sheet.mounted) {
      Navigator.of(sheet).pop();
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    progress.dispose();
  }
}
