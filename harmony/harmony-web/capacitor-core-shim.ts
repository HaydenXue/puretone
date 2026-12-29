/**
 * @capacitor/core 的 HarmonyOS 替身。
 *
 * 原作 Web 层只从 @capacitor/core 引入 3 个符号：
 *   Capacitor / registerPlugin / PluginListenerHandle
 * 所以只要这个模块语义等价，Web 代码一行都不用改。
 *
 * 调用链路：
 *   Web:  EchoSystem.kvGet({key})            ← src/native/echoSystem.ts
 *    ↓    registerPlugin 返回的 Proxy
 *   Web:  window.meluneBridge.invoke(JSON)   ← 本文件
 *    ↓    javaScriptProxy（同步）
 *   原生: MeluneBridge.invoke → BridgeDispatcher
 *    ↓    runJavaScript（异步）
 *   Web:  window.__meluneResolve(id, ok, payloadJson)
 */

export type PluginListenerHandle = {
  remove: () => Promise<void>;
};

type Resolver = {
  resolve: (value: unknown) => void;
  reject: (error: Error) => void;
};

type ListenerEntry = {
  callback: (data: unknown) => void;
};

const pending = new Map<string, Resolver>();
const listeners = new Map<string, Set<ListenerEntry>>();
let sequence = 0;

/**
 * 鸿蒙端标记：Web 层用它区分「鸿蒙壳」和「安卓壳」（电容协议里两者都报 android）。
 * 例如在线更新检查在鸿蒙端必须整条关掉（版本随本地打包 rXXX 走），
 * runtime.ts 的 isHarmonyRuntime() 就是读这个字段。
 */
(globalThis as Record<string, unknown>).__meluneHarmonyOs = true;

interface HarmonyBridge {
  invoke(payload: string): string;
}

interface BridgeAck {
  ok: boolean;
  error?: string;
}

declare global {
  interface Window {
    meluneBridge?: HarmonyBridge;
    __meluneResolve?: (id: string, ok: boolean, payload: string) => void;
    __meluneEmit?: (plugin: string, event: string, payload: string) => void;
  }
}

function nativeBridge(): HarmonyBridge | undefined {
  return typeof window === 'undefined' ? undefined : window.meluneBridge;
}

function parseJson<T>(text: string, fallback: T): T {
  if (!text) {
    return fallback;
  }
  try {
    return JSON.parse(text) as T;
  } catch {
    return fallback;
  }
}

if (typeof window !== 'undefined') {
  // HarmonyOS 平台标记：样式层据此启用沉浸光感材质（ImmersiveMaterial 等价实现）
  const rootClassList = document.documentElement.classList;
  rootClassList.add('hos-immersive');
  if (/OpenHarmony|HarmonyOS/i.test(navigator.userAgent)) {
    rootClassList.add('is-harmony');
  }

  // 原生 → Web 的异步结果回写
  window.__meluneResolve = (id: string, ok: boolean, payload: string): void => {
    const resolver = pending.get(id);
    if (!resolver) {
      return;
    }
    pending.delete(id);
    if (!ok) {
      resolver.reject(new Error(payload || 'native call failed'));
      return;
    }
    resolver.resolve(parseJson<unknown>(payload, {}));
  };

  // 原生 → Web 的事件推送（timeUpdate / stateChange ...）
  window.__meluneEmit = (plugin: string, event: string, payload: string): void => {
    const entries = listeners.get(`${plugin}:${event}`);
    if (!entries) {
      return;
    }
    const data = parseJson<unknown>(payload, {});
    entries.forEach((entry) => {
      try {
        entry.callback(data);
      } catch (error) {
        console.error('[meluneBridge] listener threw', error);
      }
    });
  };
}

/**
 * 主传输通道：同源 fetch 打到 /__melune/bridge，由原生 onInterceptRequest 就地受理。
 *
 * 为什么不再用 window.meluneBridge 做主通道：
 * ArkWeb 的 javaScriptProxy 存在注册竞态，真机日志里会持续报
 *   native proxy object not found, name:meluneBridge
 * 表现为页面里 window.meluneBridge 在，但调用永远不返回，所有 HTTP 都"没网"。
 * fetch 方案不依赖注入，页面和原生是同一个 https 源，也不存在 CORS。
 */
const BRIDGE_PATH = '/__melune/bridge';
const CHUNK_PATH = '/__melune/chunk';
const MAX_INLINE_PAYLOAD = 6000;
const CHUNK_SIZE = 3000;

