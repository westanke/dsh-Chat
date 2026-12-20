/// dsh-remote-bridge 移动网关 WS 客户端（ws://HOST:3090/ws/mobile）。
/// 协议事实来源：dsh-remote-bridge docs/api/asyncapi.yaml + docs/project/API.md
/// 「移动端网关 WebSocket」一节；参考实现 kotlin-sdk MobileGatewayClient.kt。
/// 常量锚点（宪法 §5：只在此处定义）：
///   - 子协议 `dsh-mobile-v1` 必须**在清单里**（issue #26 阶段 2 起位置无关；
///     服务端挑第一个认识的，协商结果永远是 dsh-mobile-v1）
///   - 子协议 `dshrb-v1` 可选：声明了才启用 kernel-call 通用调用面四帧
///   - hello.protocol == 3
///   - close 4001 = 鉴权失败/设备吊销（重连无意义）
///   - 重连退避 1,2,4,8,16s 封顶 30s
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpClient;
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'dlog.dart';
import '../design/l10n.dart';

import 'package:web_socket_channel/status.dart' as ws_status;
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'binary_frames.dart';
import 'capabilities.dart';
import 'client_brief.dart';
import 'delta_dedup.dart';
import 'device.dart';
import 'endpoint_select.dart';
import 'gateway_events.dart';
import 'cot_translation.dart';
import 'gateway_kernel.dart';
import 'gateway_liveness.dart';
import 'files_transfer.dart' show fileFrameRouterFor;
import 'gateway_pending.dart';
import 'mobile_frames.dart';
import 'models.dart';
import 'mobile_channel.dart';
import 'questions.dart';
import 'queue.dart';
import 'session_read.dart';
export 'gateway_api.dart';
export 'gateway_events.dart';
export 'gateway_http.dart';
export 'cot_translation.dart';
export 'plugin_market.dart';
export 'gateway_kernel.dart';
export 'gateway_pending.dart';
export 'gateway_rest.dart';
export 'history_questions.dart';
export 'questions.dart';

/// 网关推送事件与异常类型在 gateway_events.dart（宪法 §7 拆分）。

/// 订阅/退订要发的帧（纯函数，便于单测）。
///
/// 桥的语义：`subscribe` **合并**进入白名单（可订多个会话），`unsubscribe`
/// 清空白名单回到「接收所有已授权会话」。单连接的 dsh-Chat 一次只跟一个会话，
/// 所以换会话时要先退订再订阅——否则连接待过的每个会话都永久留在白名单里，
/// 事件量与授权判定白付（以前 `subscribe(null)` 直接 return，一次都没退订过）。
List<Map<String, Object?>> subscriptionFrames(String? current, String? next) {
  if (next == null || next.isEmpty) {
    return current == null
        ? const []
        : const [
            {'type': 'unsubscribe'},
          ];
  }
  if (current == next) return const [];
  return [
    if (current != null) {'type': 'unsubscribe'},
    {'type': 'subscribe', 'sessionId': next},
  ];
}

/// 服务端在握手阶段关连接时，把这个关闭码翻成用户能照着做的一句话。
///
/// 桥的判据（`src/host/ws-handler.ts`）：4001 + `TOKEN_INVALID` / `AUTH_FAILED` /
/// `Device revoked` / `AUTH_REQUIRED` / `PAIRING_FAILED`。不翻的话，`connect()` 只会
/// 等到 helloTimeout 报「连接或握手超时」——现场分不清是网络不通还是令牌失效。
String gatewayDownMessage(int? code, String? reason) {
  if (code == 4001) {
    return switch (reason) {
      'Device revoked' => L10n.tr('bridge-net.s4'),
      'TOKEN_INVALID' || 'AUTH_FAILED' => L10n.tr('bridge-net.s5'),
      'AUTH_REQUIRED' => L10n.tr('bridge-net.s6'),
      'DEVICE_ID_REQUIRED' => L10n.tr('bridge-net.s7'),
      'PAIRING_FAILED' => L10n.tr('bridge-net.s8'),
      _ => L10n.tr('bridge-net.s9', {
        'reason': reason ?? L10n.tr('bridge-net.s9unknown'),
      }),
    };
  }
  if (code == 429) return L10n.tr('bridge-net.s10');
  return code == null
      ? L10n.tr('bridge-net.s11a')
      : L10n.tr('bridge-net.s11', {'code': code});
}

/// 老桥（2026-11-23 之前）hello 不带 maxFrameBytes 时的回退值：
/// bridge docs/project/API.md「maxFrameBytes ... 老桥不发，客户端回退 1 MiB」。
/// 新桥一律以 hello 实际值为准，禁止再用这个常量硬判。
const int defaultMaxFrameBytes = 1024 * 1024;

/// 解析 hello.data.maxFrameBytes（正整数才认；其它形状回 null 走回退值）。
int? parseMaxFrameBytes(Object? raw) => raw is int && raw > 0 ? raw : null;

/// 解析 hello.data.frames（本桥支持的客户端帧 type 全集；老桥无此字段 → 空表）。
///
/// 空表 = **不知道**，调用方必须按「帧不可用」处理（回退 REST/旧行为），
/// 不能把「没这个字段」当成「支持所有帧」。
List<String> parseHelloFrames(Object? raw) {
  if (raw is! List) return const [];
  return [
    for (final f in raw)
      if (f is String && f.isNotEmpty) f,
  ];
}

class GatewayClient {
  GatewayClient({
    required this.baseUrl,
    Duration? connectTimeout,
    Duration? helloTimeout,
    this.channel = MobileChannel.legacy,
  }) : connectTimeout = connectTimeout ?? const Duration(seconds: 10),
       helloTimeout = helloTimeout ?? const Duration(seconds: 8);

  /// WebSocket 建连（TCP+TLS+upgrade）等待上限。隧道端点的 RTT 比局域网高一个量级，
  /// 用同一个 10s 会把「慢」误判成「不通」（IKX5KQ 现场：288ms RTT + 冷启动）。

  /// 如 http://192.168.1.10:3090（不带路径）。重连换候选地址时会变
  /// （IKX5KQ：LAN 断了自动落到隧道，不让用户重贴配置）。
  String baseUrl;

  /// 建连与 hello 的等待上限，见构造参数说明。
  final Duration connectTimeout;
  final Duration helloTimeout;

  /// 本连接声明的信道（桥 `X-DSH-Channel` 头）。
  ///
  /// 默认 [MobileChannel.legacy]：**不带**该头，桥按老行为收全部帧。
  /// 老桥不认这个头时，带了也可能被拒 —— 所以只有显式切到 control /
  /// conversation 才发。分信道是「一条连接承载全部推送」的解药，但切换后
  /// 会话流与控制面分开，调用方要自己开两条连接。
  final MobileChannel channel;

  /// 按序尝试的候选地址（DSH1 endpoints 全量；老单地址码为空表）。
  /// 当前订阅的会话（null = 未订阅/已退订）。重连后白名单在服务端被重置，
  /// 靠这个字段在 hello 里补订阅。
  String? _subscribedSessionId;

  List<String> _endpointCandidates = const [];

  List<String> get endpointCandidates => _endpointCandidates;

  /// 最近一次握手成功的地址（写回 DshHost.preferredEndpoint）。
  String? connectedEndpoint;

  /// 设置候选表：baseUrl 不在表里时以表首为准（导入新码覆盖旧地址）。
  void setEndpointCandidates(Iterable<String> urls) {
    final list = normalizeEndpoints(urls);
    if (list.isEmpty) return;
    _endpointCandidates = list;
    if (!list.contains(baseUrl)) baseUrl = list.first;
  }

