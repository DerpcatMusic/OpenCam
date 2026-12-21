#include <flutter/runtime_effect.glsl>

// Real-time OpenCam v2 Impeller/Skia preview shader.
// Uniform order matches ImageFilter.shader: uSize (vec2) + uTexture (sampler2D) + look uniforms.
uniform vec2 uSize;
uniform float uGrid;       // 0.0 = off, 1.0 = rule-of-thirds + center cross
uniform float uVignette;   // subtle studio viewfinder vignette overlay (0.0..0.4)
uniform float uAccent;     // subtle active-recording / live border glow (0.0..1.0)
uniform sampler2D uTexture;

out vec4 fragColor;

void main() {
    vec2 pos = FlutterFragCoord().xy;
    vec2 uv = pos / max(uSize, vec2(1.0));
#ifdef IMPELLER_TARGET_OPENGLES
    uv.y = 1.0 - uv.y;
#endif
    vec4 color = texture(uTexture, uv);

    // Optional studio viewfinder vignette for calm framing comfort.
    if (uVignette > 0.001) {
        float d = distance(uv, vec2(0.5)) * 1.4142;
        float vig = clamp(1.0 - uVignette * d * d, 0.4, 1.0);
        color.rgb *= vig;
    }

    // Crisp hairline rule-of-thirds + subtle center crosshair when framing grid is on.
    if (uGrid > 0.5) {
        vec2 px = vec2(1.0) / max(uSize, vec2(1.0));
        float gx = min(abs(uv.x - 0.33333), abs(uv.x - 0.66667));
        float gy = min(abs(uv.y - 0.33333), abs(uv.y - 0.66667));
        float line = max(
            1.0 - smoothstep(0.0, px.x * 1.25, gx),
            1.0 - smoothstep(0.0, px.y * 1.25, gy)
        );
        // Small center reticle.
        vec2 c = abs(uv - vec2(0.5)) * uSize;
        float cross = (c.x < 10.0 && c.y < 1.0) || (c.y < 10.0 && c.x < 1.0) ? 0.5 : 0.0;
        float guide = max(line * 0.24, cross * 0.32);
        color.rgb = mix(color.rgb, vec3(1.0), guide);
    }

    // Ultra-subtle live-stream edge halo when virtual camera is active.
    if (uAccent > 0.01) {
        float edge = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
        float rim = (1.0 - smoothstep(0.0, 0.005, edge)) * uAccent * 0.55;
        color.rgb = mix(color.rgb, vec3(0.24, 0.92, 0.72), rim);
    }

    fragColor = color;
}
