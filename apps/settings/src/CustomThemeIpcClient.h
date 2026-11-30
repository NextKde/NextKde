#pragma once

#include <QByteArray>
#include <QHash>
#include <QJsonObject>
#include <QLocalSocket>
#include <QObject>

#include <functional>
#include <queue>

// Thin JSONL client for the platform daemon's theme.custom-* operations.
//
// The Settings app is a standalone process that reaches the Shell through
// ShellIpcClient. Those IpcHandler endpoints are synchronous (a method
// returns a string reply) and therefore cannot carry an asynchronous platform
// reply back. Theme operations download, run kpackagetool6 and apply a theme
// on the daemon's worker pool, so the Settings bridge talks to the platform
// socket directly for these operations instead of routing through the Shell.
// The daemon stays the single privileged entry point; this client only asks it.
class CustomThemeIpcClient final : public QObject {
    Q_OBJECT
public:
    struct Result {
        bool ok = false;
        QJsonObject result;
        QString errorCode;
        QString errorMessage;
    };
    using Completion = std::function<void(const Result&)>;

    explicit CustomThemeIpcClient(QObject* parent = nullptr);

    // Sends `operation` with `payload` and invokes `completion` once with the
    // daemon reply (or a transport error). Requests are queued until the
    // socket connects and are failed if it drops before the reply arrives.
    void request(const QString& operation, const QJsonObject& payload, Completion completion);

private:
    struct QueuedRequest {
        int id = 0;
        QByteArray line;
    };

    void connectSocket();
    void flushOutbox();
    void readAvailable();
    void failPending(const QString& message);
    static QString socketPath();

    QByteArray m_buffer;
    int m_nextId = 0;
    std::queue<QueuedRequest> m_outbox;
    QHash<int, Completion> m_pending;
    // Declared last so it is destroyed first: the socket's disconnected signal
    // funnels into failPending, which touches m_outbox/m_pending, so those
    // members must outlive the socket during teardown.
    QLocalSocket m_socket;
};
