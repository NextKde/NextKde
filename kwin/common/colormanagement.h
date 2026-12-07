/*
    SPDX-FileCopyrightText: 2026 NextKDE contributors
    SPDX-License-Identifier: GPL-2.0-or-later

    Shared contract for effect-owned drawing.

    KWin renders the desktop into a RenderTarget whose ColorDescription carries
    the output's brightness (dimming), night light, ICC and HDR state. Its own
    item renderer converts every item into that space; a custom effect shader
    only does so if it explicitly opts in with ShaderTrait::TransformColorspace
    and the source/destination uniforms. Forgetting those is silent, and that
    is how the traffic lights, glass highlights and Stage cards ended up
    ignoring screen dimming (#482).

    This header makes the source space a required argument instead of an
    implicit assumption:

    - every draw states where its pixels came from: sRGB() for textures the
      project authored, capturedFrom(target) for raw copies of the screen;
    - the destination is always the RenderTarget it is drawn into;
    - shaders generated through this header always carry
      TransformColorspace, and custom fragment sources end their main with
      KOS_COLOR_TRANSFORM_OUTPUT so the finished pixel is converted exactly
      once.

    New effects must draw through these entry points. See
    docs/ColorManagement.md.
*/
#pragma once

#include <core/colorspace.h>
#include <core/rendertarget.h>
#include <opengl/glshader.h>
#include <opengl/glshadermanager.h>

#include <QByteArray>
#include <QColor>
#include <QDebug>
#include <QHash>
#include <QVector3D>

#include <algorithm>
#include <memory>
#include <type_traits>
#include <utility>

