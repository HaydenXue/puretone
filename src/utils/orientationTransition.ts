export type OrientationTransitionPhase = 'idle' | 'fading-out' | 'rotating' | 'revealing';

/**
 * Checks whether the current WebView viewport dimensions already match the requested orientation.
 */
export function doesViewportMatchOrientation(
  width: number,
  height: number,
  targetLandscape: boolean,
): boolean {
  if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) {
    return false;
  }
  return targetLandscape ? width > height : height >= width;
}

/**
 * Maps orientation choreography phases to pure-GPU CSS state classes so portrait <-> landscape
 * never mounts Canvas at stale dimensions or flashes black mid-rotation.
 */
export function computeOrientationStageClass(phase: OrientationTransitionPhase): string {
  switch (phase) {
    case 'fading-out':
      return 'is-rot-fading-out';
    case 'rotating':
      return 'is-rot-hidden';
    case 'revealing':
      return 'is-rot-revealing';
    default:
      return '';
  }
}
