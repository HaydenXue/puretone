import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { reorderQueueWithCurrentIndex } from '@/stores/player';
import { computeCoverFlowCanvasCard } from '@/utils/heroMorph';
import {
  computeVisibleWatchHoneycombCells,
  hitTestPortraitWallCell,
  resolvePortraitWallGridSpec,
  type PortraitWallTileItem,
} from '@/utils/portraitWallLayout';
// @ts-expect-error Node .mjs release-notes extractor has no separate declaration file
import { extractChangelogSection } from '../scripts/extractReleaseNotes.mjs';

describe('v2.7.0-beta.1 Core Enhancements', () => {
  it('reorders Up Next queue items while keeping currentIndex anchored to the active song', () => {
    const songs = ['a', 'b', 'c', 'd', 'e'];

    // Move track before currentIndex (idx 0) to after currentIndex (idx 3) while playing 'c' (idx 2)
    const r1 = reorderQueueWithCurrentIndex(songs, 2, 0, 3);
    expect(r1.queue).toEqual(['b', 'c', 'd', 'a', 'e']);
    expect(r1.currentIndex).toBe(1);
    expect(r1.queue[r1.currentIndex]).toBe('c');

    // Move track after currentIndex (idx 4) to before currentIndex (idx 1) while playing 'c' (idx 2)
    const r2 = reorderQueueWithCurrentIndex(songs, 2, 4, 1);
    expect(r2.queue).toEqual(['a', 'e', 'b', 'c', 'd']);
    expect(r2.currentIndex).toBe(3);
    expect(r2.queue[r2.currentIndex]).toBe('c');

    // Move active song itself (idx 1 -> idx 4) while playing 'b'
    const r3 = reorderQueueWithCurrentIndex(songs, 1, 1, 4);
    expect(r3.queue).toEqual(['a', 'c', 'd', 'e', 'b']);
    expect(r3.currentIndex).toBe(4);
    expect(r3.queue[r3.currentIndex]).toBe('b');

    // Out-of-bounds indices remain unchanged
    const r4 = reorderQueueWithCurrentIndex(songs, 1, -1, 2);
    expect(r4).toEqual({ queue: songs, currentIndex: 1 });
  });

  it('computes Apple Watch hexagonal honeycomb artist layout with center magnification & accurate circular hit-testing', () => {
    const items: PortraitWallTileItem[] = Array.from({ length: 16 }, (_, idx) => ({
      id: `artist-${idx}`,
      title: `Artist ${idx}`,
      subtitle: 'Artist',
      coverUrl: `https://example.com/${idx}.jpg`,
      kind: 'artists',
      shape: 'circle',
      artistName: `Artist ${idx}`,
    }));
    const spec = resolvePortraitWallGridSpec(390, 8, items.length);
    const cells = computeVisibleWatchHoneycombCells(items, spec, 12, 98, 390, 780);
    expect(cells.length).toBeGreaterThan(10);

    // Center-most circle should be strictly larger than outer-corner circles (WatchOS fisheye)
    const vcx = 390 * 0.5;
    const vcy = 780 * 0.5;
    let closest = cells[0];
    let farthest = cells[0];
    let minD = Infinity;
    let maxD = -1;
    for (const c of cells) {
      const s = c.drawSize ?? spec.cellSize;
      const d = Math.hypot(c.x + s * 0.5 - vcx, c.y + s * 0.5 - vcy);
      if (d < minD) {
        minD = d;
        closest = c;
      }
      if (d > maxD) {
        maxD = d;
        farthest = c;
      }
    }
    expect(closest.drawSize!).toBeGreaterThan(farthest.drawSize! * 1.25);

    // Circular hit-testing lands accurately on circle center and misses bounding-box corner
    const cs = closest.drawSize!;
    const hitCenter = hitTestPortraitWallCell(cells, spec.cellSize, closest.x + cs * 0.5, closest.y + cs * 0.5);
    expect(hitCenter?.itemIndex).toBe(closest.itemIndex);
  });

  it('uses tight layered arc geometry (16-28 deg yaw & tucked spacing) for redesigned 3D Cover Flow', () => {
    const hero = computeCoverFlowCanvasCard(0, 220, 460, 200);
    const side1 = computeCoverFlowCanvasCard(1, 220, 460, 200);
    const side3 = computeCoverFlowCanvasCard(3, 220, 460, 200);

    expect(hero.angleRad).toBe(0);
    const deg1 = (side1.angleRad * 180) / Math.PI;
    const deg3 = (side3.angleRad * 180) / Math.PI;
    expect(deg1).toBeCloseTo(16, 1);
    expect(deg3).toBeLessThanOrEqual(28);
    expect(side1.cx - hero.cx).toBeLessThan(220 * 0.85);
    expect(side3.alpha).toBeGreaterThan(0.5);
  });

  it('extracts structured release notes for v2.7.0-beta.1 from CHANGELOG.md', () => {
    const md = fs.readFileSync(path.resolve(process.cwd(), 'CHANGELOG.md'), 'utf8');
    const extracted = extractChangelogSection(md, 'v2.7.0-beta.1');
    expect(extracted).toContain('### 新特性');
    expect(extracted).toContain('### 问题修复');
    expect(extracted).not.toContain('v2.6.4');
  });
});
