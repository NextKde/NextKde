#include "PortalFileDialog.h"

#include <QCoreApplication>
#include <QDBusArgument>
#include <QDBusMessage>
#include <QDBusMetaType>
#include <QDBusObjectPath>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusServiceWatcher>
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
        auto* watcher = new QDBusServiceWatcher(m_serviceName, m_bus,
            QDBusServiceWatcher::WatchForOwnerChange, this);
        connect(watcher, &QDBusServiceWatcher::serviceOwnerChanged, this,
            [this](const QString&, const QString& previous, const QString&) {
                // Initial D-Bus activation is expected. A replacement cannot
                // complete a request belonging to the old portal process.
                if (!previous.isEmpty())
                    finish();
            });
    }

    bool connected() const { return m_connected; }

    void cancel()
    {
        if (m_finished)
            return;
        auto close = QDBusMessage::createMethodCall(m_serviceName, m_objectPath,
            QStringLiteral("org.freedesktop.portal.Request"), QStringLiteral("Close"));
        close.setAutoStartService(false);
        m_bus.send(close);
        finish();
    }

    void opened(const QDBusPendingReply<QDBusObjectPath>& reply)
    {
        if (m_finished)
            return;
        if (reply.isError()) {
            // A timeout does not prove that the window never opened. Close
            // the predicted handle and never launch a second picker in that case.
            switch (reply.error().type()) {
            case QDBusError::ServiceUnknown:
            case QDBusError::UnknownObject:
            case QDBusError::UnknownInterface:
            case QDBusError::UnknownMethod:
            case QDBusError::NotSupported:
                finish({}, true);
                break;
            default:
                cancel();
            }
            return;
        }
        const QString actualPath = reply.value().path();
        if (actualPath == m_objectPath)
            return;
        if (!actualPath.startsWith(QStringLiteral("/org/freedesktop/portal/desktop/request/"))) {
            cancel();
            return;
        }
        disconnectSignal();
        m_objectPath = actualPath;
        connectSignal(m_objectPath);
        if (!m_connected)
            cancel();
    }

public slots:
    void onResponse(uint response, const QVariantMap& results)
    {
        QVariantList urls;
        if (response == 0) {
            const auto uris = results.value(QStringLiteral("uris")).toStringList();
            for (const auto& uri : uris) {
                const QUrl url(uri, QUrl::StrictMode);
                if (!url.isLocalFile() || !url.host().isEmpty() || !url.path().startsWith('/')) {
                    finish();
                    return;
                }
                urls.append(url);
            }
        }
        finish(urls);
    }

private:
    void finish(const QVariantList& urls = {}, bool unavailable = false)
    {
        if (m_finished)
            return;
        m_finished = true;
        disconnectSignal();
        deleteLater();
        if (unavailable)
            emit m_owner->unavailable(m_requestId);
        else if (urls.isEmpty())
            emit m_owner->rejected(m_requestId);
        else
            emit m_owner->accepted(m_requestId, urls);
    }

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
    QObject* picker, const QString& title, const QStringList& nameFilters, bool multiple, bool directory)
{
    if (!picker || !m_bus.isConnected())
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

    if (!req->connected()) {
        delete req;
        return {};
    }
    connect(picker, &QObject::destroyed, req, &PortalFileRequest::cancel);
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
        req->opened(QDBusPendingReply<QDBusObjectPath>(*w));
    });

    return token;
}

#include "PortalFileDialog.moc"
