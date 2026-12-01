// SPDX-License-Identifier: GPL-3.0-or-later
#include "pathcheck.h"

#include <QByteArray>
#include <QFile>
#include <QFileInfo>

#include <cerrno>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

namespace Eyot {

namespace {

bool underDir(const QString &path, QLatin1StringView dir)
{
    return path == dir || (path.startsWith(dir) && path.size() > dir.size() && path.at(dir.size()) == QLatin1Char('/'));
}

bool looksLikeSvg(const QByteArray &head)
{
    qsizetype i = 0;
    if (head.startsWith("\xEF\xBB\xBF"))
        i = 3;
    while (i < head.size() && (head[i] == ' ' || head[i] == '\t' || head[i] == '\r' || head[i] == '\n'))
        ++i;
    if (i >= head.size() || head[i] != '<')
        return false;
    return head.indexOf("<svg", i) >= 0;
}

QString sniff(const QByteArray &head, const QString &path)
{
    if (head.startsWith("\x89PNG\r\n\x1a\n"))
        return QStringLiteral("png");
    if (head.startsWith("\xFF\xD8\xFF"))
        return QStringLiteral("jpeg");
    if (head.startsWith("\x1F\x8B") && path.endsWith(QLatin1String(".svgz"), Qt::CaseInsensitive))
        return QStringLiteral("svgz");
    if (looksLikeSvg(head))
        return QStringLiteral("svg");
    return {};
}

PathCheck refuse(const char *reason)
{
    PathCheck r;
    r.reason = QString::fromLatin1(reason);
    return r;
}

} // namespace

PathCheck checkImageFile(const QString &path, qint64 maxBytes)
{
    if (path.isEmpty() || !path.startsWith(QLatin1Char('/')))
        return refuse("not an absolute path");

    const QString canonical = QFileInfo(path).canonicalFilePath();
    if (canonical.isEmpty())
        return refuse("no such file");
    for (const QLatin1StringView dir : {QLatin1StringView("/proc"), QLatin1StringView("/sys"), QLatin1StringView("/dev")}) {
        if (underDir(canonical, dir))
            return refuse("file in a forbidden directory");
    }

    const QByteArray native = QFile::encodeName(canonical);
    const int fd = ::open(native.constData(), O_RDONLY | O_CLOEXEC | O_NOCTTY | O_NONBLOCK | O_NOFOLLOW);
    if (fd < 0)
        return refuse("file cannot be opened");

    PathCheck result;
    struct stat st {};
    if (::fstat(fd, &st) != 0) {
        result = refuse("file cannot be read");
    } else if (!S_ISREG(st.st_mode)) {
        result = refuse("not a regular file");
    } else if (st.st_size > maxBytes) {
        result = refuse("file too large");
    } else {
        QByteArray head(4096, '\0');
        ssize_t n;
        do {
            n = ::read(fd, head.data(), size_t(head.size()));
        } while (n < 0 && errno == EINTR);
        if (n <= 0) {
            result = refuse("file cannot be read");
        } else {
            head.truncate(n);
            if (sniff(head, canonical).isEmpty()) {
                result = refuse("not a PNG, JPEG or SVG file");
            } else {
                result.ok = true;
                result.canonical = canonical;
            }
        }
    }
    ::close(fd);
    return result;
}

} // namespace Eyot
