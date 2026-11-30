import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { reorderQueueWithCurrentIndex } from '@/stores/player';
import { computeUtf8Sha256Hex, validatePluginManifest } from '@/services/plugins/registryClient';
import { pluginRuntime } from '@/services/plugins/pluginRuntime';
import { computeCoverFlowCanvasCard } from '@/utils/heroMorph';
import {
  computeVisibleWatchHoneycombCells,
  hitTestPortraitWallCell,
  resolvePortraitWallGridSpec,
  type PortraitWallTileItem,
} from '@/utils/portraitWallLayout';
// @ts-expect-error Node .mjs release-notes extractor has no separate declaration file
import { extractChangelogSection } from '../scripts/extractReleaseNotes.mjs';

describe('v2.7.0-beta.1 & beta.2 Core Enhancements', () => {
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

  it('computes Apple Watch hexagonal honeycomb artist layout with strict zero-overlap across scroll offsets & accurate circular hit-testing', () => {
    const items: PortraitWallTileItem[] = Array.from({ length: 42 }, (_, idx) => ({
      id: `artist-${idx}`,
      title: `Artist ${idx}`,
      subtitle: 'Artist',
      coverUrl: `https://example.com/${idx}.jpg`,
      kind: 'artists',
      shape: 'circle',
      artistName: `Artist ${idx}`,
    }));
    const spec = resolvePortraitWallGridSpec(390, 8, items.length);

    for (const scrollTop of [0, 98, 220]) {
      const cells = computeVisibleWatchHoneycombCells(items, spec, scrollTop, 780, 390, 780);
      expect(cells.length).toBeGreaterThan(8);

      // Strict WatchOS zero-overlap invariant: every pair's center distance >= sum of radii
      for (let i = 0; i < cells.length; i++) {
        const a = cells[i];
        const da = a.drawSize ?? spec.cellSize;
        const cax = a.x + da * 0.5;
        const cay = a.y + da * 0.5;
        for (let j = i + 1; j < cells.length; j++) {
          const b = cells[j];
          const db = b.drawSize ?? spec.cellSize;
          const dist = Math.hypot(cax - (b.x + db * 0.5), cay - (b.y + db * 0.5));
          expect(dist).toBeGreaterThanOrEqual((da + db) * 0.5 - 1e-4);
        }
      }

      // Center-most circle should be strictly larger than outer-corner circles (WatchOS spherical dome)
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
      expect(closest.drawSize!).toBeGreaterThan(farthest.drawSize! * 1.15);

      const cs = closest.drawSize!;
      const hitCenter = hitTestPortraitWallCell(cells, spec.cellSize, closest.x + cs * 0.5, closest.y + cs * 0.5);
      expect(hitCenter?.itemIndex).toBe(closest.itemIndex);
    }

    const foliaVue = fs.readFileSync(path.resolve(process.cwd(), 'src/components/FoliaPortraitWallStage.vue'), 'utf8');
    expect(foliaVue).toContain('data-portrait-wall-focus-artist');
    expect(foliaVue).toContain('#000000');
  });

  it('uses wider wing spacing (0.84*size), larger hero bounds, and 18-32 deg yaw for v2.7.0-beta.2 3D Cover Flow', () => {
    const hero = computeCoverFlowCanvasCard(0, 260, 460, 200);
    const side1 = computeCoverFlowCanvasCard(1, 260, 460, 200);
    const side3 = computeCoverFlowCanvasCard(3, 260, 460, 200);

    expect(hero.angleRad).toBe(0);
    const deg1 = (side1.angleRad * 180) / Math.PI;
    const deg3 = (side3.angleRad * 180) / Math.PI;
    expect(deg1).toBeCloseTo(18, 1);
    expect(deg3).toBeLessThanOrEqual(32);
    expect(side1.tx).toBeCloseTo(260 * 0.84, 1);
    expect(side1.cx - hero.cx).toBeGreaterThan(260 * 0.74);
    expect(side3.alpha).toBeGreaterThan(0.5);

    const cfVue = fs.readFileSync(path.resolve(process.cwd(), 'src/components/CoverFlowStage.vue'), 'utf8');
    expect(cfVue).toContain('300');
  });

  it('loads real melune-local-music v2.2.0 renamed to 本地音乐 with 2 player-first tabs and no 待识曲 clutter', async () => {
    const pluginDir = path.resolve(process.cwd(), '../melune-plugins/plugins/melune-local-music');
    if (!fs.existsSync(pluginDir)) return;
    const manifestRaw = JSON.parse(fs.readFileSync(path.join(pluginDir, 'melune-plugin.json'), 'utf8'));
    const code = fs.readFileSync(path.join(pluginDir, 'index.js'), 'utf8');
    const manifest = validatePluginManifest({ ...manifestRaw, sha256: computeUtf8Sha256Hex(code) });

    expect(manifest.version).toBe('2.2.0');
    expect(manifest.name).toBe('本地音乐');

    pluginRuntime.setHostBridge({
      getAppVersion: () => '2.7.0-beta.2',
      getActiveAccount: () => null,
      listAccounts: () => [],
      getAuthForUser: () => null,
      refreshAccount: async () => {},
      showToast: () => {},
      checkLocalAudioPermission: async () => true,
      requestLocalAudioPermission: async () => true,
      scanLocalAudio: async () => ({ granted: true, total: 0, folders: [], tracks: [] }),
    });

    await pluginRuntime.loadPlugin({
      manifest,
      code,
      sourceUrl: 'https://example.com/local-music.js',
      enabled: true,
      installedAt: Date.now(),
      updatedAt: Date.now(),
      grantedPermissions: manifest.permissions,
    });

    const panel = await pluginRuntime.renderPluginPanel('melune-local-music');
    const seg = panel?.sections[0]?.blocks.find((b) => b.type === 'segmented');
    expect(seg?.type === 'segmented' ? seg.options.map((o) => o.id) : []).toEqual(['library', 'settings']);
    expect(seg?.type === 'segmented' ? seg.options.map((o) => o.label) : []).toEqual(['本地音乐', '目录与设置']);
    expect(code).not.toContain('待识曲');
  });

  it('provides dual instant grip handle & non-passive TouchEvent long-press for NowPlaying queue reorder', () => {
    const npVue = fs.readFileSync(path.resolve(process.cwd(), 'src/components/NowPlayingSheet.vue'), 'utf8');
    expect(npVue).toContain('data-queue-drag-handle');
    expect(npVue).toContain('touch-action: none');
    expect(npVue).toContain('passive: false');
    expect(npVue).toContain('onQueueGripTouchStart');
    expect(npVue).toContain('onQueueRowTouchStart');
  });

  it('extracts structured release notes for v2.7.0-beta.2 and v2.7.0-beta.1 from CHANGELOG.md', () => {
    const md = fs.readFileSync(path.resolve(process.cwd(), 'CHANGELOG.md'), 'utf8');
    const extractedBeta2 = extractChangelogSection(md, 'v2.7.0-beta.2');
    expect(extractedBeta2).toContain('### 新特性');
    expect(extractedBeta2).toContain('### 移除项');
    expect(extractedBeta2).not.toContain('v2.7.0-beta.1');

    const extractedBeta1 = extractChangelogSection(md, 'v2.7.0-beta.1');
    expect(extractedBeta1).toContain('### 新特性');
    expect(extractedBeta1).toContain('### 问题修复');
    expect(extractedBeta1).not.toContain('v2.6.4');
  });
});
