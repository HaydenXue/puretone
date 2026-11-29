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

export function hitTestPortraitWallCell(
  cells: readonly PortraitWallVisibleCell[],
  cellSize: number,
  px: number,
  py: number,
): PortraitWallVisibleCell | null {
  for (let i = cells.length - 1; i >= 0; i -= 1) {
    const c = cells[i];
    if (px >= c.x && px <= c.x + cellSize && py >= c.y && py <= c.y + cellSize) {
      return c;
    }
  }
  return null;
}
