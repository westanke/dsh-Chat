/**
 * 比扬云 TUN 跨进程桥（主进程侧）—— 修复「鸿蒙连上比扬云但桥流量不走虚拟网」的决定性根因。
 *
 * 背景：VpnExtensionAbility 被系统强制跑在独立进程 com.dsh.dshchat:vpn，
 * TUN fd 只能在该进程创建（需 VpnExtensionContext）；而加密/SMux/握手在 Dart 主进程。
 * 鸿蒙 emitter 明确「within a process / cross-thread」，不跨进程 —— 旧代码用 emitter
 * 在两进程间传 IP 包完全失效（真机证据：:vpn 进程读到了 TUN 包，主进程一个都没收到）。
 *
 * 本模块用 127.0.0.1 TCP socket 跨进程传 IP 包（ServiceExtensionAbility 三方不可用、
 * Want.fds 只读且仅 launcher 可写、runWithMainProcess 对 vpn 类型运行时无效，均已验证）：
 * - 主进程：TCPSocketServer 监听 127.0.0.1:0，把 port 通过 Want.parameters 传给 :vpn；
 *   :vpn 连上后，收包帧 → callback → EventChannel → Dart；Dart 写包 → sendToVpn。
 * - :vpn 进程：连 127.0.0.1:port，readLoop 读 TUN → TCP 发主进程；收 TCP → 写 TUN。
 *
 * 帧格式：2 字节大端长度前缀 + IP 包（TCP 是字节流，必须分帧）。
 * VPN 路由只有 100.64.0.0/16（不含 127.0.0.1），loopback 不受影响；如异常可 protect。
 * 宪法 §7：本模块只做通道转发，不碰业务状态机。
 */

import { socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Dlog } from './Dlog';

const LOOPBACK: string = '127.0.0.1';
const FRAME_HEADER: number = 2;
const MAX_PACKET: number = 65535;

/** 主进程侧 TCP 桥：一个 server + 至多一个 :vpn 客户端连接。 */
export class BeyondVpnBridge {
  private server: socket.TCPSocketServer | null = null;
  private conn: socket.TCPSocketConnection | null = null;
  private onPacket: ((bytes: Uint8Array) => void) | null = null;
  private decoder: FrameDecoder | null = null;
  private port: number = -1;

  /** 起监听，返回分配到的 port（写进 Want 传给 :vpn）。幂等。 */
  async listen(onPacket: (bytes: Uint8Array) => void): Promise<number> {
    this.onPacket = onPacket;
    if (this.decoder === null) {
      this.decoder = new FrameDecoder();
    }
    if (this.server !== null && this.port > 0) {
      return this.port;
    }
    const srv: socket.TCPSocketServer = socket.constructTCPSocketServerInstance();
    srv.on('connect', (conn: socket.TCPSocketConnection): void => {
      Dlog.info('beyondvpn bridge: vpn side connected');
      this.conn = conn;
      if (this.decoder !== null) {
        this.decoder.reset();
      }
      conn.on('message', (msg: socket.SocketMessageInfo): void => {
        this.feed(msg.message);
      });
      conn.on('close', (): void => {
        if (this.conn === conn) {
          this.conn = null;
        }
        Dlog.warn('beyondvpn bridge: vpn side disconnected');
      });
      conn.on('error', (e: BusinessError): void => {
        Dlog.warn('beyondvpn bridge conn error: ' + JSON.stringify(e));
      });
    });
    srv.on('error', (e: BusinessError): void => {
      Dlog.warn('beyondvpn bridge server error: ' + JSON.stringify(e));
    });
    await srv.listen({ address: LOOPBACK, port: 0 });
    const addr: socket.NetAddress = await srv.getLocalAddress();
    this.port = addr.port ?? 0;
    this.server = srv;
    Dlog.info('beyondvpn bridge listening on ' + LOOPBACK + ':' + this.port.toString());
    return this.port;
  }

  /** TCP 字节流 → 长度前缀分帧 → 逐包回调。 */
  private feed(buf: ArrayBuffer): void {
    const cb: ((bytes: Uint8Array) => void) | null = this.onPacket;
    const decoder: FrameDecoder | null = this.decoder;
    if (decoder === null) {
      return;
    }
    decoder.feed(new Uint8Array(buf), (pkt: Uint8Array): void => {
      if (cb !== null) {
        cb(pkt);
      }
    });
  }

  /** Dart 写回的包 → 加长度前缀 → 发给 :vpn 进程。 */
  sendToVpn(packet: Uint8Array): boolean {
    const conn: socket.TCPSocketConnection | null = this.conn;
    if (conn === null || packet.byteLength > MAX_PACKET) {
      return false;
    }
    const frame: ArrayBuffer = new ArrayBuffer(FRAME_HEADER + packet.byteLength);
    const view: Uint8Array = new Uint8Array(frame);
    view[0] = (packet.byteLength >> 8) & 0xFF;
    view[1] = packet.byteLength & 0xFF;
    view.set(packet, FRAME_HEADER);
    try {
      conn.send({ data: frame });
      return true;
    } catch (e) {
      Dlog.warn('beyondvpn bridge send failed: ' + JSON.stringify(e));
      return false;
    }
  }

  /** 关闭 server 与连接（stop 时调）。 */
  close(): void {
    if (this.conn !== null) {
      try {
        this.conn.close();
      } catch (e) {
        Dlog.warn('beyondvpn bridge conn close: ' + JSON.stringify(e));
      }
      this.conn = null;
    }
    if (this.server !== null) {
      try {
        this.server.close();
      } catch (e) {
        Dlog.warn('beyondvpn bridge server close: ' + JSON.stringify(e));
      }
      this.server = null;
    }
    this.port = -1;
    if (this.decoder !== null) {
      this.decoder.reset();
    }
  }
}

/** 主进程全局单例（插件与 startVpn 共用）。 */
export const vpnBridge: BeyondVpnBridge = new BeyondVpnBridge();

/** IP 包 → 带 2 字节大端长度前缀的帧（:vpn 进程发主进程用）。 */
export function framePacket(packet: Uint8Array): ArrayBuffer {
  const frame: ArrayBuffer = new ArrayBuffer(FRAME_HEADER + packet.byteLength);
  const view: Uint8Array = new Uint8Array(frame);
  view[0] = (packet.byteLength >> 8) & 0xFF;
  view[1] = packet.byteLength & 0xFF;
  view.set(packet, FRAME_HEADER);
  return frame;
}

/**
 * 增量字节流分帧器（TCP 是字节流）：喂入数据，逐包回调。
 * 主进程桥与 :vpn 进程各持一个实例，协议完全对称。
 */
export class FrameDecoder {
  private buf: number[] = [];

  feed(bytes: Uint8Array, onPacket: (pkt: Uint8Array) => void): void {
    for (let i: number = 0; i < bytes.length; i++) {
      this.buf.push(bytes[i]);
    }
    for (;;) {
      if (this.buf.length < FRAME_HEADER) {
        break;
      }
      const len: number = (this.buf[0] << 8) | this.buf[1];
      if (len <= 0 || len > MAX_PACKET) {
        Dlog.warn('beyondvpn frame bad len=' + len.toString() + ', reset');
        this.buf = [];
        break;
      }
      if (this.buf.length < FRAME_HEADER + len) {
        break;
      }
      const pkt: Uint8Array = new Uint8Array(len);
      for (let j: number = 0; j < len; j++) {
        pkt[j] = this.buf[FRAME_HEADER + j];
      }
      this.buf.splice(0, FRAME_HEADER + len);
      onPacket(pkt);
    }
  }

  reset(): void {
    this.buf = [];
  }
}
