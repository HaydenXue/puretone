export type PortraitWallTab = 'playlists' | 'albums' | 'artists' | 'queue';

export interface PortraitWallTileItem {
  id: string;
  title: string;
  subtitle: string;
  coverUrl: string;
  kind: PortraitWallTab;
  shape?: 'square' | 'circle';
  queueIndex?: number;
  playlistId?: string;
  albumId?: string;
  albumName?: string;
  artistId?: string;
  artistName?: string;
  songIndex?: number;
  active?: boolean;
}

export interface PortraitWallGridSpec {
  cellSize: number;
  gap: number;
  pitchX: number;
  pitchY: number;
  virtualCols: number;
  radius: number;
}

export interface PortraitWallVisibleCell {
  col: number;
  row: number;
  itemIndex: number;
  x: number;
  y: number;
  drawSize?: number;
  scale?: number;
  item: PortraitWallTileItem;
}

/**
 * Computes responsive brick-staggered square cell geometry for the single-canvas
 * Portrait Cover Wall so 3 main columns + subtle left/right edge peeks appear across mobile screens.
 */
export function resolvePortraitWallGridSpec(
  viewportWidth: number,
  gapPx = 8,
  itemCount = 1,
): PortraitWallGridSpec {
  const safeW = Math.max(240, Number(viewportWidth) || 390);
  const safeGap = Math.max(0, Math.min(14, Number(gapPx) || 0));
  const cellSize = Math.round(Math.max(88, Math.min(142, (safeW - safeGap * 2) / 3.24)));
  const pitchX = cellSize + safeGap;
  const pitchY = cellSize + safeGap;
  const virtualCols = Math.max(4, Math.ceil(Math.sqrt(Math.max(1, itemCount) * 1.35)) + 1);
  const radius = safeGap === 0 ? 0 : Math.round(Math.max(12, Math.min(20, cellSize * 0.145)));

  return {
    cellSize,
    gap: safeGap,
    pitchX,
    pitchY,
    virtualCols,
    radius,
  };
}

/**
 * Computes all visible brick-staggered tiles inside `[0, viewportW] x [0, viewportH]`
 * given continuous camera scroll offset `(panX, panY)`. Tiles wrap seamlessly in every direction.
 */
export function computeVisiblePortraitWallCells(
  items: readonly PortraitWallTileItem[],
  spec: PortraitWallGridSpec,
  panX: number,
  panY: number,
  viewportW: number,
  viewportH: number,
): PortraitWallVisibleCell[] {
  const count = items.length;
  if (!count || spec.pitchX <= 0 || spec.pitchY <= 0) return [];

  const rowStart = Math.floor(-panY / spec.pitchY) - 1;
  const rowEnd = Math.ceil((viewportH - panY) / spec.pitchY) + 1;
  const result: PortraitWallVisibleCell[] = [];

  for (let row = rowStart; row <= rowEnd; row += 1) {
    const staggerX = Math.abs(row % 2) === 1 ? spec.pitchX * 0.44 : 0;
    const colStart = Math.floor(-(panX + staggerX) / spec.pitchX) - 1;
    const colEnd = Math.ceil((viewportW - panX - staggerX) / spec.pitchX) + 1;

    for (let col = colStart; col <= colEnd; col += 1) {
      const x = panX + staggerX + col * spec.pitchX;
      const y = panY + row * spec.pitchY;
      // Prime-stride modular wrap prevents adjacent duplicate covers on small playlists
      const linearIdx = row * spec.virtualCols + col + Math.floor(row / 3) * 2;
      const itemIndex = ((linearIdx % count) + count) % count;
      result.push({
        col,
        row,
        itemIndex,
        x,
        y,
        item: items[itemIndex],
      });
    }
  }

  return result;
}

/**
 * Apple Watch–style hexagonal honeycomb layout with center-focus radial fisheye magnification
 * and gentle inward compaction for circular artist portrait clouds.
 */
export function computeVisibleWatchHoneycombCells(
  items: readonly PortraitWallTileItem[],
  spec: PortraitWallGridSpec,
  panX: number,
  panY: number,
  viewportW: number,
  viewportH: number,
): PortraitWallVisibleCell[] {
  const count = items.length;
  if (!count || spec.cellSize <= 0 || viewportW <= 0 || viewportH <= 0) return [];

  const hexPitchX = spec.cellSize * 0.96;
  const hexPitchY = hexPitchX * 0.8660254;
  const vcx = viewportW * 0.5;
  const vcy = viewportH * 0.5;
  const maxR = Math.max(220, Math.hypot(vcx, vcy));

  // Extra margin rows/cols account for outer-ring inward pull compaction
  const pad = spec.cellSize * 1.8;
  const rowStart = Math.floor((-pad - panY) / hexPitchY) - 1;
  const rowEnd = Math.ceil((viewportH + pad - panY) / hexPitchY) + 1;
  const result: PortraitWallVisibleCell[] = [];

  for (let row = rowStart; row <= rowEnd; row += 1) {
    const staggerX = Math.abs(row % 2) === 1 ? hexPitchX * 0.5 : 0;
    const colStart = Math.floor((-pad - panX - staggerX) / hexPitchX) - 1;
    const colEnd = Math.ceil((viewportW + pad - panX - staggerX) / hexPitchX) + 1;

    for (let col = colStart; col <= colEnd; col += 1) {
      const rawCx = panX + staggerX + col * hexPitchX + spec.cellSize * 0.5;
      const rawCy = panY + row * hexPitchY + spec.cellSize * 0.5;
      const dist = Math.hypot(rawCx - vcx, rawCy - vcy);
      const normR = dist / maxR;
      const focusT = Math.exp(-normR * normR * 2.15);
      const scale = 0.54 + 0.64 * focusT;
      const drawSize = spec.cellSize * scale;
      const pull = 1 - (1 - focusT) * 0.14;
      const finalCx = vcx + (rawCx - vcx) * pull;
      const finalCy = vcy + (rawCy - vcy) * pull;
      const x = finalCx - drawSize * 0.5;
      const y = finalCy - drawSize * 0.5;

      if (x + drawSize < -24 || x > viewportW + 24 || y + drawSize < -24 || y > viewportH + 24) {
        continue;
      }

      const linearIdx = row * spec.virtualCols + col + Math.floor(row / 3) * 2;
      const itemIndex = ((linearIdx % count) + count) % count;
      result.push({
        col,
        row,
        itemIndex,
        x,
        y,
        drawSize,
        scale,
        item: items[itemIndex],
      });
    }
  }

  result.sort((a, b) => (a.scale ?? 1) - (b.scale ?? 1));
  return result;
}

export function hitTestPortraitWallCell(
  cells: readonly PortraitWallVisibleCell[],
  cellSize: number,
  px: number,
  py: number,
): PortraitWallVisibleCell | null {
  for (let i = cells.length - 1; i >= 0; i -= 1) {
    const c = cells[i];
    const s = c.drawSize ?? cellSize;
    if (c.item.shape === 'circle') {
      const cx = c.x + s * 0.5;
      const cy = c.y + s * 0.5;
      if (Math.hypot(px - cx, py - cy) <= s * 0.52) {
        return c;
      }
    } else if (px >= c.x && px <= c.x + s && py >= c.y && py <= c.y + s) {
      return c;
    }
  }
  return null;
}
