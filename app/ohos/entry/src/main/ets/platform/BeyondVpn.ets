/**
 * 比扬云 TUN 数据面 —— @ohos.net.vpnExtension 封装（本机 SDK：HarmonyOS API 26）。
 * 对齐华为《连接VPN》官方指南：TUN fd 只能由 VpnExtensionAbility 用
 * VpnExtensionContext 创建，故数据面放在本文件默认导出的扩展能力里，插件只转发。
 * Dart 下发的 networkIp/mask/gateway/routes/dns/mtu 经 Want.parameters 传入，
 * 本文件不硬编码任何 IP/网关/目标地址。插件 ↔ 扩展用 emitter 传 IP 包；
 * emitter 是否跨进程、真机 create 的授权/路由下发均为【未决项：需真机验证】。
 * 能力红线：canIUse 为 false 或 create 失败时一律回 false，绝不假装 VPN 已建立。
 */

import { Want } from '@kit.AbilityKit';
import { socket, VpnExtensionAbility, vpnExtension } from '@kit.NetworkKit';
import { BusinessError, emitter } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { Dlog } from './Dlog';
import { vpnBridge, FrameDecoder, framePacket } from './BeyondVpnBridge';

const BUNDLE_NAME: string = 'com.dsh.dshchat';
const EXT_ABILITY: string = 'BeyondVpnExtensionAbility';
const PREFIX: string = 'dsh.beyondvpn.';
/** Want 参数：主进程 TCP 桥端口，:vpn 进程连 127.0.0.1:port 传 IP 包。 */
const PARAM_BRIDGE_PORT: string = PREFIX + 'bridgePort';

// 跨进程包转发已改用 TCP 桥（BeyondVpnBridge）；仅 EVT_STATE 保留在主进程内同步授权状态。
const EVT_STATE: number = 0x5BC10003;

const TUN_IFACE: string = 'vpn-tun';
const FAMILY_IPV4: number = 1;
const DEFAULT_MTU: number = 1432;
const MTU_MIN: number = 576;
const MTU_MAX: number = 1500;
const READ_CHUNK: number = 4096;
/** TUN fd 被系统强制 O_NONBLOCK：无包时 fs.read 会 reject 13900010 (EAGAIN/Try again)。 */
const FS_ERR_EAGAIN: number = 13900010;
/** EAGAIN 重试间隔：太紧会忙轮询耗 CPU，太松增加首包延迟；20ms 折中。 */
const TUN_READ_RETRY_MS: number = 20;

/** Dart 下发的网络配置（显式 class；与 Dart BeyondNetwork.toJson() 对齐）。 */
export class VpnStartConfig {
  networkIp: string = '';
  mask: string = '';
  gateway: string = '';
  routes: string[] = [];
  dns: string[] = [];
  mtu: number = DEFAULT_MTU;

  static fromJson(raw: Map<Object, Object>): VpnStartConfig {
    const cfg: VpnStartConfig = new VpnStartConfig();
    // Dart 侧字段是 ip；networkIp 为兼容别名，两个键都认。
    cfg.networkIp = strOf(raw, 'networkIp');
    if (cfg.networkIp.length === 0) {
      cfg.networkIp = strOf(raw, 'ip');
    }
    cfg.mask = strOf(raw, 'mask');
    cfg.gateway = strOf(raw, 'gateway');
    cfg.routes = strListOf(raw.get('routes'));
    cfg.dns = strListOf(raw.get('dns'));
    const rawMtu: Object | undefined = raw.get('mtu');
    if (rawMtu !== undefined && rawMtu !== null) {
      const n: number = rawMtu as number;
      if (n >= MTU_MIN && n <= MTU_MAX) {
        cfg.mtu = n;
      }
    }
    return cfg;
  }
}

/** 插件侧可见的运行时状态（status() 回给 Dart）。 */
export class VpnRuntimeState {
  supported: boolean = false;
  running: boolean = false;
  fdReady: boolean = false;
  error: string = '';

