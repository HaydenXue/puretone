import fs from 'node:fs';
import path from 'node:path';
import { compileTemplate, parse as parseSfc } from 'vue/compiler-sfc';
import { describe, expect, it } from 'vitest';
import { createOverlayScrollbarController } from '@/desktop/useDesktopOverlayScrollbars';
import {
  ensureSelfAndOwnerInMembers,
  extractListenTogetherList,
  mapListenTogetherMember,
  mapListenTogetherRoom,
} from '@/stores/listenTogether';
import {
  CURATED_POSTER_THEMES,
  normalizePosterThemeId,
  resolvePosterDimensions,
} from '@/services/share/lyricPosterRenderer';
import { FALLBACK_APP_VERSION } from '@/services/update/updateService';

const ROOT = path.resolve(__dirname, '..');

function readRel(relPath: string): string {
  return fs.readFileSync(path.join(ROOT, relPath), 'utf8');
}

function walkFiles(dir: string, exts: string[]): string[] {
  const out: string[] = [];
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      out.push(...walkFiles(full, exts));
    } else if (exts.some((ext) => entry.name.endsWith(ext))) {
      out.push(full);
    }
  }
  return out;
}

function assertCleanSfc(relPath: string) {
  const src = readRel(relPath);
  expect(src, `${relPath} must not contain v-html`).not.toContain('v-html');
  expect(src, `${relPath} must not contain :global(.dark)`).not.toContain(':global(.dark)');
  expect(src, `${relPath} must not contain color-mix(`).not.toContain('color-mix(');
  expect(src, `${relPath} must not contain oklch(`).not.toContain('oklch(');
  expect(src, `${relPath} must not contain undefined --bg-base`).not.toContain('--bg-base');
  expect(src, `${relPath} must not contain undefined --accent-soft`).not.toContain('--accent-soft');

  const parsed = parseSfc(src, { filename: relPath });
  expect(parsed.errors, `${relPath} SFC parse errors`).toEqual([]);
  if (parsed.descriptor.template) {
    const compiled = compileTemplate({
      source: parsed.descriptor.template.content,
      filename: relPath,
      id: relPath,
    });
    expect(compiled.errors, `${relPath} template compile errors`).toEqual([]);
  }
}

function createMockElement(initialRect: { left: number; right: number; top: number; bottom: number; width: number; height: number }) {
  const attrs = new Map<string, string>();
  const classes = new Set<string>();
  const style: Record<string, string> = {};
  return {
    isConnected: true,
    scrollHeight: 2400,
    clientHeight: 600,
    scrollTop: 0,
    offsetWidth: 10,
    className: '',
    style,
    classList: {
      add: (...names: string[]) => names.forEach((n) => classes.add(n)),
      remove: (...names: string[]) => names.forEach((n) => classes.delete(n)),
      contains: (name: string) => classes.has(name),
    },
    getAttribute: (k: string) => attrs.get(k) ?? null,
    setAttribute: (k: string, v: string) => {
      attrs.set(k, v);
    },
    removeAttribute: (k: string) => {
      attrs.delete(k);
    },
    addEventListener: () => {},
    removeEventListener: () => {},
    appendChild: () => {},
    remove: () => {},
    getBoundingClientRect: () => initialRect,
  };
}

