// GlassCard.metal — a card face as glass: the film at the back, the inks as stained glass, the plate's fine lines cut into the
// surface, and the light on all of it as the phone tilts.
//
// A real card is a sandwich: grating film, inks, a pressed texture of fine lines that runs another way in every drawn part, a
// gloss coat, and smooth plates and lettering on top. All but the lettering is here as glass; GlassCardView.swift lays that on
// last, as solid ink. The numbers come from the card itself (docs/design/card-anatomy/reference/fabrication.md): lines 0.40 to
// 0.42 mm apart on the picture parts.
//
// Two stages. Once for a size: glassCardRim widens every part by half a pixel, glassCardEdge finds how far each point is from its
// part's outline, glassCardBake turns outline, form and lines into a slope, glassCardCast keeps what each level throws as
// coloured shade. For every new tilt: glassCardLight runs once for each of the four levels (sheet; frame, ball and signs;
// subject; plates and marks) and bends the picture that the level before it left; glassCardShow puts it on the screen. All
// lengths are card millimetres, x right, y down.

#include <metal_stdlib>
using namespace metal;

struct GlassCardFrame {
    float4 win;          // x, y, width, height of the part of the card in view
    float4 eye;          // the eye and the two lamps, in the card's own axes
    float4 lamp;
    float4 far;
    float3x3 turn;       // the card's axes to the room's
    float px;            // pixels in a millimetre
    float lod;
    float depth;         // how far this level stands off the one below it
    float cut;           // 1: a piece alone, the sheet shows only through it
    int level;
    float headroom;
    float spark;
    float pad;
};

