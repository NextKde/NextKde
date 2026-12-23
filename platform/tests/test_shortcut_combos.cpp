#include "../src/daemon/ShortcutCombo.h"

#include <cstdio>

int main()
{
    using KosPlatform::normalizedPortableShortcutCombo;
    const auto expect = [](const char *input, const char *expected) {
        const QString actual = normalizedPortableShortcutCombo(QString::fromLatin1(input));
        if (actual != QString::fromLatin1(expected)) {
            std::fprintf(stderr, "%s: expected %s, got %s\n", input, expected,
                qPrintable(actual));
            return false;
        }
        return true;
    };
    bool valid = true;
    valid &= expect("Meta+B", "Meta+B");
    valid &= expect("Win+B", "Meta+B");
    valid &= expect("Super+B", "Meta+B");
    valid &= expect("ctrl+win+b", "Meta+Ctrl+B");
    valid &= expect("Super+Shift+Space", "Meta+Shift+Space");
    valid &= expect("Meta+B,Meta+B", "Meta+B");
    valid &= expect("Win++", "Meta++");
    valid &= expect("Ctrl++", "Ctrl++");
    valid &= expect("Bogus+B", "");
    valid &= expect("Win+", "");
    valid &= expect("Meta", "");
    valid &= expect("Win", "");
    if (valid)
        std::puts("Platform Win/Meta PortableText aliases: passed");
    return valid ? 0 : 1;
}