describe('MELUNE v2.8.6-beta.7 — Issue #63 Zoom Scrollbar, CSS Var Guard, 6 Curated Posters & Liquid Glass Listen Together', () => {
  it('1. Issue #63: divides fixed overlay scrollbar coordinates by active root CSS zoom so 3-column layout never drifts', () => {
    const origRaf = globalThis.requestAnimationFrame;
    globalThis.requestAnimationFrame = ((cb: FrameRequestCallback) => {
      cb(0);
      return 1;
    }) as typeof requestAnimationFrame;

    try {
      const created: Array<ReturnType<typeof createMockElement>> = [];
      const mockDoc = {
        documentElement: { style: { zoom: '110%' } },
        body: { appendChild: () => {} },
        addEventListener: () => {},
        removeEventListener: () => {},
        createElement: () => {
          // Simulate Chromium 128+ standardized zoom: 10px CSS rail renders at 11px visual width under zoom=1.1
          const el = createMockElement({ left: 0, right: 11, top: 0, bottom: 100, width: 11, height: 100 });
          created.push(el);
          return el;
        },
      } as unknown as Document;

      const scrollEl = createMockElement({
        left: 260,
        right: 1100,
        top: 110,
        bottom: 770,
        width: 840,
        height: 660,
      }) as unknown as HTMLElement;

      const ctrl = createOverlayScrollbarController(mockDoc, 800);
      ctrl.mount();
      const rail = created[0];
      expect(rail).toBeDefined();

      ctrl.markScrolling(scrollEl);

      // Visual right=1100 / 1.1 = 1000 CSS px -> left should be 1000 - 11 = 989px (NOT 1089px!)
      expect(rail.style.left).toBe('989px');
      // Visual top=110 / 1.1 = 100 CSS px -> trackTop = 100 + 6 = 106px
      expect(rail.style.top).toBe('106px');
      // Visual height=660 / 1.1 = 600 CSS px -> trackHeight = 600 - 12 = 588px
      expect(rail.style.height).toBe('588px');
      expect(rail.classList.contains('is-visible')).toBe(true);

      ctrl.unmount();
    } finally {
      globalThis.requestAnimationFrame = origRaf;
    }
  });

  it('2. Eliminates ALL undefined --bg-base and --accent-soft references across entire src/ codebase', () => {
    const files = walkFiles(path.join(ROOT, 'src'), ['.vue', '.css', '.ts']);
    const badBgBase: string[] = [];
    const badAccentSoft: string[] = [];
    for (const f of files) {
      const content = fs.readFileSync(f, 'utf8');
      if (content.includes('--bg-base')) badBgBase.push(path.relative(ROOT, f));
      if (content.includes('--accent-soft')) badAccentSoft.push(path.relative(ROOT, f));
    }
    expect(badBgBase).toEqual([]);
    expect(badAccentSoft).toEqual([]);
  });

  it('3. Curates Lyric Poster down to 6 non-overlapping flagship templates with legacy fallback & fixed mobile stage', () => {
    expect(CURATED_POSTER_THEMES).toEqual([
      'glass',
      'vinyl',
      'polaroid',
      'cinema',
      'jewelcase',
      'ticket',
    ]);
    expect(normalizePosterThemeId('melune')).toBe('glass');
    expect(normalizePosterThemeId('cassette')).toBe('jewelcase');
    expect(normalizePosterThemeId('receipt')).toBe('ticket');
    expect(normalizePosterThemeId('editorial')).toBe('polaroid');
    expect(normalizePosterThemeId('unknown')).toBe('glass');

    expect(resolvePosterDimensions('3:4')).toEqual({ width: 1080, height: 1520 });
    expect(resolvePosterDimensions('9:16')).toEqual({ width: 1080, height: 1920 });
    expect(resolvePosterDimensions('1:1')).toEqual({ width: 1080, height: 1080 });

    const modal = readRel('src/components/LyricPosterModal.vue');
    expect(modal).toContain('data-poster-theme-card');
    expect(modal).toContain('object-contain');
    expect(modal).toContain('clamp(220px, 34vh, 320px)');
  });

  it('4. Redesigns ListenTogetherModal to cover-blur Liquid Glass with Desktop Dock capsule & Mobile Dynamic-Island pill', () => {
    const lt = readRel('src/components/ListenTogetherModal.vue');
    expect(lt).not.toContain('from-[#233b86]');
    expect(lt).not.toContain('lt-floating-pill');
    expect(lt).toContain('lt-mobile-island');
    expect(lt).toContain('showMobileIsland');
    expect(lt).toContain('lt-ambient-layer');
    expect(lt).toContain('lt-stage-card');

    const dock = readRel('src/desktop/DesktopPlayerDock.vue');
    expect(dock).toContain('data-dock-listen-together-pill');
    expect(dock).toContain('useListenTogetherStore');
  });

  it('5. Fixes ListeningStatsChart mobile header collision, Y-axis average badge overlap & KPI truncation', () => {
    const stats = readRel('src/components/ListeningStatsChart.vue');
    expect(stats).toContain('whitespace-nowrap');
    expect(stats).toContain('right-11');
    expect(stats).toContain('left-0 px-1.5');
    expect(stats).toContain('累计 {{ stats.totalPlays }}');
  });

  it('6. Compiles all touched v2.8.6-beta.7 Vue SFCs cleanly & verifies version bump to 2.8.6-beta.7 (versionCode 91)', () => {
    for (const sfc of [
      'src/components/ListeningStatsChart.vue',
      'src/components/ListeningReceiptModal.vue',
      'src/components/LyricPosterModal.vue',
      'src/components/ListenTogetherModal.vue',
      'src/desktop/DesktopPlayerDock.vue',
      'src/views/PlaylistDetailView.vue',
    ]) {
      assertCleanSfc(sfc);
    }

    expect(FALLBACK_APP_VERSION).toBe('2.8.6-beta.7');
    expect(readRel('CHANGELOG.md')).toContain('## v2.8.6-beta.7');
    expect(readRel('CHANGELOG-DESKTOP.md')).toContain('## desktop-v2.8.6-beta.7');
  });

  it('7. Fixes Listen Together member visibility, online_count parsing, nested user_info & silent background heartbeat', () => {
    // Member list nested under member_list + user_info wrapper (real KuGou get_musicroom_member payload)
    const rawMembersPayload = {
      status: 1,
      errcode: 0,
      data: {
        member_list: [
          { user_info: { userid: '2002', nick_name: '大飞侠', user_pic: 'http://c1.kgimg.com/avatar/{size}/a.jpg' } },
        ],
      },
    };
    const extracted = extractListenTogetherList(rawMembersPayload);
    expect(extracted).toHaveLength(1);
    const parsed = extracted.map(mapListenTogetherMember).filter(Boolean);
    expect(parsed[0]).toEqual({
      userId: '2002',
      nickname: '大飞侠',
      avatarUrl: 'https://imge.kugou.com/avatar/120/a.jpg',
    });

    // Always includes owner (missing from KuGou listener API) + self without duplicates
    const reconciled = ensureSelfAndOwnerInMembers(parsed as any, {
      selfUserId: '2002',
      selfNickname: '大飞侠',
      ownerId: '1001',
      ownerName: '房主小陈',
      ownerAvatar: 'https://imge.kugou.com/owner.jpg',
    });
    expect(reconciled.map((m) => m.userId)).toEqual(['1001', '2002']);
    expect(reconciled[0].isOwner).toBe(true);
    expect(reconciled[0].nickname).toBe('房主小陈');

    // Online count keys: online_count / online_user_count / all_user_count / member_num
    const room = mapListenTogetherRoom({
      room_info: {
        room_id: '888999',
        online_user_count: 7,
        is_hide: 0,
      },
      user_info: {
        userid: '1001',
        nick_name: '房主小陈',
        user_pic: 'https://imge.kugou.com/owner.jpg',
      },
      song_info: {
        song_name: '暗涌',
        author_name: '王菲',
        album_info: { sizable_cover: 'http://imge.kugou.com/stdmusic/{size}/cover.jpg' },
      },
    });
    expect(room?.memberCount).toBe(7);
    expect(room?.name).toBe('房主小陈的众乐房');
    expect(room?.coverUrl).toBe('https://imge.kugou.com/stdmusic/240/cover.jpg');
    expect(room?.closed).toBe(false);

    // Background polling uses skipVerification: true & resolveSongMetaByHash enriches missing track metadata
    const engineSrc = readRel('src/services/kugou/kugouEngine.ts');
    expect(engineSrc).toContain('skipVerification: options.skipVerification ?? true');
    expect(engineSrc).toContain('async resolveSongMetaByHash');
    const storeSrc = readRel('src/stores/listenTogether.ts');
    expect(storeSrc).toContain('genting_square');
    expect(storeSrc).toContain('cleanupStaleSessionIfAny');
    expect(storeSrc).toContain('enrichTargetSongIfNeeded');
  });
});
