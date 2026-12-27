/// 运行时能力位门控（bridge 缺口清单 §2）。
///
/// 客户端早就在发这些帧，但过去只看「发完有没有报错」，不看 hello 的能力位：
/// 老桥上入口照样显示，点了才 404 或被一直等应答（静默挂起）。本文件把
/// 「位 → 中文功能名 → 门控的 UI 入口」登记成 [kCapabilityFeatures]，
/// 并提供 [CapabilityGate] 的位 + 帧双检。
///
/// 用法：入口渲染前 `if (CapabilityGate.enabled(gw, bit)) ...` 直接隐藏；
/// 无法提前隐藏的动作（深链、本地命令、推送回调）用 [CapabilityGate.require] 兜底。
library;

import '../design/l10n.dart';
import '../design/app_settings.dart';
import 'capabilities.dart';
import 'gateway.dart';

/// 一条能力位的门控元数据。
class CapabilityFeature {
  const CapabilityFeature({
    required this.bit,
    required this.feature,
    required this.entry,
    this.frame,
  });

  /// 桥能力位原文（`<能力>-v<主版本>`，权威来源 bridge `src/host/capabilities.ts`）。
  final String bit;

  /// 面向用户的中文短名（错误文案与诊断行用）。
  final String feature;

  /// 这条位门控的 UI 入口（中文描述，review 时对照检查）。
  final String entry;

  /// 与该能力 1:1 对应的客户端帧；事件型 / REST 型能力为 null。
  ///
  /// 多帧能力只登记主帧（session-list 登记 `sessions`），同一位下的其余帧
  /// 与主帧同生共死，逐个再查只会把表变复杂。
  final String? frame;
}

/// 29 个能力位的门控元数据。
///
/// 每条都写明「不门控的后果」，便于 review 判断该不该隐藏入口。
class CapabilityFeatures {
  const CapabilityFeatures._();

  /// 会话列表（session-list-v1 → `sessions`）。
  ///
  /// 不门控的后果：老桥没有 sessions 帧时抽屉一直空白，只报「加载会话失败」。
  /// 这是核心路径、没有替代数据源，所以列表入口不隐藏，只用于诊断行。
  static final CapabilityFeature sessionList = CapabilityFeature(
    bit: DsCapabilities.sessionList,
    feature: L10n.tr('bridge-core.s134'),
    entry: L10n.tr('bridge-core.s135'),
    frame: 'sessions',
  );

  /// 会话重命名（session-rename-v1 → `session-rename`）。
  ///
  /// 不门控的后果：长按菜单「重命名」还在，改完标题提交 404，列表不变。
  static final CapabilityFeature sessionRename = CapabilityFeature(
    bit: DsCapabilities.sessionRename,
    feature: L10n.tr('bridge-core.s136'),
    entry: L10n.tr('bridge-core.s137'),
    frame: 'session-rename',
  );

  /// 会话分叉（session-fork-v1 → `fork`）。
  ///
  /// 不门控的后果：菜单「分叉到新会话」点了 404，或分叉返回空会话号后跳进空页。
  static final CapabilityFeature sessionFork = CapabilityFeature(
    bit: DsCapabilities.sessionFork,
    feature: L10n.tr('bridge-core.s138'),
    entry: L10n.tr('bridge-core.s139'),
    frame: 'fork',
  );

  /// 会话归档（session-archive-v1 → `session-archive`）。
  ///
  /// 不门控的后果：单条归档与「多选」批量归档都还在，点完会话仍留在列表、
  /// 只弹「归档失败」。
  static final CapabilityFeature sessionArchive = CapabilityFeature(
    bit: DsCapabilities.sessionArchive,
    feature: L10n.tr('bridge-core.s140'),
    entry: L10n.tr('bridge-core.s141'),
    frame: 'session-archive',
  );

  /// 归档列表（session-archive-list-v1 → `sessions` archived 分支）。
  ///
  /// 不门控的后果：抽屉「显示已归档」开关可拨，拨开拉不到归档，只留一行错误。
  static final CapabilityFeature sessionArchiveList = CapabilityFeature(
    bit: DsCapabilities.sessionArchiveList,
    feature: L10n.tr('bridge-core.s142'),
    entry: L10n.tr('bridge-core.s143'),
    frame: 'sessions',
  );

  /// 停止生成（turn-cancel-v1 → `session-cancel`）。
  ///
  /// 不门控的后果：运行中发送键变「停止」但点了没应答，界面卡在生成中
  /// （老桥根本不会自己收尾）。
  static final CapabilityFeature turnCancel = CapabilityFeature(
    bit: DsCapabilities.turnCancel,
    feature: L10n.tr('bridge-core.s144'),
    entry: L10n.tr('bridge-core.s145'),
    frame: 'session-cancel',
  );

