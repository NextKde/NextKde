#include <QCoreApplication>
#include <QDir>
#include <QFile>

// Only this test payload is launched by the integration suite. It leaves a
// bounded observation, never a process name, command line or host snapshot.
int main(int argc, char **argv)
{
    QCoreApplication application(argc, argv);
    QFile marker(QDir::homePath() + "/launched");
    if (argc != 1 || !marker.open(QIODevice::NewOnly | QIODevice::WriteOnly)) return 2;
    return marker.write("opened\n") == 7 ? 0 : 1;
}
