export interface ListenTogetherInvitePosterOptions {
  roomId: string;
  roomName: string;
  ownerName: string;
  memberCount: number;
  songTitle?: string;
  songArtist?: string;
  coverUrl?: string;
  fluidColors?: [string, string, string, string];
  scale?: number;
}

function drawRounded(ctx: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number) {
  const rr = Math.min(r, w / 2, h / 2);
  ctx.beginPath();
  ctx.moveTo(x + rr, y);
  ctx.arcTo(x + w, y, x + w, y + h, rr);
  ctx.arcTo(x + w, y + h, x, y + h, rr);
  ctx.arcTo(x, y + h, x, y, rr);
  ctx.arcTo(x, y, x + w, y, rr);
  ctx.closePath();
}

function truncateLine(ctx: CanvasRenderingContext2D, text: string, maxW: number): string {
  if (ctx.measureText(text).width <= maxW) return text;
  let out = text;
  while (out.length > 1 && ctx.measureText(`${out}…`).width > maxW) {
    out = out.slice(0, -1);
  }
  return `${out}…`;
}

function loadInviteCover(url?: string): Promise<HTMLImageElement | null> {
  const clean = String(url || '').trim();
  if (!clean) return Promise.resolve(null);
  return new Promise((resolve) => {
    const img = new Image();
    img.crossOrigin = 'anonymous';
    img.decoding = 'async';
    const timer = setTimeout(() => resolve(null), 3000);
    img.onload = () => {
      clearTimeout(timer);
      resolve(img);
    };
    img.onerror = () => {
      clearTimeout(timer);
      resolve(null);
    };
    img.src = clean.replace('/240/', '/480/');
  });
}

