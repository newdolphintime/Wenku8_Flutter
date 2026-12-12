#version 460 core
precision highp float;
#include <flutter/runtime_effect.glsl>

uniform float uDark;
uniform float uOpacity;
uniform vec2 uCrop;
uniform float uRadius;
uniform sampler2D uCover;
out vec4 fragColor;

vec3 cover(vec2 uv) {
    return texture(uCover, 0.5 + (clamp(uv, 0.0, 1.0) - 0.5) * uCrop).rgb;
}

void main() {
    // The book's bottom edge crosses the ellipse just above its widest point.
    // Keep a broad contact band and feather the curved rim to transparent.
    vec2 p = FlutterFragCoord().xy;
    vec2 arc = vec2(p.x, (p.y - 0.18) / 0.82);
    float rim = 1.0 - smoothstep(0.38, 1.0, dot(arc, arc));
    float fade = smoothstep(0.0, 1.0, p.y);
    float alpha = rim * (1.0 - 0.90 * fade) * uOpacity;

    // Mirror the lower cover, compressing it into the shallow arc. Widen
    // the sampling footprint away from the contact edge to soften detail.
    vec2 uv = vec2(0.5 + p.x * uRadius, 1.0 - p.y * (0.115 + 0.06 * p.y));
    // Rotate the four outer taps so thin lines soften along both axes.
    vec2 spread = vec2(1.0, 0.73) * (0.014 + 0.052 * p.y);
    vec2 a = spread * vec2(1.0, 0.45);
    vec2 b = spread * vec2(-0.45, 1.0);
    vec3 soft = (cover(uv + a) + cover(uv - a) +
                 cover(uv + b) + cover(uv - b)) * 0.25;
    vec3 color = mix(cover(uv), soft, 0.68 + 0.14 * fade);
    color = mix(color, vec3(uDark), 0.035 + 0.10 * fade);
    fragColor = vec4(color * alpha, alpha);
}