  /// 当前地址连不上时换下一条；只有一条候选时返回 false（老行为不变）。
  bool rotateEndpoint() {
    if (_endpointCandidates.length < 2) return false;
    final i = _endpointCandidates.indexOf(baseUrl);
    final next = _endpointCandidates[(i + 1) % _endpointCandidates.length];
    if (next == baseUrl) return false;
    baseUrl = next;
    DshLog.w('gw endpoint rotate → $next');
    return true;
  }

  /// 重连前重新探活并择优（用户 2026-11-23 口径：任何场景要重连都先按
  /// 「局域网 → 虚拟网 → 隧道」探活，同档取最快，再连过去）。
  ///
  /// 与 [rotateEndpoint] 的区别：换址不是「轮流试」，而是按档位+延迟重挑一次；
  /// 挑不到可达地址时返回 false，交回退避循环继续重试。
  Future<bool> reprobeEndpoints() async {
    final candidates = _endpointCandidates;
    if (candidates.length < 2) return false;
    final selection = await selectEndpoint(
      candidates,
      preferred: connectedEndpoint ?? baseUrl,
    );
    final chosen = selection.chosen;
    DshLog.w('gw endpoint reprobe ${selection.note}');
    if (chosen == null) return false;
    if (chosen == baseUrl) return false;
    baseUrl = chosen;
    return true;
  }

  WebSocketChannel? _ws;

  /// 建连用的 HttpClient：探活同款「IPv4 优先」客户端（审核端无 IPv6 时
  /// 隧道域名会解析到 AAAA 挂起，见 endpoint_select.dart 的 buildIpv4PreferredClient）。
  HttpClient? _http;
  GatewayState _state = GatewayState.idle;
  int _deltaCount = 0;

  /// 文本增量双路仲裁（桥 2026-12-03 起对 text 增量同时发二进制块 + JSON 事件）。
  final DeltaSourceArbiter _deltaArbiter = DeltaSourceArbiter();

  /// 被丢弃的复本 JSON 文本增量条数（诊断用）。
  int _deltaDupJson = 0;
  String? token;
  String deviceId = '';
  String deviceName = '';

  /// hello.data.device（配对后的设备档案：name/id/platform/model）。
  Map<String, dynamic>? device;

  /// hello.data.capabilities（`<能力>-v<主版本>`，只增不撤）。协议要求**用能力位
  /// 探测特性、不硬比版本**；位名权威来源 bridge `src/host/capabilities.ts`。
  List<String> capabilities = const [];

  /// hello.data.frames：本桥**实际支持**的客户端帧 type 全集。
  ///
  /// 老桥不认这个字段 → 空表。判「这条帧能不能发」用它，不要拿 REST 能力位
  /// 推断帧面（能力位与传输解耦，同一个能力可能只有 REST 侧登记过）。
  ///
  /// 字段名带 supported 前缀：测试里的假网关普遍有名为 `frames` 的收帧记录表，
  /// 直接叫 frames 会撞名。
  List<String> supportedFrames = const [];

  /// hello.data.port：LAN 直连与隧道数据端口不同，诊断页用它说清接入通道。
  int? listenerPort;

  /// hello.data.maxFrameBytes：本连接**入站单帧上限**（UTF-8 字节）。桥从
  /// 2.17.3 起下发（ws-handler.ts:735），老桥缺席时按 [defaultMaxFrameBytes]
  /// 回退。发送前据此预检，超限直接给「走附件」提示而不是等 close 1009。
  int? maxFrameBytes;

  /// 本次连接实际生效的单帧上限（字节）。
  int get frameLimitBytes => maxFrameBytes ?? defaultMaxFrameBytes;

  /// 最近一次发送是否因超限被本地拦下（[requestWithTimeout] 用来区分
  /// 「没连接」与「帧太大」，两者都不该报 NOT_CONNECTED）。
  bool _lastSendTooLarge = false;

  int _requestSeq = 0;

  /// 二进制帧序号（桥 `binary-framing.ts`：每连接单调递增，从 1 开始）。
  int _binarySeq = 0;
  final PendingRegistry _pending = PendingRegistry();
  final KernelCallRegistry _kernelCalls = KernelCallRegistry();

  /// 握手后桥推来的内核端点目录（`kernel-endpoints` 帧，白名单 ∩ 运行中内核）。
  /// 没协商 `dshrb-v1`、或桥的内核服务缺席时恒为空 —— 空表就是「这能力不可用」。
  ///
  /// **目录是异步到的**：`hello` 之后桥才推这一帧，重连时 `hello` 还会先把目录
  /// 清空。所以界面不能只在自身重建时读一次快照 —— 那会让「能力刚可用」和
  /// 「能力不可用」长得一模一样（真机踩过：抽屉里输完字，这一节整节不出现）。
  /// 要听变化就用 [kernelCatalogListenable]。
  final ValueNotifier<List<KernelEndpoint>> _catalog =
      ValueNotifier<List<KernelEndpoint>>(const []);

  /// 目录的当前快照。
  List<KernelEndpoint> get kernelCatalog => _catalog.value;

  /// 目录变化通知：能力位和端点表都可能晚于首屏到达。
  ValueListenable<List<KernelEndpoint>> get kernelCatalogListenable => _catalog;

  /// 测试用：不真的连桥，直接把目录塞进去，验证「能力晚到」这条时序。
  @visibleForTesting
  void debugSetKernelCatalog(List<KernelEndpoint> endpoints) =>
      _catalog.value = endpoints;

  /// 测试用：喂一帧进来 —— 与真从 WS 收到的路径完全一致（同样的 `_onFrame`）。
  ///
  /// 用来钉「帧到了却没结算在途请求」这类协议时序回归：真机日志里能同时看到
  /// `gw <- kind=…` 与 30 秒后的「请求 … 超时」，但单测里没有真桥。
  @visibleForTesting
  void debugIngestFrame(Map<String, dynamic> frame) =>
      _onFrame(jsonEncode(frame));

  /// 测试用：登记一条在途请求（不发送，只为等 [debugIngestFrame] 结算它）。
  @visibleForTesting
  (String, Completer<Map<String, dynamic>>) debugExpect(String type) {
    final requestId = 'debug-${++_requestSeq}';
    final completer = Completer<Map<String, dynamic>>();
    _pending.add(requestId, type, completer);
    return (requestId, completer);
  }

  /// 思考与回复翻译（`cotTranslation/*`，走上面的通用调用面）。懒建：没人用翻译
  /// 就不占内存，也免得在构造期碰 [kernelCall] 的初始化顺序。
  CotTranslator? _translator;

  /// 这台连接的翻译器。每次调用都确认它绑的还是当前网关。
  CotTranslator get translator => _translator ??= CotTranslator(this);

  final Liveness _live = Liveness();
  Timer? _heartbeat;
  StreamSubscription<dynamic>? _sub;
  int _backoffIndex = 0;
  bool _disposed = false;
  bool _authDead = false;

  /// 同一次掉线只收口一次。`_sendRaw`/心跳/onDone 三处都会调 `_onDown`，
  /// 而 failAll 会同步触发调用方的失败处理（常立刻重发请求 → 又 `_onDown`），
  /// 无闸门时打成无限微任务循环：真机上 UI 线程 100%+、5s 无响应（ANR）。
  bool _downHandled = false;

  final _stateCtrl = StreamController<GatewayState>.broadcast();
  final _eventCtrl = StreamController<GatewayEvent>.broadcast();

  /// 后台任务推送走旁路流（[JobPush]）：不进 [events] 的穷尽分派。
  final _jobCtrl = StreamController<JobPush>.broadcast();

  /// 语音推送（`speech-state` / `speech-preparing` / `speech-transcript`）
  /// 走旁路流：原始帧交给 [SpeechController]，不进 [events]。
  final _speechCtrl = StreamController<Map<String, dynamic>>.broadcast();

