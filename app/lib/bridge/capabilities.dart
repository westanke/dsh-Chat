/// 桥能力位登记表（`BRIDGE_CAPABILITIES` 的客户端侧镜像）。
///
/// 事实来源：dsh-remote-bridge `src/host/capabilities.ts`（2026-12-03，54 位）。
/// 协议要求**用能力位探测特性、不硬比版本**：位名 `<能力>-v<主版本>`，只增不撤。
///
/// 本表把「客户端用到的能力位」集中登记，避免同一个位名散落在各处写错字。
/// 缺口清单见 bridge 仓 `docs/project/CLIENT-GAP-INVENTORY.md` §2：
/// 那 22 个位是「帧客户端早就在发，只是没按位门控」——本表补齐门控后，
/// 老桥（没有这些位）上对应入口自动隐藏。
library;

/// 客户端用到的能力位常量。
///
/// 命名口径：与桥侧位名**逐字一致**（大小写与连字符都不能差），
/// 因为 [CapabilityBits.has] 是字符串精确匹配。
class DsCapabilities {
  const DsCapabilities._();

  // ── 会话面 ──
  static const String sessionList = 'session-list-v1';
  static const String sessionRename = 'session-rename-v1';
  static const String sessionFork = 'session-fork-v1';
  static const String sessionArchive = 'session-archive-v1';
  static const String sessionArchiveList = 'session-archive-list-v1';
  static const String sessionPin = 'session-pin-v1';
  static const String sessionConfig = 'session-config-v1';
  static const String sessionSnapshot = 'session-snapshot-v1';
  static const String turnCancel = 'turn-cancel-v1';
  static const String turnFailure = 'turn-failure-v1';
  static const String turnOutline = 'turn-outline-v1';
  static const String history = 'history-v1';
  static const String historyByteBudget = 'history-byte-budget-v1';
  static const String historyCompact = 'history-compact-v1';
  static const String sessionRead = 'session-read-v1';

  // ── 工作区 ──
  static const String workspaceList = 'workspace-list-v1';
  static const String workspaceManage = 'workspace-manage-v1';
  static const String workspaceChanges = 'workspace-changes-v1';
  /// 0.4.0 多目录环境三帧（environment-view/set/check）。
  static const String workspaceEnvironments = 'workspace-environments-v1';

  // ── 模型 / 命令 / 权限 ──
  static const String modelCatalog = 'model-catalog-v1';
  static const String commands = 'commands-v1';
  static const String providerSettings = 'provider-settings-v1';
  static const String agentPresets = 'agent-presets-v1';
  static const String settingsNamespaces = 'settings-namespaces-v1';

  // ── HITL ──
  static const String approvals = 'approvals-v1';
  static const String questions = 'questions-v1';
  static const String interactionReplay = 'interaction-replay-v1';

  // ── 后台任务 ──
  static const String jobList = 'job-list-v1';
  static const String jobOutput = 'job-output-v1';
  static const String jobKill = 'job-kill-v1';

  // ── 文件 / 附件 / 回收站 ──
  static const String fileBrowse = 'file-browse-v1';
  static const String fileWrite = 'file-write-v1';
  static const String fileTrash = 'file-trash-v1';
  static const String attachmentChunkedUpload = 'attachment-chunked-upload-v1';

  // ── 语音 ──
  static const String speechInput = 'speech-input-v1';
  static const String speechTranscription = 'speech-transcription-v1';

  // ── 目标 ──
  static const String mobileGoalRead = 'mobile-goal-read-v1';
  static const String mobileGoalActivation = 'mobile-goal-activation-v1';

  // ── 插件 ──
  static const String pluginInventory = 'plugin-inventory-v1';
  static const String pluginManagement = 'plugin-management-v1';
  static const String pluginUpdates = 'plugin-updates-v1';
  static const String pluginToggle = 'plugin-toggle-v1';

  // ── 设备 ──
  static const String devicePairing = 'device-pairing-v1';
  static const String deviceTools = 'device-tools-v1';

