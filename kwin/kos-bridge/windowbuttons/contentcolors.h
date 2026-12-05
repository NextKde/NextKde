#pragma once

#include <QColor>
#include <QByteArray>
#include <QList>
#include <QSize>
#include <algorithm>

namespace KOS
{

// Tightly packed, top-down RGBA8 sRGB from the client surface, never the
// composited background. Segment coverage is unweighted; colour favours the
// first row (the actual seam). Invalid or translucent strips fail as a whole.
inline QList<QColor> sampleContentEdge(const QByteArray &rgba, const QSize &size, int segments = 16)
{
    const int width = size.width();
    const int height = size.height();
    if (width <= 0 || height <= 0 || segments <= 0) {
        return {};
    }
    const quint64 bytes = quint64(width) * quint64(height) * 4;
    if (bytes != quint64(rgba.size())) {
        return {};
    }

    const int count = std::min({segments, 320, width});
    QList<QColor> colors;
    colors.reserve(count);
    const auto *pixels = reinterpret_cast<const uchar *>(rgba.constData());
    for (int segment = 0; segment < count; ++segment) {
        const int left = int(qint64(segment) * width / count);
        const int right = int(qint64(segment + 1) * width / count);
        quint64 valid = 0;
        quint64 red = 0, green = 0, blue = 0, weights = 0;
        for (int y = 0; y < height; ++y) {
            const int weight = y == 0 ? 4 : 1;
            for (int x = left; x < right; ++x) {
                const uchar *pixel = pixels + (qsizetype(y) * width + x) * 4;
                if (pixel[3] < 250) {
                    continue;
                }
                ++valid;
                red += pixel[0] * weight;
                green += pixel[1] * weight;
                blue += pixel[2] * weight;
                weights += weight;
            }
        }
        const quint64 total = quint64(right - left) * quint64(height);
        // ceil(3 * total / 4), without overflowing the intermediate product.
        if (valid < total - total / 4) {
            return {};
        }
        colors.append(QColor(int((red + weights / 2) / weights),
            int((green + weights / 2) / weights), int((blue + weights / 2) / weights)));
    }
    return colors;
}

} // namespace KOS
