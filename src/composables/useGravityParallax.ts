import { onMounted, onUnmounted, ref, watch, type Ref } from 'vue';
import { Capacitor } from '@capacitor/core';
import { echoSystem } from '@/native/echoSystem';

export type GravityStrength = 'subtle' | 'normal' | 'vivid';

export interface GravityParallaxOptions {
  /** Reactive getter returning whether parallax should actively sample sensors/pointer. */
  active: () => boolean;
  /** Optional container ref for Desktop pointer 3D magnetic tilt fallback. */
  containerRef?: Ref<HTMLElement | null>;
  /** Strength multiplier preset. */
  strength?: () => GravityStrength;
}

export interface NormalizedTilt {
  tiltX: number; // [-1, 1] left/right roll
  tiltY: number; // [-1, 1] up/down pitch
}

export function clampUnit(val: number): number {
  if (!Number.isFinite(val)) return 0;
  return Math.max(-1, Math.min(1, val));
}

export function strengthScale(preset: GravityStrength): number {
  if (preset === 'subtle') return 0.62;
  if (preset === 'vivid') return 1.32;
  return 1;
}

/**
 * Converts raw DeviceOrientation (beta, gamma) into orientation-aware normalized [-1, 1] tilt
 * relative to the user's current holding posture (zeroBeta, zeroGamma).
 * Handles landscape 90 / -90 rotations seamlessly so CoverFlow tilts naturally when holding phone sideways!
 */
export function normalizeGravityAngles(
  beta: number,
  gamma: number,
  zeroBeta: number,
  zeroGamma: number,
  screenOrientationDeg = 0,
  maxRangeDeg = 28,
): NormalizedTilt {
  const safeRange = Math.max(8, maxRangeDeg);
  let dBeta = Number.isFinite(beta) ? beta - zeroBeta : 0;
  let dGamma = Number.isFinite(gamma) ? gamma - zeroGamma : 0;
  // Wrap-around guard near +/-180 deg
  if (dBeta > 180) dBeta -= 360;
  if (dBeta < -180) dBeta += 360;
  if (dGamma > 90) dGamma = 90;
  if (dGamma < -90) dGamma = -90;

  const orient = ((Math.round(screenOrientationDeg / 90) * 90) % 360 + 360) % 360;
  let rawX = dGamma;
  let rawY = dBeta;
  if (orient === 90) {
    rawX = dBeta;
    rawY = -dGamma;
  } else if (orient === 270) {
    rawX = -dBeta;
    rawY = dGamma;
  } else if (orient === 180) {
    rawX = -dGamma;
    rawY = -dBeta;
  }

  return {
    tiltX: clampUnit(rawX / safeRange),
    tiltY: clampUnit(rawY / safeRange),
  };
}

/**
 * Exponential low-pass filter for buttery-smooth, jitter-free physical tilt.
 */
export function stepLowPassTilt(
  current: NormalizedTilt,
  target: NormalizedTilt,
  dtSec: number,
  tauSec = 0.085,
): NormalizedTilt {
  const dt = Math.max(0.001, Math.min(0.1, Number.isFinite(dtSec) ? dtSec : 0.016));
  const alpha = 1 - Math.exp(-dt / Math.max(0.015, tauSec));
  return {
    tiltX: clampUnit(current.tiltX + (target.tiltX - current.tiltX) * alpha),
    tiltY: clampUnit(current.tiltY + (target.tiltY - current.tiltY) * alpha),
  };
}

/**
 * Computes diagonal specular sheen highlight position & opacity for 3D album surfaces.
 */
export function computeSpecularGlintParams(tiltX: number, tiltY: number): {
  angleDeg: number;
  offsetPct: number;
  intensity: number;
} {
  const mag = Math.min(1, Math.hypot(tiltX, tiltY));
  const angleDeg = 128 + tiltX * 26 - tiltY * 14;
  const offsetPct = 50 + tiltX * 36 + tiltY * 22;
  const intensity = Number((0.06 + mag * 0.24).toFixed(3));
  return { angleDeg, offsetPct, intensity };
}

function getScreenOrientationDeg(): number {
  if (typeof window === 'undefined') return 0;
  const so = (window.screen as any)?.orientation?.angle;
  if (typeof so === 'number' && Number.isFinite(so)) return so;
  const legacy = (window as any).orientation;
  return typeof legacy === 'number' && Number.isFinite(legacy) ? legacy : 0;
}

