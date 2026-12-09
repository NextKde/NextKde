// Restrained, artifact-free 2.5D breathing parallax shader for depth-only
// wallpapers without a separate foreground cutout.
#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(binding = 1) uniform sampler2D source;
layout(binding = 2) uniform sampler2D depthMap;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 pointer;
    vec2 cropScale;
} ubuf;

vec2 screenToImageUv(vec2 screenP, float zoom)
{
    return clamp(vec2(0.5) + (screenP * 0.5) * ubuf.cropScale / zoom,
                 vec2(0.001), vec2(0.999));
}

void main()
{
    const float zoom = 1.04;
    const vec2 tap = vec2(0.004);
    vec2 pointer = clamp(ubuf.pointer, vec2(-1.0), vec2(1.0));
    vec2 p = (qt_TexCoord0 - vec2(0.5)) * 2.0;

    vec2 baseUv = screenToImageUv(p, zoom);
    float d = texture(depthMap, baseUv).r * 0.4;
    d += texture(depthMap, baseUv + vec2(tap.x, 0.0)).r * 0.15;
    d += texture(depthMap, baseUv - vec2(tap.x, 0.0)).r * 0.15;
    d += texture(depthMap, baseUv + vec2(0.0, tap.y)).r * 0.15;
    d += texture(depthMap, baseUv - vec2(0.0, tap.y)).r * 0.15;

    vec2 sampleUv = screenToImageUv(p + pointer * vec2(0.015, 0.011) * (d - 0.5), zoom);
    fragColor = texture(source, sampleUv) * ubuf.qt_Opacity;
}
