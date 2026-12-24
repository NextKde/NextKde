#pragma once

#include <QString>
#include <functional>

class QJsonObject;

// fg-schedd's configuration file. Its owner can also edit it by hand, and it
// holds keys that Settings does not know.
namespace SchedulingConfig {
// Applies mutate to the saved object and replaces the file. Returns an empty
// string on success, otherwise the English source string of the error. A file
// that cannot be read as a JSON object is left alone, because writing would
// drop everything else in it.
QString update(const QString& path, const std::function<void(QJsonObject&)>& mutate);
}
