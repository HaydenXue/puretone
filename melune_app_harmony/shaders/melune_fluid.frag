#version 460 core
#include <flutter/runtime_effect.glsl>

// Apple Music iOS 26/27 Luminous Multi-Blob Silk Album Backdrop
// Smooth organic radial aurora fields with high-contrast depth & subtle specular glow.
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uColor0;
uniform vec3 uColor1;
uniform vec3 uColor2;
uniform vec3 uColor3;

out vec4 fragColor;

vec3 liftChroma(vec3 c, float satBoost) {
  float luma = dot(c, vec3(0.299, 0.587, 0.114));
  vec3 sat = mix(vec3(luma), c, satBoost);
  return clamp(sat, 0.0, 1.0);
}

void main() {
  vec2 uv = FlutterFragCoord().xy / max(uSize, vec2(1.0));
  float aspect = uSize.x / max(uSize.y, 1.0);
  vec2 p = (uv - 0.5) * vec2(aspect, 1.0);

  float t = uTime * 0.28;

  // Domain warp for silky Apple Music mesh drift
  vec2 w = vec2(
    sin(p.y * 2.4 + t * 0.9) * 0.12 + cos(p.x * 2.0 - t * 0.7) * 0.08,
    cos(p.x * 2.3 - t * 0.85) * 0.12 + sin(p.y * 2.1 + t * 0.65) * 0.08
  );
  vec2 pw = p + w;

  // 4 distinct drifting luminous orbs
  vec2 c0 = vec2(-0.34 + 0.22 * sin(t * 0.73), -0.30 + 0.18 * cos(t * 0.61));
  vec2 c1 = vec2( 0.36 + 0.20 * cos(t * 0.82), -0.18 + 0.22 * sin(t * 0.57));
  vec2 c2 = vec2(-0.26 + 0.24 * cos(t * 0.66),  0.34 + 0.20 * sin(t * 0.79));
  vec2 c3 = vec2( 0.32 + 0.18 * sin(t * 0.91),  0.30 + 0.22 * cos(t * 0.69));

  float d0 = exp(-dot(pw - c0, pw - c0) * 3.1);
  float d1 = exp(-dot(pw - c1, pw - c1) * 3.4);
  float d2 = exp(-dot(pw - c2, pw - c2) * 3.2);
  float d3 = exp(-dot(pw - c3, pw - c3) * 3.6);

  vec3 col0 = liftChroma(uColor0, 1.48);
  vec3 col1 = liftChroma(uColor1, 1.42);
  vec3 col2 = liftChroma(uColor2, 1.38);
  vec3 col3 = liftChroma(uColor3, 1.45);

  float total = d0 + d1 + d2 + d3 + 0.32;
  vec3 baseDark = mix(col0, col2, 0.5) * 0.20;
  vec3 blended = (col0 * d0 * 1.15 + col1 * d1 * 1.10 + col2 * d2 * 1.02 + col3 * d3 * 1.08 + baseDark * 0.32) / total;

  // Soft silk highlight wave for Apple Music depth (avoids flat muddy monotone)
  float ribbon = 0.5 + 0.5 * sin(pw.x * 3.4 - pw.y * 2.7 + t * 1.15);
  blended += mix(col1, col3, ribbon) * (0.09 * smoothstep(0.35, 0.95, ribbon));

  // Gentle vertical legibility vignette so white lyrics & controls always pop crisply
  float topShade = mix(0.82, 1.0, smoothstep(0.0, 0.18, uv.y));
  float botShade = mix(1.0, 0.66, smoothstep(0.68, 1.0, uv.y));
  float radialDepth = mix(1.04, 0.78, smoothstep(0.15, 0.95, length(p)));

  vec3 finalCol = clamp(blended * topShade * botShade * radialDepth, 0.0, 1.0);

  // Subtle dither to prevent 8-bit banding on OLED screens
  float n = fract(sin(dot(FlutterFragCoord().xy, vec2(12.9898, 78.233))) * 43758.5453);
  finalCol += (n - 0.5) / 255.0;

  fragColor = vec4(clamp(finalCol, 0.0, 1.0), 1.0);
}
