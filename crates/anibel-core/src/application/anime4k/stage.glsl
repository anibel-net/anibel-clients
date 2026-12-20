#define V vec4
INPUTS
out vec4 outputColor;
void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    ivec2 pos = pixel / FACTOR;
    ivec2 limit = textureSize(image0, 0) - 1;
    FILTER
    outputColor = sum;
}