  /// 斜杠命令（commands-v1 → `commands` / `command-execute`）。
  ///
  /// 不门控的后果：斜杠菜单仍列宿主命令，选中后执行帧 404，或干脆整行当消息发出去。
  static final CapabilityFeature commands = CapabilityFeature(
    bit: DsCapabilities.commands,
    feature: L10n.tr('bridge-core.s146'),
    entry: L10n.tr('bridge-core.s147'),
    frame: 'commands',
  );

  /// 工作区清单（workspace-list-v1 → `workspaces`）。
  ///
  /// 不门控的后果：每次开抽屉后台都打一条拉取失败，置顶集合只能靠本地缓存。
  /// 没有单独的 UI 入口，只有抽屉初始化时的内部刷新（已静默降级）。
  static final CapabilityFeature workspaceList = CapabilityFeature(
    bit: DsCapabilities.workspaceList,
    feature: L10n.tr('bridge-core.s148'),
    entry: L10n.tr('bridge-core.s149'),
    frame: 'workspaces',
  );

  /// 模型目录（model-catalog-v1 → `models` / `default-model` / `select-model`）。
  ///
  /// 不门控的后果：「调整模型」与模型 chip 还在，打开面板弹「模型清单获取失败」。
  static final CapabilityFeature modelCatalog = CapabilityFeature(
    bit: DsCapabilities.modelCatalog,
    feature: L10n.tr('bridge-core.s150'),
    entry: L10n.tr('bridge-core.s151'),
    frame: 'models',
  );

  /// 工具审批（approvals-v1 → `approval-response`）。
  ///
  /// 不门控的后果：审批卡还会渲染，允许/拒绝发送 404；老桥连审批事件都不推，
  /// 正常路径本来就不会出现卡片。
  static final CapabilityFeature approvals = CapabilityFeature(
    bit: DsCapabilities.approvals,
    feature: L10n.tr('bridge-core.s152'),
    entry: L10n.tr('bridge-core.s153'),
    frame: 'approval-response',
  );

  /// 用户提问（questions-v1 → `question-answer` / `question-cancel`）。
  ///
  /// 不门控的后果：提问卡挂在上方，选项点了提交 404，用户被卡住无法继续。
  static final CapabilityFeature questions = CapabilityFeature(
    bit: DsCapabilities.questions,
    feature: L10n.tr('bridge-core.s154'),
    entry: L10n.tr('bridge-core.s155'),
    frame: 'question-answer',
  );

  /// 后台任务列表（job-list-v1 → `job-list`）。
  ///
  /// 不门控的后果：活动条的任务胶囊可点，任务面板一直停在「加载失败」。
  static final CapabilityFeature jobList = CapabilityFeature(
    bit: DsCapabilities.jobList,
    feature: L10n.tr('bridge-core.s156'),
    entry: L10n.tr('bridge-core.s157'),
    frame: 'job-list',
  );

  /// 任务输出（job-output-v1 → `job-output`）。
  ///
  /// 不门控的后果：任务条目可点进详情，输出区只显示一条 404 错误。
  static final CapabilityFeature jobOutput = CapabilityFeature(
    bit: DsCapabilities.jobOutput,
    feature: L10n.tr('bridge-core.s158'),
    entry: L10n.tr('bridge-core.s159'),
    frame: 'job-output',
  );

  /// 停止后台任务（job-kill-v1 → `job-kill`）。
  ///
  /// 不门控的后果：「停止」确认后 404，任务继续跑，用户以为已经停了。
  static final CapabilityFeature jobKill = CapabilityFeature(
    bit: DsCapabilities.jobKill,
    feature: L10n.tr('bridge-core.s160'),
    entry: L10n.tr('bridge-core.s161'),
    frame: 'job-kill',
  );

  /// 附件分片上传（attachment-chunked-upload-v1 → `file-upload-open` 等三帧）。
  ///
  /// 不门控的后果：目前客户端没有调用点（图片走内联 base64 + REST 大消息兜底），
  /// 一旦启用分片通道，老桥上会在 open 帧 404。
  static final CapabilityFeature attachmentChunkedUpload = CapabilityFeature(
    bit: DsCapabilities.attachmentChunkedUpload,
    feature: L10n.tr('bridge-core.s162'),
    entry: L10n.tr('bridge-core.s163'),
    frame: 'file-upload-open',
  );

  /// 语音转写（speech-transcription-v1 → `speech-transcribe`）。
  ///
  /// 不门控的后果：输入条麦克风仍会探测/显示，录完转写 404，用户白录一段。
  static final CapabilityFeature speechTranscription = CapabilityFeature(
    bit: DsCapabilities.speechTranscription,
    feature: L10n.tr('bridge-core.s164'),
    entry: L10n.tr('bridge-core.s165'),
    frame: 'speech-transcribe',
  );

