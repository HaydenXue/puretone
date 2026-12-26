import { defineStore } from 'pinia';
import { computed, ref } from 'vue';
import type { AccountProfile, VipTierStatus } from '@/types/music';
export type { AccountProfile, VipTierStatus };
import { echoSystem } from '@/native/echoSystem';
import {
  fixCoverUrl,
  isKugouAuthExpiredResponse,
  kugouApi,
  setActiveKugouAuth,
  setKugouAuthExpiredHandler,
  setKugouVerificationHandler,
  type VerificationChallenge,
} from '@/services/kugou/kugouEngine';
import { fetchVipExpiryText } from '@/services/kugou/accountProfileHelpers';

const STORAGE_KEY = 'accounts.v1';
export const VERIFICATION_CANCEL_COOLDOWN_MS = 60_000;

interface PersistedAccounts {
  accounts: AccountProfile[];
  activeUserId: string;
}

function isFutureDate(dateStr?: string): boolean {
  if (!dateStr) return false;
  const ts = Date.parse(String(dateStr).replace(/-/g, '/'));
  return !Number.isNaN(ts) && ts > Date.now();
}

function parseVipTiers(vipData: Record<string, any> | null, fallbackListenExpiry: string) {
  const busiList: any[] = Array.isArray(vipData?.busi_vip) ? vipData!.busi_vip : [];

  const findTier = (pred: (item: any) => boolean): VipTierStatus => {
    const matched = busiList.find(pred);
    if (!matched) return { active: false };
    const end = String(matched.vip_end_time || matched.end_time || '').trim();
    const active = Number(matched.is_vip) === 1 && (!end || isFutureDate(end));
    return { active, endTime: active ? end || undefined : undefined };
  };

  // KuGou Concept Edition populates su_vip_end_time even for non-SVIP accounts,
  // so strictly trust busi_vip.is_vip === 1 for legacy fields and focus UI on Concept + Listen VIP.
  const svip = findTier((b) => /svip|super/i.test(String(b?.product_type || b?.busi_type || '')));
  const luxuryVip = findTier((b) => /^vip$/i.test(String(b?.product_type || '')) || /luxury|music/i.test(String(b?.busi_type || '')));

  let conceptVip = findTier((b) => /concept|youth/i.test(String(b?.busi_type || b?.product_type || '')));
  if (!conceptVip.active && vipData?.m_end_time) {
    const end = String(vipData.m_end_time).trim();
    if (isFutureDate(end)) conceptVip = { active: true, endTime: end };
  }

  let listenVip = findTier((b) => /tvip|roam|listen|changting/i.test(String(b?.product_type || b?.busi_type || '')));
  const listenFallback = String(vipData?.tvip_end_time || vipData?.roam_end_time || fallbackListenExpiry || '').trim();
  if ((!listenVip.active || !listenVip.endTime) && isFutureDate(listenFallback)) {
    listenVip = { active: true, endTime: listenFallback };
  }

  return { svip, luxuryVip, conceptVip, listenVip };
}

