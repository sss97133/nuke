// Base Set starlight foil for a live lot's photo window.
//
// Ported from the Holo working group's physically based shader (Grok canvas "Holo, lifted off the card",
// 2026-11-30): a mosaic of diffraction-grating patches lit by a point light, plus the 1999 Base Set
// starlight sparkles. Units are card millimetres (the photo window is mapped onto a 63 mm wide card), so the
// sparkle pitch and grating look the same on every screen size.
//
// Output is light only (diffraction colour + sparkle glints), meant for `.blendMode(.plusLighter)` over the
// photo. It never covers text: the card draws its price and clock on a layer above this one.

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

namespace foil {

constant float PI = 3.14159265;

float h21(float2 p) {
    float3 q = fract(float3(p.xyx) * float3(.1031, .1030, .0973));
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

float2 h22(float2 p) {
    float3 q = fract(float3(p.xyx) * float3(.1031, .1030, .0973));
    q += dot(q, q.yzx + 33.33);
    return fract((q.xx + q.yz) * q.zy);
}

float vn(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 u = f * f * (3. - 2. * f);
    return mix(mix(h21(i), h21(i + float2(1, 0)), u.x), mix(h21(i + float2(0, 1)), h21(i + float2(1, 1)), u.x), u.y);
}

float fbm(float2 p) {
    float t = 0., a = .5;
    for (int i = 0; i < 4; i++) { t += a * vn(p); p *= 2.03; a *= .5; }
    return t;
}

float2 rot(float2 v, float a) { float c = cos(a), s = sin(a); return float2(c * v.x - s * v.y, s * v.x + c * v.y); }

// Wavelength (nm) to RGB, Bruton approximation.
float3 spectral(float w) {
    if (w < 380. || w > 760.) return float3(0.);
    float3 c;
    if (w < 440.) c = float3(-(w - 440.) / 60., 0., 1.);
    else if (w < 490.) c = float3(0., (w - 440.) / 50., 1.);
    else if (w < 510.) c = float3(0., 1., -(w - 510.) / 20.);
    else if (w < 580.) c = float3((w - 510.) / 70., 1., 0.);
    else if (w < 645.) c = float3(1., -(w - 645.) / 65., 0.);
    else c = float3(1., 0., 0.);
    float f = w < 420. ? .3 + .7 * (w - 380.) / 40. : (w > 700. ? .3 + .7 * (760. - w) / 60. : 1.);
    return c * f;
}

struct Foil { float m; float2 g; float d; float2 t; float r; float spark; };

// The starlight pattern: grain patches radiating from a hub, with four-point stars on a 9 mm lattice.
Foil starlight(float2 p) {
    Foil f;
    f.g = float2(cos(.6), sin(.6)); f.d = 1250.; f.t = float2(0.); f.r = .06; f.spark = 0.;
    // grain: every holographic foil is a mosaic of tiny grating patches
    // grain: the grating's direction and pitch drift smoothly across the foil (no hard patch edges at phone scale)
    f.g = rot(f.g, (fbm(p * .35) - .5) * 1.6); f.d *= .9 + .2 * fbm(p * .5 + 11.); f.t += (float2(fbm(p * .6 + 3.), fbm(p * .6 + 7.)) - .5) * .05;
    f.m = .5 * (.75 + .5 * fbm(p * .9));
    float2 o = p - float2(52., 4.);
    f.m *= .72 + .28 * smoothstep(-.5, .5, sin(atan2(o.y, o.x) * 9. + 1.3));

    float2 cg = floor(p / 9.); float best = 0.; float2 bo = float2(0.); float2 bt = float2(0.);
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        float2 c = cg + float2(float(i), float(j)); float2 r = h22(c + 1.7);
        if (h21(c + 9.1) > .78) continue;
        float2 ctr = (c + .15 + .7 * r) * 9.; float R = 1.4 + 3.6 * h21(c + 4.4);
        float2 d = p - ctr; float rr = length(d); if (rr > R) continue;
        float2 dl = rot(d, h21(c + 6.6) * .8); float2 ad = abs(dl);
        float core = exp(-rr / (.10 * R));
        float arms = max(exp(-ad.y / (.018 * R)) * (1. - ad.x / R), exp(-ad.x / (.018 * R)) * (1. - ad.y / R));
        float2 add = abs(rot(dl, PI * .25));
        float diag = max(exp(-add.y / (.02 * R)) * (1. - add.x / (.55 * R)), exp(-add.x / (.02 * R)) * (1. - add.y / (.55 * R)));
        float v = max(core, max(arms, .7 * max(diag, 0.)));
        if (v > best) { best = v; bo = d; bt = (h22(c + 8.8) - .5) * .5; }
    }
    if (best > .05) { f.m = mix(f.m, 2.2, best); f.g = normalize(bo + 1e-4); f.d = 1150.; f.t = bt; f.r = .03; f.spark = best; }
    return f;
}

} // namespace foil

/// `size`: the layer's size in points. `light`: where the light sits, -1...1 on each axis (tilt or touch).
/// `strength`: 0...1, how far the lot is toward its close.
[[ stitchable ]] half4 nukeStarlight(float2 position, half4 color, float2 size, float2 light, float strength) {
    using namespace foil;
    float mm = 63. / max(size.x, 1.);                       // a 63 mm wide card
    float2 cardSize = size * mm;
    float2 p = position * mm;
    Foil f = starlight(p);
    f.d *= 1.45;

    float2 C = cardSize * .5;
    float3 P = float3(p - C, 0.);
    float3 E = float3(0., 0., 380.);                        // the eye at 380 mm
    float3 Lp = float3(light * C / .81, 90.);               // the light 90 mm above the card
    float3 L = normalize(Lp - P), V = normalize(E - P), S = L + V, H = normalize(S);
    float3 n = normalize(float3(f.t, 1.));
    float nh = max(dot(n, H), 0.), vh = max(dot(V, H), 0.);
    float F = .62 + .38 * pow(1. - vh, 5.);

    // first three diffraction orders off the grating
    float2 q = S.xy - S.z * f.t;
    float hg = dot(q, f.g), hp = dot(q, float2(-f.g.y, f.g.x));
    float env = exp(-hp * hp / (.028 + f.r * f.r * .8));
    float3 dc = spectral(f.d * abs(hg)) + .55 * spectral(f.d * abs(hg) / 2.) + .3 * spectral(f.d * abs(hg) / 3.);
    float3 col = dc * env * 1.7 * F;
    col += float3(1.) * pow(nh, 900.) * 3. * f.spark;        // the glint of a star facing the light
    col += float3(.9, .93, .97) * pow(nh, 18.) * .12;       // soft sheen where the light falls
    // Text never sits on foil: the light fades out over the bottom of the window, where the price and clock are.
    float keep = 1. - smoothstep(.55, .78, position.y / max(size.y, 1.));
    col *= f.m * strength * .5 * keep;
    return half4(half3(clamp(col, 0., 1.)), 1.);
}
