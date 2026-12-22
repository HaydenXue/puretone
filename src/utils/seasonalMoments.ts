import type { EffectiveLocale } from '@/i18n';

export type SeasonalMomentId =
  | 'new-year'
  | 'lunar-eve'
  | 'spring-festival'
  | 'lantern-festival'
  | 'lichun'
  | 'qingming'
  | 'duanwu'
  | 'qixi'
  | 'mid-autumn'
  | 'winter-solstice'
  | 'christmas-eve'
  | 'christmas'
  | 'new-year-eve';

export interface SeasonalMoment {
  id: SeasonalMomentId;
  badge: string;
  greeting: string;
  posterStamp: string;
}

interface SeasonalMomentCopy {
  id: SeasonalMomentId;
  zhCN: { badge: string; greeting: string; posterStamp: string };
  zhTW: { badge: string; greeting: string; posterStamp: string };
  en: { badge: string; greeting: string; posterStamp: string };
}

const MOMENT_TABLE: Record<SeasonalMomentId, SeasonalMomentCopy> = {
  'new-year': {
    id: 'new-year',
    zhCN: { badge: '元旦', greeting: '元旦快乐', posterStamp: '元旦' },
    zhTW: { badge: '元旦', greeting: '元旦快樂', posterStamp: '元旦' },
    en: { badge: 'New Year', greeting: 'Happy New Year', posterStamp: 'NEW YEAR' },
  },
  'lunar-eve': {
    id: 'lunar-eve',
    zhCN: { badge: '除夕', greeting: '除夕团圆', posterStamp: '除夕' },
    zhTW: { badge: '除夕', greeting: '除夕團圓', posterStamp: '除夕' },
    en: { badge: "Lunar Eve", greeting: "Happy Lunar New Year's Eve", posterStamp: 'LUNAR EVE' },
  },
  'spring-festival': {
    id: 'spring-festival',
    zhCN: { badge: '春节', greeting: '新春快乐', posterStamp: '春节' },
    zhTW: { badge: '春節', greeting: '新春快樂', posterStamp: '春節' },
    en: { badge: 'Spring Festival', greeting: 'Happy Lunar New Year', posterStamp: 'SPRING FESTIVAL' },
  },
  'lantern-festival': {
    id: 'lantern-festival',
    zhCN: { badge: '元宵', greeting: '元宵安康', posterStamp: '元宵' },
    zhTW: { badge: '元宵', greeting: '元宵安康', posterStamp: '元宵' },
    en: { badge: 'Lantern Festival', greeting: 'Happy Lantern Festival', posterStamp: 'LANTERN FESTIVAL' },
  },
  lichun: {
    id: 'lichun',
    zhCN: { badge: '立春', greeting: '立春顺遂', posterStamp: '立春' },
    zhTW: { badge: '立春', greeting: '立春順遂', posterStamp: '立春' },
    en: { badge: 'Start of Spring', greeting: 'Start of Spring', posterStamp: 'LICHUN' },
  },
  qingming: {
    id: 'qingming',
    zhCN: { badge: '清明', greeting: '清明安澜', posterStamp: '清明' },
    zhTW: { badge: '清明', greeting: '清明安瀾', posterStamp: '清明' },
    en: { badge: 'Qingming', greeting: 'Peaceful Qingming', posterStamp: 'QINGMING' },
  },
  duanwu: {
    id: 'duanwu',
    zhCN: { badge: '端午', greeting: '端午安康', posterStamp: '端午' },
    zhTW: { badge: '端午', greeting: '端午安康', posterStamp: '端午' },
    en: { badge: 'Dragon Boat', greeting: 'Happy Dragon Boat Festival', posterStamp: 'DUANWU' },
  },
  qixi: {
    id: 'qixi',
    zhCN: { badge: '七夕', greeting: '七夕浪漫', posterStamp: '七夕' },
    zhTW: { badge: '七夕', greeting: '七夕浪漫', posterStamp: '七夕' },
    en: { badge: 'Qixi', greeting: 'Happy Qixi', posterStamp: 'QIXI' },
  },
  'mid-autumn': {
    id: 'mid-autumn',
    zhCN: { badge: '中秋', greeting: '中秋团圆', posterStamp: '中秋' },
    zhTW: { badge: '中秋', greeting: '中秋團圓', posterStamp: '中秋' },
    en: { badge: 'Mid-Autumn', greeting: 'Happy Mid-Autumn', posterStamp: 'MID-AUTUMN' },
  },
  'winter-solstice': {
    id: 'winter-solstice',
    zhCN: { badge: '冬至', greeting: '冬至安康', posterStamp: '冬至' },
    zhTW: { badge: '冬至', greeting: '冬至安康', posterStamp: '冬至' },
    en: { badge: 'Winter Solstice', greeting: 'Warm Winter Solstice', posterStamp: 'WINTER SOLSTICE' },
  },
  'christmas-eve': {
    id: 'christmas-eve',
    zhCN: { badge: '平安夜', greeting: '平安夜喜乐', posterStamp: '平安夜' },
    zhTW: { badge: '平安夜', greeting: '平安夜喜樂', posterStamp: '平安夜' },
    en: { badge: 'Christmas Eve', greeting: 'Warm Christmas Eve', posterStamp: 'CHRISTMAS EVE' },
  },
  christmas: {
    id: 'christmas',
    zhCN: { badge: '圣诞', greeting: '圣诞快乐', posterStamp: '圣诞' },
    zhTW: { badge: '聖誕', greeting: '聖誕快樂', posterStamp: '聖誕' },
    en: { badge: 'Christmas', greeting: 'Merry Christmas', posterStamp: 'CHRISTMAS' },
  },
  'new-year-eve': {
    id: 'new-year-eve',
    zhCN: { badge: '跨年夜', greeting: '岁末平安', posterStamp: '跨年夜' },
    zhTW: { badge: '跨年夜', greeting: '歲末平安', posterStamp: '跨年夜' },
    en: { badge: "New Year's Eve", greeting: "Happy New Year's Eve", posterStamp: 'NEW YEAR EVE' },
  },
};

