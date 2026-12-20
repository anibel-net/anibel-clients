uniform sampler2D image;
uniform sampler2D original;
out vec4 outputColor;

void main() {
    ivec2 pos = ivec2(gl_FragCoord.xy);
    vec2 uv = gl_FragCoord.xy / vec2(textureSize(original, 0) * 2);
    vec3 rgb = texture(original, uv).rgb;
    int channel = (pos.x & 1) + 2 * (pos.y & 1);
#ifdef BOTTOM_UP
    channel ^= 2;
#endif
    float detail = texelFetch(image, pos / 2, 0)[channel];
    outputColor = vec4(clamp(rgb + detail, 0.0, 1.0), 1.0);
}