namespace glasscard {
constexpr sampler smooth_(filter::linear, mip_filter::linear, address::clamp_to_edge);
#define CTX constant GlassCardFrame& F, constant float4* reg, constant float4* runs, texture2d<float> pic, texture2d<float> plain, texture2d<float> under, texture2d<float> shade, texture2d<float> rain,
#define C F, reg, runs, pic, plain, under, shade, rain,
#define UV(p) (((p) - F.win.xy) / F.win.zw)
#define REG(r, i) reg[(i) * 7 + (r)]
#define RUN(i, t) runs[(i) * 64 + int(clamp(t, 0., 1.) * 63. + .5)].xyz
#define PIC(p) pic.sample(smooth_, (p) / float2(63., 88.)).xyz
#define PLAIN(p) plain.sample(smooth_, (p) / float2(63., 88.)).xyz
#define UNDER(p) under.sample(smooth_, UV(p)).xyz
#define SHADE(p, l) shade.sample(smooth_, UV(p), level(max((l) + F.lod, 0.)))
#define DEPTH F.depth
#define RAIN(w) rain.sample(smooth_, float2(clamp((w) * .5, 0., 1.), .5)).xyz
#define WORLD(v) (F.turn * (v))
// >>> shared: plain enough that the design lab reads these lines as GLSL
// ---------------------------------------------------------------------------------------------------------------- numbers
float h11(float n) { return fract(sin(n * 127.1) * 43758.5453); }
float h21(float2 p) { float3 q = fract(float3(p.x, p.y, p.x) * float3(.1031, .1030, .0973)); q += dot(q, float3(q.y, q.z, q.x) + 33.33); return fract((q.x + q.y) * q.z); }
float vn(float2 p) { float2 i = floor(p), f = fract(p), w = f * f * (3. - 2. * f); return mix(mix(h21(i), h21(i + float2(1., 0.)), w.x), mix(h21(i + float2(0., 1.)), h21(i + float2(1., 1.)), w.x), w.y); }

// ------------------------------------------------------------------------------------ the plate: how many lines at a point
// Each recipe returns a line count; whole numbers are the valleys, halves the crests. a and b are the recipe's numbers.
float countLines(float2 p, float4 a, float4 b) { float r = a.x * .01745329; float2 q = p - float2(a.w, b.x); float t = q.x * cos(r) + q.y * sin(r); return (-q.x * sin(r) + q.y * cos(r) + a.z * t * t) / a.y; }
float countArcs(float2 p, float4 a) { return length(p - a.xy) / a.z; }
float countZebra(float2 p, float4 a) {
    float r = a.x * .01745329, t = p.x * cos(r) + p.y * sin(r), n = -p.x * sin(r) + p.y * cos(r);
    return (n + a.z * sin(6.2831853 * t / a.w + .22 * n) + .35 * a.z * sin(6.2831853 * (t * .43 + n * .31) / a.w + 1.7)) / a.y;
}
float countBall(float2 p, float4 a, float4 b) {
    float r = a.w * .01745329, l = b.x * .01745329; float2 q = (p - a.xy) / a.z;
    float z = sqrt(clamp(1. - dot(q, q), 0., 1.)), c = clamp((q.x * cos(r) + q.y * sin(r)) * cos(l) + z * sin(l), -1., 1.);
    return acos(c) * a.z / b.y;
}
// Leaf-shaped strokes of one size thrown out from a point, bowed lines inside each. strokeAt: which stroke p lies in.
struct Stroke { float t0; float r0; float tilt; float bow; float skew; float edge; float blank; };
Stroke strokeAt(float2 p, float4 a) {
    float W = 2.3, L = 6.2; float2 d = p - a.xy; float rr = length(d) + .001, th = atan2(d.y, d.x) / 6.2831853 + .5, k0 = floor(rr / L);
    float d1 = 1e9, d2 = 1e9, d3 = 1e9; Stroke s; s.t0 = 0.; s.r0 = 0.; s.tilt = 0.; s.bow = 0.; s.skew = 0.; float hh = 0.;
    for (int dk = -1; dk <= 1; dk++) {
        float k = max(k0 + float(dk), 0.), n = max(floor(6.2831853 * (k + .5) * L / W + .5), 5.), i0 = floor(th * n);
        for (int di = -1; di <= 1; di++) {
            float i = i0 + float(di); i = i - n * floor(i / n); float2 c = float2(i, k * 7.31);
            float t0 = (i0 + float(di) + .5 + .62 * (h21(c + 1.7) - .5)) / n, r0 = (k + .5 + .80 * (h21(c + 9.2) - .5)) * L, sk = .20 * (h21(c + 33.1) - .5);
            float u = th - t0; u -= floor(u + .5); u *= 6.2831853 * rr; float v = rr - r0; u += sk * v; float q = length(float2(u / W, v / L));
            if (q < d1) { d3 = d2; d2 = d1; d1 = q; s.t0 = t0; s.r0 = r0; s.skew = sk; float g = (h21(c + 17.9) - .5) * 2.; s.tilt = sign(g) * (.35 + .95 * abs(g)); hh = h21(c + 25.3); s.bow = hh > .5 ? .34 : -.34; }
            else if (q < d2) { d3 = d2; d2 = q; } else if (q < d3) d3 = q;
        }
    }
    s.edge = (d2 - d1) * W * .5; s.blank = d3 - d1 < .085 + .10 * hh ? 1. : 0.; return s;
}
float countStroke(float2 p, float4 a, Stroke s) {
    float2 d = p - a.xy; float rr = length(d) + .001, th = atan2(d.y, d.x) / 6.2831853 + .5, u = th - s.t0, v = rr - s.r0; u -= floor(u + .5); u = u * 6.2831853 * rr + s.skew * v;
    return (v + s.tilt * u + s.bow * u * u * .55) / (a.z * sqrt(1. + s.tilt * s.tilt));
}
// The era's own ornament (card_foil_sets.pattern, 5 to 12) as cut lines. Every cell runs its own way; the count is worked out with the
// cell held still, so that a line never bends across a seam. a: the pattern, pitch, cell size, turn. b: where the pattern starts.
float odd(float i) { return i - 2. * floor(i * .5); }
struct Cell { float2 o; float turn; float round; float seam; };             // middle, way of the lines, 1: rings round the middle, distance to the seam
Cell cellAt(float2 p, float4 a, float4 b) {
    float k = a.x, S = a.z, r = a.w * .01745329, c = cos(r), s = sin(r); float2 q = p - b.xy, w = float2(q.x * c + q.y * s, -q.x * s + q.y * c); Cell o; o.o = float2(0., 0.); o.turn = 0.; o.round = 0.; o.seam = 9.;
    if (k < 5.5) {                                                           // brass: engine turning, discs that overlap like coins
        o.round = 1.; for (int j = 1; j >= -1; j--) for (int i = 1; i >= -1; i--) { float2 g = floor(w / float2(S, S * .62)) + float2(float(i), float(j)), m = (g + float2(.5 + .5 * odd(g.y), .5)) * float2(S, S * .62); float d = length(w - m); if (d < S * .62) { o.o = m; o.seam = S * .62 - d; } }
    } else if (k < 6.5) {                                                    // deco: rays from one point, every other one ruled across
        float t = atan2(w.y, w.x) / 6.2831853 * a.z, i = floor(t), f = t - i; o.turn = (i + .5) / a.z * 6.2831853; o.round = odd(i) < .5 ? 1. : 0.; o.seam = min(f, 1. - f) / a.z * 6.2831853 * length(w);
    } else if (k < 7.5) {                                                    // atomic: eight-point stars over plain ruling
        float2 g = floor(w / S); o.turn = .5; for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) { float2 n = g + float2(float(i), float(j)); float2 m = (n + .25 + .5 * float2(h21(n + 5.5), h21(n + 9.1))) * S, d = w - m; float R = S * (.30 + .22 * h21(n + 7.7)), l = length(d), t = atan2(d.y, d.x) + h21(n) * 3.14, e = R * (.16 + .84 * pow(abs(cos(t * 4.)), 9.)) - l; if (e > 0.) { o.o = m; o.round = 1.; o.seam = e; } else o.seam = min(o.seam, -e * .5); }
    } else if (k < 9.5) {                                                    // stripe: bands, every other one ruled the other way
        float t = w.y / S, i = floor(t), f = t - i; o.turn = odd(i) < .5 ? .7854 : -.7854; o.seam = min(f, 1. - f) * S;
    } else if (k < 10.5) {                                                   // prism: triangles, each with its own way
        float2 t = float2(w.x / S + w.y / (S * 1.7320508), w.y * 2. / (S * 1.7320508)), g = floor(t), f = t - g; float up = f.x + f.y > 1. ? 1. : 0.; float2 id = g * 2. + up; o.turn = floor(h21(id + 21.) * 6.) * .5235988 + .2618; o.seam = min(min(f.x, f.y), min(abs(1. - f.x - f.y), min(1. - f.x, 1. - f.y))) * S * .866;
        if (up < .5) o.seam = min(min(f.x, f.y), 1. - f.x - f.y) * S * .866; else o.seam = min(min(1. - f.x, 1. - f.y), f.x + f.y - 1.) * S * .866;
    } else if (k < 11.5) {                                                   // x-fractor: squares crossed corner to corner, each side ruled along its edge
        float2 g = floor(w / S), l = w / S - g - .5; bool wide = abs(l.x) > abs(l.y); o.o = (g + .5) * S; o.turn = wide ? 1.5707963 : 0.; o.seam = min(abs(abs(l.x) - abs(l.y)) * .707, .5 - max(abs(l.x), abs(l.y))) * S;
    } else {                                                                 // speckle: small round flecks over plain ruling
        float2 g = floor(w / S), m = (g + .5 + .34 * (float2(h21(g + 61.), h21(g + 67.)) - .5)) * S; float d = length(w - m), R = h21(g + 71.) > .52 ? 0. : S * (.17 + .15 * h21(g + 62.)); if (d < R) { o.o = m; o.round = 1.; o.seam = R - d; } else { o.turn = .35; o.seam = R > 0. ? d - R : 9.; }
    }
    return o;
}
float countCell(float2 p, float4 a, float4 b, Cell o) { float r = a.w * .01745329, c = cos(r), s = sin(r); float2 q = p - b.xy, w = float2(q.x * c + q.y * s, -q.x * s + q.y * c) - o.o; return (o.round > .5 ? length(w) : -w.x * sin(o.turn) + w.y * cos(o.turn)) / a.y; }
// -------------------------------------------------------------------------------------- one region's numbers, seven rows of four
// 0 kind fill ridge form | 1 fill | 2 3 ridge (3.z height, 3.w seam) | 4 form | 5 depth clear milk reach | 6 bevel width, bevel height
// kind: 0 sheet, 1 glass, 2 ink in the glass, 3 line, 4 chrome, 5 white, 6 print. fill: 0 picture 1 straight 2 round 3 flat 4 the picture without the car.
// ridge: 0 none 1 lines 2 arcs 3 zebra 4 ball 5 along 6 strokes 7 cells. form: 0 flat 1 ball 2 facet 3 pillow 4 dome.
//
// The lines that cross one pixel: the way across them, lines in a pixel's width, where in its line the pixel's centre lies, how
// steep the lines are at their steepest, and the roughness left by lines too fine to draw.
struct Cut { float2 way; float per; float at; float steep; float lost; };
float lineSlope(float n) { float t = n - floor(n) - .5; return abs(t) < .29 ? -sin(6.2831853 * t / .58) : 0.; }    // a rounded line, flat between the lines
float2 cutAt(Cut k, float t) { return k.way * (k.steep * lineSlope(k.at + k.per * t)); }                            // the slope t pixels across from the centre
float4 packCut(Cut k) { return float4(atan2(k.way.y, k.way.x) / 6.2831853 + .5, k.per, k.at, k.steep * 2.); }       // four bytes
Cut readCut(float4 q, float lost) { float a = (q.x - .5) * 6.2831853; Cut k; k.way = float2(cos(a), sin(a)); k.per = q.y; k.at = q.z; k.steep = q.w * .5; k.lost = lost; return k; }
// The lines at p. edge: distance to the outline and the way in.
Cut ridgesAt(float2 p, float4 r0, float4 a, float4 b, float3 edge, float mmPerPx, float spark) {
    Cut k; k.way = float2(1., 0.); k.per = 0.; k.at = 0.; k.steep = 0.; k.lost = 0.; float kind = r0.z; if (kind < .5) return k;
    float along = kind > 4.5 && kind < 5.5 ? 1. : 0.;
    float2 w = p + .16 * (1. - along) * (float2(vn(p / 2.6 + 3.1), vn(p / 2.6 + 41.7)) * 2. - 1.);
    float e = .004, n0, nx, ny, skip = 1.; float2 ex = w + float2(e, 0.), ey = w + float2(0., e);
    if (kind < 1.5) { n0 = countLines(w, a, b); nx = countLines(ex, a, b); ny = countLines(ey, a, b); }
    else if (kind < 2.5) { n0 = countArcs(w, a); nx = countArcs(ex, a); ny = countArcs(ey, a); }
    else if (kind < 3.5) { n0 = countZebra(w, a); nx = countZebra(ex, a); ny = countZebra(ey, a); }
    else if (kind < 4.5) { n0 = countBall(w, a, b); nx = countBall(ex, a, b); ny = countBall(ey, a, b); }
    else if (kind < 5.5) { n0 = edge.x / a.x; nx = n0 + edge.y * e / a.x; ny = n0 + edge.z * e / a.x; }
    else if (kind > 6.5) { Cell s = cellAt(w, a, b); n0 = countCell(w, a, b, s); nx = countCell(ex, a, b, s); ny = countCell(ey, a, b, s); skip = smoothstep(.02, .09, s.seam); }
    else { Stroke s = strokeAt(w, a); n0 = countStroke(w, a, s); nx = countStroke(ex, a, s); ny = countStroke(ey, a, s); skip = (1. - s.blank) * smoothstep(.03, .11, s.edge); }
    float2 g = float2(nx - n0, ny - n0) / e; float many = max(length(g), 1e-5), top = 3.14159265 / .58 * many * b.z * skip * smoothstep(b.w, b.w + .08, edge.x);
    k.way = g / many; k.per = many * mmPerPx; k.at = n0 - floor(n0); float keep = 1. - smoothstep(.28, .60, k.per);
    if (along > .5 && a.y > 0.) top *= 1. - smoothstep(a.y * .35, a.y, edge.x);
    k.steep = top * (1. + spark * (vn(p / .10) * 2. - 1.)) * keep; k.lost = top * top * .30 * (1. - keep); return k;
}
// The slope of the piece itself, without ridges. A ball is left out: the light works it out for itself.
float2 formAt(float2 p, float4 r0, float4 f, float4 r6, float3 edge) {
    float2 s = float2(0., 0.); float d = edge.x;
    if (r0.w > 1.5 && r0.w < 2.5) s = f.xy;
    else if (r0.w > 2.5 && r0.w < 3.5) { float k = 1. - clamp(d / f.x, 0., 1.); s = edge.yz * f.y / f.x * k / sqrt(max(1. - k * k, .05)); }
    else if (r0.w > 3.5) { float2 q = (p - f.xy) / f.z; s = -q / sqrt(max(1. - dot(q, q), .05)) * f.w; }
    if (r6.x > 0.) { float k = 1. - clamp(d / r6.x, 0., 1.); s += edge.yz * r6.y / r6.x * k / sqrt(max(1. - k * k, .10)); }
    return s;
}
// ------------------------------------------------------------------------------------------------------------------- the light
float gau(float x, float s) { x /= s; return exp(-x * x); }
float box(float x, float w, float soft) { return smoothstep(-w - soft, -w + soft, x) * (1. - smoothstep(w - soft, w + soft, x)); }
struct Rays { float3 e; float3 l; float3 f; };                      // to the eye, to the lamp, to the far lamp, all in the card's own axes
// What the top mirrors: a dim room, one tall soft window up left, a narrow one at the right. d: where it looks (x right, y down).
float3 room(float2 d, float rough) {
    float s = .05 + rough, k = 1. / (1. + rough * 4.);
    return mix(float3(.030, .026, .034), float3(.20, .21, .25), smoothstep(.9, -1., d.y)) + float3(1., .985, .95) * box(d.x + .62, .20, s) * box(d.y + .78, .34, s) * 5.2 * k
        + float3(.86, .92, 1.) * box(d.x - .88, .10, s) * box(d.y - .05, .62, s) * 2.2 * k;
}
// The film and its rainbow. slope: what the light goes through on the way in and out.
float3 filmAt(CTX float2 slope, float lost, Rays r, float wide) {
    float3 h = r.l + r.e; float2 f = h.xy + h.z * slope; float w = length(f), k = sqrt(1. + lost * 260.); float3 c = RAIN(w) * 1.02 + gau(w, .055 * wide * k) * 1.9 / k + gau(w, .16 * k) * .20 + gau(w, .42) * .16;
    h = r.f + r.e; f = h.xy + h.z * slope; w = length(f); c += (RAIN(w) + gau(w, .1) * .5 + gau(w, .42) * .16) * .22;
    f = r.l.xy + r.e.xy + (r.l.z + r.e.z) * slope;
    return c + (.20 + .13 * smoothstep(-.6, .7, -f.y) + .85 * gau(f.x + .34, .17) * gau(f.y + .46, .14) + .28 * gau(f.x - .52, .11) * gau(f.y - .10, .36)) * .85;
}
// Light off the polished top: the lamp as a point, the room as shapes.
float3 polish(CTX float2 slope, float lost, Rays r, float window) {
    float3 n = normalize(float3(-slope, 1.)); float c = clamp(dot(n, r.e), 0., 1.), fr = .04 + .96 * pow(1. - c, 5.); float3 w = WORLD(2. * dot(n, r.e) * n - r.e), h = normalize(r.l + r.e);
    float nh = clamp(1. - dot(n, h), 0., 1.), a = .00050 + lost * .5; return room(w.xy, sqrt(lost) * 1.6) * fr * window + float3(1., .97, .92) * exp(-nh / a) * (.00105 / (a + .00055));
}
// What comes back from the lines inside one pixel, taken at four places across them: one place alone breaks a fine line into
// dots. f: the slope of the piece itself.
float3 filmOver(CTX float2 f, Cut k, float by, Rays r, float wide) {
    if (k.steep < .003) return filmAt(C f * by, k.lost, r, wide);
    float3 c = float3(0., 0., 0.); for (int i = 0; i < 4; i++) c += filmAt(C (f + cutAt(k, float(i) * .25 - .375)) * by, k.lost, r, wide); return c * .25;
}
float3 polishOver(CTX float2 f, Cut k, Rays r, float window) {
    if (k.steep < .003) return polish(C f, k.lost, r, window);
    float3 c = float3(0., 0., 0.); for (int i = 0; i < 4; i++) c += polish(C f + cutAt(k, float(i) * .25 - .375), k.lost, r, window); return c * .25;
}
// The picture under this level of glass at p, in the coloured shade that the level throws on it.
float3 below(CTX float2 p, Rays r) {
    float3 c = UNDER(p); float2 away = -r.l.xy / r.l.z; float4 s = SHADE(p - (away + float2(.10, .16)) * DEPTH, 2.2 + DEPTH * .36), k = SHADE(p - (away + float2(.13, .21)) * DEPTH * 1.6, 1.4 + DEPTH * .30);
    float3 stain = s.w > .001 ? s.xyz / s.w : float3(1., 1., 1.); return c * mix(float3(1., 1., 1.), stain * .55 + .06, s.w * .85) + c * k.xyz * k.w * .5;
}
float3 fillAt(CTX int id, float2 p) { float4 a = REG(0, id), b = REG(1, id); if (a.y < .5) return PIC(p); if (a.y > 3.5) return PLAIN(p); return RUN(id, a.y < 1.5 ? .5 + dot(p - b.xy, b.zw) : length(p - b.xy) * b.z); }
// Where a ball's bent sight lands, eased inside the frame so that the card's cut edge never shows through the ball.
float2 landAt(float2 p) { float2 q = (p - float2(31.5, 44.)) / float2(28.5, 41.), k = q * q; return float2(31.5, 44.) + float2(28.5, 41.) * q / sqrt(sqrt(1. + k * k)); }
// A glass ball standing off the picture: in at the front, out at the back and on to what lies under it. o: its middle and radius,
// k: the lines cut into it, s: their mean slope in this pixel.
float3 ballAt(CTX float2 p, float4 o, Cut k, float2 s, float4 r5, float3 T, float kind, Rays r) {
    float R = o.z; float2 v = (p - o.xy) / R; float rho = clamp(length(v), 0., .996); float2 dir = rho > 1e-4 ? v / rho : float2(0., 0.), lean = -r.e.xy / r.e.z, lit = normalize(r.l.xy + 1e-5);
    float z = sqrt(1. - rho * rho), ti = asin(rho), tt = asin(rho / 1.5), d = ti - tt, bx = rho - 2. * cos(tt) * sin(d), bz = cos(ti) - 2. * cos(tt) * cos(d), x = bx - tan(min(2. * d, 1.35)) * (bz + 1.55);
    float2 bend = dir * (x - rho) * R, side = lean * R - s * R * .16; float3 n = normalize(float3(v, z));
    float rim = min(.10, .80 / R);                                         // the bright edge is a line on a large ball too, not a haze
    float glow = pow(clamp(dot(normalize(float3(v, .10)), normalize(float3(-r.l.xy * 1.6, .22))), 0., 1.), 4.) * smoothstep(.25, .90, rho) * (1. - smoothstep(1. - rim * .7, 1., rho));
    float3 top = polishOver(C -n.xy / max(n.z, .10), k, r, mix(1., .22, smoothstep(9., 20., R))) * 1.25; float edge = smoothstep(1. - rim, 1. - rim * .15, rho) * (1. - smoothstep(1. - rim * .12, 1., rho)), in_ = clamp(dot(dir, lit), 0., 1.), out_ = clamp(-dot(dir, lit), 0., 1.);
    if (kind > 1.5) return T * .30 + top * .8;
    float3 u = float3(below(C landAt(p + bend * .97 + side), r).x, below(C landAt(p + bend + side), r).y, below(C landAt(p + bend * 1.03 + side), r).z), deep = pow(max(T, float3(.004, .004, .004)), float3(1., 1., 1.) * (.35 + .75 * cos(tt)));
    float3 c = mix(T * (filmOver(C float2(0., 0.), k, -.55, r, 1.6) * .75 + .16), deep * (u * 1.6 + .10), r5.y) + T * glow * 1.9; c *= mix(1., .22, smoothstep(1. - rim * 1.4, 1., rho));
    float3 nb = normalize(float3(-v * 1.02, z)), wb = WORLD(2. * dot(nb, r.e) * nb - r.e); c += T * room(wb.xy, .10) * .10 * (1. - smoothstep(.80, .98, rho));
    return c + top + edge * (.10 + .90 * pow(in_, 3.) + .55 * pow(out_, 4.) * T) * .8;
}
// One region of this level at p. f: the slope of the piece itself, k: the lines cut into it.
float3 regionAt(CTX int id, float2 p, float2 f, Cut k, Rays r) {
    float4 r0 = REG(0, id), r4 = REG(4, id), r5 = REG(5, id); float3 T = fillAt(C id, p); float2 s = f, lean = -r.e.xy / r.e.z; float kind = r0.x;
    if (kind < .5) {                                                       // the board. r6: how strong its foil is, -, how much of its rainbow it keeps, how far it takes the ink
        float4 r6 = REG(6, id); float3 c = filmOver(C f, k, 1., r, .85); float g = dot(c, float3(.2126, .7152, .0722)); c = mix(float3(g, g, g), c, r6.z) * mix(float3(1., 1., 1.), RUN(id, .5), r6.w);
        return mix(T * .96, T * c + polishOver(C f, k, r, .5) * .30, clamp(r6.x * 1.4, 0., 1.));
    }
    for (int i = 0; i < 4; i++) s += cutAt(k, float(i) * .25 - .375) * .25;
    if (r0.w > .5 && r0.w < 1.5) return ballAt(C p, r4, k, s, r5, T, kind, r);
    float3 top = polishOver(C f, k, r, 1.);
    if (kind > 5.5) return T * (.94 + .55 * clamp(-dot(s, r.l.xy), -.8, .8)) + polishOver(C f, k, r, .5) * (.05 + .60 * smoothstep(.03, .22, length(s)));     // print: a picture over white; the lamp shows on its edges and lines, not as a haze over it
    if (kind > 4.5) return T * (.80 + .25 * clamp(-dot(s, r.l.xy), -1., 1.)) * .92 + top * .6;
    if (kind > 3.5) { float3 n = normalize(float3(-s, 1.)), w = WORLD(2. * dot(n, r.e) * n - r.e); return T * (room(w.xy, .02) * .62 + room(w.xy * .8 + .1, .30) * .8 + .12 + r5.y * .95) + top * .5; }
    if (kind > 2.5) return T * .25 + top * .5;
    if (kind > 1.5) return T * .55 + top * 1.1;
    float2 b = s * r5.x * .34 + lean * r5.x; float3 u = float3(below(C p + b * .90, r).x, below(C p + b, r).y, below(C p + b * 1.10, r).z);
    float glow = clamp(dot(s, r.l.xy) * 1.9, 0., 1.);                       // light that came in on the lit side and gathers on the far one
    float3 thin = pow(max(T, float3(.004, .004, .004)), float3(1., 1., 1.) * (1. - .62 * r5.y));   // the more a part lets through, the less it colours
    float3 c = mix(T * filmOver(C f, k, -.55, r, 1.1), thin * (u * 1.9 + .06), r5.y) + T * glow * .55; c = mix(c, T * .93, r5.z); return c + top * 1.2;
}
// What a part looks like just past its edge, where another part of the level begins: its own light without its lines or its bevel.
float3 besideAt(CTX int id, float2 p, Rays r) { Cut k; k.way = float2(1., 0.); k.per = 0.; k.at = 0.; k.steep = 0.; k.lost = 0.; return regionAt(C id, p, float2(0., 0.), k, r); }
// Bright light keeps its colour first and turns white late. top: how bright the screen can go, 1 on an ordinary one.
float3 tone(float3 c, float top) { float m = max(c.x, max(c.y, c.z)), k = top - .28; if (m <= k) return c; float t = k + .28 * (1. - exp(-(m - k) / .28)); return mix(c * t / m, float3(t, t, t), clamp((m - top) * .16, 0., .85)); }
// <<< shared
}  // namespace glasscard
using namespace glasscard;

