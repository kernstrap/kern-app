// LOCAL PATCH 197: the weather sky behind Home.
//
// One SwiftUI colour effect draws the whole sky: a gradient for the sun's height, stars and the Milky Way on
// a clear night, two layers of clouds lit from the sun or moon, fog, rain, snow and lightning. Every layer
// that the weather does not need is skipped.

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

namespace kernsky {

float h21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float nz(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(h21(i), h21(i + float2(1, 0)), u.x), mix(h21(i + float2(0, 1)), h21(i + 1.0), u.x), u.y);
}

float fbm(float2 p, int octaves) {
    float v = 0.0, a = 0.5;
    const float2x2 m = float2x2(float2(1.6, 1.2), float2(-1.2, 1.6));
    for (int i = 0; i < octaves; i++) { v += a * nz(p); p = m * p; a *= 0.5; }
    return v;
}

float cloud(float2 q, float t) {
    q += 0.45 * float2(fbm(q * 0.7 + t * 0.015, 3), fbm(q * 0.7 + 5.2 - t * 0.012, 3));
    return fbm(q, 5);
}

float star(float2 p, float sc, float thr, float t, float height) {
    float2 g = p * sc, id = floor(g), f = fract(g) - 0.5;
    float h = h21(id);
    if (h < thr) return 0.0;
    float2 o = (float2(h21(id + 3.1), h21(id + 7.7)) - 0.5) * 0.7;
    float d = length(f - o);
    float b = pow(h21(id + 1.3), 7.0) * 1.2 + 0.12;
    float tw = 0.55 + 0.45 * sin(t * (0.8 + 3.0 * h21(id + 9.0)) + h * 40.0);
    float r = (0.35 + 0.8 * b) / (height / sc);   // a point or two across, in cell units
    return b * tw * (smoothstep(r, 0.0, d) + 0.35 * exp(-d * d / (r * r * 5.0)));
}

float rainLayer(float2 p, float sc, float spd, float len, float w, float rain, float t) {
    float k = sc * 0.07;
    float2 q = float2(p.x * sc + p.y * sc * 0.1, p.y * k + t * spd * k);
    float2 id = floor(q), f = fract(q);
    float h = h21(id);
    if (h > rain * 0.85) return 0.0;
    float x = 0.15 + 0.7 * fract(h * 17.3);
    float fy = fract(f.y - fract(h * 31.7));
    return smoothstep(w, 0.0, abs(f.x - x)) * smoothstep(0.0, 0.04, fy) * smoothstep(len, len * 0.25, fy);
}

float snowLayer(float2 p, float sc, float spd, float r, float soft, float snow, float t) {
    float2 q = p * sc;
    q.y += t * spd * sc;
    q.x += 0.25 * sin(t * 0.5 + p.y * 2.0);
    float2 id = floor(q), f = fract(q) - 0.5;
    float h = h21(id);
    if (h > snow * 0.38) return 0.0;
    float2 o = (float2(h21(id + 1.7), h21(id + 4.3)) - 0.5) * 0.6;
    o.x += 0.12 * sin(t * 1.1 + h * 20.0);
    return smoothstep(r, r * soft, length(f - o));
}

}  // namespace kernsky

using namespace kernsky;