  // ── 定时任务 ──
  static const String scheduleManagementV2 = 'schedule-management-v2';
  static const String chatSchedules = 'chat-schedules-v1';

  // ── 内核调用面 / 传输 ──
  static const String kernelCall = 'kernel-call-v1';
  static const String kernelEndpointCatalog = 'kernel-endpoint-catalog-v1';
  // ── DS Bot ──
  static const String dsBot = 'ds-bot-v1';
  // ── Git（LOCAL-01）──
  static const String git = 'git-v1';
  // ── 补齐矩阵 ②–⑦（LOCAL-02..07）──
  static const String relayRoutes = 'relay-routes-v1';
  static const String relayControl = 'relay-control-v1';
  static const String processDetail = 'process-detail-v1';
  static const String skillsManagement = 'skills-management-v1';
  static const String references = 'references-v1';
  static const String channelsManagement = 'channels-management-v1';
  static const String dsBotWrite = 'ds-bot-write-v1';
  /// 会话级「智能体团队动作」开关（team-mode-set 帧 + 内核 agentTeams/setEnabled）。
  /// 桥在内核没装 dsh-agent-team 时不发此位 → 入口隐藏，与「功能不存在」区分开。
  static const String teamMode = 'team-mode-v1';
  /// 思考与回复翻译（issue #33）。比 [kernelCall] 更严：翻译 bundle 是内核可选
  /// 插件，没装它时 kernelCall 仍为真 —— 翻译入口只认这一位。
  static const String translation = 'translation-v1';
  static const String binaryFraming = 'binary-framing-v1';
  static const String imageBinary = 'image-binary-v1';
  static const String splitChannels = 'split-channels-v1';
  static const String toolResultImages = 'tool-result-images-v1';

  // ── 其它客户端面（已消费，登记在此备查） ──
  static const String mobileTasks = 'mobile-tasks-v1';
  static const String mobileSessionStats = 'mobile-session-stats-v1';
  static const String mobileQueue = 'mobile-queue-v1';
  /// Timeline 只读投影（`timeline` 读帧 + `timeline-updated` 推送帧）。
  /// 宿主没挂实验插件 `@deepseek-ai/dsh-timeline` 时桥不下发此位 →
  /// 入口隐藏、读帧回 null，与「功能不存在」区分开（issue IL00L4）。
  static const String mobileTimeline = 'mobile-timeline-v1';
  static const String subagentHistory = 'subagent-history-v1';
}

/// 能力位集合（客户端视角的只读视图）。
///
/// 桥在 `hello.data.capabilities` 里下发位名全集；这里只做**精确匹配**，
/// 不做版本号比较（位名自带主版本后缀，比版本号更可靠）。
class CapabilityBits {
  const CapabilityBits(this.names);

  final List<String> names;

  /// 这个位在吗？
  bool has(String name) => names.contains(name);

  /// 位在**且**属于该能力的主版本（`x-v1` / `x-v2` 精确命中）。
  ///
  /// `schedule-management-v2` 这类带主版本号的位不能拿 `schedule-management-v1` 顶替，
  /// 所以只做精确匹配。
  bool hasAny(Iterable<String> alternatives) {
    for (final a in alternatives) {
      if (names.contains(a)) return true;
    }
    return false;
  }
}

/// 客户端实发帧覆盖的 29 个能力位（22 个既有门控位 + 补齐矩阵 ①–⑦ 的 7 位）。
///
/// 用途：自检/测试用 —— 这些位与客户端实发帧一一对应，
/// 门控补齐后老桥上对应入口应当自动隐藏。
const List<String> kFrameAlreadyUsedCapabilities = [
  DsCapabilities.sessionList,
  DsCapabilities.sessionRename,
  DsCapabilities.sessionFork,
  DsCapabilities.sessionArchive,
  DsCapabilities.sessionArchiveList,
  DsCapabilities.turnCancel,
  DsCapabilities.commands,
  DsCapabilities.workspaceList,
  DsCapabilities.modelCatalog,
  DsCapabilities.approvals,
  DsCapabilities.questions,
  DsCapabilities.jobList,
  DsCapabilities.jobOutput,
  DsCapabilities.jobKill,
  DsCapabilities.attachmentChunkedUpload,
  DsCapabilities.speechTranscription,
  DsCapabilities.kernelEndpointCatalog,
  DsCapabilities.mobileGoalRead,
  DsCapabilities.history,
  DsCapabilities.devicePairing,
  DsCapabilities.interactionReplay,
  DsCapabilities.turnFailure,
  DsCapabilities.git,
  DsCapabilities.relayRoutes,
  DsCapabilities.relayControl,
  DsCapabilities.processDetail,
  DsCapabilities.skillsManagement,
  DsCapabilities.references,
  DsCapabilities.channelsManagement,
];