  /// 内核端点目录（kernel-endpoint-catalog-v1 → `kernel-call` 取目录）。
  ///
  /// 不门控的后果：技能命令与会话内容搜索拿不到端点，只能退回本地过滤/无技能。
  /// 这两处已有「探测不到就整段不出现」的降级，没有单独入口。
  static final CapabilityFeature kernelEndpointCatalog = CapabilityFeature(
    bit: DsCapabilities.kernelEndpointCatalog,
    feature: L10n.tr('bridge-core.s166'),
    entry: L10n.tr('bridge-core.s167'),
    frame: 'kernel-call',
  );

  /// 目标读取（mobile-goal-read-v1 → `goal`）。
  ///
  /// 不门控的后果：goal 帧 404，输入条上方的目标条拉不到数据却占着位置
  /// （或停在旧目标上）。
  static final CapabilityFeature mobileGoalRead = CapabilityFeature(
    bit: DsCapabilities.mobileGoalRead,
    feature: L10n.tr('bridge-core.s168'),
    entry: L10n.tr('bridge-core.s169'),
    frame: 'goal',
  );

  /// 历史消息（history-v1 → `history`）。
  ///
  /// 不门控的后果：「加载更早消息」按钮可点，翻页 404；首屏历史同样依赖
  /// history 帧，老桥上聊天内容根本加载不出来（核心路径，无替代）。
  static final CapabilityFeature history = CapabilityFeature(
    bit: DsCapabilities.history,
    feature: L10n.tr('bridge-core.s170'),
    entry: L10n.tr('bridge-core.s171'),
    frame: 'history',
  );

  /// 设备配对（device-pairing-v1，REST 配对流程，无客户端帧）。
  ///
  /// 不门控的后果：老桥配对接口 404。配对发生在 hello 之前、拿不到能力位，
  /// 且桥侧恒声明这一位，所以只登记不门控（见报告）。
  static final CapabilityFeature devicePairing = CapabilityFeature(
    bit: DsCapabilities.devicePairing,
    feature: L10n.tr('bridge-core.s172'),
    entry: L10n.tr('bridge-core.s173'),
  );

  /// 交互补推（interaction-replay-v1，事件侧 replay 标记，无客户端帧）。
  ///
  /// 不门控的后果：老桥不补推挂起提问/审批，重连后卡片会丢；客户端按
  /// callId 去重是透明的，没有独立入口可隐藏。
  static final CapabilityFeature interactionReplay = CapabilityFeature(
    bit: DsCapabilities.interactionReplay,
    feature: L10n.tr('bridge-core.s174'),
    entry: L10n.tr('bridge-core.s175'),
  );

  /// 回合失败提示（turn-failure-v1，`chat.turn.failed` 事件，无客户端帧）。
  ///
  /// 不门控的后果：老桥没有该事件，失败轮只能靠 turn.end 收尾，界面可能
  /// 把失败当正常结束；事件不来时没有入口可隐藏，只能不做提示。
  static final CapabilityFeature turnFailure = CapabilityFeature(
    bit: DsCapabilities.turnFailure,
    feature: L10n.tr('bridge-core.s176'),
    entry: L10n.tr('bridge-core.s177'),
  );

  /// 手机端 Git 仓库（LOCAL-01，能力位 git-v1）。
  static final CapabilityFeature git = CapabilityFeature(
    bit: DsCapabilities.git,
    feature: L10n.tr('bridge-core.s255'),
    entry: L10n.tr('bridge-core.s256'),
    frame: 'git-status',
  );

  // ── 补齐矩阵 ②–⑦（LOCAL-02..07）──
  static final CapabilityFeature relayRoutes = CapabilityFeature(
    bit: DsCapabilities.relayRoutes,
    feature: L10n.tr('capability.relayRoutes'),
    entry: L10n.tr('capability.desc.relayRoutes'),
    frame: 'relay-routes',
  );
  static final CapabilityFeature relayControl = CapabilityFeature(
    bit: DsCapabilities.relayControl,
    feature: L10n.tr('capability.relayControl'),
    entry: L10n.tr('capability.desc.relayControl'),
    frame: 'relay-diagnostics',
  );
  static final CapabilityFeature processDetail = CapabilityFeature(
    bit: DsCapabilities.processDetail,
    feature: L10n.tr('capability.processDetail'),
    entry: L10n.tr('capability.desc.processDetail'),
    frame: 'session-step',
  );
  static final CapabilityFeature skillsManagement = CapabilityFeature(
    bit: DsCapabilities.skillsManagement,
    feature: L10n.tr('capability.skillsManagement'),
    entry: L10n.tr('capability.desc.skillsManagement'),
    frame: 'action-card-act',
  );
  static final CapabilityFeature references = CapabilityFeature(
    bit: DsCapabilities.references,
    feature: L10n.tr('capability.references'),
    entry: L10n.tr('capability.desc.references'),
    frame: 'references',
  );
  static final CapabilityFeature channelsManagement = CapabilityFeature(
    bit: DsCapabilities.channelsManagement,
    feature: L10n.tr('capability.channelsManagement'),
    entry: L10n.tr('capability.desc.channelsManagement'),
    frame: 'channels',
  );
}

