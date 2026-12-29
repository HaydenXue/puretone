import { socket, http, connection } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'LanConnect';

/** 与 PC 端（src-tauri/src/connect.rs）保持一致的发现端口 */
const DISCOVERY_PORT: number = 43827;
/** beacon 超过这个时间没再收到就认为设备下线 */
const PEER_TTL_MS: number = 15000;
/** PC 端 HTTP API 默认端口，beacon 里没有 port 时兜底 */
const DEFAULT_HOST_PORT: number = 43828;

/** 一条局域网 beacon（PC 每 2.5s 往 255.255.255.255:43827 广播一次） */
class PeerRecord {
  deviceId: string = '';
  deviceName: string = '';
  platform: string = 'windows';
  hostIp: string = '';
  port: number = DEFAULT_HOST_PORT;
  accountFp: string = '';
  lastSeenMs: number = 0;
}

/**
 * 弥音接力（Melune Connect）的鸿蒙侧传输层。
 *
 * 前端只要两件事：
 *   1. 发现同一 Wi-Fi 下的电脑 —— UDP 监听 43827 收 PC 的 JSON beacon；
 *   2. 调电脑的 HTTP API —— http://<ip>:43828/api/v1/...（状态、挑战、配对、队列…）。
 * 这两件在 WebView 里都做不了（UDP 没有 API，跨源明文 http 也会被拦），
 * 所以必须落到原生，前端通过 echoSystem 桥接调用。
 */
export class LanConnectService {
  private udp: socket.UDPSocket | null = null;
  private running: boolean = false;
  private peers: Map<string, PeerRecord> = new Map<string, PeerRecord>();