  /// 会话已读推送（能力位 `session-read-v1`）走旁路流：三条
  /// `session-read` / `session-read-marked` / `session-read-end` 帧不进
  /// [events] 的穷尽分派，由 [ChatState] 订阅做未读集合替换。
  final _sessionReadCtrl = StreamController<SessionReadFrame>.broadcast();

  /// 本连接是否已发过 `session-read-subscribe`（断线清掉，重连重订）。
  bool _sessionReadSubscribed = false;

  /// DS Bot 推送流（`ds-bot-feed` / `ds-bot-feed-end`，能力位 `ds-bot-v1`）。
  final _dsBotCtrl = StreamController<Map<String, dynamic>>.broadcast();
  bool _dsBotSubscribed = false;

  /// 二进制帧（桥 src/host/binary-framing.ts）：上传/下载/图片块走旁路流，
  /// 消息增量块（kind=3）就地翻译成 [DeltaEvent] 进 [events]。
  final _binaryCtrl = StreamController<BinaryChunk>.broadcast();

  /// 全部服务端帧的原始广播（见 [frames] getter）。
  final _frameCtrl = StreamController<Map<String, dynamic>>.broadcast();

  Stream<GatewayState> get state => _stateCtrl.stream;
  Stream<GatewayEvent> get events => _eventCtrl.stream;

  /// 后台任务推送（`chat.job.updated` / `chat.job.finished`）。
  Stream<JobPush> get jobPushes => _jobCtrl.stream;

  /// 语音推送原始帧（kind + data），供 `SpeechController.attachPushStream`。
  Stream<Map<String, dynamic>> get speechPushes => _speechCtrl.stream;

  /// 会话已读/未读帧（能力位 `session-read-v1`）。
  Stream<SessionReadFrame> get sessionReadFrames => _sessionReadCtrl.stream;

  /// 本连接是否已订阅会话阅读记录。
  bool get sessionReadSubscribed => _sessionReadSubscribed;

  /// DS Bot 推送帧（feed / feed-end），不进 [events]。
  Stream<Map<String, dynamic>> get dsBotFrames => _dsBotCtrl.stream;

  /// 本连接是否已发过 `ds-bot-feed-subscribe`。
  bool get dsBotSubscribed => _dsBotSubscribed;

  /// 二进制块（上传/下载/图片），供传输层按 [BinaryChunk.id] 归集。
  Stream<BinaryChunk> get binaryChunks => _binaryCtrl.stream;
  GatewayState get currentState => _state;

  String get _wsUrl {
    final base = baseUrl
        .replaceFirst(RegExp(r'^http'), 'ws')
        .replaceAll(RegExp(r'/+$'), '');
    return '$base/ws/mobile';
  }

  /// 首次配对：子协议 dsh-pair.<code> + X-DSH-Device-ID。
  /// 成功后服务端推 paired{token, device}，随后 hello —— 连接即可用。
  Future<void> pair({
    required String code,
    required String newDeviceId,
    required String name,
  }) async {
    deviceId = newDeviceId;
    deviceName = name;
    await _connect(
      protocols: _subprotocols('dsh-pair.$code'),
      headers: {
        'Accept-Language': L10n.acceptLanguage,
        ...await ClientBrief.headers(),
        'X-DSH-Device-ID': deviceId,
        'X-DSH-Device-Name': base64Encode(utf8.encode(deviceName)),
        ...channel.headers,
      },
    );
  }

  /// 用已保存的 token 连接（子协议 dsh-auth，token 放子协议第二位）。
  ///
  /// **同时走 Bearer 头**：实测 DevBridge 网关转发 WS Upgrade 时只保留
  /// `Sec-WebSocket-Protocol` 的第一个值，后面的 `dsh-auth.<token>` 会被丢掉，
  /// 桥收不到凭据就回 4001 AUTH_REQUIRED（手机显示「这条记录没有令牌」）。
  /// Authorization 头实测原样透传，桥的 `handleTokenConnection` 也认它 ——
  /// 两条路都带，直连与隧道都能连。
  Future<void> connect() async {
    final t = token;
    if (t == null || t.isEmpty) {
      throw RequestException('NO_TOKEN', L10n.tr('bridge-net.s12'));
    }
    final name = DshDevice.deviceName.trim();
    await _connect(
      protocols: _subprotocols('dsh-auth.$t'),
      headers: <String, String>{
        'Accept-Language': L10n.acceptLanguage,
        ...await ClientBrief.headers(),
        'Authorization': 'Bearer $t',
        if (name.isNotEmpty)
          'X-DSH-Device-Name': base64Encode(utf8.encode(DshDevice.displayName)),
        ...channel.headers,
      },
    );
  }

  /// 子协议清单：`dsh-mobile-v1` 必须在内（位置无关），`dshrb-v1` 是**可选增量**。
  ///
  /// 声明 `dshrb-v1` 只影响本连接能不能收发通用内核调用面那四帧（握手回显仍是
  /// dsh-mobile-v1，桥按**客户端声明的清单**判断，不看协商结果）。老桥不认识它时
  /// 会照常握手、只是永不推 `kernel-endpoints` ⇒ 本仓的目录为空 ⇒ 调用面判为不可用。
  List<String> _subprotocols(String credential) => [
    'dsh-mobile-v1',
    'dshrb-v1',
    credential,
  ];

  Future<void> _connect({
    required List<String> protocols,
    required Map<String, String> headers,
  }) async {
    if (_disposed) return;
    _setState(GatewayState.connecting);
    DshLog.w('gw connect → $_wsUrl');
    _downHandled = false; // 新连接：掉线闸门复位
    _helloCompleter = null; // 每次连接都要等新的 hello，别复用已完成的旧 future
    try {
      // 每次建连单独一个「IPv4 优先」客户端（隧道域名 A/AAAA 双栈，审核端
      // 无 IPv6 时默认解析优先 AAAA 会挂起）；TLS 仍按域名做 SNI/证书校验。
      _http?.close(force: true);
      final http = buildIpv4PreferredClient(connectTimeout: connectTimeout);
      _http = http;
      final ws = IOWebSocketChannel.connect(
        Uri.parse(_wsUrl),
        protocols: protocols,
        headers: headers,
        customClient: http,
      );
      _ws = ws;
      await ws.ready.timeout(connectTimeout);
      _sub = ws.stream.listen(
        _onFrame,
        // close code 只能从 channel 取（onDone/onError 回调不带参数），
        // 且必须在 teardown 之前读，晚一步就是 null。
        onDone: () => _onDown(ws.closeCode, ws.closeReason),
        onError: (Object e) => _onDown(ws.closeCode, ws.closeReason),
      );
      _startHeartbeat();
      // hello 会异步到达；等它确认协议版本。
      await _helloFuture.timeout(helloTimeout);
    } on TimeoutException {
      await _teardown();
      throw RequestException('TIMEOUT', L10n.tr('bridge-net.s13'));
    } catch (e) {
      await _teardown();
      // 已经是我们自己映射好的原因（掉线/鉴权）就原样抛：再包一层 CONNECT_FAIL
      // 会把「令牌失效」说成「连接失败」，用户不知道该重新配对。
      if (e is RequestException) rethrow;
      // WebSocketChannelException: connection rejected —— 401/403/429 都在这里
      throw RequestException('CONNECT_FAIL', e.toString());
    }
  }

  Completer<void>? _helloCompleter;

  Future<void> get _helloFuture {
    _helloCompleter ??= Completer<void>();
    return _helloCompleter!.future;
  }

  void _setState(GatewayState s) {
    debugPrint('[dsh-gw] state $s');
    DshLog.w('gw state=$s');
    _state = s;
    if (!_stateCtrl.isClosed) _stateCtrl.add(s);
  }