/**
 * Unified 3D Gravity Gyroscope (Android/iOS) + Pointer 3D Magnetic Tilt (Desktop) composable.
 * - Auto-calibrates relative holding posture zero-point on activation (works lying down or sitting up)
 * - Gracefully handles iOS 13+ DeviceOrientationEvent.requestPermission()
 * - Immediately disconnects listeners & stops rAF when inactive or page hidden
 */
export function useGravityParallax(options: GravityParallaxOptions) {
  const tiltX = ref(0);
  const tiltY = ref(0);
  const mode = ref<'idle' | 'gyro' | 'pointer'>('idle');
  const permissionNeeded = ref(false);
  const calibrated = ref(false);

  let targetX = 0;
  let targetY = 0;
  let curX = 0;
  let curY = 0;

  let zeroBeta: number | null = null;
  let zeroGamma: number | null = null;
  let sampleCount = 0;
  let sumBeta = 0;
  let sumGamma = 0;
  let receivedGyroEvent = false;
  let gyroListening = false;
  let nativeGravityUnsub: (() => void) | null = null;
  let nativeGravityRunning = false;
  let nativeZeroX: number | null = null;
  let nativeZeroY: number | null = null;
  let nativeZeroCount = 0;
  let nativeZeroSumX = 0;
  let nativeZeroSumY = 0;
  let rafId = 0;
  let lastTs = 0;

  function recalibrate() {
    zeroBeta = null;
    zeroGamma = null;
    sampleCount = 0;
    sumBeta = 0;
    sumGamma = 0;
    nativeZeroX = null;
    nativeZeroY = null;
    nativeZeroCount = 0;
    nativeZeroSumX = 0;
    nativeZeroSumY = 0;
    calibrated.value = false;
  }

  function stepAnimation(now: number) {
    rafId = 0;
    const isRunning = options.active() && (typeof document === 'undefined' || !document.hidden);
    const dt = lastTs > 0 ? (now - lastTs) / 1000 : 0.016;
    lastTs = now;

    const goalX = isRunning ? targetX : 0;
    const goalY = isRunning ? targetY : 0;
    const next = stepLowPassTilt({ tiltX: curX, tiltY: curY }, { tiltX: goalX, tiltY: goalY }, dt);
    curX = Math.abs(next.tiltX) < 0.002 && goalX === 0 ? 0 : next.tiltX;
    curY = Math.abs(next.tiltY) < 0.002 && goalY === 0 ? 0 : next.tiltY;

    const scale = strengthScale(options.strength ? options.strength() : 'normal');
    tiltX.value = clampUnit(curX * scale);
    tiltY.value = clampUnit(curY * scale);

    const stillMoving = Math.abs(goalX - curX) > 0.0025 || Math.abs(goalY - curY) > 0.0025;
    if (isRunning && (receivedGyroEvent || mode.value === 'pointer' || stillMoving)) {
      rafId = requestAnimationFrame(stepAnimation);
    } else if (stillMoving) {
      rafId = requestAnimationFrame(stepAnimation);
    } else {
      lastTs = 0;
    }
  }

  function ensureLoop() {
    if (rafId || typeof requestAnimationFrame === 'undefined') return;
    lastTs = performance.now();
    rafId = requestAnimationFrame(stepAnimation);
  }

  function onDeviceOrientation(e: DeviceOrientationEvent) {
    if (!options.active()) return;
    if (typeof e.beta !== 'number' || typeof e.gamma !== 'number') return;
    receivedGyroEvent = true;
    mode.value = 'gyro';

    if (zeroBeta === null || zeroGamma === null) {
      sumBeta += e.beta;
      sumGamma += e.gamma;
      sampleCount += 1;
      if (sampleCount >= 3) {
        zeroBeta = sumBeta / sampleCount;
        zeroGamma = sumGamma / sampleCount;
        calibrated.value = true;
      }
      return;
    }

    const norm = normalizeGravityAngles(
      e.beta,
      e.gamma,
      zeroBeta,
      zeroGamma,
      getScreenOrientationDeg(),
    );
    targetX = norm.tiltX;
    targetY = norm.tiltY;
    ensureLoop();
  }

  function attachListeners() {
    if (typeof window === 'undefined') return;
    // 1. Android Native 60Hz SensorManager Gravity Stream (bypasses WebView DeviceOrientation throttling & gimbal lock!)
    if (Capacitor.isNativePlatform() && Capacitor.getPlatform() === 'android' && !nativeGravityRunning) {
      nativeGravityRunning = true;
      void echoSystem
        .onMotionGravityChange((ev) => {
          if (!options.active()) return;
          receivedGyroEvent = true;
          mode.value = 'gyro';
          if (nativeZeroX === null || nativeZeroY === null) {
            nativeZeroSumX += ev.tiltX;
            nativeZeroSumY += ev.tiltY;
            nativeZeroCount += 1;
            if (nativeZeroCount >= 4) {
              nativeZeroX = nativeZeroSumX / nativeZeroCount;
              nativeZeroY = nativeZeroSumY / nativeZeroCount;
              calibrated.value = true;
            }
            return;
          }
          targetX = clampUnit((ev.tiltX - nativeZeroX) * 1.45);
          targetY = clampUnit((ev.tiltY - nativeZeroY) * 1.45);
          ensureLoop();
        })
        .then((unsub) => {
          if (!nativeGravityRunning) {
            unsub();
            return;
          }
          nativeGravityUnsub = unsub;
          return echoSystem.startMotionSensors({ gravity: true });
        })
        .catch(() => {});
    }

    // 2. Web / iOS DeviceOrientation gyroscope stream (Desktop pointer auto-rotate intentionally disabled!)
    const doe = (window as any).DeviceOrientationEvent;
    if (doe && typeof doe.requestPermission === 'function') {
      const alreadyGranted = sessionStorage.getItem('melune.iosMotionGranted') === '1';
      if (alreadyGranted && !gyroListening) {
        window.addEventListener('deviceorientation', onDeviceOrientation, { passive: true });
        gyroListening = true;
        permissionNeeded.value = false;
      } else if (!alreadyGranted) {
        permissionNeeded.value = true;
      }
    } else if (doe && !gyroListening && !(Capacitor.isNativePlatform() && Capacitor.getPlatform() === 'android')) {
      window.addEventListener('deviceorientation', onDeviceOrientation, { passive: true });
      gyroListening = true;
    }
  }

  function detachListeners() {
    if (typeof window === 'undefined') return;
    if (nativeGravityRunning) {
      nativeGravityRunning = false;
      nativeGravityUnsub?.();
      nativeGravityUnsub = null;
      void echoSystem.startMotionSensors({ gravity: false }).catch(() => {});
    }
    if (gyroListening) {
      window.removeEventListener('deviceorientation', onDeviceOrientation);
      gyroListening = false;
    }
    targetX = 0;
    targetY = 0;
  }

  async function requestIosMotionPermission(): Promise<boolean> {
    if (typeof window === 'undefined') return false;
    const doe = (window as any).DeviceOrientationEvent;
    if (!doe || typeof doe.requestPermission !== 'function') {
      permissionNeeded.value = false;
      return true;
    }
    try {
      const res = await doe.requestPermission();
      if (res === 'granted') {
        sessionStorage.setItem('melune.iosMotionGranted', '1');
        permissionNeeded.value = false;
        recalibrate();
        if (!gyroListening) {
          window.addEventListener('deviceorientation', onDeviceOrientation, { passive: true });
          gyroListening = true;
        }
        return true;
      }
    } catch {
      // user denied or non-secure context
    }
    return false;
  }

  watch(
    () => options.active(),
    (isActive) => {
      if (isActive) {
        recalibrate();
        attachListeners();
      } else {
        detachListeners();
        ensureLoop();
      }
    },
    { immediate: true },
  );

  onMounted(() => {
    if (options.active()) {
      recalibrate();
      attachListeners();
    }
  });

  onUnmounted(() => {
    detachListeners();
    if (rafId) {
      cancelAnimationFrame(rafId);
      rafId = 0;
    }
  });

  return {
    tiltX,
    tiltY,
    mode,
    calibrated,
    permissionNeeded,
    recalibrate,
    requestIosMotionPermission,
  };
}
