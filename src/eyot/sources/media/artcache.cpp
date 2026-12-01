// SPDX-License-Identifier: GPL-3.0-or-later
#include "artcache.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QHostAddress>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QStandardPaths>
#include <QtConcurrent/QtConcurrentRun>

#include <atomic>
#include <cerrno>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

namespace Eyot {

namespace {

std::atomic<bool> s_allowLoopback{false};

const char *const kReasonProperty = "eyotReason";

QString defaultDirectory()
{
    const QString base = QStandardPaths::writableLocation(QStandardPaths::GenericCacheLocation);
    return base.isEmpty() ? QString() : base + QStringLiteral("/eyot/covers");
}

bool hostRefused(const QString &host)
{
    static const QStringList suffixes = {QStringLiteral(".localhost"), QStringLiteral(".local"),
                                         QStringLiteral(".internal"), QStringLiteral(".lan"),
                                         QStringLiteral(".home.arpa")};
    if (host == QLatin1String("localhost"))
        return true;
    for (const QString &s : suffixes) {
        if (host.endsWith(s))
            return true;
    }
    return false;
}

// Runs on a worker thread: the cached copy of `name`, touched as recently
// used, or "".
QString findCached(const QString &dir, const QString &name)
{
    if (dir.isEmpty())
        return QString();
    const QString path = dir + QLatin1Char('/') + name;
    const QFileInfo info(path);
    if (!info.isFile() || info.isSymLink() || info.size() <= 0 || info.size() > ArtCache::kMaxFileBytes)
        return QString();
    // Least recently used order follows the modification time.
    ::utimensat(AT_FDCWD, QFile::encodeName(path).constData(), nullptr, AT_SYMLINK_NOFOLLOW);
    return path;
}

// Runs on a worker thread: writes the file (0600, never through a link) and
// trims the directory. Returns the path or "".
QString writeCached(const QString &dir, const QString &name, const QByteArray &data, qint64 maxBytes)
{
    if (dir.isEmpty() || !QDir().mkpath(dir) || ::chmod(QFile::encodeName(dir).constData(), 0700) != 0)
        return QString();
    const QString path = dir + QLatin1Char('/') + name;
    const QString temp = path + QStringLiteral(".part-") + QString::number(::getpid());
    const QByteArray tempName = QFile::encodeName(temp);
    ::unlink(tempName.constData());
    const int fd = ::open(tempName.constData(), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0)
        return QString();
    qsizetype done = 0;
    bool ok = true;
    while (done < data.size()) {
        const ssize_t n = ::write(fd, data.constData() + done, size_t(data.size() - done));
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0) {
            ok = false;
            break;
        }
        done += n;
    }
    ok = ::close(fd) == 0 && ok;
    if (!ok || ::rename(tempName.constData(), QFile::encodeName(path).constData()) != 0) {
        ::unlink(tempName.constData());
        return QString();
    }
    ArtCache::trim(dir, maxBytes);
    return path;
}

} // namespace

ArtCache::ArtCache(QObject *parent)
    : QObject(parent)
    , m_directory(defaultDirectory())
{
}

ArtCache::~ArtCache()
{
    ++m_generation;
    if (m_reply)
        m_reply->abort();
}

void ArtCache::setEnabled(bool enabled)
{
    if (m_enabled == enabled)
        return;
    m_enabled = enabled;
    if (!enabled) {
        cancel();
        // Nothing of the network stays around while remote art is off.
        if (m_network) {
            m_network->deleteLater();
            m_network = nullptr;
        }
    }
    Q_EMIT enabledChanged();
}

void ArtCache::setDirectory(const QString &directory)
{
    if (m_directory == directory)
        return;
    m_directory = directory;
    Q_EMIT directoryChanged();
}

void ArtCache::setMaxCacheBytes(qint64 bytes)
{
    bytes = std::max<qint64>(kMaxFileBytes, bytes);
    if (m_maxCacheBytes == bytes)
        return;
    m_maxCacheBytes = bytes;
    Q_EMIT maxCacheBytesChanged();
}

void ArtCache::setAllowLoopbackForTests(bool allow)
{
    s_allowLoopback = allow;
}

