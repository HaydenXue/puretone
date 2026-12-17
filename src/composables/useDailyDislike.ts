import { ref } from 'vue';
import type { Song } from '@/types/music';
import { echoSystem } from '@/native/echoSystem';
import { kugouApi } from '@/services/kugou/kugouEngine';
import { useUiStore } from '@/stores/ui';

const DAILY_DISLIKED_KV_KEY = 'daily.disliked.v1';
const MAX_STORED_DISLIKES = 200;
const UNDO_COMMIT_DELAY_MS = 4800;

export function getDailyDislikeKey(song: Pick<Song, 'id' | 'hash' | 'title' | 'artist'>): string {
  const hash = String(song.hash || '').trim().toUpperCase();
  if (hash) return `h:${hash}`;
  const id = String(song.id || '').trim();
  if (id) return `i:${id}`;
  return `t:${String(song.title || '').trim()}::${String(song.artist || '').trim()}`;
}

const dislikedKeySet = ref<Set<string>>(new Set());
let loadedOnce = false;
const pendingCommitTimers = new Map<string, ReturnType<typeof setTimeout>>();

export function useDailyDislike() {
  async function ensureDislikedLoaded() {
    if (loadedOnce) return;
    loadedOnce = true;
    const saved = await echoSystem.kvGetJson<string[]>(DAILY_DISLIKED_KV_KEY, []).catch(() => []);
    if (Array.isArray(saved)) {
      dislikedKeySet.value = new Set(saved.filter((k) => typeof k === 'string' && k.length > 0));
    }
  }

  function filterDailySongs(list: Song[]): Song[] {
    if (!dislikedKeySet.value.size) return list;
    return list.filter((s) => !dislikedKeySet.value.has(getDailyDislikeKey(s)));
  }

  function undoNotInterested(song: Song, onRestore?: (restored: Song) => void) {
    const key = getDailyDislikeKey(song);
    const pending = pendingCommitTimers.get(key);
    if (pending) {
      clearTimeout(pending);
      pendingCommitTimers.delete(key);
    }
    if (dislikedKeySet.value.has(key)) {
      const next = new Set(dislikedKeySet.value);
      next.delete(key);
      dislikedKeySet.value = next;
      void echoSystem.kvSetJson(DAILY_DISLIKED_KV_KEY, Array.from(next)).catch(() => {});
    }
    onRestore?.(song);
    const ui = useUiStore();
    ui.showToast(`已恢复「${song.title}」`, 2000);
  }

  async function markNotInterested(
    song: Song,
    options?: { onRestore?: (restored: Song) => void; immediateCommit?: boolean },
  ): Promise<{ syncedOfficial: boolean; pendingCommit: boolean }> {
    await ensureDislikedLoaded();
    const key = getDailyDislikeKey(song);
    const existingTimer = pendingCommitTimers.get(key);
    if (existingTimer) {
      clearTimeout(existingTimer);
      pendingCommitTimers.delete(key);
    }

    const next = new Set(dislikedKeySet.value);
    next.add(key);
    const trimmed = Array.from(next).slice(-MAX_STORED_DISLIKES);
    dislikedKeySet.value = new Set(trimmed);
    void echoSystem.kvSetJson(DAILY_DISLIKED_KV_KEY, trimmed).catch(() => {});

    const ui = useUiStore();
    if (options?.immediateCommit) {
      let syncedOfficial = false;
      try {
        const res = await kugouApi.dislikeDailyRecommendSong(song);
        syncedOfficial = Boolean(res?.ok);
      } catch {
        syncedOfficial = false;
      }
      ui.showToast(
        syncedOfficial
          ? `已移除「${song.title}」，并同步不感兴趣反馈至酷狗推荐`
          : `已移除「${song.title}」，将减少此类歌曲推荐`,
      );
      return { syncedOfficial, pendingCommit: false };
    }

    // Delay official KuGou dislike submission by 4.8s so clicking Undo within 5s causes zero recommendation pollution.
    const commitTimer = setTimeout(() => {
      pendingCommitTimers.delete(key);
      if (!dislikedKeySet.value.has(key)) return;
      void kugouApi.dislikeDailyRecommendSong(song).catch(() => {});
    }, UNDO_COMMIT_DELAY_MS);
    pendingCommitTimers.set(key, commitTimer);

    ui.showToast(`已隐藏「${song.title}」，将减少此类推荐`, 5000, {
      actionLabel: '撤销',
      onAction: () => undoNotInterested(song, options?.onRestore),
    });

    return { syncedOfficial: false, pendingCommit: true };
  }

  function resetForTest() {
    for (const timer of pendingCommitTimers.values()) clearTimeout(timer);
    pendingCommitTimers.clear();
    loadedOnce = false;
    dislikedKeySet.value = new Set();
  }

  return {
    dislikedKeySet,
    ensureDislikedLoaded,
    filterDailySongs,
    markNotInterested,
    undoNotInterested,
    resetForTest,
  };
}