/// 设置页「能力位」展示元数据：客户端登记的**全部**能力位，一行一条。
///
/// [labelKey] 是 L10n key：已登记的 22 位复用 `bridge-core.s134..s177` 的功能名，
/// 其余 38 位用 `capability.*` 新 key，避免同一个位两处中文名漂移。
/// [essential] 为必要功能（会话列表 / 历史 / 会话读取 / 设备配对）：
/// 只展示、不可关闭，否则客户端核心链路不可用。
class CapabilityMeta {
  const CapabilityMeta(
    this.bit,
    this.labelKey,
    this.group,
    this.descKey, {
    this.essential = false,
  });

  final String bit;
  final String labelKey;

  /// 功能类型标识（session / workspace / model / …），UI 用它分组显示小标题。
  final String group;

  /// 「干啥的」说明的 L10n key（一条句话说明这个位控制什么）。
  final String descKey;
  final bool essential;
}

/// 能力位分组顺序（设置页按此顺序渲染小标题，不全量展示时也不会漏组）。
const List<String> kCapabilityGroups = <String>[
  'session',
  'workspace',
  'model',
  'hitl',
  'jobs',
  'files',
  'speech',
  'goal',
  'plugins',
  'device',
  'schedule',
  'kernel',
  'dsbot',
  'other',
];