export async function renderListenTogetherInvitePoster(
  canvas: HTMLCanvasElement,
  options: ListenTogetherInvitePosterOptions,
): Promise<void> {
  const W = 1080;
  const H = 1440;
  const scale = Math.max(0.35, Math.min(1, options.scale ?? 1));
  canvas.width = Math.round(W * scale);
  canvas.height = Math.round(H * scale);
  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('Canvas 2D unavailable');

  const coverImg = await loadInviteCover(options.coverUrl);
  const colors = options.fluidColors || ['#243b82', '#3d2152', '#0f162e', '#1a1230'];
  const sans = '-apple-system, "PingFang SC", "Noto Sans SC", sans-serif';
  const mono = '"SF Mono", "JetBrains Mono", Consolas, monospace';

  ctx.save();
  ctx.setTransform(scale, 0, 0, scale, 0, 0);

  // Atmospheric deep liquid-glass gradient
  const bg = ctx.createLinearGradient(0, 0, W, H);
  bg.addColorStop(0, colors[0]);
  bg.addColorStop(0.48, colors[1]);
  bg.addColorStop(1, '#090b14');
  ctx.fillStyle = bg;
  ctx.fillRect(0, 0, W, H);

  // Ambient spotlight orbs
  const orb = ctx.createRadialGradient(W * 0.5, 420, 40, W * 0.5, 420, 560);
  orb.addColorStop(0, 'rgba(255, 255, 255, 0.14)');
  orb.addColorStop(1, 'rgba(0, 0, 0, 0)');
  ctx.fillStyle = orb;
  ctx.fillRect(0, 0, W, H);

  // Inner Liquid Glass Card
  const cx = 68;
  const cy = 76;
  const cw = W - cx * 2;
  const ch = H - cy * 2;
  ctx.save();
  ctx.shadowColor = 'rgba(0, 0, 0, 0.45)';
  ctx.shadowBlur = 48;
  ctx.shadowOffsetY = 20;
  drawRounded(ctx, cx, cy, cw, ch, 46);
  ctx.fillStyle = 'rgba(16, 19, 32, 0.72)';
  ctx.fill();
  ctx.restore();

  drawRounded(ctx, cx, cy, cw, ch, 46);
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.22)';
  ctx.lineWidth = 2;
  ctx.stroke();

  // Top live pulse badge
  ctx.fillStyle = 'rgba(16, 185, 129, 0.18)';
  drawRounded(ctx, W / 2 - 190, cy + 54, 380, 52, 26);
  ctx.fill();
  ctx.fillStyle = '#34d399';
  ctx.beginPath();
  ctx.arc(W / 2 - 150, cy + 80, 8, 0, Math.PI * 2);
  ctx.fill();

  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  ctx.fillStyle = '#e6fff5';
  ctx.font = `700 23px ${sans}`;
  ctx.fillText(`此刻一起听 · ${Math.max(1, options.memberCount)} 人在线`, W / 2 + 12, cy + 81);

  // Spinning vinyl emerging behind square album jacket
  const artS = 390;
  const artX = W / 2 - artS / 2 - 58;
  const artY = cy + 160;
  const discR = artS * 0.46;
  const discCx = artX + artS + 26;
  const discCy = artY + artS / 2;

  ctx.save();
  ctx.fillStyle = '#0d0e14';
  ctx.beginPath();
  ctx.arc(discCx, discCy, discR, 0, Math.PI * 2);
  ctx.fill();
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.12)';
  ctx.lineWidth = 2;
  for (let r = discR * 0.48; r <= discR * 0.92; r += 22) {
    ctx.beginPath();
    ctx.arc(discCx, discCy, r, 0, Math.PI * 2);
    ctx.stroke();
  }
  ctx.fillStyle = colors[0];
  ctx.beginPath();
  ctx.arc(discCx, discCy, discR * 0.3, 0, Math.PI * 2);
  ctx.fill();
  ctx.fillStyle = '#090b12';
  ctx.beginPath();
  ctx.arc(discCx, discCy, 14, 0, Math.PI * 2);
  ctx.fill();
  ctx.restore();

  // Album cover jacket
  ctx.save();
  ctx.shadowColor = 'rgba(0, 0, 0, 0.55)';
  ctx.shadowBlur = 42;
  ctx.shadowOffsetY = 18;
  drawRounded(ctx, artX, artY, artS, artS, 32);
  ctx.fillStyle = '#1b2238';
  ctx.fill();
  ctx.restore();

  ctx.save();
  drawRounded(ctx, artX, artY, artS, artS, 32);
  ctx.clip();
  if (coverImg) {
    ctx.drawImage(coverImg, artX, artY, artS, artS);
  } else {
    const fg = ctx.createLinearGradient(artX, artY, artX + artS, artY + artS);
    fg.addColorStop(0, colors[0]);
    fg.addColorStop(1, '#12182b');
    ctx.fillStyle = fg;
    ctx.fillRect(artX, artY, artS, artS);
  }
  ctx.restore();

  // Room title + host + current track
  ctx.textAlign = 'center';
  ctx.textBaseline = 'top';
  ctx.fillStyle = '#ffffff';
  ctx.font = `800 46px ${sans}`;
  ctx.fillText(truncateLine(ctx, options.roomName, cw - 120), W / 2, artY + artS + 48);

  ctx.fillStyle = 'rgba(255, 255, 255, 0.68)';
  ctx.font = `500 27px ${sans}`;
  ctx.fillText(truncateLine(ctx, `房主 · ${options.ownerName || '弥音听友'}`, cw - 120), W / 2, artY + artS + 112);

  if (options.songTitle) {
    ctx.fillStyle = 'rgba(255, 255, 255, 0.9)';
    ctx.font = `600 28px ${sans}`;
    const playingText = `正在播放：${options.songTitle}${options.songArtist ? ` - ${options.songArtist}` : ''}`;
    ctx.fillText(truncateLine(ctx, playingText, cw - 120), W / 2, artY + artS + 166);
  }

  // Giant Monospace Room ID Invite Pill
  const pillW = 680;
  const pillH = 148;
  const pillX = (W - pillW) / 2;
  const pillY = cy + ch - 348;
  drawRounded(ctx, pillX, pillY, pillW, pillH, 30);
  ctx.fillStyle = 'rgba(255, 255, 255, 0.1)';
  ctx.fill();
  ctx.strokeStyle = 'rgba(255, 255, 255, 0.24)';
  ctx.lineWidth = 2;
  ctx.stroke();

  ctx.fillStyle = 'rgba(255, 255, 255, 0.56)';
  ctx.font = `700 21px ${mono}`;
  ctx.fillText('ROOM ID · 房间直达号', W / 2, pillY + 24);

  ctx.fillStyle = '#ffffff';
  ctx.font = `800 54px ${mono}`;
  ctx.fillText(truncateLine(ctx, options.roomId, pillW - 48), W / 2, pillY + 66);

  // Join instructions + MELUNE footer
  ctx.fillStyle = 'rgba(255, 255, 255, 0.68)';
  ctx.font = `500 23px ${sans}`;
  ctx.fillText('打开弥音「一起听」或酷狗概念版，输入房号即可同频听歌', W / 2, pillY + pillH + 38);

  ctx.fillStyle = 'rgba(255, 255, 255, 0.45)';
  ctx.font = `700 22px ${mono}`;
  ctx.fillText('MELUNE · LISTEN TOGETHER', W / 2, cy + ch - 72);

  ctx.restore();
}

export async function renderListenTogetherInviteDataUrl(
  options: ListenTogetherInvitePosterOptions,
): Promise<string> {
  const canvas = document.createElement('canvas');
  await renderListenTogetherInvitePoster(canvas, options);
  return canvas.toDataURL('image/png');
}
