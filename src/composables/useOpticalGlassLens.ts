import { onBeforeUnmount, watch, type Ref } from 'vue';
import { useSettingsStore } from '@/stores/settings';
import {
  attachOpticalGlassLens,
  type AttachedOpticalGlassLens,
  type OpticalGlassLensOptions,
} from '@/utils/liquidGlassLens';

/**
 * Vue composable that mounts `0kzh/glisse` Snell optical refraction + 1.22px directional
 * specular rim onto compact floating glass capsule elements (TabBar / MiniPlayer / Desktop Dock).
 *
 * Enabled by default (`enableOpticalGlassRefraction = true`) for crystal water-droplet refraction
 * on floating capsules while full-screen bottom sheets remain opaque zero-blur. Automatically
 * detaches when the user disables optical refraction or enables Low-GPU mode in Settings.
 */
export function useOpticalGlassLens(
  elRef: Ref<HTMLElement | null>,
  variant: OpticalGlassLensOptions['variant'] = 'capsule',
  radius?: number,
): void {
  const settings = useSettingsStore();
  let handle: AttachedOpticalGlassLens | null = null;
  let boundEl: HTMLElement | null = null;

  const detach = () => {
    handle?.destroy();
    handle = null;
    boundEl = null;
  };

  watch(
    [
      elRef,
      () => settings.liquidGlassPreset,
      () => settings.isDark,
      () => settings.enableOpticalGlassRefraction,
      () => settings.desktopLowGpuMode,
    ],
    ([el, preset, isDark, opticalEnabled, lowGpu]) => {
      if (!el || !opticalEnabled || lowGpu) {
        detach();
        return;
      }
      const opts: OpticalGlassLensOptions = {
        preset,
        isDark,
        variant,
        radius,
      };
      if (boundEl !== el || !handle) {
        detach();
        boundEl = el;
        handle = attachOpticalGlassLens(el, opts);
      } else {
        handle.update(opts);
      }
    },
    { immediate: true, flush: 'post' },
  );

  onBeforeUnmount(() => {
    detach();
  });
}
