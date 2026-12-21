#include "windowappearance/appearanceconfig.h"
#include "windowappearance/cornermask.h"

#include <QElapsedTimer>

#include <cmath>
#include <cstdio>

using namespace KOS::WindowAppearance;
namespace
{
int checks = 0, failures = 0;
#define CHECK(expr) do { ++checks; if (!(expr)) { ++failures; std::fprintf(stderr, "%d: %s\n", __LINE__, #expr); } } while (false)

CornerMaskStyle maskStyle(const ShadowSettings &shadow, bool active, qreal scale)
{
    CornerMaskStyle style;
    style.radius = 18 * scale;
    style.exponent = 3.2;
    style.stroke = scale;
    style.frameWidth = 2 * scale;
    style.contactSigma = shadow.contactBlur * scale;
    style.ambientSigma = (active ? shadow.activeBlur : shadow.inactiveBlur) * scale;
    style.contactOpacity = shadow.contactOpacity;
    style.ambientOpacity = shadow.ambientOpacity;
    style.extent = 28 * scale;
    style.offsetY = shadow.offsetY * scale;
    style.padding = std::ceil(continuousPadding(2, shadow, scale) * scale);
    return style;
}

void paddingTests()
{
    ShadowSettings shadow;
    CHECK(qFuzzyCompare(shadow.continuousReach(), 3 * 22.0 + 8.0));
    // The wider focus state is reserved, whichever one that is.
    std::swap(shadow.activeBlur, shadow.inactiveBlur);
    CHECK(qFuzzyCompare(shadow.continuousReach(), 3 * 22.0 + 8.0));
    shadow.dynamic = false;
    CHECK(qFuzzyCompare(shadow.continuousReach(), 3 * 16.0 + 8.0));
    shadow.offsetY = -8;
    CHECK(qFuzzyCompare(shadow.continuousReach(), 3 * 16.0 + 8.0));
    shadow.enabled = false;
    CHECK(shadow.continuousReach() == 0);
    CHECK(qFuzzyCompare(continuousPadding(2, shadow, 2), 2.5));
}

// Stopping the quads at the style padding must not cut anything visible: a
// mask baked with a much larger padding has to match inside the style padding
// and carry at most one 8-bit step of shadow outside it.
void coverageTests(bool active, qreal scale)
{
    const CornerMaskStyle style = maskStyle(ShadowSettings{}, active, scale);
    CornerMaskStyle wide = style;
    wide.padding += 40;
    const CornerMaskAtlas a = bakeCornerMask(style);
    const CornerMaskAtlas b = bakeCornerMask(wide);
    CHECK(a.cell == int(style.padding) + a.band);
    CHECK(b.cell == a.cell + 40);
    int different = 0, visible = 0;
    const auto compare = [&](int ax, int ay, int bx, int by) {
        for (int y = 0; y < b.cell; ++y) {
            for (int x = 0; x < b.cell; ++x) {
                const uchar *wideTexel = b.image.constScanLine(by + y) + (bx + x) * 4;
                if (x >= 40 && y >= 40) {
                    const uchar *texel = a.image.constScanLine(ay + y - 40) + (ax + x - 40) * 4;
                    different += !std::equal(texel, texel + 4, wideTexel);
                } else {
                    visible += wideTexel[0] || wideTexel[1] || wideTexel[2] || wideTexel[3] > 1;
                }
            }
        }
    };
    compare(a.topBlockX, a.topBlockY, b.topBlockX, b.topBlockY);
    compare(a.bottomBlockX, a.bottomBlockY, b.bottomBlockX, b.bottomBlockY);
    CHECK(different == 0);
    CHECK(visible == 0);
}

// Manual measurement: cornermask_test --bench
void bench()
{
    for (const qreal padding : {75.0, 80.0, 300.0, 800.0, 1500.0}) {
        CornerMaskStyle style = maskStyle(ShadowSettings{}, true, 1.05);
        style.padding = padding;
        QElapsedTimer timer;
        timer.start();
        const CornerMaskAtlas atlas = bakeCornerMask(style);
        std::printf("padding %4.0f: %4dx%-4d %8.1f ms\n", padding, atlas.width,
            atlas.height, timer.nsecsElapsed() / 1e6);
    }
}
}

int main(int argc, char **argv)
{
    if (argc > 1 && qstrcmp(argv[1], "--bench") == 0) {
        bench();
        return 0;
    }
    paddingTests();
    for (const qreal scale : {0.9, 1.0, 1.05, 2.0}) {
        coverageTests(true, scale);
        coverageTests(false, scale);
    }
    std::printf("%d checks, %d failures\n", checks, failures);
    return failures ? 1 : 0;
}
