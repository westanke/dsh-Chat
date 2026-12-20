/// 比扬云会话层：TCP + SMux 帧 + payload 加解密 + TUN 收发 + 心跳重连。
///
/// 数据通路：TUN 读到的 IP 包 → [sendIpPacket] → ChaCha20 加密 → payload 封套
/// → SMux PSH 帧 → socket；socket 收到字节 → 拆 SMux 帧 → 解 payload → 解密
/// → `tun.write()` 写回 TUN。
///
/// 控制参数全部来自 [BeyondSessionParams]（REST 动态获取），本文件不含任何
/// 写死的节点地址或目标桥地址。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'beyond_api.dart';
import 'beyond_frames.dart';
import 'beyond_tun.dart';
import '../dlog.dart';

/// 会话状态事件，供 UI 显示连接状态与错误。
sealed class BeyondSessionEvent {
  const BeyondSessionEvent();
}

/// 已连上并发出握手。
class BeyondSessionConnected extends BeyondSessionEvent {
  const BeyondSessionConnected();
}

/// 即将重连；[delay] 是本次退避时长。
class BeyondSessionReconnecting extends BeyondSessionEvent {
  const BeyondSessionReconnecting(this.delay);
  final Duration delay;
}

/// 连接断开或失败。[detail] 是给用户看的主文案，[error] 是可选的原始错误。
class BeyondSessionDisconnected extends BeyondSessionEvent {
  const BeyondSessionDisconnected(this.detail, {this.error});
  final String detail;
  final String? error;
}

class BeyondSession {
  BeyondSession(this.tun);

  final BeyondTunChannel tun;

  final StreamController<BeyondSessionEvent> _eventController =
      StreamController<BeyondSessionEvent>.broadcast();

  /// 连接状态/错误事件。
  Stream<BeyondSessionEvent> get events => _eventController.stream;

  Socket? _socket;
  StreamSubscription<List<int>>? _socketSub;
  StreamSubscription<Uint8List>? _tunSub;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;

  bool _connected = false;
  bool get connected => _connected;

  /// 下一个将分配给新流的 streamId（客户端从 3 起，每次 +2；1/2 只作种子）。
  int _nextStreamId = 3;
  int get nextStreamId => _nextStreamId;

  int _takeStreamId() {
    final id = _nextStreamId;
    _nextStreamId += 2;
    return id;
  }

  BeyondSessionParams? _params;
  Uint8List? _handshakeKey;
  Uint8List? _dataKey;
  int _streamId = 3;
  int _reconnectAttempt = 0;
  bool _wanted = false;
  DateTime _lastHeartbeat = DateTime.now();
  final List<int> _rxBuffer = <int>[];

  /// 建立连接。失败抛 [StateError]（带可读 message），由上层转 UI 文案。
  Future<void> connect(BeyondSessionParams params) async {
    _params = params;
    DshLog.w(
      'beyond session gateway=${params.host}:${params.port} '
      'ip=${params.networkIp} cluster=${params.clusterId}',
    );
    _wanted = true;
    _reconnectAttempt = 0;
    final handshakeKey = Uint8List.fromList(utf8.encode(params.cipher));
    if (handshakeKey.length != 32) {
      throw StateError('比扬云 cipher 必须 UTF-8 恰好 32 字节');
    }
    _handshakeKey = handshakeKey;
    _dataKey = deriveBeyondDataKey(
      cipher: params.cipher,
      clusterId: params.clusterId,
      token: params.token,
      networkIp: params.networkIp,
    );
    if (!(await tun.prepare())) {
      throw StateError('当前平台不支持 VPN TUN 或未获得权限');
    }
    if (!(await tun.start(params.network))) {
      throw StateError('比扬云 TUN 启动失败');
    }
    _subscribePackets();
    _lastHeartbeat = DateTime.now();
    try {
      await _openSocket();
    } on Object catch (e) {
      throw StateError('比扬云连接失败: $e');
    }
  }

  /// 主动断开：发 FIN、停 TUN、不再重连。
  Future<void> disconnect() async {
    _wanted = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    if (_connected) _sendSmux(kSmuxFin, _streamId, Uint8List(0));
    _connected = false;
    // TUN 收包订阅必须随会话结束而取消：否则关掉虚拟网后仍有包被读走。
    await _tunSub?.cancel();
    _tunSub = null;
    await _socketSub?.cancel();
    _socketSub = null;
    _socket?.destroy();
    _socket = null;
    _rxBuffer.clear();
    await tun.stop();
    _eventController.add(
      const BeyondSessionDisconnected('已断开比扬云连接'),
    );
  }

  /// 把一个 TUN 读到的 IP 包加密后发往网关。
  void sendIpPacket(Uint8List packet) {
    final key = _dataKey;
    if (!_connected || key == null) return;
    final encrypted = encodeBeyondPayload(
      plain: packet,
      key: key,
      cmd: kBeyondCmdData,
      nonce: beyondRandomNonce(),
    );
    _sendSmux(kSmuxPsh, _streamId, encrypted);
  }

  /// 把 TUN 读到的 IP 包接回 [sendIpPacket]。
  ///
  /// 真机 2026-12-20「有 100.64 地址但桥流量没走虚拟网」的根因：这条订阅
  /// 一直缺失，`sendIpPacket` 是死代码 —— 网关→TUN 有回程，TUN→网关没有
  /// 去程，任何经虚拟网的 TCP 握手都在 TUN 里被丢弃、探活超时。
  void _subscribePackets() {
    _tunSub ??= tun.packets.listen(
      sendIpPacket,
      onError: (Object e) {
        _eventController.add(
          BeyondSessionDisconnected('比扬云 TUN 收包出错', error: '$e'),
        );
      },
    );
  }

