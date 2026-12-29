import { socket, connection } from '@kit.NetworkKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { preferences } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'LanHost';

/** 接力主机 HTTP 端口（PC 端固定 43828） */
const HOST_PORT: number = 43828;
/** 广播端口（谁做主机就往这里广播 beacon） */
const BEACON_PORT: number = 43827;
const BEACON_INTERVAL_MS: number = 2500;
const TOKEN_TTL_MS: number = 12 * 60 * 60 * 1000;
const MAX_BODY_BYTES: number = 16 * 1024 * 1024;

/** 授权过的一个客户端 */
class HostClient {
  deviceId: string = '';
  deviceName: string = '';
  platform: string = '';
  hostIp: string = '';
  token: string = '';
  lastSeenMs: number = 0;
}

/**
 * 弥音接力 · 手机端"被控端"主机。
 *
 * 前端面板里的「配对码」来自 hostInfo.pin，而 pin 只有在本机真的起了
 * 接力主机（PC/其他设备能连进来）时才有意义。Android 版是用 MeluneLanHostServer
 * 起的 TCP HTTP 服务，鸿蒙没有内置 HTTP server，这里用 @ohos.net.socket 的
 * TCPSocketServer 手写一个最小 HTTP/1.1 服务，路由与 PC 端 connect.rs / Android
 * MeluneLanHostServer.kt 对齐：
 *
 *   GET  /api/v1/challenge        发 nonce + 设备信息 + 账号指纹
 *   POST /api/v1/auth/auto        同账号 HMAC 自动免密握手
 *   POST /api/v1/auth/pair        配对码换 token
 *   POST /api/v1/auth/disconnect  断开某个 token
 *   GET  /api/v1/status           本机播放状态（由 Web 侧推送的 snapshot 提供）
 *   POST /api/v1/control          远端遥控 → 转给 Web 执行
 *   POST /api/v1/handoff/push     远端推歌过来 → 转给 Web
 *   GET  /api/v1/handoff/pull     远端拉走本机播放
 *   POST /api/v1/queue/insert-next 插播下一首
 *   POST /api/v1/sync/stats       听歌档案合并
 *   POST /api/v1/sync/plugins     插件清单合并
 *
 * 另外每 2.5s 往 255.255.255.255:43827 广播 beacon，让 PC 能反过来发现本机。
 */
export class LanHostServer {
  private server: socket.TCPSocketServer | null = null;
  private beacons: socket.UDPSocket | null = null;
  private beaconTimer: number = -1;
  private running: boolean = false;
  private deviceId: string = '';
  private deviceName: string = '弥音手机端';
  private platform: string = 'android-phone';
  private pin: string = '';
  private accountSecret: string = '';
  private accountFp: string = '';
  private localIp: string = '';
  private snapshotJson: string = '{}';
  private nasTrackCount: number = 0;
  private clients: Map<string, HostClient> = new Map<string, HostClient>();
  private nonces: Map<string, number> = new Map<string, number>();
  private emitter: (type: string, data: Record<string, Object>) => void = () => {};

  setEmitter(emitter: (type: string, data: Record<string, Object>) => void): void {
    this.emitter = emitter;
  }

  /** 生成配对码用的 6 位数字 */
  private static randomPin(): string {
    let out: string = '';
    for (let i = 0; i < 6; i++) {
      out += String(Math.floor(Math.random() * 10));
    }
    return out;
  }

  private static randomHex(bytes: number): string {
    let out: string = '';
    for (let i = 0; i < bytes; i++) {
      const value: number = Math.floor(Math.random() * 256);
      out += value < 16 ? '0' + value.toString(16) : value.toString(16);
    }
    return out;
  }

