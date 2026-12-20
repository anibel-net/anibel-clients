#include <metal_stdlib>
using namespace metal;
#define V float4
#define TAP(dx, dy) image.read(uint2(clamp(int2(pos) + int2(dx, dy), int2(0), limit)))

kernel void anime4k_LAYER(texture2d<float, access::read> image [[texture(0)]],
                         texture2d<float, access::write> target [[texture(1)]],
                         uint2 pos [[thread_position_in_grid]]) {
    uint2 size(image.get_width(), image.get_height());
    if (any(pos >= size)) return;
    int2 limit = int2(size) - 1;
    FILTER
    target.write(sum, pos);
}
#undef TAP
#undef V