  toMap(): Map<string, Object> {
    const map: Map<string, Object> = new Map<string, Object>();
    map.set('supported', this.supported);
    map.set('running', this.running);
    map.set('fdReady', this.fdReady);
    map.set('error', this.error);
    return map;
  }
}

const state: VpnRuntimeState = new VpnRuntimeState();
let authObserver: vpnExtension.VpnObserver | null = null;
/** 主进程侧收包回调（EventChannel onListen 时由插件设置）。 */
let packetSink: ((b: Uint8Array) => void) | null = null;

/** 本机是否具备三方 VPN 系统能力（API 26 SDK 声明为 SystemCapability...Vpn）。 */
export function isVpnSupported(): boolean {
  try {
    return canIUse('SystemCapability.Communication.NetManager.Vpn');
  } catch (e) {
    return false;
  }
}

/** 当前状态快照（插件调 status() 用）。 */
export function vpnState(): VpnRuntimeState {
  return state;
}

/** 注册用户授权结果监听（API 26 新增 VpnObserver）；拒绝时状态置回未连接。 */
export function watchAuthorization(): void {
  if (!isVpnSupported() || authObserver !== null) {
    return;
  }
  try {
    const observer: vpnExtension.VpnObserver = vpnExtension.createVpnObserver();
    observer.onAuthorizationResult((granted: boolean) => {
      if (!granted) {
        state.running = false;
        state.fdReady = false;
        state.error = '用户拒绝 VPN 连接授权';
        Dlog.warn(state.error);
        emitState();
      }
    });
    authObserver = observer;
  } catch (e) {
    Dlog.warn('createVpnObserver failed: ' + JSON.stringify(e));
  }
}

/** 请求启动 VPN Extension（真正建 TUN 在扩展能力 onCreate 里）。 */
export async function startVpn(config: VpnStartConfig): Promise<boolean> {
  state.supported = isVpnSupported();
  if (!state.supported) {
    state.error = '本机 API 26 不提供 vpnExtension 系统能力';
    return false;
  }
  if (config.networkIp.length === 0) {
    state.error = 'TUN 配置缺少 networkIp/ip（不得由原生侧硬编码）';
    return false;
  }
  watchAuthorization();
  // 先起主进程 TCP 桥，把 port 塞进 Want 传给 :vpn 进程；跨进程传包全靠它。
  let bridgePort: number;
  try {
    bridgePort = await vpnBridge.listen((bytes: Uint8Array): void => {
      const cb: ((b: Uint8Array) => void) | null = packetSink;
      if (cb !== null) {
        cb(bytes);
      }
    });
  } catch (e) {
    state.error = 'beyondvpn bridge listen failed: ' + JSON.stringify(e);
    Dlog.warn(state.error);
    return false;
  }
  const params: Record<string, Object> = wireParamsOf(config);
  params[PARAM_BRIDGE_PORT] = bridgePort.toString();
  const want: Want = {
    deviceId: '',
    bundleName: BUNDLE_NAME,
    abilityName: EXT_ABILITY,
    parameters: params
  };
  state.error = '';
  try {
    await vpnExtension.startVpnExtensionAbility(want);
    // 仅表示扩展能力已被系统拉起；用户授权、TUN fd 就绪、TCP 桥连接都是异步的。
    return true;
  } catch (e) {
    state.error = 'startVpnExtensionAbility failed: ' + JSON.stringify(e);
    Dlog.warn(state.error);
    vpnBridge.close();
    return false;
  }
}

/** 停止 VPN Extension（其 onDestroy 会销毁连接并关 fd）。 */
export function stopVpn(): Promise<boolean> {
  return new Promise<boolean>((resolve: (ok: boolean) => void) => {
    if (!state.supported && !isVpnSupported()) {
      resolve(false);
      return;
    }
    const want: Want = {
      deviceId: '',
      bundleName: BUNDLE_NAME,
      abilityName: EXT_ABILITY
    };
    vpnExtension.stopVpnExtensionAbility(want)
      .then(() => {
        state.running = false;
        state.fdReady = false;
        vpnBridge.close();
        resolve(true);
      })
      .catch((e: BusinessError) => {
        state.error = 'stopVpnExtensionAbility failed: ' + JSON.stringify(e);
        Dlog.warn(state.error);
        resolve(false);
      });
  });
}

