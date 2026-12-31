#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

struct BenchV { float4 pos [[position]]; };
vertex BenchV benchVertex(uint i [[vertex_id]]) { float2 p = float2(i == 1 ? 3. : -1., i == 2 ? 3. : -1.); return { float4(p, 0., 1.) }; }
fragment float4 benchFragment(BenchV v [[stage_in]], constant float4 &t [[buffer(0)]]) {
    float2 mm = v.pos.xy / t.y * 63.;
    float r = length(mm - float2(31.5 + 8. * sin(t.x), 40.)) / .4, l = pow(.5 + .5 * cos(r * 6.2831853), 4.);
    float3 c = mix(float3(.10, .02, .30), float3(1., .35, .10), mm.y / 88.) * .5 + l * float3(.8, .6, 1.) * (mm.y > 60. ? 3. : 1.);
    return float4(c, 1.);
}
[[ stitchable ]] half4 benchLayer(float2 p, SwiftUI::Layer layer) { half4 c = layer.sample(p); return c + half4(half3(.25h, 0.h, 0.h) * c.a, 0.h); }
[[ stitchable ]] half4 benchRidges(float2 p, half4 c) { float l = pow(.5 + .5 * cos((p.x + p.y * .7) * 2.2), 6.); return half4(half3(l * .6), l * .6) * c.a; }
