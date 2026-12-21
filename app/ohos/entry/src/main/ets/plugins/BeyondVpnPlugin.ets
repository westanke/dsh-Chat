/**
 * 比扬云 TUN 通道插件 —— Flutter `dsh/beyondvpn` + `dsh/beyondvpn/packets`。
 *
 * 本插件只做通道转发：MethodChannel 分派 prepare/start/stop/status/write，
 * EventChannel 把 TUN 读到的 IP 包以 Uint8List 推给 Dart。加密、SMux、
 * 握手与连接状态机全在 app/lib/bridge/beyond/（宪法 §7：插件不放业务状态机）。
 *
 * 契约与 Dart `BeyondTunChannel`（app/lib/bridge/beyond/beyond_tun.dart）逐字对齐：
 * - prepare() → bool；start(Map config) → bool；stop() → bool；
 *   status() → Map；write(Uint8List packet) → bool。
 * - Dart 的 config 键：ip/mask/gateway/routes/dns/cluster_id/mtu
 *   （原生侧另外兼容 networkIp 别名）。
 *
 * 能力红线：平台不支持时 prepare()/start() 回 false，绝不假装成功。
 * TUN 数据面封装在 ../platform/BeyondVpn（含 VpnExtensionAbility）。
 */

import {
  AbilityAware,
  AbilityPluginBinding,
  EventChannel,
  EventSink,
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodChannel,
  MethodResult
} from '@ohos/flutter_ohos';
import { Dlog } from '../platform/Dlog';
import {
  isVpnSupported,
  offPacketsFromTun,
  onPacketsFromTun,
  startVpn,
  stopVpn,
  vpnState,
  VpnStartConfig,
  writeVpnPacket
} from '../platform/BeyondVpn';

export default class BeyondVpnPlugin implements FlutterPlugin, AbilityAware {
  private methodChannel: MethodChannel | null = null;
  private eventChannel: EventChannel | null = null;
  private sink: EventSink | null = null;
  private dartPushCount: number = 0;

  getUniqueClassName(): string {
    return 'BeyondVpnPlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.methodChannel = new MethodChannel(binding.getBinaryMessenger(), 'dsh/beyondvpn');
    this.methodChannel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        this.handle(call, result);
      }
    });

    this.eventChannel = new EventChannel(binding.getBinaryMessenger(), 'dsh/beyondvpn/packets');
    this.eventChannel.setStreamHandler({
      onListen: (args: Object, events: EventSink): void => {
        this.sink = events;
        onPacketsFromTun((packet: Uint8Array): void => {
          this.dartPushCount++;
          if (this.dartPushCount <= 3 || this.dartPushCount % 100 === 0) {
            Dlog.info('beyondvpn bridge→dart packets=' + this.dartPushCount.toString());
          }
          const sink: EventSink | null = this.sink;
          if (sink !== null) {
            try {
              sink.success(packet);
            } catch (e) {
              Dlog.warn('beyondvpn sink.success failed: ' + JSON.stringify(e));
            }
          }
        });
      },
      onCancel: (args: Object): void => {
        this.sink = null;
        offPacketsFromTun();
      }
    });
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.methodChannel?.setMethodCallHandler(null);
    this.methodChannel = null;
    this.eventChannel?.setStreamHandler(null);
    this.eventChannel = null;
    this.sink = null;
    offPacketsFromTun();
  }

  onAttachedToAbility(binding: AbilityPluginBinding): void {
    // TUN 不需要 UIAbilityContext：VpnExtensionAbility 自带 VpnExtensionContext。
    // 保留 AbilityAware 只为与其余三个 dsh/* 插件的注册方式一致。
  }

  onDetachedFromAbility(): void {
    // 无 UI 资源可释放。
  }

  /** 每个分支恰好回一次 result（与 DshPlatformPlugin 一致）。 */
  private handle(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'prepare':
        this.handlePrepare(result);
        break;
      case 'start':
        this.handleStart(call, result);
        break;
      case 'stop':
        this.handleStop(result);
        break;
      case 'status':
        result.success(vpnState().toMap());
        break;
      case 'write':
        this.handleWrite(call, result);
        break;
      default:
        result.notImplemented();
        break;
    }
  }

  /** 能力检测：API 26 无 vpnExtension 系统能力就直接 false。 */
  private handlePrepare(result: MethodResult): void {
    let supported: boolean = false;
    try {
      supported = isVpnSupported();
    } catch (e) {
      Dlog.warn('beyondvpn prepare probe failed: ' + JSON.stringify(e));
    }
    if (!supported) {
      vpnState().supported = false;
      vpnState().error = '本机不支持 vpnExtension（SystemCapability 缺失）';
    } else {
      vpnState().supported = true;
    }
    result.success(supported);
  }

  private handleStart(call: MethodCall, result: MethodResult): void {
    let config: VpnStartConfig;
    try {
      const raw: Map<Object, Object> = call.args as Map<Object, Object>;
      config = VpnStartConfig.fromJson(raw);
    } catch (e) {
      Dlog.warn('beyondvpn start bad config: ' + JSON.stringify(e));
      vpnState().error = 'start 配置解析失败';
      result.success(false);
      return;
    }
    startVpn(config)
      .then((ok: boolean) => {
        result.success(ok);
      })
      .catch((e: Object) => {
        Dlog.warn('beyondvpn start failed: ' + JSON.stringify(e));
        vpnState().error = 'start 异常: ' + JSON.stringify(e);
        result.success(false);
      });
  }

  private handleStop(result: MethodResult): void {
    stopVpn()
      .then((ok: boolean) => {
        result.success(ok);
      })
      .catch((e: Object) => {
        Dlog.warn('beyondvpn stop failed: ' + JSON.stringify(e));
        vpnState().error = 'stop 异常: ' + JSON.stringify(e);
        result.success(false);
      });
  }

  /** Dart 的 Uint8List 经 StandardMethodCodec 解成 Uint8Array。 */
  private handleWrite(call: MethodCall, result: MethodResult): void {
    const raw: Object | undefined = call.args as Object;
    if (!(raw instanceof Uint8Array)) {
      result.success(false);
      return;
    }
    try {
      result.success(writeVpnPacket(raw as Uint8Array));
    } catch (e) {
      Dlog.warn('beyondvpn write failed: ' + JSON.stringify(e));
      result.success(false);
    }
  }
}