  async start(context: common.UIAbilityContext): Promise<string> {
    if (this.running) {
      return this.info();
    }
    await this.ensureIdentity(context);
    if (this.pin.length !== 6) {
      this.pin = LanHostServer.randomPin();
    }
    try {
      const server: socket.TCPSocketServer = socket.constructTCPSocketServerInstance();
      server.on('connect', (client: socket.TCPSocketConnection) => {
        this.onClient(client);
      });
      await server.listen({
        address: '0.0.0.0',
        port: HOST_PORT,
        family: 1
      });
      this.server = server;
      this.running = true;
      hilog.info(DOMAIN, TAG, 'host listening on %{public}d, pin=%{public}s', HOST_PORT, this.pin);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'host listen failed: %{public}s', err.message);
      this.running = false;
      return this.info();
    }
    this.localIp = this.resolveLocalIp();
    this.startBeacon();
    return this.info();
  }

  async stop(): Promise<string> {
    this.stopBeacon();
    const server = this.server;
    this.server = null;
    this.running = false;
    if (server !== null) {
      try {
        server.off('connect');
      } catch (error) {
        const err: BusinessError = error as BusinessError;
        hilog.warn(DOMAIN, TAG, 'off connect failed: %{public}s', err.message);
      }
      try {
        await server.close();
      } catch (error) {
        const err: BusinessError = error as BusinessError;
        hilog.warn(DOMAIN, TAG, 'host close failed: %{public}s', err.message);
      }
    }
    return this.info();
  }

  info(): string {
    const connected: Record<string, Object>[] = [];
    this.clients.forEach((client: HostClient) => {
      const item: Record<string, Object> = {
        'deviceId': client.deviceId,
        'deviceName': client.deviceName,
        'platform': client.platform,
        'hostIp': client.hostIp,
        'port': 0,
        'accountFp': '',
        'paired': true,
        'lastSeenMs': client.lastSeenMs
      };
      connected.push(item);
    });
    const payload: Record<string, Object> = {
      'running': this.running,
      'discoveryEnabled': this.running,
      'deviceId': this.deviceId,
      'deviceName': this.deviceName,
      'hostIp': this.localIp,
      'port': HOST_PORT,
      'pin': this.pin,
      'pairingUrl': this.localIp.length > 0 ? `http://${this.localIp}:${HOST_PORT}/` : '',
      'accountFp': this.accountFp,
      'peers': [],
      'connectedClients': connected,
      'nasTrackCount': this.nasTrackCount
    };
    return JSON.stringify(payload);
  }

  async setAccountSecret(secret: string): Promise<string> {
    this.accountSecret = secret.trim();
    this.accountFp = await this.fingerprint(this.accountSecret);
    return this.info();
  }

  async setDeviceName(name: string): Promise<string> {
    const clean: string = name.trim();
    if (clean.length > 0) {
      this.deviceName = clean;
    }
    return this.info();
  }

  rotatePin(): string {
    this.pin = LanHostServer.randomPin();
    hilog.info(DOMAIN, TAG, 'pin rotated: %{public}s', this.pin);
    return this.info();
  }

  /** 新配对码生效时清掉已授权客户端，避免旧 token 继续用 */
  disconnectClient(deviceId: string): string {
    const drop: string[] = [];
    this.clients.forEach((client: HostClient, token: string) => {
      if (deviceId.length === 0 || client.deviceId === deviceId) {
        drop.push(token);
      }
    });
    for (const token of drop) {
      this.clients.delete(token);
    }
    return this.info();
  }

  setSnapshot(snapshotJson: string): void {
    this.snapshotJson = snapshotJson.length > 0 ? snapshotJson : '{}';
  }

  setLibraryCount(count: number): void {
    this.nasTrackCount = count;
  }

  // ---------------------------------------------------------------- 内部实现

  private async ensureIdentity(context: common.UIAbilityContext): Promise<void> {
    if (this.deviceId.length > 0) {
      return;
    }
    let stored: string = '';
    try {
      const store = preferences.getPreferencesSync(context, { name: 'melune_host' });
      stored = store.getSync('deviceId', '') as string;
      if (stored.length === 0) {
        stored = `hos-${LanHostServer.randomHex(8)}`;
        store.putSync('deviceId', stored);
        store.flush();
      }
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'identity store failed: %{public}s', err.message);
      stored = `hos-${LanHostServer.randomHex(8)}`;
    }
    this.deviceId = stored;
  }

  private resolveLocalIp(): string {
    try {
      const net: connection.NetHandle = connection.getDefaultNetSync();
      const props: connection.ConnectionProperties = connection.getConnectionPropertiesSync(net);
      for (const link of props.linkAddresses) {
        const ip: string = link.address.address;
        if (ip.indexOf(':') < 0 && ip !== '127.0.0.1') {
          return ip;
        }
      }
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'resolve ip failed: %{public}s', err.message);
    }
    return '';
  }

  private startBeacon(): void {
    if (this.beaconTimer >= 0) {
      return;
    }
    this.beaconTimer = setInterval(() => {
      this.sendBeacon();
    }, BEACON_INTERVAL_MS);
    this.sendBeacon();
  }

  private stopBeacon(): void {
    if (this.beaconTimer >= 0) {
      clearInterval(this.beaconTimer);
      this.beaconTimer = -1;
    }
    const udp = this.beacons;
    this.beacons = null;
    if (udp !== null) {
      udp.close().catch((error: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'beacon close failed: %{public}s', error.message);
      });
    }
  }

  private async sendBeacon(): Promise<void> {
    if (!this.running) {
      return;
    }
    try {
      let udp = this.beacons;
      if (udp === null) {
        udp = socket.constructUDPSocketInstance();
        await udp.setExtraOptions({ broadcast: true });
        this.beacons = udp;
      }
      const beacon: Record<string, Object> = {
        'app': 'melune',
        'v': 1,
        'deviceId': this.deviceId,
        'deviceName': this.deviceName,
        'platform': this.platform,
        'port': HOST_PORT,
        'accountFp': this.accountFp,
        'hostIp': this.localIp
      };
      await udp.send({
        data: JSON.stringify(beacon),
        address: {
          address: '255.255.255.255',
          port: BEACON_PORT,
          family: 1
        }
      });
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'beacon send failed: %{public}s', err.message);
    }
  }

  /** 每条 TCP 连接：按 HTTP/1.1 解析一次请求，回一次响应，然后关连接 */
  private onClient(client: socket.TCPSocketConnection): void {
    let text: string = '';
    let totalBytes: number = 0;
    let handled: boolean = false;
    const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });

    client.on('message', (info: socket.SocketMessageInfo) => {
      if (handled) {
        return;
      }
      try {
        const chunk: Uint8Array = new Uint8Array(info.message);
        totalBytes += chunk.byteLength;
        if (totalBytes > MAX_BODY_BYTES) {
          handled = true;
          client.close().catch(() => {});
          return;
        }
        text += decoder.decodeWithStream(chunk, { stream: true });
        const headEnd: number = text.indexOf('\r\n\r\n');
        if (headEnd < 0) {
          return;
        }
        const headText: string = text.substring(0, headEnd);
        const bodyText: string = text.substring(headEnd + 4);
        const contentLength: number = this.headerValue(headText, 'content-length');
        const bodyBytes: number = totalBytes - (headEnd + 4);
        if (bodyBytes < contentLength) {
          return;
        }
        handled = true;
        const remoteIp: string = this.remoteIpOf(client, info);
        this.route(client, headText, bodyText, remoteIp);
      } catch (error) {
        const err: BusinessError = error as BusinessError;
        hilog.warn(DOMAIN, TAG, 'client message failed: %{public}s', err.message);
        handled = true;
        client.close().catch(() => {});
      }
    });
    client.on('close', () => {
      hilog.info(DOMAIN, TAG, 'client closed');
    });
  }

  private remoteIpOf(client: socket.TCPSocketConnection, info: socket.SocketMessageInfo): string {
    const address: string = info.remoteInfo.address;
    if (address.length > 0) {
      return address;
    }
    return '';
  }

  private headerValue(headText: string, name: string): number {
    const lines: string[] = headText.split('\r\n');
    for (let i = 1; i < lines.length; i++) {
      const line: string = lines[i];
      const at: number = line.indexOf(':');
      if (at <= 0) {
        continue;
      }
      const key: string = line.substring(0, at).trim().toLowerCase();
      if (key === name) {
        const value: number = Number(line.substring(at + 1).trim());
        return Number.isFinite(value) ? value : 0;
      }
    }
    return 0;
  }

  private headerRaw(headText: string, name: string): string {
    const lines: string[] = headText.split('\r\n');
    for (let i = 1; i < lines.length; i++) {
      const line: string = lines[i];
      const at: number = line.indexOf(':');
      if (at <= 0) {
        continue;
      }
      const key: string = line.substring(0, at).trim().toLowerCase();
      if (key === name) {
        return line.substring(at + 1).trim();
      }
    }
    return '';
  }

  private async route(conn: socket.TCPSocketConnection, headText: string,
    bodyText: string, remoteIp: string): Promise<void> {
    const headLines: string[] = headText.split('\r\n');
    const requestLine: string = headLines.length > 0 ? headLines[0] : '';
    const pieces: string[] = requestLine.split(' ');
    const method: string = pieces.length > 0 ? pieces[0].toUpperCase() : '';
    const target: string = pieces.length > 1 ? pieces[1] : '/';
    const qAt: number = target.indexOf('?');
    const path: string = qAt >= 0 ? target.substring(0, qAt) : target;

    // 预检与健康检查
    if (method === 'OPTIONS') {
      await this.respond(conn, 204, '');
      return;
    }

    if (method === 'GET' && path === '/api/v1/challenge') {
      const nonce: string = LanHostServer.randomHex(12);
      this.nonces.set(nonce, Date.now());
      this.pruneNonces();
      const payload: Record<string, Object> = {
        'nonce': nonce,
        'deviceId': this.deviceId,
        'deviceName': this.deviceName,
        'platform': this.platform,
        'accountFp': this.accountFp
      };
      await this.respond(conn, 200, JSON.stringify(payload));
      return;
    }

    if (method === 'POST' && path === '/api/v1/auth/auto') {
      const body = this.parseBody(bodyText);
      const nonce: string = this.str(body, 'nonce');
      const clientDeviceId: string = this.str(body, 'clientDeviceId');
      const clientName: string = this.str(body, 'clientDeviceName');
      const clientPlatform: string = this.str(body, 'platform');
      const proof: string = this.str(body, 'proof');
      const ok: boolean = await this.verifyAuto(nonce, clientDeviceId, proof);
      if (!ok) {
        await this.respond(conn, 403,
          JSON.stringify({ ok: false, error: '账号指纹或自动握手校验失败' }));
        return;
      }
      const token: string = await this.issueToken(clientDeviceId, clientName, clientPlatform, remoteIp);
      const payload: Record<string, Object> = {
        'ok': true,
        'token': token,
        'deviceId': this.deviceId,
        'deviceName': this.deviceName,
        'platform': this.platform
      };
      await this.respond(conn, 200, JSON.stringify(payload));
      return;
    }

    if (method === 'POST' && path === '/api/v1/auth/pair') {
      const body = this.parseBody(bodyText);
      const inputPin: string = this.str(body, 'pin').trim();
      const clientDeviceId: string = this.str(body, 'clientDeviceId');
      const clientName: string = this.str(body, 'clientDeviceName');
      const clientPlatform: string = this.str(body, 'platform');
      if (inputPin.length === 0 || inputPin !== this.pin) {
        await this.respond(conn, 403, JSON.stringify({ ok: false, error: '配对码错误或已过期' }));
        return;
      }
      const cid: string = clientDeviceId.length > 0 ? clientDeviceId : `peer-${LanHostServer.randomHex(4)}`;
      const token: string = await this.issueToken(cid, clientName, clientPlatform, remoteIp);
      const payload: Record<string, Object> = {
        'ok': true,
        'token': token,
        'deviceId': this.deviceId,
        'deviceName': this.deviceName,
        'platform': this.platform
      };
      await this.respond(conn, 200, JSON.stringify(payload));
      return;
    }

    // 以下接口都要 Bearer token
    const auth: string = this.headerRaw(headText, 'authorization');
    const bearer: string = auth.toLowerCase().startsWith('bearer ')
      ? auth.substring(7).trim()
      : '';
    const peer: HostClient | undefined = this.clients.get(bearer);
    if (peer === undefined) {
      await this.respond(conn, 401, JSON.stringify({ ok: false, error: '未授权，请重新配对' }));
      return;
    }
    peer.lastSeenMs = Date.now();

    if (method === 'POST' && path === '/api/v1/auth/disconnect') {
      this.clients.delete(bearer);
      this.emitter('peer-disconnected', {
        'deviceId': peer.deviceId,
        'deviceName': peer.deviceName,
        'reason': 'client_disconnect'
      });
      await this.respond(conn, 200, JSON.stringify({ ok: true }));
      return;
    }

    if (method === 'GET' && path === '/api/v1/status') {
      const payload: Record<string, Object> = {
        'ok': true,
        'deviceId': this.deviceId,
        'deviceName': this.deviceName,
        'platform': this.platform,
        'playback': JSON.parse(this.snapshotJson) as Object,
        'nasTrackCount': this.nasTrackCount
      };
      await this.respond(conn, 200, JSON.stringify(payload));
      return;
    }

    if (method === 'POST' && path === '/api/v1/control') {
      const body = this.parseBody(bodyText);
      const command: string = this.str(body, 'command');
      const data: Record<string, Object> = {
        'command': command,
        'fromDeviceId': peer.deviceId,
        'fromDeviceName': peer.deviceName
      };
      if (body['value'] !== undefined) {
        data['value'] = body['value'];
      }
      this.emitter('remote-command', data);
      await this.respond(conn, 200, JSON.stringify({ ok: true }));
      return;
    }

    if (method === 'POST' && path === '/api/v1/handoff/push') {
      const body = this.parseBody(bodyText);
      this.emitter('handoff-incoming', {
        'payload': body,
        'fromDeviceId': peer.deviceId,
        'fromDeviceName': peer.deviceName
      });
      await this.respond(conn, 200, JSON.stringify({ ok: true }));
      return;
    }

    if (method === 'GET' && path === '/api/v1/handoff/pull') {
      this.emitter('handoff-pulled', {
        'toDeviceId': peer.deviceId,
        'toDeviceName': peer.deviceName
      });
      await this.respond(conn, 200, JSON.stringify({
        ok: true,
        playback: JSON.parse(this.snapshotJson) as Object
      }));
      return;
    }

    if (method === 'POST' && path === '/api/v1/queue/insert-next') {
      const body = this.parseBody(bodyText);
      this.emitter('queue-insert-next', {
        'payload': body,
        'fromDeviceId': peer.deviceId,
        'fromDeviceName': peer.deviceName
      });
      await this.respond(conn, 200, JSON.stringify({ ok: true }));
      return;
    }

    if (method === 'POST' && path === '/api/v1/sync/stats') {
      const body = this.parseBody(bodyText);
      this.emitter('stats-merge', {
        'payload': body,
        'fromDeviceId': peer.deviceId,
        'fromDeviceName': peer.deviceName
      });
      await this.respond(conn, 200, JSON.stringify({ ok: true }));
      return;
    }

    if (method === 'POST' && path === '/api/v1/sync/plugins') {
      const body = this.parseBody(bodyText);
      this.emitter('plugins-merge', {
        'payload': body,
        'fromDeviceId': peer.deviceId,
        'fromDeviceName': peer.deviceName
      });
      await this.respond(conn, 200, JSON.stringify({ ok: true }));
      return;
    }

    await this.respond(conn, 404, JSON.stringify({ ok: false, error: 'not found' }));
  }

  private parseBody(bodyText: string): Record<string, Object> {
    if (bodyText.length === 0) {
      return {};
    }
    try {
      return JSON.parse(bodyText) as Record<string, Object>;
    } catch (error) {
      return {};
    }
  }

  private str(body: Record<string, Object>, key: string): string {
    const value = body[key];
    return value === undefined || value === null ? '' : String(value);
  }

  private pruneNonces(): void {
    const cutoff: number = Date.now() - 5 * 60 * 1000;
    const dead: string[] = [];
    this.nonces.forEach((ts: number, nonce: string) => {
      if (ts < cutoff) {
        dead.push(nonce);
      }
    });
    for (const nonce of dead) {
      this.nonces.delete(nonce);
    }
  }

  private async verifyAuto(nonce: string, clientDeviceId: string, proof: string): Promise<boolean> {
    if (nonce.length === 0 || clientDeviceId.length === 0 || proof.length === 0) {
      return false;
    }
    if (!this.nonces.has(nonce)) {
      return false;
    }
    this.nonces.delete(nonce);
    if (this.accountSecret.length === 0) {
      return false;
    }
    const expected: string = await this.hmacHex(this.accountSecret, `${nonce}:${clientDeviceId}`);
    return expected.toLowerCase() === proof.toLowerCase();
  }

  private async issueToken(deviceId: string, deviceName: string, platform: string,
    remoteIp: string): Promise<string> {
    const token: string = `${LanHostServer.randomHex(16)}${LanHostServer.randomHex(16)}`;
    const client = new HostClient();
    client.deviceId = deviceId.length > 0 ? deviceId : `peer-${LanHostServer.randomHex(4)}`;
    client.deviceName = deviceName.length > 0 ? deviceName : '弥音设备';
    client.platform = platform.length > 0 ? platform : 'windows';
    client.hostIp = remoteIp;
    client.token = token;
    client.lastSeenMs = Date.now();
    this.clients.set(token, client);
    hilog.info(DOMAIN, TAG, 'paired client %{public}s (%{public}s)', client.deviceName, remoteIp);
    this.emitter('peer-connected', {
      'deviceId': client.deviceId,
      'deviceName': client.deviceName,
      'platform': client.platform,
      'hostIp': client.hostIp,
      'port': 0
    });
    return token;
  }

  private async respond(client: socket.TCPSocketConnection, status: number, body: string): Promise<void> {
    const reason: string = status === 200 ? 'OK'
      : (status === 204 ? 'No Content'
        : (status === 401 ? 'Unauthorized' : (status === 403 ? 'Forbidden' : 'Not Found')));
    const bodyBytes: Uint8Array = new util.TextEncoder().encodeInto(body);
    const head: string = `HTTP/1.1 ${status} ${reason}\r\n` +
      'Content-Type: application/json; charset=utf-8\r\n' +
      `Content-Length: ${bodyBytes.byteLength}\r\n` +
      'Access-Control-Allow-Origin: *\r\n' +
      'Access-Control-Allow-Headers: *\r\n' +
      'Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n' +
      'Connection: close\r\n\r\n';
    const payload: Uint8Array = new util.TextEncoder().encodeInto(head + body);
    try {
      await client.send({ data: payload.buffer as ArrayBuffer });
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'respond failed: %{public}s', err.message);
    }
    try {
      await client.close();
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'close failed: %{public}s', err.message);
    }
  }

  private async sha256Bytes(data: Uint8Array): Promise<Uint8Array> {
    const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    await md.update({ data: data });
    const digest: cryptoFramework.DataBlob = await md.digest();
    return new Uint8Array(digest.data);
  }

  private async sha256Hex(text: string): Promise<string> {
    const bytes: Uint8Array = await this.sha256Bytes(new util.TextEncoder().encodeInto(text));
    return this.toHex(bytes);
  }

  /** 账号指纹：sha256("melune-fp-v1:" + secret) 前 24 位 hex，与前端 sha256Fingerprint24 一致 */
  private async fingerprint(secret: string): Promise<string> {
    if (secret.length === 0) {
      return '';
    }
    const hex: string = await this.sha256Hex(`melune-fp-v1:${secret}`);
    return hex.substring(0, 24);
  }

  /** HMAC-SHA256（cryptoFramework 的 Md 只有摘要，按 ipad/opad 手拼） */
  private async hmacHex(key: string, message: string): Promise<string> {
    const blockSize: number = 64;
    let keyBytes: Uint8Array = new util.TextEncoder().encodeInto(key);
    if (keyBytes.length > blockSize) {
      keyBytes = await this.sha256Bytes(keyBytes);
    }
    const ipad: Uint8Array = new Uint8Array(blockSize);
    const opad: Uint8Array = new Uint8Array(blockSize);
    for (let i = 0; i < blockSize; i++) {
      const k: number = i < keyBytes.length ? keyBytes[i] : 0;
      ipad[i] = k ^ 0x36;
      opad[i] = k ^ 0x5c;
    }
    const msgBytes: Uint8Array = new util.TextEncoder().encodeInto(message);
    const inner: Uint8Array = new Uint8Array(blockSize + msgBytes.length);
    inner.set(ipad, 0);
    inner.set(msgBytes, blockSize);
    const innerHash: Uint8Array = await this.sha256Bytes(inner);
    const outer: Uint8Array = new Uint8Array(blockSize + innerHash.length);
    outer.set(opad, 0);
    outer.set(innerHash, blockSize);
    return this.toHex(await this.sha256Bytes(outer));
  }

  private toHex(bytes: Uint8Array): string {
    let out: string = '';
    for (let i = 0; i < bytes.length; i++) {
      const value: number = bytes[i];
      out += value < 16 ? '0' + value.toString(16) : value.toString(16);
    }
    return out;
  }
}