  void _onFrame(dynamic raw) {
    _live.seenAt(DateTime.now()); // 收到帧就算活着（坏帧也算）
    // 二进制帧（桥 src/host/binary-framing.ts）：载荷走二进制通道，文本帧
    // 是 JSON 字符串。IOWebSocketChannel 把二进制帧解成 Uint8List。
    if (raw is! String) {
      _onBinaryFrame(raw);
      return;
    }
    Map<String, dynamic> frame;
    try {
      frame = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return; // 坏 JSON，忽略
    }
    final kind = (frame['kind'] ?? '') as String;
    final data = Map<String, dynamic>.from(frame['data'] as Map? ?? const {});
    // 原始帧广播（见 [rawFrames]）：多步传输的确认帧没有 requestId 回显，
    // 由传输层按 kind + transferId 自行归集。放在这里而不是进 switch，
    // 是为了让「已认领」和「未认领」的 kind 都能被外部模块看到。
    if (!_frameCtrl.isClosed) _frameCtrl.add({'kind': kind, 'data': data});
    // requestId 回显在 data 里（ws-protocol.ts:611 withRequestIdEcho 注入 data.requestId），
    // 顶层没有；两处都兜着读。
    final requestId = (frame['requestId'] ?? data['requestId']) as String?;
    // 逐帧日志会写死 UI 线程（真机：流式期间同步写盘 → tap 5s 无响应 → ANR）。
    if (kind != 'pong' && kind != 'event') {
      DshLog.w('gw <- kind=$kind rid=$requestId');
    }
    switch (kind) {
      case 'hello':
        final protocol = (data['protocol'] ?? 0) as int;
        if (protocol != 3) {
          _helloCompleter?.completeError(
            RequestException(
              'PROTOCOL',
              L10n.tr('bridge-net.s14', {'server': protocol}),
            ),
          );
          _helloCompleter = null;
          return;
        }
        if (data['device'] is Map) {
          device = Map<String, dynamic>.from(data['device'] as Map);
        }
        // 能力位与监听端口：每次 hello 现算，重连后可能变化（桥 apply 期
        // 惰性解析 + 每次现算，见 bridge STATUS「hello 能力位每次现算」）。
        final caps = data['capabilities'];
        capabilities = [
          if (caps is List)
            for (final c in caps)
              if (c is String) c,
        ];
        // 客户端帧白名单跟着 hello 走：老桥没有 frames 字段 → 空表（按不可用处理）。
        supportedFrames = parseHelloFrames(data['frames']);
        listenerPort = data['port'] is int ? data['port'] as int : null;
        // 单帧上限跟着 hello 走：重连后桥可能换了配置，不能沿用上一轮的值。
        maxFrameBytes = parseMaxFrameBytes(data['maxFrameBytes']);
        // 目录跟着 hello 作废：重连后桥可能换了内核版本、或这次没协商上
        // dshrb-v1。留着上一轮的目录会让 UI 以为端点还在，点了才报端点不存在。
        _catalog.value = const [];
        // 翻译的主机偏好与译文缓存同理作废：换了主机 / 换了内核版本，
        // 上一轮读到的 provider 与目标语言可能已经不对了。
        _translator?.clearCache();
        DshLog.w(
          'gw hello caps=${capabilities.length} '
          'frames=${supportedFrames.length} port=$listenerPort',
        );
        connectedEndpoint = baseUrl;
        // 重连后服务端订阅白名单已重置：补发一次订阅，否则事件过滤退回
        // 「接收所有已授权会话」（会影响后台会话的通知与流量）。
        final resubscribe = _subscribedSessionId;
        if (resubscribe != null) {
          _sendRaw({'type': 'subscribe', 'sessionId': resubscribe});
        }
        // 会话阅读记录是独立订阅（能力位 session-read-v1）；老桥没有这个位
        // 就不发，未读退回纯本地 Set。桥的订阅幂等，重订阅会 abort 旧流。
        _sessionReadSubscribed = false;
        if (hasCapability(DsCapabilities.sessionRead)) {
          _sendRaw({'type': 'session-read-subscribe'});
          _sessionReadSubscribed = true;
        }
        _dsBotSubscribed = false;
        if (hasCapability(DsCapabilities.dsBot)) {
          _sendRaw({'type': 'ds-bot-feed-subscribe'});
          _dsBotSubscribed = true;
        }
        _backoffIndex = 0;
        _authDead = false;
        // 新连接重新观察增量通道：上一轮见过二进制不代表这一轮也会发。
        _deltaArbiter.reset();
        _setState(GatewayState.ready);
        _helloCompleter?.complete();
        _helloCompleter = null;
      case 'paired':
        token = (data['token'] ?? '') as String;
      case 'pong':
        break;
      case 'ping':
        {
          _sendRaw({'type': 'pong'}); // 服务端应用层 ping
        }
      case 'kernel-endpoints':
        // 只在协商到 dshrb-v1 时才会来（握手后立刻推一帧，先于其它业务帧）。
        // 目录是**唯一**的端点真相来源：不硬编码端点表，只按它判断能调什么。
        final catalog = parseKernelEndpoints(data['endpoints']);
        _catalog.value = catalog;
        logKernelCatalog(catalog);
      case 'kernel-call-result':
        // 按 callId 配对（这一组**不走** requestId 回显）。取消之后结果仍会来，
        // 登记表里取不到就静默丢弃 —— 协议要求客户端自己按 callId 去重。
        _kernelCalls.settle(
          data['callId'] as String?,
          parseKernelCallResult(data),
        );
      case 'speech-state':
      case 'speech-preparing':
      case 'speech-transcript':
        // ws-speech 的三条主动推送；交给语音控制器做跟随/准备/转写结果。
        _speechCtrl.add({'kind': kind, 'data': data});
      case 'approval-resolved':
        // 审批终态广播（桥 src/host/ws-hitl.ts:51）。**不回显 requestId**
        // （在 REQUEST_ID_ECHO_EXCLUDED 里），走 default 分支兜不住 —— 不接
        // 这个分支的话「审批在别处被拒」客户端永远不知道。
        DshLog.w(
          'gw approval-resolved id=${data['approvalId']} '
          'outcome=${data['outcome']}',
        );
        _eventCtrl.add(
          ApprovalBroadcastEvent(
            sessionId: (data['sessionId'] ?? '') as String,
            approvalId: (data['approvalId'] ?? '') as String,
            outcome: (data['outcome'] ?? '') as String,
          ),
        );
      case 'goal-updated':
        // 目标整份快照推送（桥 src/host/ws-pushes.ts:280）。**不回显 requestId**：
        // 目标是「别的会话 / 别的窗口改了也要看得到」，不能只靠请求应答。
        DshLog.w(
          'gw goal-updated sid=${data['sessionId']} '
          'activation=${data['activation']}',
        );
        _eventCtrl.add(
          GoalUpdatedEvent(
            sessionId: (data['sessionId'] ?? '') as String,
            goal: data['goal'] is Map
                ? Map<String, dynamic>.from(data['goal'] as Map)
                : null,
            activation: (data['activation'] ?? '') as String,
            clearedAt: data['clearedAt'] is int
                ? data['clearedAt'] as int
                : null,
          ),
        );
      case 'turn-outline-updated':
        // 轮次大纲快照（桥 src/host/ws-pushes.ts:315），能力位 turn-outline-v1。
        // 桥在宿主没挂 turnOutline 投影时**不推**这一帧（推空数组会被当成
        // 「这个会话一轮都没有」），所以空数组就按「真的没有轮次」处理。
        final outline = data['turnOutline'];
        final entries = <TurnOutlineEntry>[];
        if (outline is List) {
          for (final e in outline) {
            if (e is Map) {
              entries.add(
                TurnOutlineEntry.fromJson(Map<String, dynamic>.from(e)),
              );
            }
          }
        }
        DshLog.w(
          'gw turn-outline sid=${data['sessionId']} n=${entries.length}',
        );
        _eventCtrl.add(
          TurnOutlineUpdatedEvent(
            sessionId: (data['sessionId'] ?? '') as String,
            asOfSeq: data['asOfSeq'] is int ? data['asOfSeq'] as int : 0,
            outline: entries,
          ),
        );
      case 'timeline-updated':
        // Timeline 只读投影整份推送（桥 ws-pushes.ts:365），能力位
        // mobile-timeline-v1。**不回显 requestId**：任务树/报告变更是内核
        // 侧事件，跟会话切换无关。桥在宿主没挂 timeline 投影单元时不推，
        // 缺席不代表「没有时间线」。wire view 原样透传给状态层解析。
        DshLog.w(
          'gw timeline-updated sid=${data['sessionId']} '
          'asOfSeq=${data['asOfSeq']}',
        );
        _eventCtrl.add(
          TimelineUpdatedEvent(
            sessionId: (data['sessionId'] ?? '') as String,
            asOfSeq: data['asOfSeq'] is int ? data['asOfSeq'] as int : 0,
            timeline: data['timeline'],
          ),
        );
      case 'subscribed':
        // 订阅确认（桥 src/host/ws-handler.ts:1212）。**不回显 requestId**。
        // 功能上「已订阅」状态客户端自己置，但订阅失败（会话不存在）此前
        // 完全无感知 —— 这一帧让失败能被看见。
        final subSid = (data['sessionId'] ?? '') as String;
        DshLog.w('gw subscribed sid=$subSid');
        _eventCtrl.add(SubscribedEvent(subSid));
      case 'session-read':
        // 会话阅读记录推送（能力位 session-read-v1），**不带 requestId**。
        // data 有两种形状：baseline/changed（带 type），或 marked 的
        // {sessionId, mark}（桥把 `session-read-marked` 也折进这个 kind 时）。
        if (data['mark'] is Map) {
          DshLog.w('gw session-read-marked(alt) sid=${data['sessionId']}');
          break;
        }
        final parsed = SessionReadFrame.fromData(
          Map<String, dynamic>.from(data),
        );
        if (parsed == null) {
          DshLog.w('gw session-read bad shape');
          break;
        }
        DshLog.w('gw session-read ${parsed.runtimeType}');
        _sessionReadCtrl.add(parsed);
      case 'session-read-marked':
        // mark 应答（同上，无需回传 UI）。
        DshLog.w(
          'gw session-read-marked sid=${data['sessionId']} '
          'mark=${data['mark']}',
        );
      case 'session-read-end':
        // 流结束：closed 可重订阅，unavailable 表示内核没这个服务。
        final ended = SessionReadFrame.fromData(
          Map<String, dynamic>.from(data),
        );
        DshLog.w(
          'gw session-read-end reason=${data['reason']} '
          'code=${data['code']}',
        );
        _sessionReadSubscribed = false;
        if (ended != null) _sessionReadCtrl.add(ended);
      case 'ds-bot-result':
      case 'ds-bot-write-result':
        // DS Bot 调用/写结果：data 自带 ok；调用方按 ok 判定。
        _completeByRequestId(requestId, data);
      case 'ds-bot-forbidden':
      case 'ds-bot-unavailable':
        // 权限不足 / DS Bot 服务不在：把在途请求直接失败，不等 30 秒超时。
        final botError = RequestException(
          (data['code'] ?? 'DS_BOT_ERROR') as String,
          (data['message'] ?? '') as String,
        );
        final botPending = _pending.take(requestId);
        if (botPending != null) {
          PendingRegistry.fail(botPending, botError);
        } else {
          _eventCtrl.add(GatewayErrorEvent('ds-bot', botError));
        }
      case 'ds-bot-feed':
        if (!_dsBotCtrl.isClosed) _dsBotCtrl.add(data);
      case 'ds-bot-feed-end':
        _dsBotSubscribed = false;
        if (!_dsBotCtrl.isClosed) _dsBotCtrl.add({...data, 'ended': true});
      case 'file-upload-chunk-accepted':
        // 上传块确认（桥 src/host/ws-file-transfer.ts:715）。**不进注入层的
        // requestId 回显表**（`REQUEST_ID_ECHO_EXCLUDED`），但 handler 自己把
        // 请求里的 requestId 原样写进了 data —— 所以它既要喂给分块归集器，
        // 也要结算在途请求。
        DshLog.w(
          'gw upload-chunk-accepted upload=${data['uploadId']} '
          'next=${data['nextOffset']}',
        );
        fileFrameRouterFor(this)
            .ingestFrame('file-upload-chunk-accepted', data);
        // 2026-12-12 真机（鸿蒙）：桥明明回了 accepted（日志有此帧），客户端
        // 30 秒后仍报「发送失败：请求 file-upload-chunk 超时」，附件一直发不出去。
        // 根因就是这里只喂归集器、`_pending` 没结算 —— `uploadAttachmentWs`
        // 走的是 `request()`，它等的正是这条 requestId。
        _completeByRequestId(requestId, data);
        break;
      case 'file-download-chunk':
        // 下载块元数据（桥 src/host/ws-file-transfer.ts:533）。**不回显 requestId**。
        // 客户端目前走 REST 下载（gateway_rest.dart），这帧只在客户端改用
        // WS 下载时需要；这里只记日志，不做传输归集。
        DshLog.w(
          'gw download-chunk transfer=${data['transferId']} '
          'offset=${data['offset']}',
        );
        fileFrameRouterFor(this).ingestFrame('file-download-chunk', data);
        break;
      case 'plugin-update-state':
        // 插件更新进度（桥 src/host/ws-plugin-update.ts 推 `{requestId, step}`）。
        // **带 requestId 但绝不能结算在途请求**：结算掉的话随后真正的
        // `plugin-update-result` 会被当成「没人等的应答」丢弃，调用方永远挂到超时。
        // 进度由 `PluginUpdateProgress.onProgressFrame` 从 [rawFrames] 里筛。
        DshLog.w('gw plugin-update-state rid=$requestId step=${data['step']}');
        break;
      case 'device-tool-invoke':
      case 'device-tool-cancel':
        // 设备工具代理（桥 src/host/ws-protocol.ts:498-504）。**不回显 requestId**：
        // 桥把 `{callId, tool, args, consent}` 推过来，客户端执行完用
        // `device-tool-result` / `device-tool-cancelled` 回（同样不带 requestId）。
        // 由 `DeviceToolsController.ingestInvoke/ingestCancel` 从 [rawFrames] 消费；
        // 原生工具未实现时不向桥登记，桥不会推这两帧。
        DshLog.w('gw $kind call=${data['callId']}');
        break;
      case 'event':
        _onEventData(data);
      case 'connection-resync-required':
        final dropped = (data['dropped'] ?? 0) as int;
        debugPrint('[dsh-gw] resync dropped=$dropped');
        DshLog.w('gw resync dropped=$dropped');
        _eventCtrl.add(ResyncEvent(dropped));
      case 'error':
        final code = (data['code'] ?? 'ERROR') as String;
        final message = (data['message'] ?? '') as String;
        final requestType = data['requestType'] as String?;
        final retryable = data['retryable'] == true;
        final statusCode = data['statusCode'] is int
            ? data['statusCode'] as int
            : null;
        final details = data['details'] is Map
            ? Map<String, dynamic>.from(data['details'] as Map)
            : null;
        DshLog.w(
          'gw error code=$code msg=$message type=$requestType '
          'retryable=$retryable rid=$requestId',
        );
        final error = RequestException(
          code,
          message,
          retryable: retryable,
          statusCode: statusCode,
          details: details,
        );
        final pending = _pending.take(requestId);
        if (pending != null) {
          PendingRegistry.fail(pending, error);
          break;
        }
        // 分发前被拒（UNKNOWN_TYPE / INVALID_FRAME / MISSING_TYPE）只回
        // requestType、不回 requestId（ws-protocol.ts），不兜底就干挂 30s。
        if (requestType != null &&
            _pending.failOfType(
                  requestType,
                  code,
                  message,
                  retryable: retryable,
                  statusCode: statusCode,
                  details: details,
                ) >
                0) {
          break;
        }
        // 谁都没认领：先按「后进先出」认领最后一条在途请求——桥侧
        // reportError() 的错误帧既不带 requestId 也不带 requestType，
        // 不兜底就只能等 30 秒超时（select-model 失败在真机上表现为卡住）。
        final last = _pending.takeLast();
        if (last != null) {
          PendingRegistry.fail(last, error);
          break;
        }
        // 真的没有在途请求：上抛给 UI，别让服务端主动错误静默消失。
        _eventCtrl.add(GatewayErrorEvent(requestType, error));
      default:
        // 应答帧：requestId 回显关联（协议统一规则）。排除表见 bridge
        // REQUEST_ID_ECHO_EXCLUDED_KINDS：subscribed / event /
        // approval-resolved / kernel-endpoints 等不回显，它们各有分支。
        _completeByRequestId(requestId, data);
    }
  }