async function postBridge(query: string): Promise<BridgeAck> {
  const response = await fetch(`${BRIDGE_PATH}?p=${query}`, {
    method: 'GET',
    cache: 'no-store',
    headers: { 'X-Melune-Bridge': '1' },
  });
  return parseJson<BridgeAck>(await response.text(), { ok: false, error: 'empty bridge ack' });
}

async function deliver(id: string, payload: string): Promise<void> {
  const encoded = encodeURIComponent(payload);

  if (encoded.length <= MAX_INLINE_PAYLOAD) {
    const ack = await postBridge(encoded);
    if (ack.ok === false) {
      pending.delete(id);
      throw new Error(ack.error || 'bridge rejected');
    }
    return;
  }

  // 超大 payload（如批量上传体）切成小段顺序发送，原生拼回后统一受理
  const total = Math.ceil(encoded.length / CHUNK_SIZE);
  for (let index = 0; index < total; index++) {
    const piece = encoded.slice(index * CHUNK_SIZE, (index + 1) * CHUNK_SIZE);
    const response = await fetch(
      `${CHUNK_PATH}?id=${id}&i=${index}&n=${total}&d=${piece}`,
      { method: 'GET', cache: 'no-store', headers: { 'X-Melune-Bridge': '1' } },
    );
    const ack = parseJson<BridgeAck>(await response.text(), { ok: false, error: 'empty bridge ack' });
    if (ack.ok === false) {
      pending.delete(id);
      throw new Error(ack.error || 'bridge chunk rejected');
    }
  }
}

function invoke<T>(plugin: string, method: string, options?: unknown): Promise<T> {
  const id = `c${++sequence}`;
  const payload = JSON.stringify({ id, plugin, method, options: options ?? {} });
  return new Promise<T>((resolve, reject) => {
    pending.set(id, { resolve: resolve as (value: unknown) => void, reject });
    deliver(id, payload).catch((error) => {
      pending.delete(id);
      reject(error instanceof Error ? error : new Error(String(error)));
    });
  });
}

/** 与原版 @capacitor/core 的导出对齐 */
export const Capacitor = {
  isNativePlatform: (): boolean => true,
  getPlatform: (): string => 'android',
  isPluginAvailable: (): boolean => true,
  convertFileSrc: (path: string): string => path,
  Plugins: {} as Record<string, unknown>,
};

/**
 * 返回一个 Proxy：任何方法调用都转成一次 invoke；
 * addListener 额外把回调登记进 listeners，等同原版的事件订阅语义。
 */
export function registerPlugin<T extends object>(name: string): T {
  return new Proxy({} as T, {
    get(_target: T, property: string | symbol): unknown {
      if (typeof property !== 'string') {
        return undefined;
      }
      if (property === 'addListener') {
        return (eventName: string, callback: (data: unknown) => void): Promise<PluginListenerHandle> => {
          const key = `${name}:${eventName}`;
          const entries = listeners.get(key) ?? new Set<ListenerEntry>();
          const entry: ListenerEntry = { callback };
          entries.add(entry);
          listeners.set(key, entries);
          invoke(name, 'addListener', { eventName }).catch(() => undefined);
          return Promise.resolve({
            remove: async (): Promise<void> => {
              entries.delete(entry);
              await invoke(name, 'removeListener', { eventName }).catch(() => undefined);
            },
          });
        };
      }
      if (property === 'removeAllListeners') {
        return async (): Promise<void> => {
          listeners.forEach((entries) => {
            entries.clear();
          });
        };
      }
      if (property === 'toJSON') {
        return (): Record<string, never> => ({});
      }
      return (options?: unknown): Promise<unknown> => invoke(name, property, options);
    },
  }) as T;
}

/** 少数插件会继承 WebPlugin；这里给一个最小实现兜底 */
export class WebPlugin {
  protected listeners: Record<string, ListenerEntry[]> = {};

  addListener(eventName: string, callback: (data: unknown) => void): Promise<PluginListenerHandle> {
    const list = this.listeners[eventName] ?? [];
    list.push({ callback });
    this.listeners[eventName] = list;
    return Promise.resolve({
      remove: async (): Promise<void> => {
        this.listeners[eventName] = (this.listeners[eventName] ?? []).filter((item) => item.callback !== callback);
      },
    });
  }

  notifyListeners(eventName: string, data: unknown): void {
    (this.listeners[eventName] ?? []).forEach((item) => item.callback(data));
  }
}

export class CapacitorException extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'CapacitorException';
  }
}
