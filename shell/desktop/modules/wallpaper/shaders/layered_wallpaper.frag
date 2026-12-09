// iOS 16-18 style depth wallpaper shader: restrained, zero-artifact rigid
// foreground cutout over a gently opposing LaMa-inpainted background plane.
#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(binding = 1) uniform sampler2D source;
layout(binding = 2) uniform sampler2D background;
layout(binding = 3) uniform sampler2D matte;
layout(binding = 4) uniform sampler2D influence;
layout(binding = 5) uniform sampler2D depthMap;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 pointer;
    vec2 cropScale;
    float foregroundOnly;
} ubuf;

vec2 screenToImageUv(vec2 screenP, float zoom)
{
    return clamp(vec2(0.5) + (screenP * 0.5) * ubuf.cropScale / zoom,
                 vec2(0.001), vec2(0.999));
}

void main()
{
    const float zoom = 1.05;
    vec2 pointer = clamp(ubuf.pointer, vec2(-1.0), vec2(1.0));
    vec2 p = (qt_TexCoord0 - vec2(0.5)) * 2.0;

    // Single hardware-bilinear lookup keeps hair and silhouette edges razor crisp.
    vec2 fgUv = screenToImageUv(p + pointer * vec2(0.012, 0.009), zoom);
    float fgAlpha = texture(matte, fgUv).r;
    vec3 fgColor = texture(source, fgUv).rgb;

    if (fgAlpha > 0.04 && fgAlpha < 0.96) {
        vec3 bgEdge = texture(background, fgUv).rgb;
        vec3 decontaminated = clamp((fgColor - bgEdge * (1.0 - fgAlpha)) / max(fgAlpha, 0.05),
                                    vec3(0.0), vec3(1.0));
        float edge = smoothstep(0.04, 0.25, fgAlpha) * (1.0 - smoothstep(0.75, 0.96, fgAlpha));
        fgColor = mix(fgColor, decontaminated, 0.55 * edge);
    }

    if (ubuf.foregroundOnly > 0.5) {
        fragColor = vec4(fgColor * fgAlpha, fgAlpha) * ubuf.qt_Opacity;
        return;
    }

    vec2 bgUv = screenToImageUv(p - pointer * vec2(0.018, 0.013), zoom);
    vec3 bgColor = texture(background, bgUv).rgb;
    fragColor = vec4(mix(bgColor, fgColor, fgAlpha), 1.0) * ubuf.qt_Opacity;
}