  /// 按 requestId 结算一条在途请求（没有这一条就什么都不做）。
  ///
  /// 只给「帧本身带 requestId、但 kind 在回显排除表里」的分支用（如
  /// `file-upload-chunk-accepted`：handler 自己写 requestId）。
  void _completeByRequestId(String? requestId, Map<String, dynamic> data) {
    final pending = _pending.take(requestId);
    if (pending != null && !pending.isCompleted) {
      pending.completer.complete(data);
    }
  }

  /// 处理一个二进制帧（桥 src/host/binary-framing.ts）。
  ///
  /// 三种载荷分家：
  /// - kind=3（消息增量）：载荷自带元信息前缀，就地翻译成 [DeltaEvent]；
  /// - kind=1/2/4（上传/下载/图片块）：只透传给传输层，客户端这轮不消费；
  ///   桥也可能同时发同名**文本**帧（`file-download-chunk` 等）说明是哪一次传输。
  void _onBinaryFrame(dynamic raw) {
    final bytes = raw is Uint8List
        ? raw
        : (raw is List<int> ? Uint8List.fromList(raw) : null);
    if (bytes == null) return;
    final decoded = decodeBinaryChunk(bytes);
    switch (decoded) {
      case BinaryDecodeFail(:final error):
        DshLog.w('gw binary decode fail error=$error');
      case BinaryDecodeOk(:final chunk):
        if (chunk.isDelta) {
          final delta = decodeBinaryDelta(chunk.payload);
          if (delta == null) {
            DshLog.w('gw binary delta bad payload');
            return;
          }
          _deltaCount++;
          _deltaArbiter.onBinaryText();
          _eventCtrl.add(
            DeltaEvent(
              MessageDelta.from({
                'sessionId': delta.meta.sessionId,
                'kind': delta.meta.kind,
                'index': delta.meta.index,
                'turn': delta.meta.turn,
                'step': delta.meta.step,
                'text': delta.text,
              }),
            ),
          );
          return;
        }
        if (!_binaryCtrl.isClosed) _binaryCtrl.add(chunk);
    }
  }