vertex float4 glassCardQuad(uint v [[vertex_id]]) { return float4(v == 1 ? 3. : -1., v == 2 ? 3. : -1., 0., 1.); }

// ------------------------------------------------------------------------------------ once for a size: distance to the outline
// A strip around every straight piece of the outlines. GlassCardScene.swift has filled the owner map (which part lies at each
// pixel's centre); glassCardRim adds the pixels within half a pixel of an outline, the highest part winning, and glassCardEdge
// keeps the nearest piece of a pixel's own outline: its distance, and the way from it to the pixel.
struct GlassCardStrip { uint first; float reach; };                          // first: where the level starts in the list. reach: 0 takes each part's own
struct GlassCardEdgeIn { float4 at [[position]]; float2 p; float4 s [[flat]]; float2 part [[flat]]; };      // part: its number and reach
struct GlassCardEdgeOut { float4 c [[color(0)]]; float d [[depth(any)]]; };
vertex GlassCardEdgeIn glassCardEdgeVertex(uint v [[vertex_id]], uint i [[instance_id]], constant GlassCardFrame& F [[buffer(0)]], const device float4* seg [[buffer(1)]], const device float2* part [[buffer(2)]], constant GlassCardStrip& S [[buffer(3)]]) {
    float4 s = seg[S.first + i]; float2 k = part[S.first + i]; if (S.reach > 0.) k.y = S.reach;
    float2 c = float2(float(v & 1) * 2. - 1., float(v >> 1) * 2. - 1.), t = s.zw - s.xy; t /= max(length(t), 1e-6);
    GlassCardEdgeIn o; o.p = (c.x < 0. ? s.xy : s.zw) + t * c.x * k.y + float2(-t.y, t.x) * c.y * k.y; o.s = s; o.part = k;
    float2 q = UV(o.p); o.at = float4(q.x * 2. - 1., 1. - q.y * 2., 0., 1.); return o;
}
static float2 fromEdge(GlassCardEdgeIn in) { float2 t = in.s.zw - in.s.xy, w = in.p - in.s.xy; return w - t * clamp(dot(w, t) / dot(t, t), 0., 1.); }
fragment float4 glassCardRim(GlassCardEdgeIn in [[stage_in]]) { if (length(fromEdge(in)) > in.part.y) discard_fragment(); return float4(in.part.x / 255., 0., 0., 1.); }
fragment GlassCardEdgeOut glassCardEdge(GlassCardEdgeIn in [[stage_in]], texture2d<float> fat [[texture(0)]]) {
    if (abs(fat.read(uint2(in.at.xy)).x * 255. - in.part.x) > .5) discard_fragment();
    float2 q = fromEdge(in); float d = length(q); if (d > in.part.y) discard_fragment();
    GlassCardEdgeOut o; o.d = d / 8.; o.c = float4(d, q / max(d, 1e-5), 1.); return o;
}

