#include <metal_stdlib>
using namespace metal;

kernel void anime4k_4(texture2d<float, access::read> residual [[texture(0)]],
                      texture2d<float, access::write> target [[texture(1)]],
                      texture2d<float, access::sample> original [[texture(2)]],
                      uint2 pos [[thread_position_in_grid]]) {
    uint2 size(target.get_width(), target.get_height());
    if (any(pos >= size)) return;
    constexpr sampler bilinear(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 uv = (float2(pos) + 0.5f) / float2(size);
    float3 rgb = original.sample(bilinear, uv).rgb;
    uint channel = (pos.x & 1u) + 2u * (pos.y & 1u);
    float detail = residual.read(pos / 2u)[channel];
    target.write(float4(saturate(rgb + detail), 1.0f), pos);
}