  void _onEventData(Map<String, dynamic> data) {
    final type = (data['type'] ?? '') as String;
    final payload = Map<String, dynamic>.from(data['data'] as Map? ?? const {});
    // delta 最高频（流式每帧一条），逐条记会刷爆日志文件。
    if (type != 'chat.message.delta') {
      DshLog.w('gw event $type sid=${payload['sessionId']}');
    }
    switch (type) {
      case 'chat.message.delta':
        // 桥对 kind=text 同时发二进制块与 JSON 事件（ws-event-bridge.ts:160-172），
        // 二进制通道在用的时候 JSON 这条是复本，丢弃，否则正文整段翻倍。
        final delta = MessageDelta.from(payload);
        // 桥对已发二进制副本的文本事件带 `binaryCopied: true`（确定性丢弃）；
        // 老桥没这个标记时退回「见过二进制就丢文本」的自适应判定。
        if (!_deltaArbiter.acceptJsonDelta(
          delta.kind,
          binaryCopied: payload['binaryCopied'] == true,
        )) {
          _deltaDupJson++;
          if (_deltaDupJson % 200 == 1) {
            debugPrint('[dsh-gw] drop dup text delta #$_deltaDupJson');
          }
          break;
        }
        _deltaCount++;
        if (_deltaCount % 25 == 1) debugPrint('[dsh-gw] delta #$_deltaCount');
        _eventCtrl.add(DeltaEvent(delta));
      case 'chat.message.committed':
        debugPrint('[dsh-gw] committed role=${payload['role']}');
        DshLog.w('gw committed role=${payload['role']}');
        _eventCtrl.add(CommittedEvent(MessageCommitted.from(payload)));
      case 'chat.turn.failed':
        debugPrint('[dsh-gw] turn.failed msg=${payload['message']}');
        _eventCtrl.add(
          TurnFailedEvent(
            (payload['sessionId'] ?? '') as String,
            (payload['message'] ?? L10n.tr('bridge-net.s15')) as String,
          ),
        );
      case 'chat.turn.start':
        _eventCtrl.add(
          TurnStartedEvent((payload['sessionId'] ?? '') as String),
        );
      case 'chat.turn.end':
        // 官方轮结束判据（client.js:4935/4941）；reason.kind 宽容解析。
        final reason = payload['reason'];
        final reasonKind = reason is Map && reason['kind'] is String
            ? reason['kind'] as String
            : null;
        _eventCtrl.add(
          TurnEndedEvent((payload['sessionId'] ?? '') as String, reasonKind),
        );
      case 'chat.session.status':
        // host 级轮状态：turn/end 丢了也能把「生成中」收掉（兜底判据）。
        _eventCtrl.add(
          SessionStatusEvent(
            (payload['sessionId'] ?? '') as String,
            payload['running'] == true,
          ),
        );
      case 'chat.session.event':
        // 实时流只带 eventType，不带事件体（工具名/参数要靠 history 重拉）。
        // 桥 fdb85da 起 tool/call、tool/result 升级为独立帧（下方两个 case），
        // 本分支退化为老桥兼容路径与低频事件的防抖重拉入口。
        final eventType = (payload['eventType'] ?? '') as String;
        DshLog.w('gw session.event $eventType sid=${payload['sessionId']}');
        _eventCtrl.add(
          SessionEventReceived(
            (payload['sessionId'] ?? '') as String,
            eventType,
          ),
        );
      case 'chat.tool.call':
        // 工具开始执行（参数已定稿）：按 callId 去重覆盖 preparing 行。
        DshLog.w(
          'gw tool.call callId=${payload['callId']} name=${payload['name']}',
        );
        _eventCtrl.add(ToolCallEvent(ToolCallStarted.from(payload)));
      case 'chat.tool.result':
        // 工具结果（error.code 是内核失败分类，UI 端分派已停止/已取消/失败）。
        DshLog.w('gw tool.result callId=${payload['callId']}');
        _eventCtrl.add(ToolResultEvent(ToolCallOutcome.from(payload)));
      case 'chat.userQuestions/requested':
        final q = PendingQuestion.from(
          (payload['sessionId'] ?? '') as String,
          payload,
        );
        DshLog.w(
          'gw question requested callId=${q.callId} n=${q.questions.length}',
        );
        _eventCtrl.add(QuestionRequestedEvent(q));
      case 'chat.userQuestions/answered' || 'chat.userQuestions/dismissed':
        // settled（App 先答 / 电脑端先答 / 超时 / 中止）：卡片要移除。
        DshLog.w('gw question settled $type callId=${payload['callId']}');
        _eventCtrl.add(
          QuestionResolvedEvent(
            (payload['sessionId'] ?? '') as String,
            (payload['callId'] ?? '') as String,
          ),
        );
      case 'chat.approval.requested':
        final a = PendingApproval.from(payload);
        DshLog.w('gw approval requested id=${a.approvalId} tool=${a.toolName}');
        _eventCtrl.add(ApprovalRequestedEvent(a));
      case 'chat.approval.resolved':
        DshLog.w('gw approval resolved id=${payload['approvalId']}');
        _eventCtrl.add(
          ApprovalResolvedEvent(
            (payload['sessionId'] ?? '') as String,
            (payload['approvalId'] ?? '') as String,
          ),
        );
      case 'chat.deliverables.presented':
        // 内核 present 成功的实时帧（bridge chat-adapter.ts:1575 把
        // deliverables/presented 转成本帧，不再走 chat.session.event）。
        // 帧里只有 files+seq，没有过程组上下文 —— 不就地插卡，转成会话事件
        // 触发防抖重拉 history，由 projector 按轮尾统一落位。
        DshLog.w('gw deliverables.presented sid=${payload['sessionId']}');
        _eventCtrl.add(
          SessionEventReceived(
            (payload['sessionId'] ?? '') as String,
            'deliverables/presented',
          ),
        );
      case 'chat.models.updated':
        // 模型目录更新推送（桥 v2.11.0，issue #1）：provider 侧模型清单
        // 可能变化。模型面板打开时必重拉 models 帧，这里仅上抛事件留扩展点。
        DshLog.w('gw models.updated provider=${payload['provider']}');
        _eventCtrl.add(
          ModelsUpdatedEvent(
            payload['provider'] is String
                ? payload['provider'] as String
                : null,
          ),
        );
      case 'queue-item-updated':
        // 队列快照推送（bridge 22a5223）：整份 queue，客户端直接替换。
        final qsid = (payload['sessionId'] ?? '') as String;
        _eventCtrl.add(
          QueueUpdatedEvent(qsid, QueueEntry.listFrom(payload['queue'])),
        );
      case 'chat.session.snapshot':
        // 订阅基线（能力位 session-snapshot-v1）：只带 cursor 切点，不带正文。
        // 老桥不发这条；字段缺席时模型保持 null，上层按「无法判定」处理。
        _eventCtrl.add(SessionSnapshotEvent(SessionSnapshot.fromJson(payload)));
      case 'chat.job.updated' || 'chat.job.finished':
        // 后台任务推送（bridge src/host/ws-jobs.ts）：不新增 kind，复用 event 帧；
        // 非终态走 updated，终态（completed/killed/failed）走 finished，形状一致。
        final jobId = (payload['jobId'] ?? '') as String;
        if (jobId.isNotEmpty) {
          DshLog.w('gw $type job=$jobId status=${payload['status']}');
          _jobCtrl.add(JobPush.fromJson(payload));
        }
      default:
        break; // 其余事件忽略（goal/task 等低频帧暂不消费）
    }
  }