/** Dart 写回 IP 包 → TCP 桥 → :vpn 进程 → TUN fd。 */
export function writeVpnPacket(packet: Uint8Array): boolean {
  // 不再依赖 state.fdReady（它靠跨进程 emitter 更新，主进程侧永远收不到）；
  // bridge 连接存在即视为可写，sendToVpn 内部会再检查连接。
  return vpnBridge.sendToVpn(packet);
}

/** 插件订阅 TUN 收包（EventChannel 的 onListen 调用）。收包走 TCP 桥，不再走 emitter。 */
export function onPacketsFromTun(callback: (bytes: Uint8Array) => void): void {
  packetSink = callback;
  // 状态事件仍用 emitter（仅主进程内的 watchAuthorization 用，跨进程状态靠 bridge 连接推断）。
  emitter.on({ eventId: EVT_STATE }, (event: emitter.EventData) => {
    if (event.data === undefined) {
      return;
    }
    const running: Object | undefined = event.data['running'];
    const ready: Object | undefined = event.data['fdReady'];
    const err: Object | undefined = event.data['error'];
    if (running !== undefined) {
      state.running = running as boolean;
    }
    if (ready !== undefined) {
      state.fdReady = ready as boolean;
    }
    if (err !== undefined) {
      state.error = err as string;
    }
  });
}

/** 插件取消订阅（EventChannel 的 onCancel 调用）。 */
export function offPacketsFromTun(): void {
  packetSink = null;
  emitter.off(EVT_STATE);
}

/** 供扩展能力发布状态；插件侧监听后更新 state。 */
function emitState(): void {
  emitter.emit({ eventId: EVT_STATE }, {
    data: {
      running: state.running,
      fdReady: state.fdReady,
      error: state.error
    }
  });
}

/** 把配置编码成 Want 参数（全部用 String，Want.parameters 只收基础类型）。 */
function wireParamsOf(cfg: VpnStartConfig): Record<string, Object> {
  const params: Record<string, Object> = {};
  params[PREFIX + 'networkIp'] = cfg.networkIp;
  params[PREFIX + 'mask'] = cfg.mask;
  params[PREFIX + 'gateway'] = cfg.gateway;
  params[PREFIX + 'routes'] = cfg.routes.join(',');
  params[PREFIX + 'dns'] = cfg.dns.join(',');
  params[PREFIX + 'mtu'] = cfg.mtu.toString();
  return params;
}

/** 从 Want 还原配置；缺字段回空串，由调用方检测并拒绝建隧道。 */
function configFrom(want: Want): VpnStartConfig {
  const cfg: VpnStartConfig = new VpnStartConfig();
  const params: Record<string, Object> | undefined = want.parameters;
  if (params === undefined || params === null) {
    return cfg;
  }
  const ip: Object | undefined = params[PREFIX + 'networkIp'];
  const mask: Object | undefined = params[PREFIX + 'mask'];
  const gateway: Object | undefined = params[PREFIX + 'gateway'];
  const routes: Object | undefined = params[PREFIX + 'routes'];
  const dns: Object | undefined = params[PREFIX + 'dns'];
  const mtu: Object | undefined = params[PREFIX + 'mtu'];
  if (typeof ip === 'string') {
    cfg.networkIp = ip as string;
  }
  if (typeof mask === 'string') {
    cfg.mask = mask as string;
  }
  if (typeof gateway === 'string') {
    cfg.gateway = gateway as string;
  }
  if (typeof routes === 'string' && (routes as string).length > 0) {
    cfg.routes = (routes as string).split(',');
  }
  if (typeof dns === 'string' && (dns as string).length > 0) {
    cfg.dns = (dns as string).split(',');
  }
  if (typeof mtu === 'string') {
    const n: number = Number.parseInt(mtu as string, 10);
    if (n >= MTU_MIN && n <= MTU_MAX) {
      cfg.mtu = n;
    }
  }
  return cfg;
}

