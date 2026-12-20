// Direct2D supplies the two inputs scaled 2x, nearest for the residual
// and bilinear for the original. Scene coordinates include the tile offset.
Texture2D residual : register(t0);
Texture2D original : register(t1);
SamplerState pointSampler : register(s0);
SamplerState linearSampler : register(s1);

float4 main(float4 pos : SV_POSITION, float4 scene : SCENE_POSITION,
            float4 uv : TEXCOORD0, float4 baseUV : TEXCOORD1) : SV_TARGET {
    uint2 pixel = uint2(scene.xy);
    uint channel = (pixel.x & 1u) + 2u * (pixel.y & 1u);
    float detail = residual.Sample(pointSampler, uv.xy)[channel];
    return float4(saturate(original.Sample(linearSampler, baseUV.xy).rgb + detail), 1.0);
}
