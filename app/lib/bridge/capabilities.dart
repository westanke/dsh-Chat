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

/// 缺口清单 §2 里那 22 个「帧已在用、只是没按位门控」的能力位。
///
/// 用途：自检/测试用 —— 这 22 位与客户端实发帧一一对应，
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
];
