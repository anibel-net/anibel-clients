#include <metal_stdlib>
using namespace metal;
#define V float4
kernel void anime4k_LAYER(INPUTS
    texture2d<float, access::write> target [[texture(COUNT)]],
    uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= target.get_width() || gid.y >= target.get_height()) return;
    int2 pixel = int2(gid);
    int2 pos = pixel / FACTOR;
    int2 limit = int2(image0.get_width(), image0.get_height()) - 1;
    FILTER
    target.write(sum, gid);
}
#undef V
