// The card foils: Base Set starlight for a live lot, and the scarcity ladder (refractor, cracked ice, etched gold,
// Superfractor) for a car whose cited production count puts it in a tier (vehicle_card_scarcity).
//
// Ported from the Holo working group's physically based shader (Grok canvas "Holo, lifted off the card",
// 2026-11-30): a mosaic of diffraction-grating patches lit by a point light. Units are card millimetres (the photo
// window is mapped onto a 63 mm wide card), so pattern pitch looks the same on every screen size.
//
// Output is light only (diffraction colour, mirror, glints), meant for `.blendMode(.plusLighter)` over the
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

struct Foil { float m; float2 g; float d; float2 t; float r; float z; float gold; float sat; float spark; };

Foil base() {
    Foil f;
    f.m = 1.; f.g = float2(1., 0.); f.d = 1100.; f.t = float2(0.); f.r = .06; f.z = 0.; f.gold = 0.; f.sat = 1.;
    f.spark = 0.;
    return f;
}

float2 dirA(float a) { return float2(cos(a), sin(a)); }

// Every holographic foil is a mosaic of grating patches. At phone scale hard patch edges read as blocks, so the
// grating's direction, pitch and facet tilt drift smoothly instead.
void grain(thread Foil &f, float2 p, float s, float jit, float tilt) {
    f.g = rot(f.g, (fbm(p * s) - .5) * jit);
    f.d *= .9 + .2 * fbm(p * s + 11.);
    f.t += (float2(fbm(p * s * 1.7 + 3.), fbm(p * s * 1.7 + 7.)) - .5) * tilt;
}

// The star lattice of the 1999 Base Set starlight: four-point stars on a 9 mm lattice. Returns how strongly a star
// covers p (0 none), the offset from its centre and its facet tilt.
float stars(float2 p, thread float2 &bo, thread float2 &bt) {
    float2 cg = floor(p / 9.); float best = 0.;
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
    return best;
}

void starFacet(thread Foil &f, float best, float2 bo, float2 bt) {
    f.m = mix(f.m, 2.2, best); f.g = normalize(bo + 1e-4); f.d = 1150.; f.t = bt; f.r = .03; f.spark = best;
}

// 1999 Base Set starlight: grain radiating from a hub, with the star lattice. Live lots.
Foil starlight(float2 p) {
    Foil f = base();
    f.g = dirA(.6); f.d = 1250.; f.r = .06;
    grain(f, p, .35, 1.6, .05);
    f.m = .5 * (.75 + .5 * fbm(p * .9));
    float2 o = p - float2(52., 4.);
    f.m *= .72 + .28 * smoothstep(-.5, .5, sin(atan2(o.y, o.x) * 9. + 1.3));
    float2 bo = float2(0.), bt = float2(0.);
    float best = stars(p, bo, bt);
    if (best > .05) starFacet(f, best, bo, bt);
    return f;
}

// Refractor: one grating radiating from a point far below the card, so a rainbow band sweeps across as it tilts.
Foil refractor(float2 p, float2 card, float2 hub) {
    Foil f = base();
    f.g = normalize(p - float2(card.x * hub.x, card.y * (2.4 + 1.6 * hub.y))); f.d = 1150.; f.z = .35;
    grain(f, p, .5, .2, .01);
    return f;
}

// Cracked ice: 7 mm shards, each its own grating and facet tilt, bright silver along the cracks.
Foil crackedIce(float2 p) {
    Foil f = base();
    float2 cg = floor(p / 7.); float b1 = 1e9, b2 = 1e9; float2 id = float2(0.);
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        float2 c = cg + float2(float(i), float(j)); float2 ctr = (c + h22(c + 41.)) * 7.;
        float dd = length(p - ctr);
        if (dd < b1) { b2 = b1; b1 = dd; id = c; } else if (dd < b2) b2 = dd;
    }
    f.g = dirA(h21(id + 42.) * PI); f.d = 900. + 800. * h21(id + 43.); f.t = (h22(id + 44.) - .5) * .35; f.z = .5;
    if (b2 - b1 < .14) { f.g = float2(0.); f.t = float2(0.); f.z = 1.2; f.r = .1; f.m = .8; }
    return f;
}

// Etched gold: gold leaf with an engraved hatch; no rainbow, a warm mirror that catches the light.
Foil etchedGold(float2 p) {
    Foil f = base();
    float hatch = sin((p.x * .7 + p.y) * 4. + 6. * fbm(p * .06));
    f.t = (float2(vn(p * 1.4 + 81.), vn(p * 1.4 + 37.)) - .5) * .22 + hatch * .05;
    f.g = float2(0.); f.z = 1.3; f.r = .05; f.gold = 1.;
    f.m = .85 + .15 * hatch;
    return f;
}

