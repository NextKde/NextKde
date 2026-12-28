#include <QCoreApplication>
#include <QDebug>
#include "../../platform/src/windowanimation/NativeGenie.h"

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    QString style = app.arguments().value(1), error;
    if (style != "scale" && style != "genie" && style != "none")
        return 2;
    if (!KOS::WindowAnimation::apply(style, error)) {
        qWarning() << error;
        return 1;
    }
}