// 21st-century (2000-2099) astronomical solar-term day formulas (Shouxing constants, CST)
function computeLichunDay(year: number): number {
  const y = year % 100;
  let d = Math.floor(y * 0.2422 + 3.87) - Math.floor((y - 1) / 4);
  if (year === 2026) d = 4;
  return d;
}

function computeQingmingDay(year: number): number {
  const y = year % 100;
  return Math.floor(y * 0.2422 + 4.81) - Math.floor(y / 4);
}

function computeWinterSolsticeDay(year: number): number {
  const y = year % 100;
  let d = Math.floor(y * 0.2422 + 21.94) - Math.floor(y / 4);
  if (year === 2021) d = 21;
  return d;
}

let cachedChineseCalendarFmt: Intl.DateTimeFormat | null | undefined;

function getChineseCalendarFormatter(): Intl.DateTimeFormat | null {
  if (cachedChineseCalendarFmt !== undefined) return cachedChineseCalendarFmt;
  try {
    cachedChineseCalendarFmt = new Intl.DateTimeFormat('en-u-ca-chinese', {
      month: 'numeric',
      day: 'numeric',
    });
  } catch {
    cachedChineseCalendarFmt = null;
  }
  return cachedChineseCalendarFmt;
}

function readLunarMonthDay(date: Date): { month: number; day: number; isLeap: boolean } | null {
  const fmt = getChineseCalendarFormatter();
  if (!fmt) return null;
  try {
    const noon = new Date(date.getFullYear(), date.getMonth(), date.getDate(), 12, 0, 0);
    const parts = fmt.formatToParts(noon);
    const rawMonth = parts.find((p) => p.type === 'month')?.value || '';
    const rawDay = parts.find((p) => p.type === 'day')?.value || '';
    const isLeap = /bis/i.test(rawMonth);
    const month = parseInt(rawMonth.replace(/[^0-9]/g, ''), 10);
    const day = parseInt(rawDay.replace(/[^0-9]/g, ''), 10);
    if (!Number.isFinite(month) || !Number.isFinite(day) || month < 1 || month > 12 || day < 1 || day > 30) {
      return null;
    }
    return { month, day, isLeap };
  } catch {
    return null;
  }
}

function resolveMomentId(date: Date): SeasonalMomentId | null {
  const year = date.getFullYear();
  const month = date.getMonth() + 1;
  const day = date.getDate();

  // 1. Major Lunar Festivals first (Chuxi, Spring Festival, Lantern, Duanwu, Qixi, Mid-Autumn)
  const lunar = readLunarMonthDay(date);
  if (lunar && !lunar.isLeap) {
    if (lunar.month === 1 && lunar.day === 1) return 'spring-festival';
    if (lunar.month === 1 && lunar.day === 15) return 'lantern-festival';
    if (lunar.month === 5 && lunar.day === 5) return 'duanwu';
    if (lunar.month === 7 && lunar.day === 7) return 'qixi';
    if (lunar.month === 8 && lunar.day === 15) return 'mid-autumn';
    if (lunar.month === 12 && lunar.day >= 29) {
      const tomorrow = new Date(year, date.getMonth(), day + 1, 12, 0, 0);
      const nextLunar = readLunarMonthDay(tomorrow);
      if (nextLunar && !nextLunar.isLeap && nextLunar.month === 1 && nextLunar.day === 1) {
        return 'lunar-eve';
      }
    }
  }

  // 2. Fixed Gregorian moments
  if (month === 1 && day === 1) return 'new-year';
  if (month === 12 && day === 24) return 'christmas-eve';
  if (month === 12 && day === 25) return 'christmas';
  if (month === 12 && day === 31) return 'new-year-eve';

  // 3. Astronomical Solar Terms (2000-2099)
  if (year >= 2000 && year <= 2099) {
    if (month === 2 && day === computeLichunDay(year)) return 'lichun';
    if (month === 4 && day === computeQingmingDay(year)) return 'qingming';
    if (month === 12 && day === computeWinterSolsticeDay(year)) return 'winter-solstice';
  }

  return null;
}

/**
 * Returns a restrained seasonal / solar-term moment for the given date (null on ordinary days).
 * Pure on-device astronomical + ICU Chinese lunar computation with zero network or storage footprint.
 */
export function resolveSeasonalMoment(
  date: Date = new Date(),
  locale: EffectiveLocale = 'zh-CN',
): SeasonalMoment | null {
  const id = resolveMomentId(date);
  if (!id) return null;
  const entry = MOMENT_TABLE[id];
  const copy = locale === 'en' ? entry.en : locale === 'zh-TW' ? entry.zhTW : entry.zhCN;
  return {
    id,
    badge: copy.badge,
    greeting: copy.greeting,
    posterStamp: copy.posterStamp,
  };
}