// ---------------------------------------------------------------------- once for a size: slope, cover, neighbour and owner
struct GlassCardBaked { float4 a [[color(0)]]; float4 b [[color(1)]]; float4 c [[color(2)]]; };
static int ownerAt(texture2d<float> t, int2 q, int level) { if (level == 0) return 1; q = clamp(q, int2(0, 0), int2(t.get_width(), t.get_height()) - 1); return int(t.read(uint2(q)).x * 255. + .5); }
fragment GlassCardBaked glassCardBake(float4 at [[position]], constant GlassCardFrame& F [[buffer(0)]], constant float4* reg [[buffer(1)]],
                                      texture2d<float> fat [[texture(0)]], texture2d<float> tru [[texture(1)]], texture2d<float> dist [[texture(2)]]) {
    GlassCardBaked o; o.a = float4(0.); o.b = float4(0.); o.c = float4(0.); int2 ip = int2(at.xy); int id = ownerAt(fat, ip, F.level), it = ownerAt(tru, ip, F.level); if (id == 0) return o;
    float2 p = F.win.xy + at.xy / F.px; float4 r0 = REG(0, id), e = F.level == 0 ? float4(9., 0., 0., 1.) : dist.read(uint2(ip)); bool in = it == id; if (!in) e.yz = -e.yz; float3 ed = in ? e.xyz : float3(0., e.yz);
    Cut k = ridgesAt(p, r0, REG(2, id), REG(3, id), ed, 1. / F.px, F.spark); float2 f = formAt(p, r0, REG(4, id), REG(6, id), ed);
    float d = e.x * F.px, cover = in ? min(.5 + d, 1.) : max(.5 - d, 0.); int nb = !in ? it : d < .5 ? ownerAt(tru, ip - int2(round(e.yz)), F.level) : 0; if (nb == id) nb = 0;
    o.a = float4(f, 0., 0.); o.b = float4(k.lost * 64., cover, float(nb) / 255., float(id) / 255.); o.c = packCut(k); return o;
}

