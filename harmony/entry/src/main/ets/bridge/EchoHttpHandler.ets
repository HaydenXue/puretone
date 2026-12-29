import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BridgeEmitter } from './BridgeTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'EchoHttp';

/** 与 src/native/echoHttp.ts 的 NativeHttpRequestOptions 对齐 */
interface NativeHttpRequestOptions {
  requestId: string;
  method: string;
  url: string;
  headers: Record<string, string>;
  body?: string;
  bodyEncoding?: string;
  responseType?: string;
  connectTimeoutMs?: number;
  readTimeoutMs?: number;
  callTimeoutMs?: number;
  followRedirects?: boolean;
}

/** 与 src/native/echoHttp.ts 的 NativeHttpResponse 对齐 */
interface NativeHttpResponse {
  status: number;
  url: string;
  headers: Record<string, string>;
  setCookies: string[];
  body: string;
  bodyEncoding: string;
}

/**
 * EchoHttp 插件的鸿蒙实现。
 *
 * 原作需要原生 HTTP 而不是 fetch，主要是为了：绕过 CORS、拿到 set-cookie、
 * 以及处理酷狗接口返回的 GBK 字节流。鸿蒙侧用 @kit.NetworkKit 的 http 模块，
 * 二进制响应统一按 base64 回传，由 Web 侧自行解码。
 */
export class EchoHttpHandler {
  private emitter: BridgeEmitter | null = null;

  setEmitter(emitter: BridgeEmitter): void {
    this.emitter = emitter;
  }

  async handle(method: string, options: Record<string, Object>): Promise<string> {
    if (method === 'request') {
      return await this.request(options);
    }
    if (method === 'cancel') {
      // http 模块的单次请求无法中途取消，这里只做语义应答
      return JSON.stringify({ cancelled: true });
    }
    return '{}';
  }

  private mapMethod(method: string): http.RequestMethod {
    switch (method) {
      case 'POST':
        return http.RequestMethod.POST;
      case 'PUT':
        return http.RequestMethod.PUT;
      case 'DELETE':
        return http.RequestMethod.DELETE;
      case 'HEAD':
        return http.RequestMethod.HEAD;
      case 'OPTIONS':
        return http.RequestMethod.OPTIONS;
      case 'TRACE':
        return http.RequestMethod.TRACE;
      case 'CONNECT':
        return http.RequestMethod.CONNECT;
      default:
        return http.RequestMethod.GET;
    }
  }

  private async request(options: Record<string, Object>): Promise<string> {
    const url: string = options['url'] as string;
    const method: string = options['method'] === undefined ? 'GET' : options['method'] as string;
    const bodyEncoding: string = options['bodyEncoding'] === undefined ? 'utf8' : options['bodyEncoding'] as string;
    const responseType: string = options['responseType'] === undefined ? 'text' : options['responseType'] as string;
    const wantBinary: boolean = responseType === 'arraybuffer' || responseType === 'base64';
    const header: Record<string, string> = options['headers'] === undefined
      ? {} : options['headers'] as Record<string, string>;

    const request: http.HttpRequest = http.createHttp();

    const connectTimeout: number = options['connectTimeoutMs'] === undefined
      ? 15000 : options['connectTimeoutMs'] as number;
    const readTimeout: number = options['readTimeoutMs'] === undefined
      ? 30000 : options['readTimeoutMs'] as number;

    const requestOptions: http.HttpRequestOptions = {
      method: this.mapMethod(method),
      header: header,
      expectDataType: wantBinary ? http.HttpDataType.ARRAY_BUFFER : http.HttpDataType.STRING,
      connectTimeout: connectTimeout,
      readTimeout: readTimeout,
      usingCache: false
    };

    // 请求体：utf8 直接传字符串，base64 先解成字节
    if (options['body'] !== undefined) {
      const rawBody: string = options['body'] as string;
      if (rawBody.length > 0) {
        if (bodyEncoding === 'base64') {
          const helper: util.Base64Helper = new util.Base64Helper();
          const bytes: Uint8Array = helper.decodeSync(rawBody);
          requestOptions.extraData = bytes.buffer as ArrayBuffer;
        } else {
          requestOptions.extraData = rawBody;
        }
      }
    }

    try {
      hilog.info(DOMAIN, TAG, 'req %{public}s %{public}s', method, url);
      const response: http.HttpResponse = await request.request(url, requestOptions);
      hilog.info(DOMAIN, TAG, 'res %{public}d %{public}s', response.responseCode, url);
      if (url.indexOf('/v5/url') >= 0 || url.indexOf('/audio') >= 0) {
        const text: string = typeof response.result === 'string' ? response.result : '<binary>';
        hilog.info(DOMAIN, TAG, 'body %{public}s', text.substring(0, Math.min(400, text.length)));
      }
      const payload: NativeHttpResponse = this.toPayload(response, url, wantBinary);
      return JSON.stringify(payload);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'request failed: %{public}s %{public}s', url, err.message);
      throw new Error(err.message);
    } finally {
      request.destroy();
    }
  }

  private toPayload(response: http.HttpResponse, url: string, wantBinary: boolean): NativeHttpResponse {
    const headers: Record<string, string> = {};
    const rawHeader: Object = response.header;
    const headerKeys: string[] = Object.keys(rawHeader);
    const setCookies: string[] = [];
    for (const key of headerKeys) {
      const value: string = (rawHeader as Record<string, string>)[key];
      headers[key] = value;
      if (key.toLowerCase() === 'set-cookie') {
        setCookies.push(value);
      }
    }

    let bodyText: string = '';
    let bodyKind: string = 'utf8';
    if (wantBinary) {
      if (response.result instanceof ArrayBuffer) {
        const helper: util.Base64Helper = new util.Base64Helper();
        bodyText = helper.encodeToStringSync(new Uint8Array(response.result));
        bodyKind = 'base64';
      } else {
        bodyText = response.result as string;
      }
    } else {
      bodyText = response.result as string;
    }

    const payload: NativeHttpResponse = {
      status: response.responseCode,
      url: url,
      headers: headers,
      setCookies: setCookies,
      body: bodyText,
      bodyEncoding: bodyKind
    };
    return payload;
  }
}