/// 全量能力位（顺序与 [DsCapabilities] 声明顺序一致，共 60 位）。
///
/// 新增位时先改本文件常量，再往这里加一条；设置页会自动多一行，
/// 服务端没下发该位时只展示、不给开关。
final List<CapabilityMeta> kCapabilityMetas = <CapabilityMeta>[
  CapabilityMeta(DsCapabilities.sessionList, 'bridge-core.s134', 'session', 'bridge-core.s135', essential: true),
  CapabilityMeta(DsCapabilities.sessionRename, 'bridge-core.s136', 'session', 'bridge-core.s137'),
  CapabilityMeta(DsCapabilities.sessionFork, 'bridge-core.s138', 'session', 'bridge-core.s139'),
  CapabilityMeta(DsCapabilities.sessionArchive, 'bridge-core.s140', 'session', 'bridge-core.s141'),
  CapabilityMeta(DsCapabilities.sessionArchiveList, 'bridge-core.s142', 'session', 'bridge-core.s143'),
  CapabilityMeta(DsCapabilities.sessionPin, 'capability.sessionPin', 'session', 'capability.desc.sessionPin'),
  CapabilityMeta(DsCapabilities.sessionConfig, 'capability.sessionConfig', 'session', 'capability.desc.sessionConfig'),
  CapabilityMeta(DsCapabilities.sessionSnapshot, 'capability.sessionSnapshot', 'session', 'capability.desc.sessionSnapshot'),
  CapabilityMeta(DsCapabilities.turnCancel, 'bridge-core.s144', 'session', 'bridge-core.s145'),
  CapabilityMeta(DsCapabilities.turnFailure, 'bridge-core.s176', 'session', 'bridge-core.s177'),
  CapabilityMeta(DsCapabilities.turnOutline, 'capability.turnOutline', 'session', 'capability.desc.turnOutline'),
  CapabilityMeta(DsCapabilities.history, 'bridge-core.s170', 'session', 'bridge-core.s171', essential: true),
  CapabilityMeta(DsCapabilities.historyByteBudget, 'capability.historyByteBudget', 'session', 'capability.desc.historyByteBudget'),
  CapabilityMeta(DsCapabilities.historyCompact, 'capability.historyCompact', 'session', 'capability.desc.historyCompact'),
  CapabilityMeta(DsCapabilities.sessionRead, 'capability.sessionRead', 'session', 'capability.desc.sessionRead', essential: true),
  CapabilityMeta(DsCapabilities.workspaceList, 'bridge-core.s148', 'workspace', 'bridge-core.s149'),
  CapabilityMeta(DsCapabilities.workspaceManage, 'capability.workspaceManage', 'workspace', 'capability.desc.workspaceManage'),
  CapabilityMeta(DsCapabilities.workspaceChanges, 'capability.workspaceChanges', 'workspace', 'capability.desc.workspaceChanges'),
  CapabilityMeta(DsCapabilities.workspaceEnvironments, 'capability.workspaceEnvironments', 'workspace', 'capability.desc.workspaceEnvironments'),
  CapabilityMeta(DsCapabilities.modelCatalog, 'bridge-core.s150', 'model', 'bridge-core.s151'),
  CapabilityMeta(DsCapabilities.commands, 'bridge-core.s146', 'model', 'bridge-core.s147'),
  CapabilityMeta(DsCapabilities.providerSettings, 'capability.providerSettings', 'model', 'capability.desc.providerSettings'),
  CapabilityMeta(DsCapabilities.agentPresets, 'capability.agentPresets', 'model', 'capability.desc.agentPresets'),
  CapabilityMeta(DsCapabilities.settingsNamespaces, 'capability.settingsNamespaces', 'model', 'capability.desc.settingsNamespaces'),
  CapabilityMeta(DsCapabilities.approvals, 'bridge-core.s152', 'hitl', 'bridge-core.s153'),
  CapabilityMeta(DsCapabilities.questions, 'bridge-core.s154', 'hitl', 'bridge-core.s155'),
  CapabilityMeta(DsCapabilities.interactionReplay, 'bridge-core.s174', 'hitl', 'bridge-core.s175'),
  CapabilityMeta(DsCapabilities.jobList, 'bridge-core.s156', 'jobs', 'bridge-core.s157'),
  CapabilityMeta(DsCapabilities.jobOutput, 'bridge-core.s158', 'jobs', 'bridge-core.s159'),
  CapabilityMeta(DsCapabilities.jobKill, 'bridge-core.s160', 'jobs', 'bridge-core.s161'),
  CapabilityMeta(DsCapabilities.fileBrowse, 'capability.fileBrowse', 'files', 'capability.desc.fileBrowse'),
  CapabilityMeta(DsCapabilities.fileWrite, 'capability.fileWrite', 'files', 'capability.desc.fileWrite'),
  CapabilityMeta(DsCapabilities.fileTrash, 'capability.fileTrash', 'files', 'capability.desc.fileTrash'),
  CapabilityMeta(DsCapabilities.attachmentChunkedUpload, 'bridge-core.s162', 'files', 'bridge-core.s163'),
  CapabilityMeta(DsCapabilities.speechInput, 'capability.speechInput', 'speech', 'capability.desc.speechInput'),
  CapabilityMeta(DsCapabilities.speechTranscription, 'bridge-core.s164', 'speech', 'bridge-core.s165'),
  CapabilityMeta(DsCapabilities.mobileGoalRead, 'bridge-core.s168', 'goal', 'bridge-core.s169'),
  CapabilityMeta(DsCapabilities.mobileGoalActivation, 'capability.mobileGoalActivation', 'goal', 'capability.desc.mobileGoalActivation'),
  CapabilityMeta(DsCapabilities.pluginInventory, 'capability.pluginInventory', 'plugins', 'capability.desc.pluginInventory'),
  CapabilityMeta(DsCapabilities.pluginManagement, 'capability.pluginManagement', 'plugins', 'capability.desc.pluginManagement'),
  CapabilityMeta(DsCapabilities.pluginUpdates, 'capability.pluginUpdates', 'plugins', 'capability.desc.pluginUpdates'),
  CapabilityMeta(DsCapabilities.pluginToggle, 'capability.pluginToggle', 'plugins', 'capability.desc.pluginToggle'),
  CapabilityMeta(DsCapabilities.devicePairing, 'bridge-core.s172', 'device', 'bridge-core.s173', essential: true),
  CapabilityMeta(DsCapabilities.deviceTools, 'capability.deviceTools', 'device', 'capability.desc.deviceTools'),
  CapabilityMeta(DsCapabilities.scheduleManagementV2, 'capability.scheduleManagementV2', 'schedule', 'capability.desc.scheduleManagementV2'),
  CapabilityMeta(DsCapabilities.chatSchedules, 'capability.chatSchedules', 'schedule', 'capability.desc.chatSchedules'),
  CapabilityMeta(DsCapabilities.kernelCall, 'capability.kernelCall', 'kernel', 'capability.desc.kernelCall'),
  CapabilityMeta(DsCapabilities.kernelEndpointCatalog, 'bridge-core.s166', 'kernel', 'bridge-core.s167'),
  CapabilityMeta(DsCapabilities.dsBot, 'capability.dsBot', 'dsbot', 'capability.desc.dsBot'),
  CapabilityMeta(DsCapabilities.dsBotWrite, 'capability.dsBotWrite', 'dsbot', 'capability.desc.dsBotWrite'),
  CapabilityMeta(DsCapabilities.teamMode, 'capability.teamMode', 'dsbot', 'capability.desc.teamMode'),
  CapabilityMeta(DsCapabilities.translation, 'capability.translation', 'other', 'capability.desc.translation'),
  CapabilityMeta(DsCapabilities.binaryFraming, 'capability.binaryFraming', 'kernel', 'capability.desc.binaryFraming'),
  CapabilityMeta(DsCapabilities.imageBinary, 'capability.imageBinary', 'kernel', 'capability.desc.imageBinary'),
  CapabilityMeta(DsCapabilities.splitChannels, 'capability.splitChannels', 'kernel', 'capability.desc.splitChannels'),
  CapabilityMeta(DsCapabilities.toolResultImages, 'capability.toolResultImages', 'kernel', 'capability.desc.toolResultImages'),
  CapabilityMeta(DsCapabilities.mobileTasks, 'capability.mobileTasks', 'other', 'capability.desc.mobileTasks'),
  CapabilityMeta(DsCapabilities.mobileSessionStats, 'capability.mobileSessionStats', 'other', 'capability.desc.mobileSessionStats'),
  CapabilityMeta(DsCapabilities.mobileQueue, 'capability.mobileQueue', 'other', 'capability.desc.mobileQueue'),
  CapabilityMeta(DsCapabilities.mobileTimeline, 'capability.mobileTimeline', 'other', 'capability.desc.mobileTimeline'),
  CapabilityMeta(DsCapabilities.subagentHistory, 'capability.subagentHistory', 'other', 'capability.desc.subagentHistory'),
  CapabilityMeta(DsCapabilities.git, 'capability.git', 'files', 'capability.desc.git'),
  CapabilityMeta(DsCapabilities.relayRoutes, 'capability.relayRoutes', 'device', 'capability.desc.relayRoutes'),
  CapabilityMeta(DsCapabilities.relayControl, 'capability.relayControl', 'device', 'capability.desc.relayControl'),
  CapabilityMeta(DsCapabilities.processDetail, 'capability.processDetail', 'other', 'capability.desc.processDetail'),
  CapabilityMeta(DsCapabilities.skillsManagement, 'capability.skillsManagement', 'model', 'capability.desc.skillsManagement'),
  CapabilityMeta(DsCapabilities.references, 'capability.references', 'files', 'capability.desc.references'),
  CapabilityMeta(DsCapabilities.channelsManagement, 'capability.channelsManagement', 'other', 'capability.desc.channelsManagement'),
];
