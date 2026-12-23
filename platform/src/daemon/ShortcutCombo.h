#pragma once

#include <QKeySequence>
#include <QString>
#include <QStringList>

namespace KosPlatform {

// Qt/KGlobalAccel PortableText calls the PC Windows key "Meta". Accept the
// keyboard-facing Win/Super names at the boundary, then compare/register the
// resulting key sequence, never the spelling typed by the user.
inline QString normalizedPortableShortcutCombo(QString value)
{
    value = value.trimmed();
    // Legacy KGlobalAccel display variants carry a repeated default after a
    // comma. Keep the existing primary-binding behavior.
    const qsizetype comma = value.indexOf(QChar(','));
    if (comma >= 0)
        value.truncate(comma);
    QStringList parts = value.trimmed().split(QChar('+'));
    for (qsizetype index = 0; index + 1 < parts.size(); ++index) {
        const QString modifier = parts[index].trimmed();
        parts[index] = modifier.compare(QLatin1String("Win"), Qt::CaseInsensitive) == 0
                || modifier.compare(QLatin1String("Super"), Qt::CaseInsensitive) == 0
            ? QStringLiteral("Meta") : modifier;
    }
    const QKeySequence sequence = QKeySequence::fromString(parts.join(QChar('+')),
        QKeySequence::PortableText);
    // QKeySequence("Win+B") is *not empty*: without alias normalization its
    // key is Key_unknown. Lone modifier keys are not usable global bindings.
    if (sequence.isEmpty() || sequence.count() != 1)
        return {};
    const Qt::Key key = sequence[0].key();
    if (key == Qt::Key_unknown || key == Qt::Key_Shift || key == Qt::Key_Control
            || key == Qt::Key_Alt || key == Qt::Key_Meta || key == Qt::Key_Super_L
            || key == Qt::Key_Super_R)
        return {};
    return sequence.toString(QKeySequence::PortableText);
}

} // namespace KosPlatform
