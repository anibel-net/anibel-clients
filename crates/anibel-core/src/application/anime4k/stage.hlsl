// Direct2D supplies nearest-neighbor inputs at the output size.
#define V float4
INPUTS
float4 main(float4 screen : SV_POSITION, float4 scene : SCENE_POSITION COORDINATES) : SV_TARGET {
    int2 pixel = int2(scene.xy);
    FILTER
    return sum;
}
