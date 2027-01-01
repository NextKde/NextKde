#pragma once

#include <QFileInfo>
#include <QHash>
#include <QMutex>
#include <QObject>
#include <QSet>
#include <QStringList>
#include <QThread>
#include <QThreadPool>
#include <functional>

// Local resources only: no Shell IPC, QML context or feature snapshot state.
// Thumbnail work is bounded to two workers; folder imports run on one
// dedicated worker. importGalleryImage stays synchronous for single-file
// callers and for the worker itself.
class WallpaperLibrary final : public QObject {
    Q_OBJECT
public:
    explicit WallpaperLibrary(QObject* parent = nullptr);
    ~WallpaperLibrary() override;
    static QString thumbnailCacheDirectory();
    QStringList wallpaperCatalog() const;
    QString wallpaperThumbnail(
        const QString& urlOrPath, int width, int height, int radius, bool generate = true);
    // Runs a generator for a missing cache file on the thumbnail workers, behind
    // the thumbnails, and reports it through thumbnailReady. A file that is
    // already being generated, or that failed before, is not started again.
    void generateInBackground(const QString& path, std::function<bool()> generator);
    QStringList galleryImages() const;
    QString importGalleryImage(const QString& urlOrPath);
    // Returns -1 when the folder is unreadable (reported synchronously via
    // errorOccurred), -2 while another import is running, or 0 when accepted. The copy
    // work itself runs in the background; galleryImportFinished reports the
    // final count and galleryImportProgress ticks per accepted image.
    int importGalleryFolder(const QString& urlOrPath);
    bool deleteGalleryImage(const QString& urlOrPath);
    void migrateGalleryFromLibrary(const QString& libraryJson);
signals:
    void errorOccurred(const QString& message);
    void thumbnailReady();
    void galleryImportProgress(int imported);
    void galleryImportFinished(int imported);

private:
    struct GalleryFingerprint {
        qint64 size = 0;
        qint64 mtime = 0;
        QByteArray md5;
    };
    static bool isGalleryImage(const QFileInfo& info);
    QByteArray galleryFileMd5(const QString& path);
    static QByteArray transcodeJpegBaseline(const QString& path);
    QHash<QString, GalleryFingerprint> m_galleryFingerprints;
    QMutex m_galleryMutex;
    QMutex m_thumbnailMutex;
    QSet<QString> m_thumbnailInFlight;
    QSet<QString> m_thumbnailFailed;
    QSet<QString> m_generating;
    QSet<QString> m_generateFailed;
    QThreadPool m_thumbnailPool;
    bool m_galleryMigrated = false;
    // Only one folder import runs at a time; additional requests return -2.
    QThread* m_galleryImportThread = nullptr;
};