bool ArtCache::urlAllowed(const QUrl &url, QString *reason)
{
    auto refuse = [reason](const char *why) {
        if (reason)
            *reason = QString::fromLatin1(why);
        return false;
    };
    if (!url.isValid() || url.toEncoded().size() > 2048)
        return refuse("invalid URL");
    const QString scheme = url.scheme().toLower();
    if (scheme != QLatin1String("http") && scheme != QLatin1String("https"))
        return refuse("not an http(s) URL");
    if (!url.userInfo().isEmpty())
        return refuse("credentials in the URL");
    const int port = url.port();
    const bool loopbackTest = s_allowLoopback.load();
    if (port != -1 && !loopbackTest && !((scheme == QLatin1String("http") && port == 80)
                                         || (scheme == QLatin1String("https") && port == 443)))
        return refuse("non-default port");
    const QString host = url.host().toLower();
    if (host.isEmpty())
        return refuse("no host");
    QHostAddress address;
    if (address.setAddress(host)) {
        if (address.isLoopback() && loopbackTest)
            return true;
        if (address.isLoopback() || !address.isGlobal() || address.isPrivateUse() || address.isLinkLocal()
            || address.isMulticast() || address.isBroadcast() || address.isUniqueLocalUnicast())
            return refuse("local or private address");
        return true;
    }
    if (hostRefused(host) || !host.contains(QLatin1Char('.')))
        return refuse("local host name");
    return true;
}

QString ArtCache::cacheName(const QString &url)
{
    return QString::fromLatin1(QCryptographicHash::hash(url.toUtf8(), QCryptographicHash::Sha256).toHex())
        + QStringLiteral(".img");
}

bool ArtCache::isImageData(const QByteArray &head)
{
    static const QByteArray png("\x89PNG\r\n\x1a\n", 8);
    static const QByteArray jpeg("\xff\xd8\xff", 3);
    return head.startsWith(png) || head.startsWith(jpeg);
}

qint64 ArtCache::trim(const QString &directory, qint64 maxBytes)
{
    QDir dir(directory);
    // Newest first; temporary files of interrupted writes go as well.
    const QFileInfoList files = dir.entryInfoList({QStringLiteral("*.img"), QStringLiteral("*.img.part-*")},
                                                  QDir::Files | QDir::Hidden | QDir::NoSymLinks, QDir::Time);
    qint64 total = 0;
    for (const QFileInfo &f : files) {
        const bool partial = f.fileName().contains(QLatin1String(".part-"));
        if (partial && f.lastModified().secsTo(QDateTime::currentDateTime()) > 60) {
            QFile::remove(f.absoluteFilePath());
            continue;
        }
        if (!partial && total + f.size() > maxBytes) {
            QFile::remove(f.absoluteFilePath());
            continue;
        }
        total += f.size();
    }
    return total;
}

QNetworkAccessManager *ArtCache::network()
{
    if (!m_network) {
        m_network = new QNetworkAccessManager(this);
        m_network->setRedirectPolicy(QNetworkRequest::UserVerifiedRedirectPolicy);
        m_network->setTransferTimeout(kTimeoutMs);
    }
    return m_network;
}

void ArtCache::request(const QString &url)
{
    if (url == m_current)
        return;                 // already on its way
    cancel();
    QString reason;
    if (!m_enabled) {
        Q_EMIT failed(url, QStringLiteral("remote art is turned off"));
        return;
    }
    if (!urlAllowed(QUrl(url, QUrl::StrictMode), &reason)) {
        Q_EMIT failed(url, reason);
        return;
    }
    m_current = url;
    lookUp(url);
}

void ArtCache::cancel()
{
    ++m_generation;
    m_current.clear();
    if (m_reply) {
        QNetworkReply *reply = m_reply;
        m_reply = nullptr;
        reply->disconnect(this);
        reply->abort();
        reply->deleteLater();
    }
}

void ArtCache::lookUp(const QString &url)
{
    const quint64 generation = m_generation;
    auto *watcher = new QFutureWatcher<QString>(this);
    connect(watcher, &QFutureWatcher<QString>::finished, this, [this, watcher, generation, url] {
        watcher->deleteLater();
        if (generation != m_generation)
            return;
        const QString path = watcher->result();
        if (!path.isEmpty())
            finish(url, path, QString());
        else
            fetch(url);
    });
    watcher->setFuture(QtConcurrent::run(findCached, m_directory, cacheName(url)));
}

