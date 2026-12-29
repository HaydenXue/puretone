/**
 * 原生歌词时间轴（LyricTimeline）
 *
 * 为什么要放在原生侧：
 *   Web 里的歌词推进靠 requestAnimationFrame / setInterval，App 退到后台或息屏后
 *   ArkWeb 的 JS 定时器会被节流甚至完全停摆，锁屏歌卡片、实况窗的歌词就"卡在上一句"。
 *   AVPlayer 的 timeUpdate 是原生回调（约 100ms 一次），只要还在放歌就一定会来，
 *   所以把"当前该显示哪一句"这件事搬到原生：Web 只负责在歌词加载完成后把整条时间轴
 *   交下来一次，之后逐行推进全部由原生二分查找完成。
 *
 * 数据来自 Web 的 ParsedLyrics.lines（startMs / text / translation），
 * 空行（前奏、间奏、纯音乐段落）直接丢弃，遇到时保持上一句不变，观感更接近主流播放器。
 */

export interface LyricLineRec {
  startMs: number;
  text: string;
}

const LOOK_AHEAD_MS: number = 120;

export class LyricTimeline {
  private lines: LyricLineRec[] = [];
  private offsetMs: number = 0;
  private lastIndex: number = -1;

  setLines(lines: LyricLineRec[], offsetMs: number): void {
    // 保证按时间升序（Web 侧本来就是有序的，这里兜一层底）
    const sorted: LyricLineRec[] = lines.slice();
    sorted.sort((a: LyricLineRec, b: LyricLineRec) => a.startMs - b.startMs);
    this.lines = sorted;
    this.offsetMs = offsetMs;
    this.lastIndex = -1;
  }

  clear(): void {
    this.lines = [];
    this.offsetMs = 0;
    this.lastIndex = -1;
  }

  get size(): number {
    return this.lines.length;
  }

  get offset(): number {
    return this.offsetMs;
  }

  /**
   * 返回 posMs 时刻应显示的歌词行；没有匹配行（还没到第一句）时返回空串。
   * 用二分找"最后一条 startMs <= 目标时刻"的行，O(log n)，100ms 一次也没有压力。
   */
  lineAt(posMs: number): string {
    const index: number = this.indexAt(posMs);
    if (index < 0) {
      return '';
    }
    return this.lines[index].text;
  }

  indexAt(posMs: number): number {
    const count: number = this.lines.length;
    if (count === 0) {
      return -1;
    }
    const target: number = posMs - this.offsetMs + LOOK_AHEAD_MS;
    let lo: number = 0;
    let hi: number = count - 1;
    let ans: number = -1;
    while (lo <= hi) {
      const mid: number = (lo + hi) >> 1;
      if (this.lines[mid].startMs <= target) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    this.lastIndex = ans;
    return ans;
  }

  /** 当前行之后的一句（实况窗展开态有时要显示"下一句"） */
  nextLineAt(posMs: number): string {
    const index: number = this.indexAt(posMs);
    const next: number = index + 1;
    if (next >= 0 && next < this.lines.length) {
      return this.lines[next].text;
    }
    return '';
  }
}
