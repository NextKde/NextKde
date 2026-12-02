#pragma once

#include <QByteArray>
#include <QString>
#include <QUrl>
#include <QVariantList>
#include <QVariantMap>

// KDE theme install and apply layer. Pure, stateless helpers that mirror the
// AppCatalog namespace: no QML, no sockets, no UI. Callers (the platform
// daemon) translate these results into IPC responses.
//
// Three package kinds are supported, all installed into the user's KDE data
// directories (no root):
//   - Plasma/LookAndFeel  : a global theme (colors, icons, cursors, window
//                           decoration, wallpaper, layout), installed by
//                           kpackagetool6 and applied by lookandfeeltool.
//   - Plasma/IconTheme    : an icon set only. kpackagetool6 does not model
//                           icon themes as a package type, so they are
//                           installed by copying the directory into
//                           ~/.local/share/icons/ and applied by rewriting the
//                           Icons section of kdeglobals.
//   - XCursorTheme        : a cursor set only. Installed by copying the
//                           directory into ~/.icons/ (XCursor's user root) and
//                           applied by rewriting the Icons/cursorTheme key of
//                           kdeglobals.
//
// Archives may come from a local file or a GitHub release asset. Only
// trusted GitHub release URLs are accepted for remote installs.
namespace KdeThemeCatalog {

// Package kinds we can install and apply.
enum class ThemeKind {
    LookAndFeel,
    IconTheme,
    CursorTheme,
};

// Result of an install or a listing entry.
struct Theme {
    ThemeKind kind = ThemeKind::LookAndFeel;
    QString id;
    QString name;
    // Absolute file URL of the package preview (contents/previews/preview.png),
    // or empty when the package carries none.
    QString preview;
    // True when the package metadata declares an install-time default.
    bool installed = false;
};

// Accepts only https GitHub release-download URLs (or a redirect target from
// the GitHub asset CDN). Mirrors AppCatalog's URL policy so remote installs
// cannot be pointed at arbitrary hosts.
bool trustedUrl(const QUrl& url);

// Message shown when trustedUrl rejects a URL. A GitHub URL that is not a
// release-asset download points at a source repository or a page, neither of
// which has install semantics this importer can honour, so name the required
// shape instead of only reporting the rejection.
QString untrustedUrlMessage(const QUrl& url);

// Installs a theme package from a local .tar.gz/.zip archive. Returns the
// installed theme, or an empty result with *error set.
Theme installFromFile(const QString& archivePath, QString* error);

// Downloads a GitHub release asset and installs it. Returns the installed
// theme, or an empty result with *error set.
Theme installFromUrl(const QUrl& assetUrl, QString* error);

// Lists every installed look-and-feel, icon and cursor theme in the user's
// KDE data directories, each with its preview path when one exists.
QVariantList installedThemes();

// Applies an installed theme. LookAndFeel themes go through lookandfeeltool
// (colors, icons, cursors, decoration, wallpaper, layout); IconTheme and
// CursorTheme themes rewrite the Icons/Theme and Icons/cursorTheme keys in
// kdeglobals. preserveBuiltinEffects keeps KOS's own window controls when a
// global theme's defaults would otherwise override the decoration (see
// applyTheme). Returns false with *error set on failure.
bool applyTheme(ThemeKind kind, const QString& id, QString* error,
                bool preserveBuiltinEffects = true);

// Re-states the currently applied global theme's window decoration according
// to preserveBuiltinEffects, without re-running the whole theme (which would
// also reset any separately chosen icon/color overrides). Called when the
// preserve-effects toggle changes so it takes effect on the active theme. A
// no-op (returns true) when no global theme is applied. Returns false with
// *error set on failure.
bool reapplyDecorationForCurrentTheme(bool preserveBuiltinEffects, QString* error);

// Removes a user-installed theme package (the Settings remove action and
// tests). System data roots are not touched; the daemon only calls this for a
// theme its listing marks removable (user-installed and not currently active).
// Returns false with
// *error set on failure.
bool removeTheme(ThemeKind kind, const QString& id, QString* error);

} // namespace KdeThemeCatalog
