// SPDX-License-Identifier: GPL-3.0-or-later
#include "localfiles.h"

#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDesktopServices>
#include <QDir>
#include <QFileInfo>
#include <QMimeDatabase>
#include <QRegularExpression>
#include <QUrl>

namespace Eyot {

namespace {

constexpr int kMaxPath = 4096;

QString localPathOf(const QString &urlOrPath)
{
    const QString s = urlOrPath.trimmed();
    if (s.isEmpty() || s.size() > kMaxPath)
        return QString();
    if (s.startsWith(QLatin1Char('/')))
        return s;
    const QUrl url(s, QUrl::StrictMode);
    if (!url.isValid() || !url.isLocalFile() || !url.host().isEmpty())
        return QString();
    return url.toLocalFile();
}

bool insideVirtualFs(const QString &canonical)
{
    for (const char *root : {"/proc", "/sys", "/dev"}) {
        const QString r = QLatin1String(root);
        if (canonical == r || canonical.startsWith(r + QLatin1Char('/')))
            return true;
    }
    return false;
}

QString iconFor(const QString &path)
{
    static const QRegularExpression valid(QStringLiteral("^[A-Za-z0-9._-]{1,128}$"));
    const QMimeType type = QMimeDatabase().mimeTypeForFile(path, QMimeDatabase::MatchExtension);
    for (const QString &name : {type.iconName(), type.genericIconName()}) {
        if (valid.match(name).hasMatch())
            return name;
    }
    return QStringLiteral("text-x-generic");
}

bool runnable(const QFileInfo &info)
{
    if (info.isExecutable())
        return true;
    const QMimeType type = QMimeDatabase().mimeTypeForFile(info.filePath(), QMimeDatabase::MatchExtension);
    for (const char *t : {"application/x-desktop", "application/x-executable", "application/x-shellscript",
                          "application/x-sharedlib", "application/x-ms-dos-executable", "application/x-msi",
                          "application/vnd.appimage", "application/x-object"}) {
        if (type.inherits(QLatin1String(t)))
            return true;
    }
    return false;
}

} // namespace

LocalFiles::LocalFiles(QObject *parent)
    : QObject(parent)
{
}

QVariantMap LocalFiles::inspect(const QString &urlOrPath) const
{
    QVariantMap out{{QStringLiteral("ok"), false}};
    const QString path = localPathOf(urlOrPath);
    if (path.isEmpty() || !QDir::isAbsolutePath(path))
        return out;
    const QFileInfo info(path);
    const QString canonical = info.canonicalFilePath();
    if (canonical.isEmpty() || insideVirtualFs(canonical))
        return out;
    const QFileInfo real(canonical);
    if (!real.isFile())
        return out;
    out.insert(QStringLiteral("ok"), true);
    out.insert(QStringLiteral("path"), canonical);
    out.insert(QStringLiteral("name"), info.fileName());
    out.insert(QStringLiteral("folder"), real.absolutePath());
    out.insert(QStringLiteral("icon"), iconFor(canonical));
    out.insert(QStringLiteral("openable"), !runnable(real));
    return out;
}

bool LocalFiles::open(const QString &path) const
{
    const QVariantMap info = inspect(path);
    if (!info.value(QStringLiteral("ok")).toBool() || !info.value(QStringLiteral("openable")).toBool())
        return false;
    return QDesktopServices::openUrl(QUrl::fromLocalFile(info.value(QStringLiteral("path")).toString()));
}

bool LocalFiles::showInFolder(const QString &path)
{
    const QVariantMap info = inspect(path);
    if (!info.value(QStringLiteral("ok")).toBool())
        return false;
    const QString file = info.value(QStringLiteral("path")).toString();
    const QString folder = info.value(QStringLiteral("folder")).toString();
    QDBusMessage call = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.FileManager1"), QStringLiteral("/org/freedesktop/FileManager1"),
        QStringLiteral("org.freedesktop.FileManager1"), QStringLiteral("ShowItems"));
    call << QStringList{QUrl::fromLocalFile(file).toString()} << QString();
    auto *w = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(call), this);
    connect(w, &QDBusPendingCallWatcher::finished, w, [w, folder] {
        w->deleteLater();
        const QDBusPendingReply<> reply = *w;
        if (reply.isError())
            QDesktopServices::openUrl(QUrl::fromLocalFile(folder));     // no file manager service
    });
    return true;
}

QString LocalFiles::vaultService() const
{
    static const QRegularExpression valid(QStringLiteral("^[A-Za-z_][A-Za-z0-9_-]*(\\.[A-Za-z_][A-Za-z0-9_-]*)+$"));
    const QString fake = qEnvironmentVariable("EYOT_VAULT_SERVICE");
    if (qEnvironmentVariable("EYOT_DEBUG") == QLatin1String("1") && fake.size() <= 255 && valid.match(fake).hasMatch())
        return fake;
    return QStringLiteral("org.kde.kded6");
}

} // namespace Eyot