// ------------------------------------------------------------------------------------- once for a size: what a level throws
fragment float4 glassCardCast(float4 at [[position]], constant GlassCardFrame& F [[buffer(0)]], constant float4* reg [[buffer(1)]], constant float4* runs [[buffer(2)]],
                              texture2d<float> pic [[texture(0)]], texture2d<float> owner [[texture(1)]]) {
    float4 sum = float4(0.); float2 n = float2(owner.get_width(), owner.get_height());
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) {
        float2 p = F.win.xy + (at.xy + (float2(float(x), float(y)) - 1.5) * .25) / F.px; int id = int(owner.read(uint2(clamp(UV(p) * n, float2(0.), n - 1.))).w * 255. + .5); if (id == 0) continue;
        float4 f = REG(0, id), b = REG(1, id); float3 c = f.y < .5 ? PIC(p) : RUN(id, f.y < 1.5 ? .5 + dot(p - b.xy, b.zw) : length(p - b.xy) * b.z); if (f.x > 1.5) c *= .3; sum += float4(c, 1.);
    }
    return sum / 16.;
}

// ------------------------------------------------------------------------------------------- for every tilt: one level of glass
fragment float4 glassCardLight(float4 at [[position]], constant GlassCardFrame& F [[buffer(0)]], constant float4* reg [[buffer(1)]], constant float4* runs [[buffer(2)]],
                               texture2d<float> pic [[texture(0)]], texture2d<float> under [[texture(1)]], texture2d<float> shade [[texture(2)]], texture2d<float> rain [[texture(3)]],
                               texture2d<float> slope [[texture(4)]], texture2d<float> owner [[texture(5)]], texture2d<float> cut [[texture(6)]], texture2d<float> plain [[texture(7)]]) {
    uint2 ip = uint2(at.xy); float2 p = F.win.xy + at.xy / F.px; float3 P = float3(p - float2(31.5, 44.), 0.); Rays r; r.e = normalize(F.eye.xyz - P); r.l = normalize(F.lamp.xyz - P); r.f = normalize(F.far.xyz - P);
    float4 b = owner.read(ip); float2 f = slope.read(ip).xy; Cut lines = readCut(cut.read(ip), b.x / 64.); int nb = int(b.z * 255. + .5), id = int(b.w * 255. + .5);
    if (F.level == 0) return float4(regionAt(C 1, p, f, lines, r), 1. - F.cut);
    float a = under.read(ip).w; float3 base = below(C p, r); if (id == 0) return float4(base, a);
    float3 c = regionAt(C id, p, f, lines, r); if (nb > 0) return float4(mix(besideAt(C nb, p, r), c, b.y), 1.);
    return float4(mix(base, c, b.y), mix(a, 1., b.y));
}