/// 客户端实发帧涉及的 29 个能力位（顺序与 [kFrameAlreadyUsedCapabilities] 一致）。
///
/// 表里每一位恰好出现一次；新增位先改 bridge `capabilities.ts` 与
/// `capabilities.dart`，再往这里加一条。
final List<CapabilityFeature> kCapabilityFeatures = <CapabilityFeature>[
  CapabilityFeatures.sessionList,
  CapabilityFeatures.sessionRename,
  CapabilityFeatures.sessionFork,
  CapabilityFeatures.sessionArchive,
  CapabilityFeatures.sessionArchiveList,
  CapabilityFeatures.turnCancel,
  CapabilityFeatures.commands,
  CapabilityFeatures.workspaceList,
  CapabilityFeatures.modelCatalog,
  CapabilityFeatures.approvals,
  CapabilityFeatures.questions,
  CapabilityFeatures.jobList,
  CapabilityFeatures.jobOutput,
  CapabilityFeatures.jobKill,
  CapabilityFeatures.attachmentChunkedUpload,
  CapabilityFeatures.speechTranscription,
  CapabilityFeatures.kernelEndpointCatalog,
  CapabilityFeatures.mobileGoalRead,
  CapabilityFeatures.history,
  CapabilityFeatures.devicePairing,
  CapabilityFeatures.interactionReplay,
  CapabilityFeatures.turnFailure,
  CapabilityFeatures.git,
  CapabilityFeatures.relayRoutes,
  CapabilityFeatures.relayControl,
  CapabilityFeatures.processDetail,
  CapabilityFeatures.skillsManagement,
  CapabilityFeatures.references,
  CapabilityFeatures.channelsManagement,
];

/// 能力位门控入口（薄封装，UI 只依赖这几个静态方法）。
class CapabilityGate {
  const CapabilityGate._();

  /// 查表：未知位返回 null（按「只查能力位」处理，见 [enabled]）。
  static CapabilityFeature? featureOf(String bit) {
    for (final feature in kCapabilityFeatures) {
      if (feature.bit == bit) return feature;
    }
    return null;
  }

  /// 位 + 帧双检：能力位是「协议承诺」，帧表是「这条连接实际收哪些帧」。
  ///
  /// 为什么两个都查：能力位与传输解耦（同一个能力可能只有 REST 侧登记过），
  /// 桥也可能因运行时开关撤掉位（jobs / speech / kernel 目录关了就不声明）。
  /// 老桥不认 `hello.frames` → 空表，帧检查一律判否：宁可少给入口，也不发
  /// 一条可能一直等应答的帧。表里没有的位（未登记）只查能力位。
  static bool enabled(GatewayClient gw, String bit) {
    // 用户在设置里主动关掉的能力位：协议承诺与帧表都跳过，入口按关闭处理。
    if (!appSettings.capabilityEnabled(bit)) return false;
    if (!gw.capabilities.contains(bit)) return false;
    final frame = featureOf(bit)?.frame;
    if (frame == null) return true;
    return gw.hasFrame(frame);
  }

  /// 支持就构造，否则返回 null（给「一个可选入口/值」用，不抛错）。
  static T? when<T>(GatewayClient gw, String bit, T Function() build) =>
      enabled(gw, bit) ? build() : null;

  /// 动作级门控：不支持时抛 `NOT_SUPPORTED`，文案带功能中文名。
  ///
  /// 正常 UI 入口应在渲染前用 [enabled] 隐藏，不要靠这条兜底；这里只挡
  /// 深链、本地命令、推送回调这类无法提前隐藏的调用。
  static Future<T> require<T>(
    GatewayClient gw,
    String bit,
    String feature,
    Future<T> Function() run,
  ) async {
    if (!enabled(gw, bit)) {
      throw RequestException(
        'NOT_SUPPORTED',
        L10n.tr('bridge-core.s67', {'feature': feature}),
      );
    }
    return run();
  }

  /// 本机缺哪些 §2 能力位（按 [kCapabilityFeatures] 顺序），供诊断/About 行 join。
  ///
  /// 与 [enabled] 同判据：位缺失或对应帧未声明都算「缺」。
  static List<String> missing(GatewayClient gw) => <String>[
    for (final feature in kCapabilityFeatures)
      if (!enabled(gw, feature.bit)) feature.bit,
  ];
}