export const useAccountsStore = defineStore('accounts', () => {
  const accounts = ref<AccountProfile[]>([]);
  const activeUserId = ref<string>('');
  const refreshing = ref(false);
  const sessionExpired = ref(false);
  const sessionExpiredReason = ref('');

  const pendingChallenge = ref<VerificationChallenge | null>(null);
  let challengeResolver: ((ok: boolean) => void) | null = null;
  let pendingChallengePromise: Promise<boolean> | null = null;
  let verificationSuppressedUntil = 0;

  const activeAccount = computed<AccountProfile | null>(
    () => accounts.value.find((a) => a.userid === activeUserId.value) || accounts.value[0] || null,
  );
  const isLoggedIn = computed(() => Boolean(activeAccount.value?.token) && !sessionExpired.value);

  function markSessionExpired(reason?: string) {
    if (!activeAccount.value?.token) return;
    sessionExpired.value = true;
    sessionExpiredReason.value = String(reason || '').trim() || '登录状态已过期，请重新登录';
  }

  function clearSessionExpired() {
    sessionExpired.value = false;
    sessionExpiredReason.value = '';
  }

  function syncActiveAuth() {
    const acc = activeAccount.value;
    setActiveKugouAuth(
      acc
        ? {
            token: acc.token,
            userid: acc.userid,
            t1: acc.t1,
            vipType: acc.vipType || (acc.isVip ? 6 : 0),
            vipToken: acc.vipToken,
          }
        : null,
    );
  }

  async function persist() {
    await echoSystem.kvSetJson(STORAGE_KEY, {
      accounts: accounts.value,
      activeUserId: activeUserId.value,
    });
  }

  async function hydrate(options: { deferNetworkRefresh?: boolean } = {}) {
    const saved = await echoSystem.kvGetJson<PersistedAccounts>(STORAGE_KEY, {
      accounts: [],
      activeUserId: '',
    });
    accounts.value = Array.isArray(saved.accounts) ? saved.accounts : [];
    activeUserId.value = saved.activeUserId || accounts.value[0]?.userid || '';
    syncActiveAuth();

    setKugouVerificationHandler((challenge) => requestVerification(challenge));
    setKugouAuthExpiredHandler((reason) => {
      markSessionExpired(reason);
    });

    if (activeAccount.value && !options.deferNetworkRefresh) {
      void refreshAccountProfile(activeAccount.value.userid);
    }
  }

  function requestVerification(challenge: VerificationChallenge): Promise<boolean> {
    if (pendingChallengePromise) {
      return pendingChallengePromise;
    }
    if (Date.now() < verificationSuppressedUntil) {
      return Promise.resolve(false);
    }
    pendingChallengePromise = new Promise<boolean>((resolve) => {
      pendingChallenge.value = challenge;
      challengeResolver = resolve;
    });
    return pendingChallengePromise;
  }

  function resolveVerification(passed: boolean) {
    const fn = challengeResolver;
    challengeResolver = null;
    pendingChallengePromise = null;
    pendingChallenge.value = null;
    if (passed) {
      verificationSuppressedUntil = 0;
    } else {
      verificationSuppressedUntil = Date.now() + VERIFICATION_CANCEL_COOLDOWN_MS;
    }
    fn?.(passed);
  }

  function resetVerificationCooldown() {
    verificationSuppressedUntil = 0;
  }

  async function addOrUpdateAccount(profile: AccountProfile) {
    const prevUid = activeUserId.value;
    const idx = accounts.value.findIndex((a) => a.userid === profile.userid);
    if (idx >= 0) {
      accounts.value[idx] = { ...accounts.value[idx], ...profile, lastUsedAt: Date.now() };
    } else {
      accounts.value.unshift({ ...profile, addedAt: Date.now(), lastUsedAt: Date.now() });
    }
    activeUserId.value = profile.userid;
    if (prevUid !== profile.userid) {
      resetVerificationCooldown();
    }
    clearSessionExpired();
    syncActiveAuth();
    await persist();
    void refreshAccountProfile(profile.userid);
  }

  async function switchAccount(userid: string) {
    const target = accounts.value.find((a) => a.userid === userid);
    if (!target) return;
    const prevUid = activeUserId.value;
    target.lastUsedAt = Date.now();
    activeUserId.value = target.userid;
    if (prevUid !== target.userid) {
      resetVerificationCooldown();
    }
    clearSessionExpired();
    syncActiveAuth();
    await persist();
    void refreshAccountProfile(userid);
  }

  async function removeAccount(userid: string) {
    accounts.value = accounts.value.filter((a) => a.userid !== userid);
    if (activeUserId.value === userid) {
      activeUserId.value = accounts.value[0]?.userid || '';
      clearSessionExpired();
    }
    syncActiveAuth();
    await persist();
  }

  async function updateVipExpiry(userid: string, expiryText: string) {
    const acc = accounts.value.find((a) => a.userid === userid);
    if (!acc || !expiryText) return;
    acc.tvipEndTime = expiryText;
    acc.vipEndTime = expiryText;
    acc.isVip = true;
    if (acc.vipTiers) {
      acc.vipTiers.listenVip = { active: true, endTime: expiryText };
    }
    await persist();
  }

  async function refreshAccountProfile(userid?: string) {
    const target = accounts.value.find((a) => a.userid === (userid || activeUserId.value));
    if (!target) return;
    refreshing.value = true;
    try {
      const auth = { token: target.token, userid: target.userid };
      const [detailRes, vipRes, expiry, gradeRes] = await Promise.all([
        kugouApi.getUserDetail(auth).catch(() => null),
        kugouApi.getUserVipDetail(auth).catch(() => null),
        fetchVipExpiryText(auth).catch(() => ''),
        kugouApi.getUserGradeInfo(auth).catch(() => null),
      ]);

      if (isKugouAuthExpiredResponse(detailRes) || isKugouAuthExpiredResponse(vipRes)) {
        markSessionExpired();
        return;
      }

      const data = detailRes?.body?.data;
      if (data && typeof data === 'object') {
        clearSessionExpired();
        if (data.nickname) target.nickname = String(data.nickname);
        if (data.pic) target.avatar = fixCoverUrl(String(data.pic), 240);
        if (data.vip_type !== undefined) target.vipType = Number(data.vip_type);
        if (data.p_grade !== undefined) target.pGrade = Number(data.p_grade);
        if (data.friends !== undefined) target.friends = Number(data.friends);
        if (data.follows !== undefined) target.follows = Number(data.follows);
        if (data.fans !== undefined) target.fans = Number(data.fans);
        if (data.n_visitors !== undefined || data.visitors !== undefined) {
          target.visitors = Number(data.n_visitors ?? data.visitors ?? 0);
        }
        if (data.gender !== undefined) target.gender = Number(data.gender);
        if (data.province) target.province = String(data.province);
        if (data.city) target.city = String(data.city);
        if (data.rtime) target.registerTime = Number(data.rtime);
        if (data.duration !== undefined) target.listenDurationMin = Number(data.duration);
      }

      const gradeData = (gradeRes?.body?.data ?? gradeRes?.body ?? null) as Record<string, any> | null;
      if (gradeData && typeof gradeData === 'object') {
        const rawSec = Number(gradeData.d_sec ?? gradeData.duration_sec ?? gradeData.listen_time ?? 0);
        const rawMin = Number(gradeData.duration ?? gradeData.listen_min ?? 0);
        const rawGrade = Number(gradeData.grade ?? gradeData.p_grade ?? gradeData.level ?? 0);
        if (rawGrade > 0) target.pGrade = rawGrade;
        if (rawSec > 0) {
          target.listenDurationSec = Math.round(rawSec);
          target.listenDurationMin = Math.max(Number(target.listenDurationMin || 0), Math.floor(rawSec / 60));
        } else if (rawMin > 0) {
          target.listenDurationMin = Math.max(Number(target.listenDurationMin || 0), Math.round(rawMin));
          target.listenDurationSec = Math.max(Number(target.listenDurationSec || 0), Math.round(rawMin * 60));
        }
      }

      const vipData = vipRes?.body?.data ?? null;
      const tiers = parseVipTiers(vipData, expiry || target.tvipEndTime || '');
      target.vipTiers = tiers;

      const bestListenExpiry = expiry || tiers.listenVip.endTime || '';
      if (bestListenExpiry) {
        target.tvipEndTime = bestListenExpiry;
        target.vipEndTime = bestListenExpiry;
        target.isVip = true;
      }
      // Opportunistically obtain vip_token (used by /v6/priv_url for true VIP FLAC / Hi-Res) if missing
      if (!target.vipToken && target.token && target.userid) {
        try {
          const tokRes = await kugouApi.refreshToken({ token: target.token, userid: target.userid, t1: target.t1 });
          const td = tokRes?.body?.data ?? tokRes?.body ?? {};
          const nextVipTok = String(td?.vip_token || '').trim();
          const nextTok = String(td?.token || '').trim();
          if (nextVipTok) target.vipToken = nextVipTok;
          if (nextTok) target.token = nextTok;
        } catch {
          // non-fatal: keep existing session token
        }
      }
      if (target.userid === activeUserId.value) {
        syncActiveAuth();
      }
      await persist();
    } finally {
      refreshing.value = false;
    }
  }

  async function syncGenuineListenDuration(elapsedSec: number, mixSongId?: number): Promise<boolean> {
    const target = activeAccount.value;
    if (!target || !target.token || !target.userid) return false;
    const safeDiff = Math.round(Number(elapsedSec) || 0);
    if (safeDiff < 30 || safeDiff > 600) return false;
    const auth = { token: target.token, userid: target.userid };
    try {
      let baseSec = Number(target.listenDurationSec || 0);
      if (baseSec <= 0) {
        const qRes = await kugouApi.getUserGradeInfo(auth).catch(() => null);
        const qData = (qRes?.body?.data ?? qRes?.body ?? null) as Record<string, any> | null;
        baseSec = Number(qData?.d_sec ?? qData?.duration_sec ?? (target.listenDurationMin || 0) * 60) || 0;
      }
      const res = await kugouApi.reportListenTime({ d_sec: baseSec, diff_sec: safeDiff }, auth);
      const ok = res?.status === 200 && Number(res?.body?.status ?? 1) !== 0;
      if (ok) {
        const nextSec = baseSec + safeDiff;
        target.listenDurationSec = nextSec;
        target.listenDurationMin = Math.floor(nextSec / 60);
        void persist();
      }
      if (mixSongId && mixSongId > 0) {
        void kugouApi.uploadPlayHistory(mixSongId, auth).catch(() => {});
      }
      return ok;
    } catch {
      return false;
    }
  }

  return {
    accounts,
    activeUserId,
    activeAccount,
    isLoggedIn,
    sessionExpired,
    sessionExpiredReason,
    refreshing,
    pendingChallenge,
    markSessionExpired,
    clearSessionExpired,
    hydrate,
    requestVerification,
    resolveVerification,
    resetVerificationCooldown,
    addOrUpdateAccount,
    switchAccount,
    removeAccount,
    updateVipExpiry,
    refreshAccountProfile,
    syncGenuineListenDuration,
  };
});