// ------------------------------------------------------------------------------- for every tilt: on to the screen, premultiplied
fragment float4 glassCardShow(float4 at [[position]], constant GlassCardFrame& F [[buffer(0)]], texture2d<float> lit [[texture(0)]], texture2d<float> shade [[texture(1)]]) {
    float4 c = lit.read(uint2(at.xy)); float2 p = F.win.xy + at.xy / F.px; float3 t = tone(max(c.xyz, float3(0.)), F.headroom);
    if (F.cut > .5) {    // a piece alone throws its coloured shade on whatever it lies on; the shade is gone before the window ends
        float2 away = -F.lamp.xy / F.lamp.z, e = min(at.xy, F.win.zw * F.px - at.xy) / F.px; float open = smoothstep(0., .3 + F.depth * .4, min(e.x, e.y)) * (1. - c.w);
        float4 s = SHADE(p - (away + float2(.10, .16)) * F.depth, 2.2 + F.depth * .36), k = SHADE(p - (away + float2(.13, .21)) * F.depth * 1.6, 1.4 + F.depth * .30);
        return float4(t * c.w + k.xyz * k.w * .22 * open, c.w + s.w * .34 * open);
    }
    float2 q = abs(p - float2(31.5, 44.)) - float2(31.5, 44.) + 3.2; float d = length(max(q, float2(0.))) + min(max(q.x, q.y), 0.) - 3.2, a = c.w * clamp(.5 - d * F.px, 0., 1.);
    return float4(t * a, a);
}
#undef CTX
#undef C
#undef UV
#undef REG
#undef RUN
#undef PIC
#undef PLAIN
#undef UNDER
#undef SHADE
#undef DEPTH
#undef RAIN
#undef WORLD
