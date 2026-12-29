export interface FxRequest {
  srcPath: string;
  dstPath: string;
  irPath: string;
  bands: number[];
  wetMix: number;
  pcmCachePath: string;
}

export interface HeadRequest extends FxRequest {
  /** 当前播放位置，头段从这往前 leadMs 开始渲染 */
  positionMs: number;
  /** 头段要覆盖多长（毫秒），默认 12000 */
  leadMs: number;
  /** 整首 PCM 缓存：已经完整解过就直接复用，省掉解码这一步 */
  fullPcmPath?: string;
  /** 原始文件真实时长（毫秒，播放器给的）：撑满成品文件长度用，缺了会歌变短 */
  totalMs?: number;
}

export interface FxResult {
  ok: boolean;
  /** 被新一轮即时渲染打断（后台补齐常见），不算失败 */
  cancelled?: boolean;
  error: string;
  sampleRate: number;
  channels: number;
  durationMs: number;
  fromFrame: number;
  toFrame: number;
  totalFrames: number;
  /** 头段渲染完 native 已自己排队补齐整首，调用方不要再调 processRest（会双写同一文件） */
  autoFill?: boolean;
}

export interface CacheRequest {
  srcPath: string;
  pcmCachePath: string;
}

export interface CacheResult {
  ok: boolean;
  error: string;
  sampleRate: number;
  channels: number;
  frames: number;
}

export const processFile: (req: FxRequest) => Promise<FxResult>;

/** 头段快渲染：只处理当前位置往后的几十秒，几秒内就能换源听效果 */
export const processHead: (req: HeadRequest) => Promise<FxResult>;

/** 后台补齐整首：不换源，只把成品文件剩下的部分填满 */
export const processRest: (req: FxRequest) => Promise<FxResult>;

export const prepareCache: (req: CacheRequest) => Promise<CacheResult>;