  Future<void> _openSocket() async {
    final params = _params;
    if (params == null) throw StateError('连接参数未初始化');
    Socket socket;
    try {
      socket = await Socket.connect(
        params.host,
        params.port,
        timeout: const Duration(seconds: 5),
      );
    } on Object catch (e) {
      _eventController.add(
        BeyondSessionDisconnected('无法连接比扬云网关', error: '$e'),
      );
      rethrow;
    }
    await _socketSub?.cancel();
    _socket = socket;
    _rxBuffer.clear();
    _socketSub = socket.listen(
      _onData,
      onError: (Object e) {
        _eventController.add(
          BeyondSessionDisconnected('比扬云连接出错', error: '$e'),
        );
        _handleDrop();
      },
      onDone: _handleDrop,
      cancelOnError: true,
    );
    _connected = true;
    _reconnectAttempt = 0;
    _eventController.add(const BeyondSessionConnected());
    _startHeartbeat();
    _sendHandshake();
  }

  void _sendHandshake() {
    final params = _params;
    final key = _handshakeKey;
    if (params == null || key == null) return;
    _streamId = _takeStreamId();
    _sendSmux(kSmuxSyn, _streamId, Uint8List(0));
    final plain = Uint8List.fromList(
      utf8.encode(
        beyondHandshakeJson(
          token: params.token,
          networkIp: params.networkIp,
          clusterId: params.clusterId,
        ),
      ),
    );
    final encrypted = encodeBeyondPayload(
      plain: plain,
      key: key,
      cmd: kBeyondCmdHandshake,
      nonce: beyondRandomNonce(),
    );
    _sendSmux(kSmuxPsh, _streamId, encrypted);
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!_connected) return;
      _writeRaw(_nopFrame());
      _lastHeartbeat = DateTime.now();
    });
  }

  Uint8List _nopFrame() {
    return SmuxFrame(
      version: kSmuxVersion,
      command: kSmuxNop,
      streamId: 0,
      data: Uint8List(0),
    ).toBytes();
  }

  /// 写帧前补心跳：距上次 >20 秒先发 NOP（与 10 秒定时互补，防止长静默断连）。
  void _sendSmux(int command, int streamId, Uint8List data) {
    if (DateTime.now().difference(_lastHeartbeat) > const Duration(seconds: 20)) {
      _writeRaw(_nopFrame());
      _lastHeartbeat = DateTime.now();
    }
    try {
      _writeRaw(
        SmuxFrame(
          version: kSmuxVersion,
          command: command,
          streamId: streamId,
          data: data,
        ).toBytes(),
      );
    } on Object catch (e) {
      _eventController.add(
        BeyondSessionDisconnected('比扬云发送失败', error: '$e'),
      );
    }
  }

  void _writeRaw(Uint8List bytes) {
    final socket = _socket;
    if (socket == null) return;
    socket.add(bytes);
  }

  /// TCP 是字节流：攒够一帧再解，跨包/粘包都在这里处理。
  void _onData(List<int> chunk) {
    _rxBuffer.addAll(chunk);
    for (;;) {
      if (_rxBuffer.length < kSmuxHeaderSize) return;
      final view = ByteData.sublistView(Uint8List.fromList(_rxBuffer));
      final length = view.getUint16(2, Endian.little);
      if (length > kSmuxMaxPayload) {
        _rxBuffer.clear();
        return;
      }
      final total = kSmuxHeaderSize + length;
      if (_rxBuffer.length < total) return;
      final bytes = Uint8List.fromList(_rxBuffer.sublist(0, total));
      _rxBuffer.removeRange(0, total);
      final frame = SmuxFrame.tryFromBytes(bytes);
      if (frame != null) _onFrame(frame);
    }
  }

  void _onFrame(SmuxFrame frame) {
    if (frame.command == kSmuxNop || frame.command == kSmuxSyn) return;
    if (frame.command == kSmuxFin) return;
    if (frame.command != kSmuxPsh || frame.data.length <= 5) return;
    // 握手应答用 nodeCipher，数据包用派生 key；cmd 在封套第 6 字节，未加密。
    final key = frame.data[5] == kBeyondCmdHandshake
        ? _handshakeKey
        : _dataKey;
    if (key == null) return;
    try {
      final decoded = decodeBeyondPayload(frame.data, key: key);
      if (decoded.cmd == kBeyondCmdData) {
        unawaited(tun.write(decoded.plain));
      }
    } on Object catch (e) {
      _eventController.add(
        BeyondSessionDisconnected('比扬云数据解密失败', error: '$e'),
      );
    }
  }

  void _handleDrop() {
    if (!_connected) return;
    _connected = false;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _socket?.destroy();
    _socket = null;
    _eventController.add(
      const BeyondSessionDisconnected('比扬云连接已断开'),
    );
    if (_wanted) _scheduleReconnect();
  }

  /// 退避 1s→2s→4s→8s→16s，封顶 30s（与 bridge 推送流同口径）。
  void _scheduleReconnect() {
    _reconnectTimer?.cancel();
    if (!_wanted) return;
    final seconds = _reconnectAttempt >= 5 ? 30 : 1 << _reconnectAttempt;
    _reconnectAttempt++;
    final delay = Duration(seconds: seconds);
    _eventController.add(BeyondSessionReconnecting(delay));
    _reconnectTimer = Timer(delay, () {
      unawaited(_reconnect());
    });
  }

  Future<void> _reconnect() async {
    if (!_wanted) return;
    try {
      await _openSocket();
    } on Object {
      _scheduleReconnect();
    }
  }
}