// Superfractor: a gold spiral grating around the middle of the card.
Foil superfractor(float2 p, float2 card, float2 hub) {
    Foil f = base();
    float2 o = p - card * (.3 + .4 * hub); float r = length(o) + 1e-3; float th = atan2(o.y, o.x);
    f.g = dirA(th + 1.1); f.d = 1250.; f.gold = .75; f.z = .8;
    f.m = .8 + .2 * cos((th + log(r) * 2.2) * 8.);
    return f;
}

// ---- The era sets (card_foil_sets.pattern 5-12). Each is the era's own ornament cut as a grating.

// Brass (to 1918): engine-turned guilloche. Overlapping 5 mm discs in staggered rows, each a set of concentric
// rings, the jewelled finish of a brass-era dash.
Foil guilloche(float2 p) {
    Foil f = base();
    float s = 5.; float2 q = p / s; q.x += .5 * fmod(floor(q.y), 2.);
    float2 c = floor(q); float2 d = (q - c - .5) * s;
    // the next disc in the row overlaps this one, as a lathe's turns do
    float2 d2 = d - float2(s * .55, 0.); if (length(d2) < s * .52) d = d2;
    f.g = normalize(float2(-d.y, d.x) + 1e-4); f.d = 1050.; f.z = .45; f.r = .05;
    f.t = normalize(d + 1e-4) * .06 * sin(length(d) * 6.);
    f.m = .8 + .2 * cos(length(d) * 5.);
    return f;
}

// Deco (1919-1945): a sunburst. Rays from a point above the card, alternate rays a finer pitch.
Foil sunburst(float2 p, float2 card, float2 hub) {
    Foil f = base();
    float2 o = p - float2(card.x * hub.x, -card.y * (.15 + .35 * hub.y));
    float a = atan2(o.y, o.x); float ray = step(.5, fract(a * 28. / (2. * PI)));
    f.g = normalize(float2(-o.y, o.x)); f.d = mix(950., 1350., ray); f.z = .3 + .5 * ray;
    f.m = .75 + .25 * ray;
    return f;
}

// Atomic (1946-1959): eight-point starbursts on a 14 mm lattice over a soft refractor.
Foil atomic(float2 p) {
    Foil f = base();
    f.g = dirA(.3); f.d = 1200.; grain(f, p, .3, .9, .03); f.m = .55;
    float2 cg = floor(p / 14.);
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        float2 c = cg + float2(float(i), float(j));
        if (h21(c + 3.3) > .6) continue;
        float2 ctr = (c + .2 + .6 * h22(c + 5.5)) * 14.; float R = 3. + 4. * h21(c + 7.7);
        float2 d = p - ctr; float r = length(d); if (r > R) continue;
        float a = atan2(d.y, d.x) + h21(c) * PI;
        float spoke = pow(abs(cos(a * 4.)), 40.) * (1. - r / R) + exp(-r / (.12 * R));
        if (spoke > .2) { f.g = normalize(d + 1e-4); f.d = 1100.; f.m = 1.6 * min(spoke, 1.); f.spark = min(spoke, 1.) * .6; }
    }
    return f;
}

// Wave (1960-1972): an op-art wave refractor; the grating swings back and forth down the card.
Foil wave(float2 p) {
    Foil f = base();
    float w = sin(p.y * .38 + 2.2 * sin(p.x * .11));
    f.g = dirA(.9 * w + PI * .5); f.d = 1150. + 120. * w; f.z = .3;
    f.m = .8 + .2 * abs(w);
    return f;
}

// Stripe (1973-1983): tape-stripe bands, 3 mm wide, alternate bands at crossed gratings, a mirror pinstripe between.
Foil stripe(float2 p) {
    Foil f = base();
    float u = p.x * .55 + p.y; float band = floor(u / 3.); float fr = fract(u / 3.);
    f.g = dirA(fmod(band, 2.) < 1. ? PI * .25 : -PI * .25); f.d = 1000. + 250. * h21(float2(band, 1.)); f.z = .25;
    if (fr < .06) { f.g = float2(0.); f.z = 1.2; f.r = .08; }
    return f;
}