  /// 掉线收口（onDone/onError 共用；code/reason 来自 close 帧，须在 teardown 前读）。
  void _onDown(int? code, String? reason) {
    if (_downHandled) return; // 幂等：重入会与 failAll 的失败处理打成正反馈死循环
    _downHandled = true;
    final hello = _helloCompleter;
    if (hello != null && !hello.isCompleted) {
      hello.completeError(
        RequestException(
          code == 4001 ? 'AUTH_FAILED' : 'LINK_CLOSED',
          gatewayDownMessage(code, reason),
        ),
      );
    }
    _helloCompleter = null;
    final revoked = code == 4001;
    if (revoked) _authDead = true;
    _sessionReadSubscribed = false;
    DshLog.w('gw down code=$code reason=$reason');
    // 在途请求立刻失败，别让它们各自干挂到 30s 超时（companion 坑
    // 「请求悬挂」：掉线后按钮一直转圈，用户以为卡死）。
    _pending.failAll(
      code == null
          ? L10n.tr('bridge-net.s16a')
          : L10n.tr('bridge-net.s16', {'code': code}),
    );
    // 内核调用面同理：在途的 kernel-call 也不会再等到结果帧（桥换了连接就认不出
    // 那批 callId 了），挂着只会拖到 35s 超时。取消过的 callId 已从表里取走，
    // 晚到的结果帧按协议静默丢弃。
    _kernelCalls.failAll(
      code == null
          ? L10n.tr('bridge-net.s16a')
          : L10n.tr('bridge-net.s16', {'code': code}),
    );
    if (code != null && code != 1000 && code != 1005) {
      _eventCtrl.add(
        LinkClosedEvent(code, reason, limitBytes: frameLimitBytes),
      );
    }
    _teardown().then((_) {
      if (_disposed) {
        _setState(GatewayState.closed);
        return;
      }
      if (revoked) {
        _setState(GatewayState.authFailed); // 设备已吊销：重连无意义
        return;
      }
      _scheduleReconnect();
    });
  }

  /// 退避重连 1,2,4,8,16,30s（index 封顶 5）。重连失败**不是终点**（companion 坑
  /// 「重连链提前终止」）：只有凭据/协议类收口，拒连/429/握手超时按退避接力。
  void _scheduleReconnect() {
    if (_disposed || _authDead) return;
    final delay = Duration(seconds: min(30, 1 << _backoffIndex));
    _backoffIndex = min(_backoffIndex + 1, 5);
    _setState(GatewayState.connecting);
    Timer(delay, () async {
      if (_disposed || _authDead || _ws != null) return;
      try {
        await connect();
        return;
      } catch (e) {
        // 落到下面统一处理（凭据类收口、其余按探活/退避接力）。
        if (e is RequestException &&
            (e.code == 'NO_TOKEN' || e.code == 'PROTOCOL')) {
          _authDead = true;
          _setState(GatewayState.authFailed);
          return;
        }
        // 重连失败先重新探活择优（LAN→虚拟网→隧道），挑到了就重置退避。
        if (await reprobeEndpoints()) _backoffIndex = 0;
        if (_ws == null) _scheduleReconnect();
      }
    });
  }

  /// 能力位探测（`<能力>-v<主版本>`，只增不撤），如 `mobile-session-stats-v1`。
  bool hasCapability(String name) => capabilities.contains(name);

  /// 本桥是否声明支持某条客户端帧（hello.frames）。老桥无字段 → 恒 false。
  bool hasFrame(String type) => supportedFrames.contains(type);

  /// 内核调用面的在途登记表：`gateway_kernel.dart` 的 extension 靠它配对结果帧。
  KernelCallRegistry get kernelCallRegistry => _kernelCalls;

  /// 发一条原始帧（不登记、不等应答）。给 `gateway_kernel.dart` 的通用调用面用：
  /// 那一组用 callId 配对，不走 requestId 回显，套不进 [requestWithTimeout]。
  bool sendRawFrame(Map<String, dynamic> frame) => _sendRaw(frame);

