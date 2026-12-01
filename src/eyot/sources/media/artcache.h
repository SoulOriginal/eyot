// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QByteArray>
#include <QHash>
#include <QObject>
#include <QPointer>
#include <QString>
#include <QUrl>
#include <QtQml/qqmlregistration.h>

class QNetworkAccessManager;
class QNetworkReply;

namespace Eyot {

// Remote cover art for the media source, used only when
// the user turned on sources.media.fetchRemoteArt (default off).
//
//   ArtCache {
//       enabled: settings.sources.media.fetchRemoteArt
//       onReady: (url, path) => ...       // a local copy to show
//       onFailed: (url, reason) => ...
//   }
//   artCache.request("https://…/cover.jpg")
//
// Rules: http(s) only, no user info, default ports, no loopback, private,
// link-local or single-label hosts (checked again on every redirect, at most
// three); no cookies and no credentials; at most 4 MiB per file, PNG or JPEG
// by content; 15 s transfer timeout. Files go to ~/.cache/eyot/covers (0700 /
// 0600) under a hash of the URL; the directory is kept at 32 MiB, least
// recently used first. Disk work runs on worker threads. Only the newest
// request is fetched: a request for another URL cancels the one in flight.
class ArtCache : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged)
    Q_PROPERTY(QString directory READ directory WRITE setDirectory NOTIFY directoryChanged)
    Q_PROPERTY(qint64 maxCacheBytes READ maxCacheBytes WRITE setMaxCacheBytes NOTIFY maxCacheBytesChanged)

public:
    static constexpr qint64 kMaxFileBytes = 4 * 1024 * 1024;
    static constexpr qint64 kDefaultCacheBytes = 32 * 1024 * 1024;
    static constexpr int kMaxRedirects = 3;
    static constexpr int kTimeoutMs = 15000;

    explicit ArtCache(QObject *parent = nullptr);
    ~ArtCache() override;

    bool enabled() const { return m_enabled; }
    void setEnabled(bool enabled);
    QString directory() const { return m_directory; }
    void setDirectory(const QString &directory);
    qint64 maxCacheBytes() const { return m_maxCacheBytes; }
    void setMaxCacheBytes(qint64 bytes);

    // Starts fetching `url` (or finds it in the cache); the answer comes as
    // ready() or failed(). Does nothing while disabled except failing.
    Q_INVOKABLE void request(const QString &url);
    // Cancels the request in flight, if any.
    Q_INVOKABLE void cancel();

    // The URL rules above; `reason` says why a URL is refused.
    static bool urlAllowed(const QUrl &url, QString *reason = nullptr);
    // File name of a URL in the cache directory.
    static QString cacheName(const QString &url);
    // PNG or JPEG by the first bytes.
    static bool isImageData(const QByteArray &head);
    // Keeps the directory at `maxBytes`: removes the least recently used
    // cache files (by modification time). Returns the bytes left.
    static qint64 trim(const QString &directory, qint64 maxBytes);

    // Tests serve images from a local server; never set in the host.
    static void setAllowLoopbackForTests(bool allow);

Q_SIGNALS:
    void enabledChanged();
    void directoryChanged();
    void maxCacheBytesChanged();
    void ready(const QString &url, const QString &path);
    void failed(const QString &url, const QString &reason);

private:
    void lookUp(const QString &url);
    void fetch(const QString &url);
    void store(const QString &url, const QByteArray &data);
    void finish(const QString &url, const QString &path, const QString &reason);
    QNetworkAccessManager *network();

    bool m_enabled = false;
    QString m_directory;
    qint64 m_maxCacheBytes = kDefaultCacheBytes;
    QNetworkAccessManager *m_network = nullptr;
    QPointer<QNetworkReply> m_reply;
    QString m_current;          // the URL being looked up, fetched or stored
    quint64 m_generation = 0;
};

} // namespace Eyot
