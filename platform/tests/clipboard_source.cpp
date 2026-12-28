// An application that owns the clipboard until it is closed. Each argument is
// one MIME type and a file with its content: image/png=/path/to/picture.png.
// A line on stdin empties the clipboard and copies that line in one go.
#include <KSystemClipboard>
#include <QFile>
#include <QGuiApplication>
#include <QMimeData>
#include <QSocketNotifier>
#include <QTextStream>
#include <QTimer>

#include <unistd.h>

int streamClipboard(int count);

int main(int argc, char **argv)
{
    if (argc == 2 && QByteArray(argv[1]) == "--stream")
        return streamClipboard(1);
    if (argc == 2 && QByteArray(argv[1]) == "--two-streams")
        return streamClipboard(2);
    QGuiApplication app(argc, argv);
    KSystemClipboard *clipboard = KSystemClipboard::instance();
    QTextStream input(stdin);

    auto *data = new QMimeData;
    for (const QString &argument : app.arguments().mid(1)) {
        // The type itself may hold a "=": text/plain;charset=utf-8=/path.
        QFile file(argument.section(QLatin1Char('='), -1));
        if (!file.open(QIODevice::ReadOnly))
            return 1;
        data->setData(argument.section(QLatin1Char('='), 0, -2), file.readAll());
    }
    clipboard->setMimeData(data, QClipboard::Clipboard);

    QSocketNotifier notifier(STDIN_FILENO, QSocketNotifier::Read);
    QObject::connect(&notifier, &QSocketNotifier::activated, &app, [&] {
        const QString line = input.readLine();
        if (line.isNull()) {
            // Applications often drop the selection before they disconnect.
            clipboard->clear(QClipboard::Clipboard);
            QTimer::singleShot(50, &app, &QCoreApplication::quit);
            notifier.setEnabled(false);
            return;
        }
        auto *next = new QMimeData;
        next->setText(line);
        clipboard->clear(QClipboard::Clipboard);
        clipboard->setMimeData(next, QClipboard::Clipboard);
    });
    return app.exec();
}