  Future<void> _teardown() async {
    _heartbeat?.cancel();
    _heartbeat = null;
    await _sub?.cancel();
    _sub = null;
    final ws = _ws;
    _ws = null;
    if (ws != null) {
      try {
        // 握手没完成时（TCP 连上了但服务端不回 101），sink.close 会一直等对端，
        // 于是「超时到点」之后整个连接流程反而挂死：真机上表现为按钮变灰、
        // 两分钟没有任何反馈。这里给关闭本身一个上限，超了就走人。
        await ws.sink
            .close(ws_status.normalClosure)
            .timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    final http = _http;
    _http = null;
    if (http != null) {
      try {
        http.close(force: true);
      } catch (_) {}
    }
  }

  void _startHeartbeat() {
    _live.reset();
    _heartbeat?.cancel(); // 服务端 30s 缺 2 次 pong 即断；客户端 25s 主动 ping 保活
    _heartbeat = Timer.periodic(const Duration(seconds: 25), (_) {
      // 静默只记录不断链：判死权在服务端（缺 2 次 pong 才 terminate），客户端抢先
      // 收口会误杀活连接——真机表现为每 ~50s 一次无谓重连，收尾把主线程拖住 → ANR。
      if (_live.isStaleAt(DateTime.now())) {
        DshLog.w('gw peer silent=${_live.silentFor(DateTime.now())}（仅记录）');
      }
      _sendRaw({'type': 'ping'});
    });
  }

  /// 发送一个二进制帧（`binary-framing-v1`：图片块/文件块/增量）。
  ///
  /// 与文本帧共用同一条 WS：`web_socket_channel` 的 sink 收 `List<int>` 即按
  /// 二进制帧发。桥按同一个 `maxFrameBytes` 上限收，所以先本地拦一次——
  /// 超限的二进制帧发出去只会换来 close 1009（服务端直接断链），
  /// 本地拒绝能把「哪一块超了」说清楚。
  bool sendBinary(List<int> bytes) {
    final ws = _ws;
    if (ws == null) return false;
    if (bytes.length > frameLimitBytes) {
      _lastSendTooLarge = true;
      DshLog.w(
        'gw binary too large bytes=${bytes.length} limit=$frameLimitBytes',
      );
      return false;
    }
    try {
      ws.sink.add(bytes);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 取下一个二进制帧序号（每连接单调递增，从 1 开始；桥不做连续性校验，
  /// 但要单调，重连后从头开始是本连接的语义）。
  int takeBinarySequence() => ++_binarySeq;

  /// 全部服务端帧的广播（含已由 [events] 认领的 kind），见 [rawFrames]。
  ///
  /// 为什么需要：图片/文件这类**多步传输**的确认帧（`image-upload-chunk-accepted`
  /// 等）既不是 request 应答、也没有 requestId 回显，只带 transferId/imageId。
  /// 让每个传输自己监听 [events] 不行（那些 kind 不进 `events`），所以在
  /// `_onFrame` 里统一广播一份原始帧，由 `ImageTransfer` 之类的模块按
  /// kind + id 自行归集。
  ///
  /// 开销：只有真正有监听者时才有 map 拷贝成本；无监听者时 broadcast controller
  /// 的 add 是空转。
  Stream<Map<String, dynamic>> get rawFrames => _frameCtrl.stream;

  bool _sendRaw(Map<String, dynamic> frame) {
    _lastSendTooLarge = false;
    final ws = _ws;
    if (ws == null) return false;
    // 半死连接**不由客户端判死**：对端静默只是「没东西可推」，写进去的帧照样会到
    // （桥重启时由 onDone/onError 收口，服务端心跳也会主动断）。这里若抢先收口，
    // 会把活连接打成「每 ~50s 一次无谓重连」的循环。
    String encoded;
    try {
      encoded = jsonEncode(frame);
    } catch (_) {
      return false;
    }
    // 协议上限按 UTF-8 字节算（桥 transport 也是按字节收）。本地先拦：
    // 超限帧发出去只会换来 close 1009，提示还不如「图片/大文件走附件」直接。
    final bytes = utf8.encode(encoded).length;
    if (bytes > frameLimitBytes) {
      _lastSendTooLarge = true;
      DshLog.w('gw frame too large bytes=$bytes limit=$frameLimitBytes');
      return false;
    }
    try {
      ws.sink.add(encoded);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// request/response：发 {type, ...payload, requestId}，等回显 requestId 的帧。
  /// 可自定义超时版（session-wait 长轮询用：固定 30s 会先于应答到期）。
  Future<Map<String, dynamic>> requestWithTimeout(
    String type,
    Map<String, dynamic> payload,
    Duration timeout,
  ) async {
    final requestId =
        'r${++_requestSeq}-${DateTime.now().millisecondsSinceEpoch}';
    final completer = Completer<Map<String, dynamic>>();
    // 带上帧类型：error 帧在分发前被拒时只回 requestType（没有 requestId），
    // 靠它把同类型在途请求立刻结算。
    _pending.add(requestId, type, completer);
    final sent = _sendRaw({'type': type, ...payload, 'requestId': requestId});
    DshLog.w('gw -> $type rid=$requestId sent=$sent');
    if (!sent) {
      _pending.take(requestId);
      if (_lastSendTooLarge) {
        throw RequestException(
          'PAYLOAD_TOO_LARGE',
          frameLimitHint(frameLimitBytes),
        );
      }
      throw RequestException('NOT_CONNECTED', L10n.tr('bridge-net.s18'));
    }
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pending.take(requestId);
        throw RequestException(
          'TIMEOUT',
          L10n.tr('bridge-net.s19', {'type': type}),
          retryable: true,
        );
      },
    );
  }

  /// 常规请求：30s 超时（协议请求帧的缺省口径）。
  Future<Map<String, dynamic>> request(
    String type,
    Map<String, dynamic> payload,
  ) => requestWithTimeout(type, payload, const Duration(seconds: 30));

  /// `history` 的等待上限：隧道链路单独放宽。
  ///
  /// 真机反馈（2026-11-23）：隧道模式下 1.0.28 一直报「加载历史失败：请求 history 超时」。
  /// 实测一个正常长度的会话首屏序列化后 **602 KB**（约 8000 条事件记录、首屏 200 条消息），
  /// 过 Cloudflare quick tunnel 单帧要 4.5 秒；手机在移动网络、链路抖动时就更久，
  /// 30 秒的通用上限会被顶穿。隧道模式给 90 秒，局域网/直连维持 30 秒不变。
  ///
  /// 这只是兜底：桥侧同时给 WS 开了 permessage-deflate（同一份 JSON 压到 19.5%），
  /// 客户端也把首屏页从 200 条降到 80 条 —— 正常网络下不该再走到这个上限。
  Duration get historyTimeout =>
      isTunnelLike(baseUrl)
      ? const Duration(seconds: 90)
      : const Duration(seconds: 30);

  // ---- 业务封装（实现在 gateway_api.dart 的 extension GatewayApi）----

  /// 订阅会话推送。subscribed 在 REQUEST_ID_ECHO_EXCLUDED_KINDS 里（不回显
  /// requestId），不能走 request() 等应答——发出即成功（同 kotlin-sdk）。
  void subscribe(String? sessionId) {
    final next = (sessionId == null || sessionId.isEmpty) ? null : sessionId;
    for (final frame in subscriptionFrames(_subscribedSessionId, next)) {
      // 走公开的 sendRawFrame：测试可覆写它核对「到底发了什么帧」。
      sendRawFrame(frame);
    }
    _subscribedSessionId = next;
  }

  /// 当前订阅的会话（诊断/测试用；null = 已退订）。
  String? get subscribedSessionId => _subscribedSessionId;

  void dispose() {
    _disposed = true;
    _teardown();
    _stateCtrl.close();
    _eventCtrl.close();
    _jobCtrl.close();
    _speechCtrl.close();
    _sessionReadCtrl.close();
    _dsBotCtrl.close();
    _catalog.dispose();
  }
}

/// REST 字节下载（附件 / 图片交接）实现在 gateway_http.dart（§7 单文件 ≤500 行），
/// 这里 export 让消费方只需 import gateway。
