#include "PortalFileDialog.h"

#include <QCoreApplication>
#include <QDBusArgument>
#include <QDBusMessage>
#include <QDBusMetaType>
#include <QDBusObjectPath>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QGuiApplication>
#include <QRegularExpression>
#include <QUrl>
#include <QVariantMap>
#include <QWindow>

QDBusArgument& operator<<(QDBusArgument& argument, const PortalFilterRule& rule)
{
    argument.beginStructure();
    argument << rule.type << rule.pattern;
    argument.endStructure();
    return argument;
}

const QDBusArgument& operator>>(const QDBusArgument& argument, PortalFilterRule& rule)
{
    argument.beginStructure();
    argument >> rule.type >> rule.pattern;
    argument.endStructure();
    return argument;
}

QDBusArgument& operator<<(QDBusArgument& argument, const PortalFilter& filter)
{
    argument.beginStructure();
    argument << filter.name << filter.rules;
    argument.endStructure();
    return argument;
}

const QDBusArgument& operator>>(const QDBusArgument& argument, PortalFilter& filter)
{
    argument.beginStructure();
    argument >> filter.name >> filter.rules;
    argument.endStructure();
    return argument;
}

namespace {
class PortalFileRequest : public QObject {
    Q_OBJECT
public:
    PortalFileRequest(PortalFileDialog* owner, const QDBusConnection& bus,
        const QString& serviceName, const QString& requestId, const QString& expectedPath)
        : QObject(owner)
        , m_owner(owner)
        , m_bus(bus)
        , m_serviceName(serviceName)
        , m_requestId(requestId)
        , m_objectPath(expectedPath)
    {
        connectSignal(m_objectPath);
    }

    void rebindPath(const QString& actualPath)
    {
        if (m_finished || actualPath.isEmpty() || actualPath == m_objectPath)
            return;
        disconnectSignal();
        m_objectPath = actualPath;
        connectSignal(m_objectPath);
    }

    void failUnavailable()
    {
        if (m_finished)
            return;
        m_finished = true;
        disconnectSignal();
        emit m_owner->unavailable(m_requestId);
        deleteLater();
    }

public slots:
    void onResponse(uint response, const QVariantMap& results)
    {
        if (m_finished)
            return;
        m_finished = true;
        disconnectSignal();
        if (response == 0) {
            QVariantList urls;
            const QStringList uris = results.value(QStringLiteral("uris")).toStringList();
            for (const QString& uri : uris)
                urls.append(QUrl(uri));
            emit m_owner->accepted(m_requestId, urls);
        } else {
            emit m_owner->rejected(m_requestId);
        }
        deleteLater();
    }

private:
    void connectSignal(const QString& path)
    {
        m_connected = m_bus.connect(m_serviceName, path,
            QStringLiteral("org.freedesktop.portal.Request"), QStringLiteral("Response"),
            this, SLOT(onResponse(uint,QVariantMap)));
    }

    void disconnectSignal()
    {
        if (!m_connected)
            return;
        m_connected = false;
        m_bus.disconnect(m_serviceName, m_objectPath,
            QStringLiteral("org.freedesktop.portal.Request"), QStringLiteral("Response"),
            this, SLOT(onResponse(uint,QVariantMap)));
    }

    PortalFileDialog* m_owner = nullptr;
    QDBusConnection m_bus;
    QString m_serviceName;
    QString m_requestId;
    QString m_objectPath;
    bool m_connected = false;
    bool m_finished = false;
};
} // namespace

PortalFileDialog::PortalFileDialog(
    QObject* parent, const QDBusConnection& bus, const QString& serviceName)
    : QObject(parent)
    , m_bus(bus)
    , m_serviceName(serviceName)
{
    registerDBusTypes();
}

void PortalFileDialog::registerDBusTypes()
{
    static const bool registered = [] {
        qDBusRegisterMetaType<PortalFilterRule>();
        qDBusRegisterMetaType<QList<PortalFilterRule>>();
        qDBusRegisterMetaType<PortalFilter>();
        qDBusRegisterMetaType<QList<PortalFilter>>();
        return true;
    }();
    Q_UNUSED(registered);
}

QList<PortalFilter> PortalFileDialog::parseNameFilters(const QStringList& nameFilters)
{
    QList<PortalFilter> result;
    static const QRegularExpression parensRe(QStringLiteral("\\(([^()]*)\\)"));
    for (const QString& raw : nameFilters) {
        const QString trimmed = raw.trimmed();
        if (trimmed.isEmpty())
            continue;
        QList<PortalFilterRule> rules;
        const QRegularExpressionMatch match = parensRe.match(trimmed);
        if (match.hasMatch()) {
            const QStringList patterns = match.captured(1).split(
                QRegularExpression(QStringLiteral("\\s+")), Qt::SkipEmptyParts);
            for (const QString& pat : patterns)
                rules.append({ 0, pat });
        } else if (trimmed.contains(QLatin1Char('*'))) {
            rules.append({ 0, trimmed });
        }
        if (!rules.isEmpty())
            result.append({ trimmed, rules });
    }
    return result;
}

QString PortalFileDialog::open(
    const QString& title, const QStringList& nameFilters, bool multiple, bool directory)
{
    if (!m_bus.isConnected())
        return { };
    QString sender = m_bus.baseService();
    if (sender.isEmpty())
        return { };
    if (sender.startsWith(QLatin1Char(':')))
        sender.remove(0, 1);
    sender.replace(QLatin1Char('.'), QLatin1Char('_'));

    const QString token = QStringLiteral("kos_settings_%1_%2")
        .arg(QCoreApplication::applicationPid())
        .arg(++m_counter);
    const QString expectedPath = QStringLiteral("/org/freedesktop/portal/desktop/request/%1/%2")
        .arg(sender, token);

    QVariantMap options;
    options.insert(QStringLiteral("handle_token"), token);
    options.insert(QStringLiteral("modal"), true);
    options.insert(QStringLiteral("multiple"), multiple);
    options.insert(QStringLiteral("directory"), directory);
    if (!directory) {
        const QList<PortalFilter> filters = parseNameFilters(nameFilters);
        if (!filters.isEmpty()) {
            options.insert(QStringLiteral("filters"), QVariant::fromValue(filters));
            options.insert(QStringLiteral("current_filter"), QVariant::fromValue(filters.first()));
        }
    }

    QString parentWindow;
    if (QGuiApplication::platformName() == QLatin1String("xcb")) {
        if (QWindow* win = QGuiApplication::focusWindow())
            parentWindow = QStringLiteral("x11:%1").arg(win->winId(), 0, 16);
    }

    auto* req = new PortalFileRequest(this, m_bus, m_serviceName, token, expectedPath);

    QDBusMessage msg = QDBusMessage::createMethodCall(
        m_serviceName,
        QStringLiteral("/org/freedesktop/portal/desktop"),
        QStringLiteral("org.freedesktop.portal.FileChooser"),
        QStringLiteral("OpenFile"));
    msg << parentWindow << title << options;

    QDBusPendingCall pending = m_bus.asyncCall(msg);
    auto* watcher = new QDBusPendingCallWatcher(pending, req);
    connect(watcher, &QDBusPendingCallWatcher::finished, req, [req](QDBusPendingCallWatcher* w) {
        w->deleteLater();
        QDBusPendingReply<QDBusObjectPath> reply = *w;
        if (reply.isError()) {
            req->failUnavailable();
            return;
        }
        req->rebindPath(reply.value().path());
    });

    return token;
}

#include "PortalFileDialog.moc"
