#pragma once

#include <QByteArray>
#include <QImage>
#include <QJsonObject>
#include <QString>

// Implementation-only contracts; not part of the JSONL protocol.
namespace KosPlatform::Detail {

constexpr int kClipboardThumbMaxDimension = 192;
constexpr int kClipboardPreviewMaxDimension = 960;
constexpr int kClipboardPreviewMaxTextBytes = 32768;

QString clipboardStateDir();

// Decodes content and renders a scaled PNG preview. The QImage overload reuses
// an image the caller already decoded (the pin and preview paths decode once
// to tell image from text), avoiding a second full decode of a large
// screenshot.
QString clipboardWriteScaledImage(const QByteArray &content, const QString &path,
                                  int maxDimension);
QString clipboardWriteScaledImage(const QImage &image, const QString &path,
                                  int maxDimension);
QString clipboardWriteThumb(const QByteArray &content, const QString &path);
QString clipboardWriteThumb(const QImage &image, const QString &path);
QString clipboardWritePreview(const QImage &image, const QString &path);
QJsonObject clipboardTextPreviewPayload(const QByteArray &content);

} // namespace KosPlatform::Detail