void ArtCache::fetch(const QString &url)
{
    QNetworkRequest req{QUrl(url, QUrl::StrictMode)};
    req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::UserVerifiedRedirectPolicy);
    req.setMaximumRedirectsAllowed(kMaxRedirects);
    req.setAttribute(QNetworkRequest::CookieLoadControlAttribute, QNetworkRequest::Manual);
    req.setAttribute(QNetworkRequest::CookieSaveControlAttribute, QNetworkRequest::Manual);
    req.setAttribute(QNetworkRequest::AuthenticationReuseAttribute, QNetworkRequest::Manual);
    req.setAttribute(QNetworkRequest::CacheLoadControlAttribute, QNetworkRequest::AlwaysNetwork);
    req.setAttribute(QNetworkRequest::CacheSaveControlAttribute, false);
    req.setTransferTimeout(kTimeoutMs);
    req.setHeader(QNetworkRequest::UserAgentHeader, QByteArrayLiteral("eyot"));
    req.setRawHeader(QByteArrayLiteral("Accept"), QByteArrayLiteral("image/png, image/jpeg"));

    const bool secure = req.url().scheme().compare(QLatin1String("https"), Qt::CaseInsensitive) == 0;
    QNetworkReply *reply = network()->get(req);
    m_reply = reply;
    const quint64 generation = m_generation;
    auto refuse = [reply](const QString &why) {
        reply->setProperty(kReasonProperty, why);
        reply->abort();
    };
    connect(reply, &QNetworkReply::redirected, this, [reply, refuse, secure](const QUrl &target) {
        QString why;
        if (secure && target.scheme().compare(QLatin1String("https"), Qt::CaseInsensitive) != 0)
            refuse(QStringLiteral("redirect from https to http"));
        else if (!urlAllowed(target, &why))
            refuse(QStringLiteral("redirect refused: ") + why);
        else
            Q_EMIT reply->redirectAllowed();
    });
    connect(reply, &QNetworkReply::metaDataChanged, this, [reply, refuse] {
        const QVariant length = reply->header(QNetworkRequest::ContentLengthHeader);
        if (length.isValid() && length.toLongLong() > kMaxFileBytes)
            refuse(QStringLiteral("larger than 4 MiB"));
    });
    connect(reply, &QNetworkReply::downloadProgress, this, [refuse](qint64 received, qint64) {
        if (received > kMaxFileBytes)
            refuse(QStringLiteral("larger than 4 MiB"));
    });
    connect(reply, &QNetworkReply::finished, this, [this, reply, generation, url] {
        reply->deleteLater();
        if (generation != m_generation)
            return;
        m_reply = nullptr;
        const QString refused = reply->property(kReasonProperty).toString();
        if (!refused.isEmpty()) {
            finish(url, QString(), refused);
            return;
        }
        if (reply->error() != QNetworkReply::NoError) {
            finish(url, QString(), QStringLiteral("download failed: ") + reply->errorString());
            return;
        }
        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        if (status != 200) {
            finish(url, QString(), QStringLiteral("HTTP status %1").arg(status));
            return;
        }
        const QByteArray data = reply->readAll();
        if (data.isEmpty() || data.size() > kMaxFileBytes) {
            finish(url, QString(), QStringLiteral("empty or larger than 4 MiB"));
            return;
        }
        if (!isImageData(data.left(8))) {
            finish(url, QString(), QStringLiteral("not a PNG or JPEG image"));
            return;
        }
        store(url, data);
    });
}

void ArtCache::store(const QString &url, const QByteArray &data)
{
    const quint64 generation = m_generation;
    auto *watcher = new QFutureWatcher<QString>(this);
    connect(watcher, &QFutureWatcher<QString>::finished, this, [this, watcher, generation, url] {
        watcher->deleteLater();
        if (generation != m_generation)
            return;
        const QString path = watcher->result();
        finish(url, path, path.isEmpty() ? QStringLiteral("cannot write the cache") : QString());
    });
    watcher->setFuture(QtConcurrent::run(writeCached, m_directory, cacheName(url), data, m_maxCacheBytes));
}

void ArtCache::finish(const QString &url, const QString &path, const QString &reason)
{
    if (url != m_current)
        return;
    m_current.clear();
    if (!path.isEmpty())
        Q_EMIT ready(url, path);
    else
        Q_EMIT failed(url, reason);
}

} // namespace Eyot
