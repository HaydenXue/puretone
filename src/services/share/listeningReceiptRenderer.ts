export type ReceiptPeriod = 'today' | 'week' | 'all';
export type ReceiptPaperTone = 'paper' | 'noir';

export interface ListeningReceiptTrack {
  title: string;
  artist: string;
  plays: number;
  durationSec?: number;
}

export interface ListeningReceiptOptions {
  period: ReceiptPeriod;
  tone?: ReceiptPaperTone;
  listenerName?: string;
  tracks: ListeningReceiptTrack[];
  totalPlays: number;
  totalMinutes: number;
  topArtist?: string;
  date?: Date;
  scale?: number;
}

function truncateReceiptText(ctx: CanvasRenderingContext2D, text: string, maxW: number): string {
  if (ctx.measureText(text).width <= maxW) return text;
  let out = text;
  while (out.length > 1 && ctx.measureText(`${out}…`).width > maxW) {
    out = out.slice(0, -1);
  }
  return `${out}…`;
}

function drawReceiptBarcode(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  seed: string,
  color: string,
) {
  let hash = 2166136261;
  for (let i = 0; i < seed.length; i += 1) {
    hash ^= seed.charCodeAt(i);
    hash = Math.imul(hash, 16777619);
  }
  ctx.save();
  ctx.fillStyle = color;
  let cursor = x;
  let idx = 0;
  while (cursor < x + w - 4) {
    hash ^= hash << 13;
    hash ^= hash >>> 17;
    hash ^= hash << 5;
    const bar = ((Math.abs(hash) + idx) % 3) * 2 + 2;
    const gap = ((Math.abs(hash >> 2) + idx) % 2) * 2 + 3;
    if (cursor + bar <= x + w) {
      ctx.fillRect(cursor, y, bar, h);
    }
    cursor += bar + gap;
    idx += 1;
  }
  ctx.restore();
}

export function formatReceiptPeriodTitle(period: ReceiptPeriod): string {
  if (period === 'today') return 'TODAY · 今日听歌小票';
  if (period === 'week') return 'LAST 7 DAYS · 本周听歌小票';
  return 'ALL TIME · 常听精选小票';
}