/** 掩码 "255.255.255.0" 或 "24" → 前缀长度；非法回 0。 */
function prefixLengthOf(mask: string): number {
  if (mask.length === 0) {
    return 0;
  }
  const parts: string[] = mask.split('.');
  if (parts.length !== 4) {
    const n: number = Number.parseInt(mask, 10);
    return Number.isNaN(n) ? 0 : n;
  }
  let bits: number = 0;
  for (const part of parts) {
    const octet: number = Number.parseInt(part, 10);
    if (Number.isNaN(octet)) {
      return 0;
    }
    for (let i: number = 7; i >= 0; i--) {
      if ((octet & (1 << i)) !== 0) {
        bits++;
      } else {
        return bits;
      }
    }
  }
  return bits;
}

/** 路由字符串 "a.b.c.d/16" → 地址 + 前缀（无斜杠按 /32）。 */
function parseRoute(text: string): RouteSpec {
  const spec: RouteSpec = new RouteSpec();
  const slash: number = text.indexOf('/');
  if (slash > 0) {
    spec.address = text.substring(0, slash);
    const prefix: number = Number.parseInt(text.substring(slash + 1), 10);
    if (!Number.isNaN(prefix)) {
      spec.prefix = prefix;
    }
  } else {
    spec.address = text;
  }
  return spec;
}

class RouteSpec {
  address: string = '';
  prefix: number = 32;
}

/** 构造 VpnConfig —— 所有地址来自 Dart 配置，零硬编码。 */
function buildVpnConfig(cfg: VpnStartConfig): vpnExtension.VpnConfig {
  const addresses: Array<vpnExtension.LinkAddress> = [{
    address: { address: cfg.networkIp, family: FAMILY_IPV4 },
    prefixLength: prefixLengthOf(cfg.mask)
  }];
  const routes: Array<vpnExtension.RouteInfo> = [];
  const routeAddresses: Set<string> = new Set<string>();
  // 对齐官方 TunnelVpnService.prepareRoutes：网关前三段 + .0/mask 显式成路由，
  // 否则桥的 100.64.x.x 可能不在路由表，流量走物理网卡 → 虚拟网探活超时。
  const gwParts: string[] = cfg.gateway.split('.');
  if (gwParts.length === 4) {
    const subnet: string = `${gwParts[0]}.${gwParts[1]}.${gwParts[2]}.0`;
    routeAddresses.add(subnet);
    routes.push({
      interface: TUN_IFACE,
      destination: {
        address: { address: subnet, family: FAMILY_IPV4 },
        prefixLength: prefixLengthOf(cfg.mask)
      },
      gateway: { address: cfg.gateway, family: FAMILY_IPV4 },
      hasGateway: cfg.gateway.length > 0,
      isDefaultRoute: false
    });
  }
  for (const text of cfg.routes) {
    const spec: RouteSpec = parseRoute(text);
    if (spec.address.length === 0) {
      continue;
    }
    if (routeAddresses.has(spec.address)) {
      continue;
    }
    routeAddresses.add(spec.address);
    routes.push({
      interface: TUN_IFACE,
      destination: {
        address: { address: spec.address, family: FAMILY_IPV4 },
        prefixLength: spec.prefix
      },
      gateway: { address: cfg.gateway, family: FAMILY_IPV4 },
      hasGateway: cfg.gateway.length > 0,
      isDefaultRoute: spec.prefix === 0
    });
  }
  const config: vpnExtension.VpnConfig = {
    addresses: addresses,
    routes: routes,
    dnsAddresses: cfg.dns,
    mtu: cfg.mtu,
    isIPv4Accepted: true,
    isIPv6Accepted: false
  };
  return config;
}

function strOf(raw: Map<Object, Object>, key: string): string {
  const value: Object | undefined = raw.get(key);
  if (typeof value === 'string' && (value as string).length > 0) {
    return value as string;
  }
  return '';
}

