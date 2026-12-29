/**
 * 桥接层的数据契约。
 * Web 侧（harmony-web/capacitor-core-shim.ts）与此处必须保持一致。
 */

/** Web → 原生的一次调用请求 */
export interface BridgeRequest {
  /** 调用编号，原生回传结果时用它找回 Promise */
  id: string;
  /** 插件名：EchoSystem / EchoHttp / EchoPlayer */
  plugin: string;
  /** 方法名，与 src/native/*.ts 里的接口方法同名 */
  method: string;
  /** 参数对象 */
  options: Record<string, Object>;
}

/** javaScriptProxy 的同步应答 */
export interface BridgeAck {
  ok: boolean;
  error?: string;
}

/** 原生 → Web 的事件推送 */
export interface BridgeEmitter {
  emit(plugin: string, event: string, payload: string): void;
}

/** 安全区像素尺寸 */
export interface InsetsPayload {
  top: number;
  bottom: number;
  left: number;
  right: number;
}

/** 通知权限状态 */
export interface NotificationPermissionPayload {
  granted: boolean;
  systemEnabled: boolean;
  runtimeGranted: boolean;
}
