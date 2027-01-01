// The Nuke marble: clear glass with one line of light bent inside it. The same drawing as the website's
// (nuke_frontend/src/pages/live/marble.ts). The line is a string held at both sides; MarbleLight.swift moves it.
// glass = 1 draws the light alone, for a marble that stands on Apple's clear glass and shows what is under it.
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

namespace marble {
float hs(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float ns(float2 p) {
    float2 i = floor(p), f = fract(p); f = f * f * (3. - 2. * f);
    return mix(mix(hs(i), hs(i + float2(1, 0)), f.x), mix(hs(i + float2(0, 1)), hs(i + float2(1, 1)), f.x), f.y);
}
float fb(float2 p) { return ns(p) * .55 + ns(p * 2.1 + 7.) * .3 + ns(p * 4.3 + 3.) * .15; }
// Iron in the forge: dull red, orange, yellow, white.
float3 forge(float t) {
    return float3(smoothstep(.02, .5, t), .93 * pow(smoothstep(.26, 1.62, t), 1.15), .86 * pow(smoothstep(.95, 1.9, t), 1.25));
}
// Where a ray through the glass lands: straight in the middle, folded back at the shoulder.
float2 lens(float2 p, float much) {
    float r = length(p), c = 1. - clamp((1. - r) / .42, 0., 1.), nz = sqrt(max(1. - c * c, 0.));
    return p - p / max(r, 1e-4) * (1. - nz) * much;
}
float string(float2 p, float3 ma, float3 mb, float lev) {
    float2 q = lens(p, 1.75);
    float u = clamp((q.x + 1.) * .5, 0., 1.) * 3.14159;
    float w = ma.x * sin(u) + ma.y * sin(2. * u) + ma.z * sin(3. * u) + mb.x * sin(4. * u) + mb.y * sin(5. * u) + mb.z * sin(6. * u);
    return q.y - (lev - .15 * sin(q.x * 2.5) + w);
}
float3 night(float y) {
    float3 a = float3(.357, .435, .6), b = float3(.114, .153, .251), c = float3(.043, .063, .125), d = float3(.2, .271, .435);
    return y < .45 ? mix(a, b, y / .45) : y < .62 ? mix(b, c, (y - .45) / .17) : mix(c, d, clamp((y - .62) / .38, 0., 1.));
}
}

[[ stitchable ]] half4 nukeMarble(float2 pos, half4 src, float2 size, float scale, float3 ma, float3 mb, float4 state, float ph, float glass) {
    using namespace marble;
    float lev = state.x, heat = state.y, hit = state.z, glow = state.w;
    float H = min(size.x, size.y) * .4 * (1. + hit * .03 * min(heat + .25, 1.));
    float2 at = pos - size * .5; at.y = -at.y;
    float2 p = at / H;
    float r = length(p), d = (r - 1.) * H, cover = clamp(.5 - d * scale, 0., 1.), hot = smoothstep(.32, 1.5, heat);
    float3 halo = (float3(1., .36, .06) * exp(-max(d, 0.) / (H * .16)) * .9 + float3(1., .24, .03) * exp(-max(d, 0.) / (H * .62)) * .62) * hot;
    halo *= .62 * (1. - smoothstep(.72, .99, length(at) / (size.x * .5)));
    float ha = clamp(max(halo.r, halo.g) * .75, 0., 1.);
    if (cover <= 0.) return half4(half3(min(halo, 1.) * ha), half(ha));

    float s = clamp(1. - r, 0., 1.), c = 1. - clamp(s / .42, 0., 1.);
    float e = .5 / H;
    float v = string(p, ma, mb, lev);
    float2 dv = float2(string(p + float2(e, 0), ma, mb, lev) - string(p - float2(e, 0), ma, mb, lev),
                       string(p + float2(0, e), ma, mb, lev) - string(p - float2(0, e), ma, mb, lev)) * H;
    float n = v / clamp(length(dv), .42, 6.), w = max(.07 * (glass > .5 ? clamp(40. / H, .3, 1.) : 1.) * (1. + hit * .9), 1.6 / (H * scale));
    float lit = .9 * (1. + hit * .6) * (.72 + .28 * smoothstep(0., .6, c));
    float3 L = float3(exp(-pow((n - .62 * w) / w, 2.)), exp(-pow((n - .05 * w) / (w * .95), 2.)), exp(-pow((n + .62 * w) / w, 2.)));
    float3 G = float3(1., .62, .42) * exp(-pow((n - 2.2 * w) / (3.2 * w), 2.)) * .24 + float3(.42, .66, 1.) * exp(-pow((n + 2.2 * w) / (3.2 * w), 2.)) * .24;
    float3 light = (L * 1.12 + G) * lit * mix(float3(1.), float3(1., .8, .55), smoothstep(.3, .9, heat));

    // The heat starts at the edge, eats inward and churns.
    float2 f = lens(p, .9) * float2(.42, .95); float t2 = ph * .16;
    float2 wr = float2(fb(f + float2(t2, -t2)), fb(f + float2(4.7 - t2, 2.1 + t2)));
    float m = ns(f * 1.1 + wr * 1.7 + float2(-t2 * .6, t2 * .8)) * .75 + fb(f * 2. + wr * 1.2) * .25;
    float full = smoothstep(.65, 1.35, heat), edgeIn = heat * 1.12 - s * (.62 - .10 * heat), core = .36 + heat * .47 + .42 * (1. - pow(1. - s, 2.)) - .26 * c * c;
    float T = (mix(edgeIn, core, full) + (m - .5) * mix(.62 * min(heat * 1.3, 1.), .62, full) + hit * .2 * (.35 + c)) * smoothstep(.2, .55, heat);
    float a = smoothstep(.06, .52, T), gw = smoothstep(.56, 1., glow); T *= mix(.72, 1., gw);
    float3 molten = forge(T) * mix(float3(.7, .35, .5), float3(1.), gw) + float3(1., .93, .8) * exp(-pow((p.y - .60 + .10 * p.x * p.x) / .13, 2.)) * smoothstep(1., .55, abs(p.x)) * .22;
    float hl = exp(-pow(n / (w * 1.25), 2.));
    molten += float3(1., .95, .72) * hl * (1. - .55 * smoothstep(.2, .9, c));
    float rim = smoothstep(-3.2 / scale, -.3, d);
    float3 edge = mix(mix(float3(.30, .31, .34), float3(.93, .95, 1.), smoothstep(.5, -1., p.y)), float3(1., .93, .75), hot);

    float3 rgb; float alpha;
    if (glass > .5) {
        float lum = clamp(max(light.r, max(light.g, light.b)), 0., 1.), shade = smoothstep(.12, 1., c) * .28;
        alpha = clamp(a + (1. - a) * max(lum, shade), 0., 1.);
        rgb = min(molten, 1.) * a + min(light, 1.) * (1. - a);
        float ra = rim * mix(.42, .7, hot); rgb = mix(rgb, edge, ra); alpha = mix(alpha, 1., ra);
        rgb = min(rgb, alpha);
    } else {
        float3 col = mix(night(.5 - lens(p, 1.75).y * .5) * 1.04, float3(.162, .167, .183), smoothstep(.12, 1., c) * .55) + light;
        col = mix(mix(col, molten, a), edge, rim * mix(.42, .7, hot));
        rgb = clamp(col, 0., 1.); alpha = 1.;
    }
    return half4(half3(rgb * cover + min(halo, 1.) * ha * (1. - cover)), half(mix(ha, alpha, cover)));
}