function strListOf(value: Object | undefined): string[] {
  const out: string[] = [];
  if (value instanceof Array) {
    const arr: Object[] = value as Object[];
    for (const item of arr) {
      if (typeof item === 'string') {
        out.push(item as string);
      }
    }
  }
  return out;
}

/**
 * 三方 VPN 扩展能力：TUN fd 的唯一持有者，负责 fd 读写与连接销毁。
 * 由 module.json5 的 extensionAbilities(type="vpn") 声明拉起。
 */
export default class BeyondVpnExtensionAbility extends VpnExtensionAbility {
  private connection: vpnExtension.VpnConnection | null = null;
  private tunFd: number = -1;
  private reading: boolean = false;
  private readCount: number = 0;
  private bridgeConn: socket.TCPSocket | null = null;
  private bridgeDecoder: FrameDecoder = new FrameDecoder();
  private writeCount: number = 0;

  onCreate(want: Want): void {
    Dlog.info('BeyondVpnExtensionAbility onCreate');
    const cfg: VpnStartConfig = configFrom(want);
    const params: Record<string, Object> | undefined = want.parameters;
    const rawPort: Object | undefined = params === undefined ? undefined : params[PARAM_BRIDGE_PORT];
    const bridgePort: number = typeof rawPort === 'string' ? Number.parseInt(rawPort as string, 10) : -1;
    if (cfg.networkIp.length === 0 || bridgePort <= 0) {
      this.publish(false, false, 'VPN Extension 未收到有效 networkIp 或 bridgePort');
      return;
    }
    try {
      this.connection = vpnExtension.createVpnConnection(this.context);
      const config: vpnExtension.VpnConfig = buildVpnConfig(cfg);
      this.connection.create(config)
        .then((fd: number) => {
          this.tunFd = fd;
          Dlog.info('VpnConnection.create ok, fd=' + fd.toString());
          // TUN 建好后连主进程 TCP 桥；连接建立才 publish fdReady 并启动读循环。
          this.connectBridge(bridgePort)
            .then(() => {
              this.publish(true, true, '');
              this.readLoop();
            })
            .catch((e: BusinessError) => {
              this.publish(false, false, 'connectBridge failed: ' + JSON.stringify(e));
            });
        })
        .catch((e: BusinessError) => {
          this.publish(false, false, 'VpnConnection.create failed: ' + JSON.stringify(e));
        });
    } catch (e) {
      this.publish(false, false, 'createVpnConnection failed: ' + JSON.stringify(e));
    }
  }

  /** 连主进程 TCP 桥；收到主进程的包 → 写 TUN fd。 */
  private connectBridge(port: number): Promise<void> {
    const client: socket.TCPSocket = socket.constructTCPSocketInstance();
    return client.connect({
      address: { address: '127.0.0.1', port: port },
      timeout: 5000
    }).then(() => {
      Dlog.info('beyondvpn vpn-side connected to bridge port ' + port.toString());
      this.bridgeConn = client;
      client.on('message', (msg: socket.SocketMessageInfo): void => {
        this.bridgeDecoder.feed(new Uint8Array(msg.message), (pkt: Uint8Array): void => {
          if (this.tunFd >= 0) {
            const ab: ArrayBuffer = new ArrayBuffer(pkt.byteLength);
            new Uint8Array(ab).set(pkt);
            try {
              const n: number = fs.writeSync(this.tunFd, ab);
              this.writeCount++;
              if (this.writeCount <= 3 || this.writeCount % 100 === 0) {
                Dlog.info('beyondvpn bridge→tun packets=' + this.writeCount.toString() + ' lastBytes=' + n.toString());
              }
            } catch (e) {
              Dlog.warn('write tun fd failed: ' + JSON.stringify(e));
            }
          }
        });
      });
      client.on('close', (): void => {
        this.bridgeConn = null;
        this.reading = false;
        Dlog.warn('beyondvpn vpn-side bridge closed');
      });
      client.on('error', (e: BusinessError): void => {
        Dlog.warn('beyondvpn vpn-side bridge error: ' + JSON.stringify(e));
      });
    });
  }

