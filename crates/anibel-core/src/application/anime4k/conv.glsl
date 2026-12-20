#define V vec4
#define TAP(dx, dy) texelFetch(image, clamp(pos + ivec2(dx, dy), ivec2(0), limit), 0)
uniform sampler2D image;
out vec4 outputColor;

void main() {
    ivec2 pos = ivec2(gl_FragCoord.xy);
    ivec2 limit = textureSize(image, 0) - 1;
    FILTER
    outputColor = sum;
}
