// SPDX-License-Identifier: GPL-3.0-or-later
#include "tokenstore.h"

#include "keyschema.h"

#include <QByteArray>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QRandomGenerator>

#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

namespace eyotctl {

namespace {

// ttl cap (8 h) plus a margin.
constexpr qint64 kMaxTokenAgeSecs = 8 * 3600 + 5 * 60;

bool makePrivateDir(const QString &path, QString *error)
{
    const QByteArray native = QFile::encodeName(path);
    if (::mkdir(native.constData(), 0700) != 0 && errno != EEXIST) {
        *error = QStringLiteral("cannot create %1: %2").arg(path, QString::fromLocal8Bit(std::strerror(errno)));
        return false;
    }
    struct stat st;
    if (::lstat(native.constData(), &st) != 0) {
        *error = QStringLiteral("cannot read %1: %2").arg(path, QString::fromLocal8Bit(std::strerror(errno)));
        return false;
    }
    if (!S_ISDIR(st.st_mode) || st.st_uid != ::getuid()) {
        *error = QStringLiteral("%1 is not a directory owned by you; refusing to store tokens there").arg(path);
        return false;
    }
    if ((st.st_mode & 0777) != 0700 && ::chmod(native.constData(), 0700) != 0) {
        *error = QStringLiteral("cannot make %1 private: %2").arg(path, QString::fromLocal8Bit(std::strerror(errno)));
        return false;
    }
    return true;
}

bool isPlausibleToken(const QByteArray &token)
{
    if (token.size() < 16 || token.size() > 128)
        return false;
    for (const char c : token) {
        if (c < 0x21 || c > 0x7e)
            return false;
    }
    return true;
}

} // namespace

TokenStore::TokenStore()
{
    QString base = qEnvironmentVariable("XDG_STATE_HOME");
    if (base.isEmpty() || !QDir::isAbsolutePath(base))
        base = QDir::homePath() + QStringLiteral("/.local/state");
    m_dir = QDir::cleanPath(base + QStringLiteral("/eyot/ctl"));
}

QString TokenStore::generate()
{
    quint32 words[8];
    QRandomGenerator::system()->fillRange(words);
    const QByteArray bytes(reinterpret_cast<const char *>(words), sizeof(words));
    return QString::fromLatin1(bytes.toBase64(QByteArray::Base64UrlEncoding | QByteArray::OmitTrailingEquals));
}

QString TokenStore::pathFor(const QString &id) const
{
    // Ids may start with '.', which would make "." or ".." special or hidden.
    // '_' is not part of the id syntax, so the prefix cannot collide.
    const QString name = id.startsWith(QLatin1Char('.')) ? QLatin1Char('_') + id : id;
    return m_dir + QLatin1Char('/') + name;
}

bool TokenStore::ensureDirectory(QString *error) const
{
    const QString eyotDir = QFileInfo(m_dir).path();
    if (!QDir().mkpath(QFileInfo(eyotDir).path())) {
        *error = QStringLiteral("cannot create %1").arg(QFileInfo(eyotDir).path());
        return false;
    }
    return makePrivateDir(eyotDir, error) && makePrivateDir(m_dir, error);
}

QString TokenStore::load(const QString &id) const
{
    if (!isValidId(id))
        return QString();
    QFile file(pathFor(id));
    if (!file.open(QIODevice::ReadOnly))
        return QString();
    const QByteArray token = file.read(256).trimmed();
    if (!isPlausibleToken(token))
        return QString();
    return QString::fromLatin1(token);
}

bool TokenStore::save(const QString &id, const QString &token, QString *error) const
{
    if (!isValidId(id)) {
        *error = QStringLiteral("invalid id");
        return false;
    }
    if (!ensureDirectory(error))
        return false;
    const QString target = pathFor(id);
    const QString temp = m_dir + QStringLiteral("/.tmp-%1-%2").arg(::getpid()).arg(QFileInfo(target).fileName());
    const QByteArray nativeTemp = QFile::encodeName(temp);
    const int fd = ::open(nativeTemp.constData(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) {
        *error = QStringLiteral("cannot write %1: %2").arg(temp, QString::fromLocal8Bit(std::strerror(errno)));
        return false;
    }
    const QByteArray data = token.toLatin1() + '\n';
    const ssize_t written = ::write(fd, data.constData(), size_t(data.size()));
    const bool ok = written == data.size() && ::close(fd) == 0;
    if (!ok || ::rename(nativeTemp.constData(), QFile::encodeName(target).constData()) != 0) {
        *error = QStringLiteral("cannot store the token in %1: %2").arg(target, QString::fromLocal8Bit(std::strerror(errno)));
        ::unlink(nativeTemp.constData());
        return false;
    }
    return true;
}

void TokenStore::remove(const QString &id) const
{
    if (isValidId(id))
        QFile::remove(pathFor(id));
}

QStringList TokenStore::ids() const
{
    QStringList result;
    const QDir dir(m_dir);
    const QStringList names = dir.entryList(QDir::Files | QDir::NoDotAndDotDot, QDir::Name);
    for (QString name : names) {
        if (name.startsWith(QLatin1Char('.')))
            continue; // temporary files
        if (name.startsWith(QLatin1Char('_')))
            name.remove(0, 1);
        if (isValidId(name))
            result << name;
    }
    return result;
}

void TokenStore::collectGarbage() const
{
    const QDir dir(m_dir);
    if (!dir.exists())
        return;
    const qint64 limit = QDateTime::currentSecsSinceEpoch() - kMaxTokenAgeSecs;
    const QFileInfoList entries = dir.entryInfoList(QDir::Files | QDir::Hidden | QDir::NoDotAndDotDot);
    for (const QFileInfo &info : entries) {
        if (info.lastModified().toSecsSinceEpoch() < limit)
            QFile::remove(info.absoluteFilePath());
    }
}

} // namespace eyotctl