  /** 开始监听 PC 广播（重复调用幂等） */
  async startDiscovery(): Promise<string> {
    if (this.running) {
      return JSON.stringify({ started: true });
    }
    this.running = true;
    try {
      const udp: socket.UDPSocket = socket.constructUDPSocketInstance();
      udp.on('message', (info: socket.SocketMessageInfo) => {
        this.onDatagram(info);
      });
      await udp.bind({
        address: '0.0.0.0',
        port: DISCOVERY_PORT,
        family: 1
      });
      // 收广播：放行 SO_BROADCAST，部分网络下不发这一句收不到 255.255.255.255
      try {
        await udp.setExtraOptions({ broadcast: true, receiveBufferSize: 65536 });
      } catch (error) {
        const err: BusinessError = error as BusinessError;
        hilog.warn(DOMAIN, TAG, 'setExtraOptions failed: %{public}s', err.message);
      }
      this.udp = udp;
      hilog.info(DOMAIN, TAG, 'lan discovery listening on %{public}d', DISCOVERY_PORT);
      return JSON.stringify({ started: true });
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'discovery bind failed: %{public}s', err.message);
      this.running = false;
      return JSON.stringify({ started: false, error: err.message });
    }
  }

  async stopDiscovery(): Promise<string> {
    this.running = false;
    const udp = this.udp;
    this.udp = null;
    if (udp !== null) {
      try {
        udp.off('message');
      } catch (error) {
        const err: BusinessError = error as BusinessError;
        hilog.warn(DOMAIN, TAG, 'off message failed: %{public}s', err.message);
      }
      try {
        await udp.close();
      } catch (error) {
        const err: BusinessError = error as BusinessError;
        hilog.warn(DOMAIN, TAG, 'close failed: %{public}s', err.message);
      }
    }
    return JSON.stringify({ stopped: true });
  }

  /** 当前在线 peer 列表（15s 内收到过 beacon） */
  getDiscoveredPeers(): string {
    const now: number = Date.now();
    const alive: PeerRecord[] = [];
    const dead: string[] = [];
    this.peers.forEach((peer: PeerRecord) => {
      if (now - peer.lastSeenMs > PEER_TTL_MS) {
        dead.push(peer.deviceId);
      } else {
        alive.push(peer);
      }
    });
    for (const id of dead) {
      this.peers.delete(id);
    }
    const out: Record<string, Object>[] = [];
    for (const peer of alive) {
      const item: Record<string, Object> = {
        'deviceId': peer.deviceId,
        'deviceName': peer.deviceName,
        'platform': peer.platform,
        'hostIp': peer.hostIp,
        'port': peer.port,
        'accountFp': peer.accountFp,
        'paired': false,
        'lastSeenMs': peer.lastSeenMs
      };
      out.push(item);
    }
    return JSON.stringify({ peers: out });
  }

  /**
   * 局域网明文 HTTP 请求，只放行私网地址（10/8、172.16/12、192.168/16、127/8、169.254/16），
   * 公网地址一律拒绝，避免被当成任意代理使用。
   */
  async httpRequest(options: Record<string, Object>): Promise<string> {
    const rawUrl: string = options['url'] === undefined ? '' : String(options['url']);
    if (rawUrl.length === 0) {
      throw new Error('Missing url');
    }
    const parsed: string[] | null = this.parseLanUrl(rawUrl);
    if (parsed === null) {
      throw new Error(`Blocked non-LAN url: ${rawUrl}`);
    }
    const methodText: string =
      options['method'] === undefined ? 'GET' : String(options['method']).toUpperCase();
    const timeoutMs: number = options['timeoutMs'] === undefined ? 5000 : Number(options['timeoutMs']);
    const body: string = options['body'] === undefined ? '' : String(options['body']);
    const header: Record<string, string> = {};
    const rawHeaders = options['headers'];
    if (rawHeaders !== undefined && rawHeaders !== null) {
      const map = rawHeaders as Record<string, Object>;
      const keys: string[] = Object.keys(map);
      for (const key of keys) {
        header[key] = String(map[key]);
      }
    }

    const request: http.HttpRequest = http.createHttp();
    try {
      const response: http.HttpResponse = await request.request(rawUrl, {
        method: this.httpMethod(methodText),
        header: header,
        extraData: body.length > 0 ? body : undefined,
        connectTimeout: Math.min(Math.max(timeoutMs, 1000), 15000),
        readTimeout: Math.min(Math.max(timeoutMs, 1000), 15000),
        expectDataType: http.HttpDataType.STRING,
        usingCache: false
      });
      const result: string = typeof response.result === 'string'
        ? response.result as string
        : JSON.stringify(response.result);
      return JSON.stringify({
        status: response.responseCode,
        body: result,
        headers: response.header as Record<string, Object>
      });
    } finally {
      request.destroy();
    }
  }

  /** 当前网络类型（前端拿它判断"是否在同一 Wi-Fi"） */
  networkStatus(): string {
    try {
      const net: connection.NetHandle = connection.getDefaultNetSync();
      if (net === null || net.netId === 0) {
        return JSON.stringify({ online: false, transport: 'unknown', isMetered: false });
      }
      const caps: connection.NetCapabilities = connection.getNetCapabilitiesSync(net);
      let transport: string = 'unknown';
      let metered: boolean = false;
      const bearers: number[] = caps.bearerTypes;
      for (const bearer of bearers) {
        if (bearer === connection.NetBearType.BEARER_WIFI) {
          transport = 'wifi';
          break;
        }
        if (bearer === connection.NetBearType.BEARER_ETHERNET) {
          transport = 'ethernet';
          break;
        }
        if (bearer === connection.NetBearType.BEARER_CELLULAR) {
          transport = 'cellular';
          metered = true;
        }
      }
      return JSON.stringify({ online: true, transport: transport, isMetered: metered });
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'networkStatus failed: %{public}s', err.message);
      return JSON.stringify({ online: false, transport: 'unknown', isMetered: false });
    }
  }

  /** 解析并校验 URL；非法或非私网返回 null。返回 [host, port] */
  private parseLanUrl(url: string): string[] | null {
    const match: RegExpMatchArray | null = url.match(/^http:\/\/([^\/:?#]+)(?::(\d+))?(\/|$)/);
    if (match === null) {
      return null;
    }
    const host: string = match[1];
    const port: string = match[2] === undefined ? '80' : match[2];
    if (!this.isPrivateHost(host)) {
      return null;
    }
    return [host, port];
  }

  private isPrivateHost(host: string): boolean {
    if (host === 'localhost') {
      return true;
    }
    const parts: string[] = host.split('.');
    if (parts.length !== 4) {
      return false;
    }
    const octets: number[] = [];
    for (const part of parts) {
      const value: number = Number(part);
      if (!Number.isInteger(value) || value < 0 || value > 255) {
        return false;
      }
      octets.push(value);
    }
    if (octets[0] === 10 || octets[0] === 127) {
      return true;
    }
    if (octets[0] === 192 && octets[1] === 168) {
      return true;
    }
    if (octets[0] === 172 && octets[1] >= 16 && octets[1] <= 31) {
      return true;
    }
    if (octets[0] === 169 && octets[1] === 254) {
      return true;
    }
    return false;
  }

  private httpMethod(method: string): http.RequestMethod {
    switch (method) {
      case 'POST':
        return http.RequestMethod.POST;
      case 'PUT':
        return http.RequestMethod.PUT;
      case 'DELETE':
        return http.RequestMethod.DELETE;
      case 'HEAD':
        return http.RequestMethod.HEAD;
      default:
        return http.RequestMethod.GET;
    }
  }

  /** 收到一条 UDP 报文：解析 beacon，刷新 peer 表 */
  private onDatagram(info: socket.SocketMessageInfo): void {
    try {
      const text: string = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(info.message));
      const beacon = JSON.parse(text) as Record<string, Object>;
      if (beacon['app'] === undefined || String(beacon['app']) !== 'melune') {
        return;
      }
      const deviceId: string = beacon['deviceId'] === undefined ? '' : String(beacon['deviceId']);
      if (deviceId.length === 0) {
        return;
      }
      const record: PeerRecord = new PeerRecord();
      record.deviceId = deviceId;
      record.deviceName = beacon['deviceName'] === undefined ? '弥音电脑端' : String(beacon['deviceName']);
      record.platform = beacon['platform'] === undefined ? 'windows' : String(beacon['platform']);
      record.accountFp = beacon['accountFp'] === undefined ? '' : String(beacon['accountFp']);
      record.port = beacon['port'] === undefined ? DEFAULT_HOST_PORT : Number(beacon['port']);
      if (record.port <= 0) {
        record.port = DEFAULT_HOST_PORT;
      }
      let hostIp: string = beacon['hostIp'] === undefined ? '' : String(beacon['hostIp']);
      if (hostIp.length === 0) {
        hostIp = info.remoteInfo.address;
      }
      record.hostIp = hostIp;
      record.lastSeenMs = Date.now();
      this.peers.set(deviceId, record);
      hilog.info(DOMAIN, TAG, 'peer beacon %{public}s @ %{public}s:%{public}d',
        record.deviceName, record.hostIp, record.port);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'bad datagram: %{public}s', err.message);
    }
  }
}
