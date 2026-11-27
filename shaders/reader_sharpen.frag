#version 460 core

#include <flutter/runtime_effect.glsl>

// Destination rectangle in local canvas coordinates: (left, top, width, height)
uniform vec4 uDestRect;
// Source image dimensions in texels: (width, height)
uniform vec2 uImageSize;
// Sharpening intensity in [0.0, 1.0]
uniform float uStrength;
uniform sampler2D uTexture;

out vec4 fragColor;

float rec709Luma(vec3 rgb) {
  return dot(rgb, vec3(0.2126, 0.7152, 0.0722));
}

void main() {
  vec2 uv = (FlutterFragCoord().xy - uDestRect.xy) / max(uDestRect.zw, vec2(1.0));
  vec2 clampedUv = clamp(uv, vec2(0.0), vec2(1.0));
  vec2 texel = 1.0 / max(uImageSize, vec2(1.0));

  vec4 c = texture(uTexture, clampedUv);
  vec4 n = texture(uTexture, clamp(clampedUv + vec2(0.0, -texel.y), vec2(0.0), vec2(1.0)));
  vec4 s = texture(uTexture, clamp(clampedUv + vec2(0.0, texel.y), vec2(0.0), vec2(1.0)));
  vec4 w = texture(uTexture, clamp(clampedUv + vec2(-texel.x, 0.0), vec2(0.0), vec2(1.0)));
  vec4 e = texture(uTexture, clamp(clampedUv + vec2(texel.x, 0.0), vec2(0.0), vec2(1.0)));

  // Preserve transparent borders verbatim (premultiplied alpha safe).
  float minAlpha = min(c.a, min(min(n.a, s.a), min(w.a, e.a)));
  float activeMask = step(0.0001, uStrength) * step(0.999, minAlpha);

  float y = rec709Luma(c.rgb);
  float yn = rec709Luma(n.rgb);
  float ys = rec709Luma(s.rgb);
  float yw = rec709Luma(w.rgb);
  float ye = rec709Luma(e.rgb);

  float lo = min(y, min(min(yn, ys), min(yw, ye)));
  float hi = max(y, max(max(yn, ys), max(yw, ye)));
  float detail = y - (yn + ys + yw + ye) * 0.25;

  // Suppress flat-area quantization noise while preserving crisp ink/text edges.
  float gain = smoothstep(0.004, 0.02, hi - lo);
  float limit = 0.12 * uStrength;
  float delta = clamp(3.0 * uStrength * gain * detail, -limit, limit);

  // Clamp enhanced luminance within the local 5-tap range to prevent halo/ringing.
  delta = (clamp(y + delta, lo, hi) - y) * activeMask;
  vec3 sharpened = clamp(c.rgb + vec3(delta), vec3(0.0), vec3(c.a));
  fragColor = vec4(sharpened, c.a);
}
