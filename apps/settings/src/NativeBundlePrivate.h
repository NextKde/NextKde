#pragma once

#include "NativeBundle.h"
#include <QJsonDocument>
#include <QMap>
#include <QRegularExpression>

namespace NativeBundle {
constexpr qsizetype MaxBytes = 32 * 1024 * 1024;
struct Failure {
    QString code;
    QString message;
    QVariantMap result() const { return {{"code", code}, {"message", message}}; }
};
inline void require(bool ok, const QString &code, const QString &message)
{
    if (!ok) throw Failure{code, message};
}
inline void checkpoint(const AppCatalog::Cancelled &cancelled)
{
    require(!cancelled(), "CANCELLED", "Cancelled");
}
inline bool matches(const QString &expression, const QString &value)
{
    return QRegularExpression(QRegularExpression::anchoredPattern(expression)).match(value).hasMatch();
}
inline bool idValid(const QString &id)
{
    return id.size() <= 200 && matches(R"([A-Za-z][A-Za-z0-9_-]*(\.[A-Za-z][A-Za-z0-9_-]*){2,})", id);
}
inline bool versionValid(const QString &v)
{
    return matches(R"((0|[1-9][0-9]{0,8})(\.(0|[1-9][0-9]{0,8})){2})", v);
}
inline bool digestValid(const QString &s) { return matches("[0-9a-f]{64}", s); }
inline QByteArray canonical(const QVariantMap &fields)
{
    return QJsonDocument::fromVariant(fields).toJson(QJsonDocument::Compact) + '\n';
}
QString sha256(const QByteArray &data);
QString architecture();
QString hostQtVersion();
void checkHostAbi();
struct Selection {
    QString id, version, revision, repository, source, arch, asset, digest, signer;
    QByteArray key, archiveSignature, manifest, manifestSignature;
    qint64 bytes = 0, installed = 0;
    void verifyPublisher() const;
    void verifyArchive(const QByteArray &) const;
    QUrl url() const;
};
Selection selection(const QVariantMap &entry);
using Files = QMap<QString, QByteArray>;
Files unpack(const QByteArray &archive, const Selection &, const AppCatalog::Cancelled &);
void validateElf(const QByteArray &binary, const QString &arch);
void checkRuntime(const QString &executable, const AppCatalog::Cancelled &);
bool allowedFile(const QString &name);
}
