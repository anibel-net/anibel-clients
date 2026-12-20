// Direct2D places the normalized coordinates and pixel step in TEXCOORD0.
Texture2D image : register(t0);
SamplerState pointSampler : register(s0);
#define V float4
#define TAP(dx, dy) image.Sample(pointSampler, uv.xy + float2(dx, dy) * uv.zw)

float4 main(float4 pos : SV_POSITION, float4 scene : SCENE_POSITION,
            float4 uv : TEXCOORD0) : SV_TARGET {
    FILTER
    return sum;
}