// Prism (1984-1995): triangular facets, 6 mm, each its own grating and tilt.
Foil prism(float2 p) {
    Foil f = base();
    float s = 6.; float2 q = float2(p.x / s + p.y / (s * 1.732), p.y * 2. / (s * 1.732));
    float2 c = floor(q); float up = step(1., fract(q.x) + fract(q.y));
    float2 id = c * 2. + up;
    f.g = dirA(h21(id + 21.) * PI); f.d = 950. + 500. * h21(id + 22.); f.t = (h22(id + 23.) - .5) * .25; f.z = .4;
    float e = min(min(fract(q.x), fract(q.y)), abs(1. - fract(q.x) - fract(q.y)));
    if (e < .04) { f.g = float2(0.); f.z = 1.1; f.r = .08; }
    return f;
}

// X-Fractor (1996-2009): a 4 mm grid, each cell crossed by an X into four triangles at four grating angles.
Foil xfractor(float2 p) {
    Foil f = base();
    float s = 4.; float2 l = fract(p / s) - .5;
    int k = abs(l.x) > abs(l.y) ? (l.x > 0. ? 0 : 2) : (l.y > 0. ? 1 : 3);
    f.g = dirA(float(k) * PI * .25 + PI * .125); f.d = 1150.; f.z = .35;
    if (abs(abs(l.x) - abs(l.y)) < .035 || max(abs(l.x), abs(l.y)) > .47) { f.g = float2(0.); f.z = 1.1; f.r = .08; }
    return f;
}

// Speckle (2010 on): a fine refractor sprinkled with 0.6 mm flecks, each its own grating.
Foil speckle(float2 p) {
    Foil f = base();
    f.g = dirA(.4); f.d = 1150.; grain(f, p, .4, 1.2, .02); f.m = .6;
    float2 c = floor(p / .9); float2 d = p - (c + .2 + .6 * h22(c + 61.)) * .9;
    if (h21(c + 62.) > .86 && length(d) < .22) {
        f.g = dirA(h21(c + 63.) * PI); f.d = 900. + 700. * h21(c + 64.); f.m = 1.1; f.t = (h22(c + 65.) - .5) * .4;
        f.spark = .15;
    }
    return f;
}

Foil pattern(int k, float2 p, float2 card, float2 hub) {
    if (k == 1) return refractor(p, card, hub);
    if (k == 2) return crackedIce(p);
    if (k == 3) return etchedGold(p);
    if (k == 4) return superfractor(p, card, hub);
    if (k == 5) return guilloche(p);
    if (k == 6) return sunburst(p, card, hub);
    if (k == 7) return atomic(p);
    if (k == 8) return wave(p);
    if (k == 9) return stripe(p);
    if (k == 10) return prism(p);
    if (k == 11) return xfractor(p);
    if (k == 12) return speckle(p);
    return starlight(p);
}

} // namespace foil

