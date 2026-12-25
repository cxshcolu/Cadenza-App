#include <flutter/runtime_effect.glsl>

// Flutter ImageFilter.shader automatically binds:
//   floats 0..1 -> uSize (backdrop texture size in physical pixels)
//   sampler 0   -> uTexture (backdrop pixels behind the widget)
// Custom uniforms bound by GlassSurface:
//   floats 2..5 -> uRect (widget left, top, width, height in physical pixels)
//   float  6    -> uRadius (corner radius in physical pixels)
//   float  7    -> uIntensity (0.2 .. 1.0)
//   float  8    -> uRim (0.0 or 1.0)
uniform vec2 uSize;
uniform vec4 uRect;
uniform float uRadius;
uniform float uIntensity;
uniform float uRim;
uniform sampler2D uTexture;

out vec4 fragColor;

float sdRoundedBox(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + vec2(r);
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

vec3 sampleGaussian(vec2 uv, vec2 texel, float spread) {
    // 13-tap smooth frosted glass kernel
    vec3 acc = texture(uTexture, clamp(uv, 0.002, 0.998)).rgb * 0.20;
    vec2 o1 = vec2(spread, 0.0) * texel;
    vec2 o2 = vec2(0.0, spread) * texel;
    vec2 d1 = vec2(spread, spread) * 0.7071 * texel;
    vec2 d2 = vec2(spread, -spread) * 0.7071 * texel;
    acc += texture(uTexture, clamp(uv + o1, 0.002, 0.998)).rgb * 0.09;
    acc += texture(uTexture, clamp(uv - o1, 0.002, 0.998)).rgb * 0.09;
    acc += texture(uTexture, clamp(uv + o2, 0.002, 0.998)).rgb * 0.09;
    acc += texture(uTexture, clamp(uv - o2, 0.002, 0.998)).rgb * 0.09;
    acc += texture(uTexture, clamp(uv + d1, 0.002, 0.998)).rgb * 0.07;
    acc += texture(uTexture, clamp(uv - d1, 0.002, 0.998)).rgb * 0.07;
    acc += texture(uTexture, clamp(uv + d2, 0.002, 0.998)).rgb * 0.07;
    acc += texture(uTexture, clamp(uv - d2, 0.002, 0.998)).rgb * 0.07;
    // Outer soft halo taps for creamy iOS blur
    acc += texture(uTexture, clamp(uv + o1 * 1.9, 0.002, 0.998)).rgb * 0.04;
    acc += texture(uTexture, clamp(uv - o1 * 1.9, 0.002, 0.998)).rgb * 0.04;
    acc += texture(uTexture, clamp(uv + o2 * 1.9, 0.002, 0.998)).rgb * 0.04;
    acc += texture(uTexture, clamp(uv - o2 * 1.9, 0.002, 0.998)).rgb * 0.04;
    return acc;
}

vec3 boostSaturation(vec3 c, float sat) {
    float luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
    return clamp(mix(vec3(luma), c, sat), 0.0, 1.0);
}

void main() {
    vec2 fragCoord = FlutterFragCoord().xy;
    vec2 safeSize = max(uSize, vec2(1.0));
    vec2 uv = fragCoord / safeSize;
    vec2 texel = 1.0 / safeSize;

    // Exact widget-local coordinates in physical pixels
    vec2 rectSize = max(uRect.zw, vec2(2.0));
    vec2 halfSize = rectSize * 0.5;
    vec2 center = uRect.xy + halfSize;
    vec2 local = fragCoord - center;
    float r = clamp(uRadius, 1.0, min(halfSize.x, halfSize.y));
    float d = sdRoundedBox(local, halfSize, r);

    // Outward SDF gradient normal along the rounded-rect bezel
    float eps = 1.25;
    vec2 grad = vec2(
        sdRoundedBox(local + vec2(eps, 0.0), halfSize, r) - sdRoundedBox(local - vec2(eps, 0.0), halfSize, r),
        sdRoundedBox(local + vec2(0.0, eps), halfSize, r) - sdRoundedBox(local - vec2(0.0, eps), halfSize, r)
    );
    vec2 normal = length(grad) > 0.0001 ? normalize(grad) : vec2(0.0, -1.0);

    // Vitro / Apple Liquid Glass curved bezel profile:
    // Strong optical lens magnification + light bending along the outer 22-36px rim
    float minHalf = min(halfSize.x, halfSize.y);
    float bezelWidth = min(minHalf * 0.65, 22.0 + 16.0 * uIntensity);
    float edgeT = clamp(1.0 + d / max(bezelWidth, 1.0), 0.0, 1.0);
    // Steep convex glass curvature near the edge
    float lensCurve = pow(edgeT, 2.1);

    // Optical refraction displacement (bends background pixels dramatically around the rim)
    float refractPx = (14.0 + 22.0 * uIntensity) * lensCurve;
    // Chromatic RGB dispersion fringing along the curved bezel
    float chromaPx = (2.8 + 4.2 * uIntensity) * lensCurve;

    vec2 baseUv = uv - normal * refractPx * texel;
    // Crisp clear lens near the bezel, creamy blur in the center
    float blurSpread = (5.0 + 7.5 * uIntensity) * (1.0 - 0.62 * lensCurve);

    vec3 colR = sampleGaussian(baseUv - normal * chromaPx * texel, texel, blurSpread);
    vec3 colG = sampleGaussian(baseUv, texel, blurSpread);
    vec3 colB = sampleGaussian(baseUv + normal * chromaPx * texel, texel, blurSpread);
    vec3 refracted = vec3(colR.r, colG.g, colB.b);

    // Apple Liquid Glass vibrancy & adaptive dark-glass tint
    refracted = boostSaturation(refracted, 1.55 + 0.65 * uIntensity);
    vec3 tinted = mix(refracted, vec3(0.07, 0.09, 0.14), 0.24 - 0.10 * uIntensity);

    // Specular rim highlight (bright crisp top-left caustic + soft bottom-right bounce)
    float rimBand = smoothstep(-3.6, -0.5, d) * smoothstep(1.2, -0.2, d);
    float topLeft = clamp(dot(normal, normalize(vec2(-0.55, -0.84))), 0.0, 1.0);
    float botRight = clamp(dot(normal, normalize(vec2(0.45, 0.89))), 0.0, 1.0);
    float specular = (0.16 + 0.72 * pow(topLeft, 1.7) + 0.34 * pow(botRight, 2.0)) * rimBand * uRim;

    // Inner curved bevel caustic glow just inside the edge
    float innerGlow = lensCurve * (0.06 + 0.07 * uIntensity);

    // Soft top-edge glass sheen
    float localY = clamp((local.y + halfSize.y) / rectSize.y, 0.0, 1.0);
    float topSheen = smoothstep(0.42, 0.0, localY) * (0.08 + 0.07 * uIntensity);

    vec3 finalRgb = clamp(tinted + vec3(specular + innerGlow + topSheen), 0.0, 1.0);
    fragColor = vec4(finalRgb, 1.0);
}
