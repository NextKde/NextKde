#pragma once
#include "NativeBundlePrivate.h"

namespace NativeBundle {
struct Installation {
    explicit Installation(const QString &appId);
    QString id, parent, root, current, desktop, desktopTarget;
    QString lockPath() const;
    bool otherDesktop() const;
    QVariantMap inspect(bool integrity = false) const;
    void ensureSpace(qint64 bytes) const;
    void activate(const QVariantMap &entry, const Selection &pkg, const Files &files,
                  const QVariantMap &prior, const AppCatalog::Cancelled &cancelled,
                  const std::function<void()> &recheck) const;
    void remove(const QVariantMap &prior, const AppCatalog::Cancelled &cancelled) const;
    void launch(const AppCatalog::Cancelled &cancelled) const;
private:
    QString versionPath(const QString &hash) const;
    QVariantMap version(const QString &directory, const QString &hash, bool integrity) const;
    QByteArray launcher(const QString &label) const;
};
}