namespace KOS::Color
{
/**
 * KWin 6.4 kept a ColorDescription by value; 6.5+ carries it in a shared_ptr.
 * Deriving the type from RenderTarget keeps this header building on both.
 */
using Description = std::decay_t<decltype(std::declval<const KWin::RenderTarget &>().colorDescription())>;

/** Pixels this project authored: panel images, card chrome, tint constants. */
inline Description sRGB()
{
    return KWin::ColorDescription::sRGB;
}

/**
 * Pixels copied verbatim out of a render target (blitFromRenderTarget, a
 * framebuffer readback, a gutter probe). They are already in the target's
 * space; re-drawing them must be identity, not another sRGB -> target pass.
 * When the CPU consumes such a readback instead of a shader, normalize the
 * accepted value with toSrgb() below.
 */
inline Description capturedFrom(const KWin::RenderTarget &target)
{
    return target.colorDescription();
}

/**
 * Declare one draw: `source` is the space of the pixels being read, the
 * target's description is the space being written. Call it on the shader
 * after pushing/binding it and before drawing.
 */
inline void bind(KWin::GLShader *shader, const Description &source, const Description &destination)
{
    if (shader) {
        shader->setColorspaceUniforms(source, destination, KWin::RenderingIntent::Perceptual);
    }
}

inline void bindTo(KWin::GLShader *shader, const Description &source, const KWin::RenderTarget &target)
{
    bind(shader, source, target.colorDescription());
}

/**
 * KWin's own base.vert/base.frag, so the color pipeline is the stock one.
 * Always includes TransformColorspace; set the pair with bind()/bindTo().
 */
inline std::unique_ptr<KWin::GLShader> shader(KWin::ShaderTraits traits)
{
    return KWin::ShaderManager::instance()->generateCustomShader(
        traits | KWin::ShaderTrait::TransformColorspace);
}

/**
 * A project shader whose fragment ends with KOS_COLOR_TRANSFORM_OUTPUT.
 * The trait is added here as well so the generated preamble matches.
 */
inline std::unique_ptr<KWin::GLShader> shaderFromFile(KWin::ShaderTraits traits,
                                                      const QString &vertexFile,
                                                      const QString &fragmentFile)
{
    return KWin::ShaderManager::instance()->generateShaderFromFile(
        traits | KWin::ShaderTrait::TransformColorspace, vertexFile, fragmentFile);
}

namespace Detail
{
template<typename D>
inline double referenceLuminance(const D &description)
{
    if constexpr (requires { description->referenceLuminance(); }) {
        return description->referenceLuminance();
    } else {
        return description.referenceLuminance();
    }
}

template<typename D>
inline const KWin::ColorDescription &deref(const D &description)
{
    if constexpr (requires { *description; }) {
        return *description;
    } else {
        return description;
    }
}
}

/**
 * CPU counterpart of bind() for a colour that never passes through a shader:
 * a framebuffer readback used as a tint (the titlebar sampler fallback). It
 * decodes the value in `source`, applies KWin's perceptual luminance scaling
 * and encodes it as sRGB, which is what the rest of the effect pipeline
 * expects for colours it authors itself.
 *
 * This mirrors KWin's GLSL conversion except for tonemapping: the shader
 * applies doTonemapping() when the source range exceeds the destination's.
 * That step is not invertible, so an HDR source is approximate here; SDR
 * targets and plain dimming round-trip exactly. Cost is one 3x3 conversion and
 * a few transfer-function evaluations per sample, on the readback cadence.
 */
inline QColor toSrgb(const Description &source, const QColor &color)
{
    const QVector3D mapped = Detail::deref(source).mapTo(
        QVector3D(color.redF(), color.greenF(), color.blueF()),
        Detail::deref(sRGB()), KWin::RenderingIntent::Perceptual);
    return QColor::fromRgbF(std::clamp(mapped.x(), 0.0f, 1.0f),
                            std::clamp(mapped.y(), 0.0f, 1.0f),
                            std::clamp(mapped.z(), 0.0f, 1.0f));
}

/**
 * KOS_COLOR_DEBUG=1 prints the source/target reference luminance once per
 * distinct pair and site. It is a manual diagnostic, not a test: run the shell
 * once, toggle Night Light or `kscreen-doctor output.<name>.dimming.30`, and
 * watch the journal to see which pass lost the target space.
 */
inline void trace(const char *site, const Description &source, const Description &destination)
{
    static const bool enabled = qEnvironmentVariableIntValue("KOS_COLOR_DEBUG") != 0;
    if (!enabled) {
        return;
    }
    const double sourceNits = Detail::referenceLuminance(source);
    const double destinationNits = Detail::referenceLuminance(destination);
    static QHash<QByteArray, std::pair<double, double>> last;
    const QByteArray key(site);
    const std::pair<double, double> pair{sourceNits, destinationNits};
    if (last.value(key) == pair) {
        return;
    }
    last.insert(key, pair);
    qInfo().nospace() << "kos-colors " << site << ": source " << sourceNits
                      << " nits -> target " << destinationNits << " nits";
}
}

/**
 * Ends a custom fragment shader's main with KWin's color pipeline. The effect
 * does all of its math in the encoded source space; this converts the finished
 * pixel once into the render target's space.
 *
 * Use it in the wrapper main (after renaming the effect's own main), so early
 * returns inside the original main are covered:
 *
 *     #include "colormanagement.glsl"
 *     void kosColorMain(void);
 *     void main(void)
 *     {
 *         kosColorMain();
 *         KOS_COLOR_TRANSFORM_OUTPUT(fragColor);
 *     }
 *
 * ES shaders that write gl_FragColor pass that instead. The macro below is
 * the C++ spelling of the same block, for shader sources assembled in C++;
 * GLSL files cannot see a C++ macro, so they spell the five lines out (see
 * the Stage/Glass fragment files).
 */
#define KOS_COLOR_TRANSFORM_OUTPUT(pixel)                                        \
    do {                                                                         \
        (pixel) = encodingToNits((pixel), sourceNamedTransferFunction,           \
                                 sourceTransferFunctionParams.x,                 \
                                 sourceTransferFunctionParams.y);                \
        (pixel).rgb = (colorimetryTransform * vec4((pixel).rgb, 1.0)).rgb;       \
        (pixel).rgb = doTonemapping((pixel).rgb);                                \
        (pixel) = nitsToDestinationEncoding((pixel));                            \
    } while (false)