  onDestroy(): void {
    Dlog.info('BeyondVpnExtensionAbility onDestroy');
    this.reading = false;
    if (this.bridgeConn !== null) {
      try {
        this.bridgeConn.close();
      } catch (e) {
        Dlog.warn('beyondvpn vpn-side bridge close: ' + JSON.stringify(e));
      }
      this.bridgeConn = null;
    }
    if (this.tunFd >= 0) {
      try {
        fs.closeSync(this.tunFd);
      } catch (e) {
        Dlog.warn('close tun fd failed: ' + JSON.stringify(e));
      }
      this.tunFd = -1;
    }
    const conn: vpnExtension.VpnConnection | null = this.connection;
    this.connection = null;
    if (conn !== null) {
      conn.destroy().catch((e: BusinessError) => {
        Dlog.warn('VpnConnection.destroy failed: ' + JSON.stringify(e));
      });
    }
    this.publish(false, false, '');
  }

  /** 从 TUN fd 读 IP 包 → TCP 桥 → 主进程 → Dart。 */
  private async readLoop(): Promise<void> {
    this.reading = true;
    const buffer: ArrayBuffer = new ArrayBuffer(READ_CHUNK);
    const view: Uint8Array = new Uint8Array(buffer);
    while (this.reading && this.tunFd >= 0) {
      try {
        const count: number = await fs.read(this.tunFd, buffer);
        if (count <= 0) {
          await this.sleepBeforeRetry();
          continue;
        }
        const packet: Uint8Array = new Uint8Array(count);
        packet.set(view.subarray(0, count));
        this.readCount++;
        if (this.readCount <= 3 || this.readCount % 100 === 0) {
          Dlog.info('beyondvpn tun→bridge packets=' + this.readCount.toString() + ' lastBytes=' + count.toString());
        }
        // emit → 跨进程主进程收不到；改走 TCP 桥发主进程。
        const conn: socket.TCPSocket | null = this.bridgeConn;
        if (conn !== null) {
          try {
            conn.send({ data: framePacket(packet) });
          } catch (e) {
            Dlog.warn('beyondvpn vpn-side send failed: ' + JSON.stringify(e));
          }
        }
      } catch (e) {
        // TUN fd 是 O_NONBLOCK，无包时 fs.read 抛 13900010 (EAGAIN)。
        // 旧代码在这里 break，第一次没数据就永久退出读循环 → TUN 数据面全死。
        if (this.isEagain(e)) {
          await this.sleepBeforeRetry();
          continue;
        }
        Dlog.warn('read tun fd failed (fatal): ' + JSON.stringify(e));
        break;
      }
    }
    this.reading = false;
  }

  /** 从异常里识别 EAGAIN：BusinessError 的 code 可能是数字或字符串。 */
  private isEagain(e: Object): boolean {
    if (e === null || e === undefined) {
      return false;
    }
    const obj: Record<string, Object> = e as Record<string, Object>;
    const code: Object | undefined = obj['code'];
    if (code === FS_ERR_EAGAIN) {
      return true;
    }
    if (typeof code === 'string' && code === FS_ERR_EAGAIN.toString()) {
      return true;
    }
    const msg: Object | undefined = obj['message'];
    if (typeof msg === 'string' &&
        (msg.indexOf('13900010') >= 0 || msg.toLowerCase().indexOf('try again') >= 0)) {
      return true;
    }
    return false;
  }

  /** EAGAIN 退避：给事件循环让出时间，避免忙轮询耗 CPU。 */
  private sleepBeforeRetry(): Promise<void> {
    return new Promise<void>((resolve: () => void): void => {
      setTimeout(resolve, TUN_READ_RETRY_MS);
    });
  }

  private publish(running: boolean, fdReady: boolean, error: string): void {
    emitter.emit({ eventId: EVT_STATE }, {
      data: { running: running, fdReady: fdReady, error: error }
    });
  }
}
