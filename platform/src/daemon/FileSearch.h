#pragma once

#include <QJsonObject>
#include <QObject>
#include <QStringList>
#include <QThread>
#include <functional>

namespace KosPlatform {

// The index and its inotify descriptor never leave the worker event loop.
// All replies and change notifications are delivered on the caller's thread.
class FileSearch final : public QObject {
    Q_OBJECT
public:
    static QStringList standardRoots();
    explicit FileSearch(QStringList roots = standardRoots(), QObject *parent = nullptr);
    ~FileSearch() override;

    using Reply = std::function<void(const QJsonObject &)>;
    void setRoots(QStringList roots);
    bool status(Reply reply);
    bool query(const QString &text, int limit, Reply reply);

signals:
    void changed();

private:
    bool enqueue(std::function<QJsonObject()> operation, Reply reply);
    class Index;
    QThread m_thread;
    Index *m_index;
    int m_pending = 0;
};

} // namespace KosPlatform
