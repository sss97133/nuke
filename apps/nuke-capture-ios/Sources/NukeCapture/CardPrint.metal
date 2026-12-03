// The printed card under the foil: board, ink, the era's field pattern and the metal of a frame band.
//
// A trading card is a stack of print layers, each with its own grain:
//   board   white-core card stock, cut at the die; its fibres show through thin ink.
//   ink     process ink, laid unevenly across a press sheet (mottle) and broken by the paper's tooth.
//   field   the frame's background screen: an engraved pattern printed in the same ink, a few percent darker or
//           lighter. Its kind is the car's foil set (card_foil_sets.pattern, chosen by era in vehicle_card_foil), so
//           the frame and the foil speak the same era.
//   metal   a silver or gold ink band with brushed streaks.
// Everything here is static: no time, no tilt. The frame draws once; only the foil (CardFoil.metal) moves.
// Units are card millimetres (u = points per millimetre), so grain is the same size on every screen.

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

namespace cardprint {

float h21(float2 p) {
    float3 q = fract(float3(p.xyx) * float3(.1031, .1030, .0973));
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

float vn(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 u = f * f * (3. - 2. * f);
    return mix(mix(h21(i), h21(i + float2(1, 0)), u.x), mix(h21(i + float2(0, 1)), h21(i + float2(1, 1)), u.x), u.y);
}

float fbm(float2 p) {
    float t = 0., a = .5;
    for (int i = 0; i < 3; i++) { t += a * vn(p); p *= 2.07; a *= .5; }
    return t;
}

float2 rot(float2 v, float a) { float c = cos(a), s = sin(a); return float2(c * v.x - s * v.y, s * v.x + c * v.y); }

// An antialiased line of `w` (0..1 of the pitch) at every integer of `d`. `aa` is one pixel in units of `d`.
float lines(float d, float w, float aa) {
    float f = abs(fract(d) - .5) * 2.;           // 0 at the line's centre, 1 between lines
    return 1. - smoothstep(w - aa, w + aa, f);
}

// The era's field pattern at a point (mm), 0..1 ink coverage. `px` is one pixel in mm.
float field(float2 mm, int kind, float px, float2 c) {
    switch (kind) {
    case 5: {   // Brass: engine-turned guilloche, overlapping sine envelopes.
        float a = 0.;
        for (int k = 0; k < 2; k++) {
            float ph = float(k) * 1.7;
            float d = (mm.y + .9 * sin(mm.x * .62 + ph) + .35 * sin(mm.x * 1.9 + ph * 2.)) / .55;
            a = max(a, lines(d, .16, px / .55 * 2.));
        }
        return a;
    }
    case 6: {   // Deco: rays from one point under the art.
        float2 v = mm - c;
        float ang = atan2(v.y, v.x) / (2. * M_PI_F) * 72.;
        float r = length(v);
        return lines(ang, .38, px / max(r, 1.) * 72. / (2. * M_PI_F) * 2.) * smoothstep(1., 6., r);
    }
    case 7: {   // Atomic: four-point starbursts on a jittered grid.
        float2 g = mm / 7.;
        float2 i = floor(g), f = fract(g) - .5;
        float2 j = (float2(h21(i), h21(i + 7.1)) - .5) * .5;
        float2 q = (f - j) * 7.;
        float s = h21(i + 3.3) * .8 + .5;
        float star = max(1. - smoothstep(0., .18 + px, abs(q.x) * abs(q.y) * 1.2 / s),
                         0.) * (1. - smoothstep(s * 1.6, s * 2.4, length(q)));
        float dotc = 1. - smoothstep(.16, .16 + px, length(q - float2(2.2, -1.6) * s));
        return max(star, dotc * .7);
    }
    case 8: {   // Wave: op-art bands that bow.
        float d = (mm.y + 1.6 * sin(mm.x * .26) * sin(mm.y * .09 + 1.)) / .9;
        return lines(d, .42, px / .9 * 2.);
    }
    case 9: {   // Stripe: tape-stripe bands, wide then two pins.
        float d = (mm.x * .5 + mm.y) / 6.;
        float f = fract(d) * 6.;
        float aa = px * 1.2;
        float band = smoothstep(.0 - aa, .0 + aa, f) - smoothstep(1.6 - aa, 1.6 + aa, f);
        float p1 = smoothstep(2.1 - aa, 2.1 + aa, f) - smoothstep(2.45 - aa, 2.45 + aa, f);
        float p2 = smoothstep(2.9 - aa, 2.9 + aa, f) - smoothstep(3.1 - aa, 3.1 + aa, f);
        return max(band, max(p1, p2));
    }
    case 10: {  // Prism: triangular facets, each its own tone.
        float2 s = float2(mm.x - mm.y * .57735, mm.y * 1.1547) / 4.;
        float2 i = floor(s), f = fract(s);
        float tri = step(1., f.x + f.y);
        float tone = h21(i * 2. + tri);
        float e = min(min(f.x, f.y), abs(1. - f.x - f.y));
        float edge = 1. - smoothstep(0., px / 4. * 2., e);
        return tone * .55 + edge * .45;
    }
    case 11: {  // X-Fractor: the cross-hatch grid.
        float2 r = rot(mm, .7854) / 1.4;
        return max(lines(r.x, .12, px / 1.4 * 2.), lines(r.y, .12, px / 1.4 * 2.));
    }
    case 12: {  // Speckle: a fine stochastic screen.
        float n = vn(mm * 5.5);
        return smoothstep(.62, .62 + px * 4., n);
    }
    default: {  // A 150-line halftone tint at 45 degrees.
        float2 r = rot(mm, .7854) / .42;
        float2 f = fract(r) - .5;
        return 1. - smoothstep(.28 - px / .42, .28 + px / .42, length(f));
    }
    }
}

} // namespace cardprint

using namespace cardprint;

// Ink on board: low-frequency mottle across the press sheet, and the paper's tooth (short fibres along the grain).
// mottle and tooth are fractions of the colour (0.04 = 4%).
[[ stitchable ]] half4 nukeCardInk(float2 pos, half4 color, float u, float seed, float mottle, float tooth) {
    if (color.a < .001h) return color;
    float2 mm = pos / u;
    float m = fbm(mm * .32 + seed) - .5;
    float fib = vn(float2(mm.x * 3., mm.y * 18.) + seed * 1.7) - .5;
    float grain = vn(mm * 11. + seed * 3.1) - .5;
    float k = 1. + mottle * 2. * m + tooth * (grain + .6 * fib);
    return half4(clamp(color.rgb * half(k), 0.h, color.a), color.a);
}

// The field screen: the era's pattern printed in the frame's own ink. `contrast` > 0 darkens the pattern into the
// ink, < 0 lightens it (a reversed-out screen on a dark frame). (cx, cy) is the pattern's centre, in mm.
[[ stitchable ]] half4 nukeCardField(float2 pos, half4 color, float u, float kind, float contrast, float cx, float cy) {
    if (color.a < .001h) return color;
    float2 mm = pos / u;
    float px = 1. / u;
    float a = field(mm, int(kind + .5), px, float2(cx, cy));
    half3 rgb = color.rgb;
    if (contrast >= 0.) rgb *= half(1. - contrast * a);
    else rgb = mix(rgb, color.aaa, half(-contrast * a));
    float tooth = vn(mm * 11.) - .5;
    rgb *= half(1. + .03 * tooth);
    return half4(clamp(rgb, 0.h, color.a), color.a);
}

// A metal ink band: brushed streaks along `angle` (radians) and a soft static sheen from the top-left light.
[[ stitchable ]] half4 nukeCardMetal(float2 pos, half4 color, float u, float angle, float seed, float2 size) {
    if (color.a < .001h) return color;
    float2 mm = pos / u;
    float2 r = rot(mm, angle);
    float streak = vn(float2(r.x * .25, r.y * 30.) + seed) * .6 + vn(float2(r.x * .9, r.y * 70.) + seed * 2.) * .4;
    float2 n = pos / max(size, float2(1.));
    float sheen = .5 + .5 * cos((n.x * .8 + n.y) * 4.2 - .6);
    float k = .86 + .2 * streak + .12 * sheen;
    return half4(clamp(color.rgb * half(k), 0.h, color.a), color.a);
}