/// Shared lighting: the foil's light at p for a pattern, parallel and ink. Returns light to add over the photo.
static float3 foilLight(float2 position, float2 size, float2 light, float kind, float strength, float3 ink, float inkAmount,
                        float sat, float gold, float3 cut, float sheet, float live) {
    using namespace foil;
    float mm = 63. / max(size.x, 1.);                       // a 63 mm wide card
    float2 cardSize = size * mm;
    float2 p = position * mm;
    // The cut: the model turns and shifts its set's pattern; each photo is cut from another spot of the sheet.
    float2 C0 = cardSize * .5;
    float2 pc = rot(p - C0, cut.x * PI / 180.) + C0 + float2(sheet * 37., sheet * 23.) + cut.yz * 40.;
    Foil f = pattern(int(kind + .5), pc, cardSize, cut.yz);
    // The set's geometry is a texture in the foil, not a drawing on the photo: its gratings lean toward one smooth
    // grain, its mirror lines and brightness steps are halved, so the pattern shows as the light moves rather than
    // as lines printed over the car.
    Foil sm = base(); sm.g = dirA(cut.x * PI / 180. + .6); grain(sm, pc, .3, 1.2, .02);
    f.g = normalize(mix(sm.g, f.g, .5) + 1e-4);
    f.m = mix(1., f.m, .45);
    f.z *= .5;
    f.t *= .6;
    f.d *= 1.45;
    f.sat = sat;
    f.gold = max(f.gold, gold);
    if (live > 0.) {                                        // starlight over the set while the lot is open
        float2 bo = float2(0.), bt = float2(0.);
        float best = stars(p + float2(sheet * 19., 0.), bo, bt) * live;
        if (best > .05) starFacet(f, best, bo, bt);
    }

    float2 C = cardSize * .5;
    float3 P = float3(p - C, 0.);
    float3 E = float3(0., 0., 380.);                        // the eye at 380 mm
    float3 Lp = float3(light * C / .81, 90.);               // the light 90 mm above the card
    float3 L = normalize(Lp - P), V = normalize(E - P), S = L + V, H = normalize(S);
    float3 n = normalize(float3(f.t, 1.));
    float nh = max(dot(n, H), 0.), vh = max(dot(V, H), 0.);
    float F = .62 + .38 * pow(1. - vh, 5.);

    // the mirror: a tight highlight off the foil (GGX), tinted gold on gold foils and toward the make's ink
    float a2 = f.r * f.r; float dn = nh * nh * (a2 - 1.) + 1.; float D = a2 / (PI * dn * dn);
    float spec = min(D * .02, 6.);
    float3 metal = mix(float3(.92, .94, .97), float3(1., .76, .30), f.gold);
    metal = mix(metal, ink * 1.2, inkAmount * .6);
    float3 col = metal * spec * f.z * .35 * F;
    col += metal * f.gold * (.16 + .5 * pow(nh, 12.)) * F;  // gold leaf glows warm even off the highlight

    // first three diffraction orders off the grating
    if (dot(f.g, f.g) > .5) {
        float2 q = S.xy - S.z * f.t;
        float hg = dot(q, f.g), hp = dot(q, float2(-f.g.y, f.g.x));
        float env = exp(-hp * hp / (.028 + f.r * f.r * .8));
        float3 dc = spectral(f.d * abs(hg)) + .55 * spectral(f.d * abs(hg) / 2.) + .3 * spectral(f.d * abs(hg) / 3.);
        float lum = dot(dc, float3(.333));
        dc = mix(float3(lum), dc, clamp(f.sat, 0., 1.4));
        dc = mix(dc, ink * lum * 2.2, inkAmount);           // an ink parallel: the rainbow in the make's colour
        col += dc * env * 1.7 * F * mix(float3(1.), float3(1., .82, .5), f.gold);
    }
    col += float3(1.) * pow(nh, 900.) * 3. * f.spark;        // the glint of a star or fleck facing the light
    col += float3(.9, .93, .97) * pow(nh, 18.) * .12;       // soft sheen where the light falls
    // Text never sits on foil: the light fades out over the bottom of the window, where the price and clock are.
    float keep = 1. - smoothstep(.55, .78, position.y / max(size.y, 1.));
    return col * f.m * strength * .5 * keep;
}

/// The foil printed on a photo (`colorEffect` on the photo itself, so it moves with the photo). `light`: -1...1
/// per axis (tilt or touch). `kind`: the pattern (CardFoil.metal `pattern`). `ink`: the make's ink, linear RGB.
/// `cut`: degrees, hub x, hub y. `sheet`: the photo's index. `live`: 0, or the starlight strength of an open lot.
/// The foil is keyed to the photo's luminance: it shows in the light parts and stays off the dark body of the car.
[[ stitchable ]] half4 nukeFoilPhoto(float2 position, half4 color, float2 size, float2 light, float kind, float strength,
                                     float3 ink, float inkAmount, float sat, float gold, float3 cut, float sheet, float live) {
    float3 add = foilLight(position, size, light, kind, strength, ink, inkAmount, sat, gold, cut, sheet, live);
    float a = max(float(color.a), 1e-3);
    float3 c = float3(color.rgb) / a;
    float lum = dot(c, float3(.299, .587, .114));
    float key = mix(.35, 1., smoothstep(.1, .75, lum));
    // A real foil card prints its ink over silver foil: where the photo is light the ink is thin and the foil
    // shows, a little greyer than paper, and the rainbow rides on it. Dark ink (the car's body) keeps the photo.
    float keep = 1. - smoothstep(.55, .78, position.y / max(size.y, 1.));
    float paper = .22 * strength * smoothstep(.4, 1., lum) * keep;
    c = c * (1. - paper) + float3(.62, .65, .70) * paper * .35;
    // Soft light, not paint: the foil's colour works through the photo's own shading, multiplying into the
    // shadows and lifting the lights, so it reads as depth in the print. A little plain light rides on top for
    // the glints.
    float3 L = add * key * 1.6;
    float3 b = clamp(.5 + L * 1.6, 0., 1.);
    float3 soft = (1. - 2. * b) * c * c + 2. * b * c;
    c = soft + L * .22;
    return half4(half3(clamp(c, 0., 1.) * a), color.a);
}
