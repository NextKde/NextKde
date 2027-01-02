#pragma once

#include <QDBusConnection>
#include <QList>
#include <QMetaType>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariantList>

class QDBusArgument;

struct PortalFilterRule {
    quint32 type = 0; // 0 = glob pattern, 1 = MIME type
    QString pattern;
};

struct PortalFilter {
    QString name;
    QList<PortalFilterRule> rules;
};

QDBusArgument& operator<<(QDBusArgument& argument, const PortalFilterRule& rule);
const QDBusArgument& operator>>(const QDBusArgument& argument, PortalFilterRule& rule);
QDBusArgument& operator<<(QDBusArgument& argument, const PortalFilter& filter);
const QDBusArgument& operator>>(const QDBusArgument& argument, PortalFilter& filter);

Q_DECLARE_METATYPE(PortalFilterRule)
Q_DECLARE_METATYPE(QList<PortalFilterRule>)
Q_DECLARE_METATYPE(PortalFilter)
Q_DECLARE_METATYPE(QList<PortalFilter>)

// Opens native system file/directory pickers via org.freedesktop.portal.FileChooser
// without linking QtWidgets, and emits unavailable(requestId) if the portal is
// absent or lacks the chooser interface so QML callers can fall back to QtQuick.Dialogs.
class PortalFileDialog : public QObject {
    Q_OBJECT
public:
    explicit PortalFileDialog(QObject* parent = nullptr,
        const QDBusConnection& bus = QDBusConnection::sessionBus(),
        const QString& serviceName = QStringLiteral("org.freedesktop.portal.Desktop"));

    static void registerDBusTypes();
    static QList<PortalFilter> parseNameFilters(const QStringList& nameFilters);

    Q_INVOKABLE QString open(QObject* picker, const QString& title, const QStringList& nameFilters,
        bool multiple, bool directory);

signals:
    void accepted(const QString& requestId, const QVariantList& urls);
    void rejected(const QString& requestId);
    void unavailable(const QString& requestId);

private:
    QDBusConnection m_bus;
    QString m_serviceName;
    quint64 m_counter = 0;
};
