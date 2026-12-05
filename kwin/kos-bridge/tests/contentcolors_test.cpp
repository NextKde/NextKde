#include "windowbuttons/contentcolors.h"

#include <QCoreApplication>
#include <cstdio>
#include <limits>

namespace
{
int checks = 0, failures = 0;
#define CHECK(expr) do { ++checks; if (!(expr)) { ++failures; std::fprintf(stderr, "%d: %s\n", __LINE__, #expr); } } while (false)

void pixel(QByteArray &rgba, int width, int x, int y, QColor color)
{
    const qsizetype offset = (qsizetype(y) * width + x) * 4;
    rgba[offset] = char(color.red());
    rgba[offset + 1] = char(color.green());
    rgba[offset + 2] = char(color.blue());
    rgba[offset + 3] = char(color.alpha());
}

QByteArray solid(int width, int height, QColor color)
{
    QByteArray rgba(width * height * 4, '\0');
    for (int y = 0; y < height; ++y) {
        for (int x = 0; x < width; ++x) {
            pixel(rgba, width, x, y, color);
        }
    }
    return rgba;
}
}

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    using KOS::sampleContentEdge;
    const QColor red(255, 0, 0), blue(0, 0, 255), green(0, 255, 0);

    QByteArray bands = solid(32, 4, red);
    for (int y = 0; y < 4; ++y) {
        for (int x = 16; x < 32; ++x) pixel(bands, 32, x, y, blue);
    }
    const auto colors = sampleContentEdge(bands, QSize(32, 4));
    CHECK(colors.size() == 16);
    for (int i = 0; i < colors.size(); ++i) CHECK(colors.at(i) == (i < 8 ? red : blue));
    CHECK(sampleContentEdge(bands, QSize(32, 4), 100).size() == 32);

    // A full-sized panel strip keeps all 32 bands distinct in one pass.
    QByteArray panel(2048 * 4 * 4, '\0');
    for (int y = 0; y < 4; ++y) {
        for (int x = 0; x < 2048; ++x) {
            const int segment = x / 64;
            pixel(panel, 2048, x, y, QColor(segment * 7, 255 - segment * 5, segment * 3));
        }
    }
    const auto panelColors = sampleContentEdge(panel, QSize(2048, 4), 32);
    CHECK(panelColors.size() == 32);
    for (int i = 0; i < panelColors.size(); ++i)
        CHECK(panelColors[i] == QColor(i * 7, 255 - i * 5, i * 3));

    QByteArray detailed(1920 * 4 * 4, '\0');
    for (int y = 0; y < 4; ++y) {
        for (int x = 0; x < 1920; ++x) {
            const int segment = x / 6;
            pixel(detailed, 1920, x, y, QColor(segment & 255, segment >> 8, (segment * 7) & 255));
        }
    }
    const auto trial = sampleContentEdge(detailed, QSize(1920, 4), 320);
    CHECK(trial.size() == 320);
    for (int i = 0; i < trial.size(); ++i)
        CHECK(trial[i] == QColor(i & 255, i >> 8, (i * 7) & 255));
    CHECK(sampleContentEdge(detailed, QSize(1920, 4), 1000).size() == 320);

    const QColor unchanged(31, 88, 159);
    const auto plain = sampleContentEdge(solid(33, 7, unchanged), QSize(33, 7));
    CHECK(plain.size() == 16);
    for (const QColor &color : plain) CHECK(color == unchanged && color.alpha() == 255);

    QByteArray alpha = solid(8, 1, green);
    pixel(alpha, 8, 0, 0, QColor(255, 0, 0, 249));
    CHECK(sampleContentEdge(alpha, QSize(8, 1), 2).size() == 2); // exactly 75%
    CHECK(sampleContentEdge(alpha, QSize(8, 1), 2).first() == green);
    pixel(alpha, 8, 1, 0, QColor(255, 0, 0, 249));
    CHECK(sampleContentEdge(alpha, QSize(8, 1), 2).isEmpty()); // one bad segment rejects all
    CHECK(sampleContentEdge(solid(3, 2, QColor(1, 2, 3, 249)), QSize(3, 2)).isEmpty());
    const auto nearOpaque = sampleContentEdge(solid(3, 2, QColor(1, 2, 3, 250)), QSize(3, 2));
    CHECK(nearOpaque.size() == 3 && nearOpaque.first() == QColor(1, 2, 3, 255));

    CHECK(sampleContentEdge({}, {}).isEmpty());
    CHECK(sampleContentEdge({}, QSize(-1, 2)).isEmpty());
    CHECK(sampleContentEdge({}, QSize(0, 2)).isEmpty());
    CHECK(sampleContentEdge(bands, QSize(32, 5)).isEmpty());
    CHECK(sampleContentEdge(bands + 'x', QSize(32, 4)).isEmpty());
    CHECK(sampleContentEdge({}, QSize(std::numeric_limits<int>::max(), std::numeric_limits<int>::max())).isEmpty());
    CHECK(sampleContentEdge(bands, QSize(32, 4), 0).isEmpty());
    CHECK(sampleContentEdge(bands, QSize(32, 4), -1).isEmpty());

    QByteArray rows = solid(2, 2, blue);
    pixel(rows, 2, 0, 0, red);
    pixel(rows, 2, 1, 0, red);
    const auto weighted = sampleContentEdge(rows, QSize(2, 2));
    CHECK(weighted.size() == 2);
    CHECK(weighted.first() == QColor(204, 0, 51)); // top-down, first row 4:1

    CHECK(sampleContentEdge(solid(1, 1, red), QSize(1, 1)) == QList<QColor>{red});
    QByteArray tiny = solid(3, 1, red);
    pixel(tiny, 3, 1, 0, green);
    pixel(tiny, 3, 2, 0, blue);
    const auto small = sampleContentEdge(tiny, QSize(3, 1));
    CHECK(small.size() == 3);
    CHECK(small.value(0) == red && small.value(1) == green && small.value(2) == blue);
    const auto uneven = sampleContentEdge(tiny, QSize(3, 1), 2);
    CHECK(uneven.size() == 2);
    CHECK(uneven.value(0) == red && uneven.value(1) == QColor(0, 128, 128));

    std::printf("contentcolors: %d checks, %d failures\n", checks, failures);
    return failures ? 1 : 0;
}
