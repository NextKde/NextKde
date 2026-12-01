#include "CustomThemeIpcClient.h"

#include <QCoreApplication>
#include <QDir>
#include <QJsonDocument>

namespace {
constexpr int kProtocolVersion = 1;
}

CustomThemeIpcClient::CustomThemeIpcClient(QObject* parent)
    : QObject(parent)
{
    connect(&m_socket, &QLocalSocket::connected, this, [this] { flushOutbox(); });
    connect(&m_socket, &QLocalSocket::readyRead, this, [this] { readAvailable(); });
    connect(&m_socket, &QLocalSocket::disconnected, this,
            [this] { failPending(QStringLiteral("platform daemon disconnected")); });
    connect(&m_socket, &QLocalSocket::errorOccurred, this,
            [this](QLocalSocket::LocalSocketError) { failPending(m_socket.errorString()); });
}

void CustomThemeIpcClient::request(const QString& operation, const QJsonObject& payload,
                                   Completion completion)
{
    const int id = ++m_nextId;
    const QByteArray line = QJsonDocument(QJsonObject{
        {QStringLiteral("version"), kProtocolVersion},
        {QStringLiteral("requestId"), QString::number(id)},
        {QStringLiteral("operation"), operation},
        {QStringLiteral("payload"), payload},
    }).toJson(QJsonDocument::Compact) + '\n';

    m_pending.insert(id, std::move(completion));
    if (m_socket.state() == QLocalSocket::ConnectedState) {
        m_socket.write(line);
        m_socket.flush();
        return;
    }
    m_outbox.push({ id, line });
    if (m_socket.state() == QLocalSocket::UnconnectedState)
        connectSocket();
}

void CustomThemeIpcClient::connectSocket()
{
    m_socket.connectToServer(socketPath());
    // The write is queued in m_outbox and flushed on the connected signal; if
    // the connection fails, failPending() reports the transport error.
}

void CustomThemeIpcClient::flushOutbox()
{
    while (!m_outbox.empty()) {
        m_socket.write(m_outbox.front().line);
        m_socket.flush();
        m_outbox.pop();
    }
}

void CustomThemeIpcClient::readAvailable()
{
    m_buffer.append(m_socket.readAll());
    qsizetype newline;
    while ((newline = m_buffer.indexOf('\n')) >= 0) {
        const QByteArray line = m_buffer.left(newline).trimmed();
        m_buffer.remove(0, newline + 1);
        if (line.isEmpty())
            continue;
        const QJsonObject reply = QJsonDocument::fromJson(line).object();
        const int id = reply.value(QStringLiteral("requestId")).toString().toInt();
        const auto it = m_pending.find(id);
        if (it == m_pending.end())
            continue;
        Completion completion = it.value();
        m_pending.erase(it);
        Result result;
        result.ok = reply.value(QStringLiteral("ok")).toBool();
        result.result = reply.value(QStringLiteral("result")).toObject();
        const QJsonObject error = reply.value(QStringLiteral("error")).toObject();
        result.errorCode = error.value(QStringLiteral("code")).toString();
        result.errorMessage = error.value(QStringLiteral("message")).toString();
        completion(result);
    }
}

void CustomThemeIpcClient::failPending(const QString& message)
{
    if (m_pending.isEmpty() && m_outbox.empty())
        return;
    // A transport failure (or a disconnect) fails every in-flight and queued
    // request so the Settings UI can surface it and offer a retry. The socket
    // is left in a state where the next request() reconnects.
    const auto pending = std::move(m_pending);
    m_pending.clear();
    m_outbox = {};
    Result result;
    result.errorCode = QStringLiteral("platform-unavailable");
    result.errorMessage = message.isEmpty() ? QStringLiteral("platform daemon unavailable") : message;
    for (auto it = pending.cbegin(); it != pending.cend(); ++it)
        it.value()(result);
}

QString CustomThemeIpcClient::socketPath()
{
    const QString overridePath = qEnvironmentVariable("KOS_PLATFORM_SOCKET");
    if (!overridePath.isEmpty())
        return overridePath;
    const QString runtime = qEnvironmentVariable("XDG_RUNTIME_DIR");
    if (!runtime.isEmpty())
        return runtime + QStringLiteral("/kos-platform.sock");
    return QDir::tempPath() + QStringLiteral("/kos-platform-")
        + QString::number(QCoreApplication::applicationPid()) + QStringLiteral(".sock");
}
