#include <flutter/runtime_effect.glsl>

// Liquid-glass rim for the navigation lens. Runs as an ImageFilter over the lens content
// (the tab labels under the lens, already aligned 1:1), so the texture is exactly the lens.
uniform vec2 u_size;     // set by the engine: texture size in physical pixels
uniform float u_radius;  // corner radius in physical pixels
uniform sampler2D u_content;
out vec4 frag_color;

// Signed distance to a rounded rectangle centred on the origin (negative inside).
float sdRoundRect(vec2 q, vec2 half_size, float r) {
  vec2 d = abs(q) - half_size + r;
  return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - r;
}

vec4 sampleAt(vec2 p) {
  // No GLES y-flip here: on this engine the filter input already matches FlutterFragCoord
  // (flipping turned the labels upside down on Windows).
  return texture(u_content, clamp(p / u_size, 0.0, 1.0));
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec2 half_size = u_size * 0.5;
  vec2 q = p - half_size;
  float r = min(u_radius, min(half_size.x, half_size.y));
  float d = sdRoundRect(q, half_size, r);

  // Only a thin band at the rim bends; the middle is an exact 1:1 copy.
  float band = max(r * 0.42, 1.0);
  float depth = clamp(-d / band, 0.0, 1.0);
  float bend = (1.0 - depth) * (1.0 - depth);
  if (bend <= 0.0001) {
    frag_color = sampleAt(p);
    return;
  }

  // Surface normal of the rounded rectangle (points outward).
  float e = 1.0;
  vec2 n = vec2(
    sdRoundRect(q + vec2(e, 0.0), half_size, r) - sdRoundRect(q - vec2(e, 0.0), half_size, r),
    sdRoundRect(q + vec2(0.0, e), half_size, r) - sdRoundRect(q - vec2(0.0, e), half_size, r));
  n = length(n) > 0.0 ? normalize(n) : vec2(0.0);

  // Pull the image inward near the edge (magnified rim), with a faint colour split.
  float shift = bend * band * 0.55;
  vec4 c = sampleAt(p - n * shift);
  float cr = sampleAt(p - n * shift * 1.08).r;
  float cb = sampleAt(p - n * shift * 0.92).b;
  frag_color = vec4(cr, c.g, cb, c.a);
}
