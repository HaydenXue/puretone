import type { LyricLine } from '@/types/music';

/**
 * Matches lyric metadata / production credit / copyright boilerplate lines
 * (e.g. `作词：xxx`, `缩混师：唐瑜`, `母带师：唐瑜`, `发行公司：...`, `Produced by ...`)
 * inspired by Coda's pure-lyrics filter so playback screens stay clean and lyrical.
 */
const CREDIT_PREFIX_RE =
  /^(?:作词|词|作曲|曲|词曲|填词|编曲|制作人|制作|监制|出品人|出品方|出品|策划|企划|统筹|推广|营销|宣传|发行公司|发行方|发行|厂牌|版权|版权方|版权声明|鸣谢|鸣谢单位|视觉|封面|封面设计|设计|录音师|录音棚|录音室|录音|混音师|混音|缩混师|缩混|母带师|母带处理|母带工程师|母带|人声编辑|人声录制|配唱制作人|配唱|声乐指导|和声编写|和声|合声编写|合声|和音|伴唱|吉他|木吉他|电吉他|贝斯|鼓|架子鼓|键盘|钢琴|弦乐编写|弦乐监制|弦乐|小提琴|大提琴|笛子|箫|古筝|琵琶|二胡|唢呐|萨克斯|贝司|音乐总监|执行制作|项目统筹|艺人统筹|OP|SP|Lyrics?(?:\s+by)?|Composed(?:\s+by)?|Music(?:\s+by)?|Arranged(?:\s+by)?|Arrangement|Produced(?:\s+by)?|Producer|Mixed(?:\s+by)?|Mixing|Mastered(?:\s+by)?|Mastering|Recorded(?:\s+by)?|Vocal|Chorus|Guitar|Bass|Drums|Piano|Strings|Published(?:\s+by)?|Copyright)\s*[:：\-—/]/i;

const COPYRIGHT_BOILERPLATE_RE =
  /(?:未经许可|不得翻唱|不得以任何方式|版权所有|本作品声明|著作权|词曲版权|独家版权|QQ音乐|网易云音乐|酷狗音乐|腾讯音乐人|索尼音乐|环球音乐|华纳音乐|太合麦田|摩登天空|滚石唱片|杰威尔音乐)/i;

const TITLE_ARTIST_HEADER_RE = /^[^，。！？,.!?]{1,28}\s*[-—–]\s*[^，。！？,.!?]{1,28}$/;

export function isLyricCreditMetadataLine(text: string, lineIndex = 0, totalLines = 10): boolean {
  const clean = String(text || '').trim();
  if (!clean) return false;
  if (CREDIT_PREFIX_RE.test(clean)) return true;
  if (COPYRIGHT_BOILERPLATE_RE.test(clean) && clean.length <= 64) return true;
  // First line matching "Title - Artist" header in LRC/KRC files
  if (lineIndex === 0 && totalLines >= 4 && TITLE_ARTIST_HEADER_RE.test(clean) && !/[，。！？,.!?]/.test(clean)) {
    return true;
  }
  return false;
}

/**
 * Filters out credit/metadata lines from a lyric timeline while preserving at least
 * 2 genuine lyric lines (if filtering would wipe everything, returns original lines untouched).
 */
export function filterLyricCreditLines(lines: readonly LyricLine[], enabled = true): LyricLine[] {
  if (!enabled || !Array.isArray(lines) || lines.length <= 2) {
    return Array.isArray(lines) ? [...lines] : [];
  }
  const total = lines.length;
  const kept: LyricLine[] = [];
  for (let i = 0; i < total; i += 1) {
    const line = lines[i];
    // Only strip credits near the intro/outro or explicit labelled credit lines anywhere
    const isEdge = i < 14 || i >= total - 5;
    if (isLyricCreditMetadataLine(line.text, i, total) && (isEdge || CREDIT_PREFIX_RE.test(String(line.text || '').trim()))) {
      continue;
    }
    kept.push(line);
  }
  return kept.length >= 2 ? kept : [...lines];
}