/// `position` and `bounds` are in points, y down.
[[ stitchable ]] half4 kernSky(float2 position, half4 color, float4 bounds, float t,
                              float cover, float oc, float rain, float snow, float fog, float wind, float storm,
                              float flash, float sunE, float sunX, float2 flashP) {
    float2 size = bounds.zw;
    float2 uv = float2(position.x / size.x, 1.0 - position.y / size.y);
    float asp = size.x / size.y;
    float2 p = float2(uv.x * asp, uv.y);

    float e = sunE;
    float dayF = smoothstep(-0.15, 0.35, e);
    float tw = exp(-pow((e - 0.02) / 0.17, 2.0));
    float nightF = 1.0 - smoothstep(-0.3, 0.0, e);

    float3 zen = mix(float3(0.008, 0.014, 0.04), float3(0.05, 0.17, 0.42), dayF);   // a deep day blue, so white text holds
    float3 hor = mix(float3(0.035, 0.055, 0.12), float3(0.30, 0.48, 0.70), dayF);
    zen = mix(zen, float3(0.12, 0.15, 0.33), tw * 0.7);
    hor = mix(hor, float3(0.98, 0.56, 0.36), tw * 0.9);
    float hy = pow(uv.y, 0.6);
    float3 sky = mix(hor, zen, hy);
    sky += float3(0.55, 0.25, 0.35) * tw * exp(-pow((uv.y - 0.45) / 0.18, 2.0)) * 0.25;

    // LOCAL PATCH 244: an overcast night is a lit grey, not black, so its clouds show.
    float3 grey = mix(float3(0.15, 0.16, 0.20), float3(0.48, 0.53, 0.58), dayF);
    grey = mix(grey, float3(0.42, 0.34, 0.35), tw * 0.45);
    grey *= 1.0 - 0.45 * storm;
    sky = mix(sky, mix(grey * 1.12, grey * 0.78, hy), oc);

    // Patch 197, second pass: by day the sun stands above the screen and only a soft warm light comes down
    // from it; a disc shows only low at sunrise and sunset.
    float2 sp = float2(sunX * asp, mix(0.32, 1.07, smoothstep(-0.1, 0.45, e)));   // by day just above the top edge
    float sd = length(p - sp);
    float3 sunC = mix(float3(1.0, 0.55, 0.3), float3(1.0, 0.96, 0.88), dayF);
    float sunV = smoothstep(-0.12, 0.02, e) * (1.0 - oc) * (1.0 - cover * 0.5);
    float glare = exp(-sd * 2.6) * 0.16 + exp(-sd * 14.0) * 0.18;
    float3 col = sky + sunC * glare * sunV;
    col += sunC * smoothstep(0.022, 0.019, sd) * sunV * 0.9 * (1.0 - smoothstep(0.85, 1.0, sp.y));

    // Sunshine: soft rays fanning down from the sun above the edge, turning slowly, and sunlit specks drifting
    // in them. Faint over the top bar and the cards; strongest in the open sky beside them.
    float shine = sunV * smoothstep(0.0, 0.25, e);
    if (shine > 0.01) {
        float2 dv = p - sp;
        float ang = atan2(dv.x, -dv.y);   // 0 straight down from the sun
        float rays = nz(float2(ang * 9.0, t * 0.04)) * 0.6 + nz(float2(ang * 23.0 + 4.0, t * 0.07)) * 0.4;
        rays = pow(smoothstep(0.35, 0.95, rays), 1.6);
        float reach = exp(-sd * 1.35) * smoothstep(0.02, 0.18, sd);
        col += sunC * rays * reach * 0.16 * shine;
        // Specks: a sparse grid drifting down and sideways, brighter near the sun, each one breathing.
        float2 g = p * 16.0 + float2(t * 0.05, t * 0.11);
        float2 id = floor(g), f = fract(g) - 0.5;
        float h = h21(id + 17.0);
        if (h > 0.78) {
            float2 o = (float2(h21(id + 2.3), h21(id + 5.9)) - 0.5) * 0.7;
            float d = length(f - o);
            float pulse = 0.5 + 0.5 * sin(t * (0.6 + h * 1.5) + h * 30.0);
            float r = 0.05 + 0.06 * h21(id + 8.1);
            col += sunC * smoothstep(r, 0.0, d) * pulse * (0.15 + 0.6 * exp(-sd * 1.8)) * 0.55 * shine;
        }
    }

    // Stars, the Milky Way and the moon, on a night the clouds leave open.
    float vis = nightF * nightF * (1.0 - oc);
    float2 mp = float2(0.6 * asp, 0.945);   // between the status bar and the top bar
    if (vis > 0.01) {
        float band = exp(-pow((p.y - (0.95 - 0.55 * p.x)) / 0.13, 2.0));
        float mw = band * fbm(p * 5.0 + 3.0, 5) * fbm(p * 11.0, 4);
        col += float3(0.5, 0.55, 0.8) * mw * 0.35 * vis;
        float s = star(p, 60.0, 0.80 + 0.1 * (1.0 - band), t, size.y)
                + star(p, 120.0, 0.93 - 0.1 * band, t, size.y) * 0.45
                + star(p + 0.37, 28.0, 0.9, t, size.y) * 1.3;
        col += float3(0.9, 0.93, 1.0) * s * vis;
        float md = length(p - mp);
        float moon = smoothstep(0.018, 0.0165, md) * (0.72 + 0.28 * fbm((p - mp) * 90.0, 4));
        col = mix(col, float3(0.93, 0.94, 0.98) * 0.9, moon * vis);
        col += float3(0.6, 0.65, 0.85) * (exp(-md * 14.0) * 0.12 + exp(-md * 40.0) * 0.12) * vis;
    }

    // Two layers of cloud, lit from the sun or the moon.
    cover = cover + 0.16 * dayF * (1.0 - cover);   // a few thin clouds on a clear day
    if (cover > 0.005) {
        float2 ld = normalize((nightF > 0.5 ? mp : sp) - p + 1e-4);
        float lightB = mix(0.42, 1.0, dayF);   // LOCAL PATCH 244: moonlit edges (was 0.16 at night)
        float3 litC = mix(float3(0.55, 0.6, 0.78),
                          mix(float3(1.0, 0.66, 0.48), float3(1.0), smoothstep(0.0, 0.3, e)),
                          smoothstep(-0.2, 0.0, e)) * lightB;
        float3 shC = mix(float3(0.07, 0.075, 0.095), float3(0.52, 0.56, 0.63), dayF) * (1.0 - 0.5 * oc) * (1.0 - 0.55 * storm);
        shC = mix(shC, float3(0.45, 0.32, 0.38) * 0.8, tw * 0.5 * (1.0 - oc));
        for (int i = 0; i < 2; i++) {
            float fi = float(i);
            float2 S = float2((1.3 + fi * 0.9) * (1.0 - 0.55 * wind), 2.3 + fi * 1.6);
            float2 q = p * S + float2(t * 0.02 * (1.0 + wind * 6.0) * (1.0 + fi * 0.7), fi * 9.0);
            float dn = cloud(q, t);
            float cv = cover * (0.7 + 0.45 * uv.y);
            float th = mix(0.8, 0.2, cv);
            float d = smoothstep(th, th + 0.2 + 0.15 * oc, dn);
            if (d < 0.001) continue;
            float dn2 = cloud(q + ld * 0.14, t);
            float lit = clamp(0.5 + (dn - dn2) * 4.0, 0.0, 1.0);
            float3 cc = mix(shC, litC, lit * (1.0 - 0.6 * oc * dayF));   // LOCAL PATCH 244: night overcast keeps its light
            cc += sunC * glare * sunV * (1.0 - d) * 0.6;
            cc += float3(0.75, 0.8, 1.0) * flash * (0.35 + 1.6 * exp(-length(p - flashP) * 3.5)) * (0.5 + lit);
            col = mix(col, cc, d * (0.8 + 0.2 * fi));
        }
    }
    col += float3(0.6, 0.65, 0.85) * flash * 0.12;
    // LOCAL PATCH 244: the moon through cloud: a soft bright patch where it stands, and the town's warm glow
    // low on the cloud base, so a covered night reads as a sky.
    float hidden = nightF * clamp(max(oc, cover * 0.8), 0.0, 1.0);
    if (hidden > 0.01) {
        float mdc = length(p - mp);
        col += float3(0.62, 0.66, 0.82) * (exp(-mdc * 4.5) * 0.22 + exp(-mdc * 16.0) * 0.16) * hidden;
        col += float3(0.16, 0.10, 0.07) * smoothstep(0.55, 0.0, uv.y) * hidden;
    }

    if (fog > 0.005) {
        float fg = fbm(float2(p.x * 1.1 + t * 0.035, p.y * 3.2) + fbm(p * 1.7 + t * 0.02, 3), 5);
        float3 fogC = mix(float3(0.11, 0.12, 0.14), float3(0.78, 0.8, 0.82), dayF);
        fogC = mix(fogC, float3(0.85, 0.66, 0.58), tw * 0.4);
        col = mix(col, fogC, fog * clamp((0.3 + 0.65 * fg) * (0.45 + 0.55 * smoothstep(1.0, 0.0, uv.y)), 0.0, 0.92));
    }

    if (rain > 0.005) {
        float3 rc = mix(float3(0.45, 0.5, 0.6), float3(0.85, 0.9, 0.97), dayF);
        float rr = rainLayer(p, 22.0, 1.9, 0.38, 0.05, rain, t) * 0.32
                 + rainLayer(p + 0.3, 45.0, 1.5, 0.32, 0.045, rain, t) * 0.24
                 + rainLayer(p + 0.7, 90.0, 1.15, 0.26, 0.045, rain, t) * 0.16;
        col = mix(col, grey, rain * 0.18);
        col += rc * rr;
    }

    if (snow > 0.005) {
        float sn = snowLayer(p, 6.0, 0.11, 0.07, 0.0, snow, t) * 0.35
                 + snowLayer(p + 0.5, 13.0, 0.08, 0.06, 0.3, snow, t) * 0.7
                 + snowLayer(p + 0.2, 26.0, 0.06, 0.05, 0.5, snow, t) * 0.55
                 + snowLayer(p + 0.8, 48.0, 0.045, 0.05, 0.6, snow, t) * 0.4;
        col += float3(0.95, 0.96, 1.0) * sn * mix(0.6, 1.0, dayF);
    }

    col += (h21(position + fract(t)) - 0.5) / 255.0;   // against banding in the gradients
    return half4(half3(saturate(col)), 1.0);
}
