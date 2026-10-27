#include <flutter/runtime_effect.glsl>

uniform vec2 u_size;
uniform sampler2D u_backdrop;
out vec4 frag_color;

void main() {
  vec2 uv = FlutterFragCoord().xy / u_size;
  vec2 centered = uv * 2.0 - 1.0;
  float radius = length(centered);
  float edge = smoothstep(0.48, 1.0, radius);
  // Bend the backdrop toward the optical centre; the edge carries most of the distortion.
  vec2 refracted = 0.5 + centered * (0.47 - 0.055 * edge);
  vec4 backdrop = texture(u_backdrop, clamp(refracted, 0.0, 1.0));
  frag_color = mix(backdrop, vec4(0.82, 0.87, 0.95, backdrop.a), 0.075);
}