export async function renderListeningReceiptToCanvas(
  canvas: HTMLCanvasElement,
  options: ListeningReceiptOptions,
): Promise<void> {
  const items = options.tracks.slice(0, 8);
  const W = 1080;
  const rowH = 86;
  const H = Math.max(1320, 740 + items.length * rowH + 340);
  const scale = Math.max(0.35, Math.min(1, options.scale ?? 1));
  const targetW = Math.round(W * scale);
  const targetH = Math.round(H * scale);
  if (canvas.width !== targetW) canvas.width = targetW;
  if (canvas.height !== targetH) canvas.height = targetH;

  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('Canvas 2D unavailable');

  const isNoir = options.tone === 'noir';
  const paperBg = isNoir ? '#15171e' : '#faf7f0';
  const outerBg = isNoir ? '#090a0e' : '#e6e2d8';
  const ink = isNoir ? '#f5f4f0' : '#1b1a17';
  const muted = isNoir ? 'rgba(245, 244, 240, 0.56)' : '#6d685f';
  const ruleColor = isNoir ? 'rgba(255, 255, 255, 0.18)' : 'rgba(27, 26, 23, 0.22)';
  const mono = '"SF Mono", "JetBrains Mono", Consolas, "PingFang SC", monospace';
  const sans = '-apple-system, "PingFang SC", "Noto Sans SC", sans-serif';

  ctx.save();
  ctx.setTransform(scale, 0, 0, scale, 0, 0);
  ctx.fillStyle = outerBg;
  ctx.fillRect(0, 0, W, H);

  // Serrated thermal paper slip
  const px = 94;
  const py = 72;
  const pw = W - px * 2;
  const ph = H - py * 2;
  const toothW = 24;
  const toothH = 14;

  ctx.save();
  ctx.shadowColor = isNoir ? 'rgba(0, 0, 0, 0.65)' : 'rgba(20, 18, 12, 0.18)';
  ctx.shadowBlur = 42;
  ctx.shadowOffsetY = 18;
  ctx.beginPath();
  ctx.moveTo(px, py + toothH);
  for (let x = px; x < px + pw; x += toothW) {
    ctx.lineTo(x + toothW / 2, py);
    ctx.lineTo(Math.min(px + pw, x + toothW), py + toothH);
  }
  ctx.lineTo(px + pw, py + ph - toothH);
  for (let x = px + pw; x > px; x -= toothW) {
    ctx.lineTo(x - toothW / 2, py + ph);
    ctx.lineTo(Math.max(px, x - toothW), py + ph - toothH);
  }
  ctx.closePath();
  ctx.fillStyle = paperBg;
  ctx.fill();
  ctx.restore();

  const drawRule = (y: number, solid = false) => {
    ctx.save();
    ctx.strokeStyle = ruleColor;
    ctx.lineWidth = solid ? 2.5 : 2;
    if (!solid) ctx.setLineDash([8, 7]);
    ctx.beginPath();
    ctx.moveTo(px + 54, y);
    ctx.lineTo(px + pw - 54, y);
    ctx.stroke();
    ctx.restore();
  };

  const now = options.date || new Date();
  const dateStr = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')} ${String(now.getHours()).padStart(2, '0')}:${String(now.getMinutes()).padStart(2, '0')}`;
  const orderId = String(1000 + ((now.getDate() * 73 + options.totalPlays * 17) % 8999));

  // Header
  ctx.textAlign = 'center';
  ctx.textBaseline = 'top';
  ctx.fillStyle = ink;
  ctx.font = `800 50px ${mono}`;
  ctx.fillText('MELUNE RECEIPT', W / 2, py + 62);

  ctx.fillStyle = muted;
  ctx.font = `600 24px ${sans}`;
  ctx.fillText(formatReceiptPeriodTitle(options.period), W / 2, py + 126);

  drawRule(py + 178, false);

  ctx.textAlign = 'left';
  ctx.font = `500 22px ${mono}`;
  ctx.fillStyle = muted;
  ctx.fillText(`ORDER #${orderId}`, px + 56, py + 198);
  ctx.fillText(`LISTENER: ${(options.listenerName || 'MELUNE USER').toUpperCase()}`, px + 56, py + 232);
  ctx.textAlign = 'right';
  ctx.fillText(dateStr, px + pw - 56, py + 198);
  if (options.topArtist) {
    ctx.fillText(truncateReceiptText(ctx, `TOP: ${options.topArtist}`, 380), px + pw - 56, py + 232);
  }

  drawRule(py + 278, true);

  // Column labels
  ctx.textAlign = 'left';
  ctx.fillStyle = muted;
  ctx.font = `700 20px ${mono}`;
  ctx.fillText('NO.', px + 56, py + 296);
  ctx.fillText('TRACK / ARTIST', px + 132, py + 296);
  ctx.textAlign = 'right';
  ctx.fillText('PLAYS', px + pw - 56, py + 296);

  drawRule(py + 332, false);

  let y = py + 356;
  if (!items.length) {
    ctx.textAlign = 'center';
    ctx.fillStyle = muted;
    ctx.font = `500 28px ${sans}`;
    ctx.fillText('还没有听歌记录，快去播放几首喜欢的歌吧', W / 2, y + 60);
    y += 180;
  } else {
    items.forEach((item, idx) => {
      ctx.textAlign = 'left';
      ctx.fillStyle = muted;
      ctx.font = `700 25px ${mono}`;
      ctx.fillText(String(idx + 1).padStart(2, '0'), px + 56, y + 6);

      ctx.fillStyle = ink;
      ctx.font = `700 29px ${sans}`;
      ctx.fillText(truncateReceiptText(ctx, item.title, pw - 320), px + 132, y);

      ctx.fillStyle = muted;
      ctx.font = `500 22px ${sans}`;
      ctx.fillText(truncateReceiptText(ctx, item.artist || '未知歌手', pw - 320), px + 132, y + 40);

      ctx.textAlign = 'right';
      ctx.fillStyle = ink;
      ctx.font = `700 26px ${mono}`;
      ctx.fillText(`${Math.max(1, item.plays)}×`, px + pw - 56, y + 12);

      y += rowH;
    });
  }

  drawRule(y + 12, true);
  y += 38;

  // Totals summary
  const hrs = Math.floor(options.totalMinutes / 60);
  const remMin = options.totalMinutes % 60;
  const durLabel = hrs > 0 ? `${hrs}H ${remMin}M` : `${Math.max(0, options.totalMinutes)} MIN`;

  ctx.textAlign = 'left';
  ctx.fillStyle = ink;
  ctx.font = `700 26px ${mono}`;
  ctx.fillText('ITEM COUNT', px + 56, y);
  ctx.textAlign = 'right';
  ctx.fillText(`${options.totalPlays} TRACKS`, px + pw - 56, y);

  y += 42;
  ctx.textAlign = 'left';
  ctx.fillText('LISTENING TIME', px + 56, y);
  ctx.textAlign = 'right';
  ctx.fillText(durLabel, px + pw - 56, y);

  drawRule(y + 52, false);
  y += 78;

  // Barcode & authentic footer
  const bcW = 460;
  drawReceiptBarcode(ctx, (W - bcW) / 2, y, bcW, 74, `${orderId}-${options.totalPlays}-${items[0]?.title || 'melune'}`, ink);
  y += 96;

  ctx.textAlign = 'center';
  ctx.fillStyle = ink;
  ctx.font = `700 22px ${mono}`;
  ctx.fillText('THANK YOU FOR LISTENING', W / 2, y);
  ctx.fillStyle = muted;
  ctx.font = `500 20px ${sans}`;
  ctx.fillText('弥音 MELUNE · 纯净无广告音乐播放器', W / 2, y + 36);

  ctx.restore();
}

export async function renderListeningReceiptToDataUrl(options: ListeningReceiptOptions): Promise<string> {
  const canvas = document.createElement('canvas');
  await renderListeningReceiptToCanvas(canvas, options);
  return canvas.toDataURL('image/png');
}
