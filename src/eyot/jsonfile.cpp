// SPDX-License-Identifier: GPL-3.0-or-later
#include "jsonfile.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QSaveFile>
#include <QStandardPaths>

namespace Eyot {

bool readJsonObject(const QString &path, qint64 maxBytes, QVariantMap *out, QString *error)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        if (error)
            *error = QStringLiteral("cannot be read");
        return false;
    }
    if (file.size() > maxBytes) {
        if (error)
            *error = QStringLiteral("larger than %1 bytes").arg(maxBytes);
        return false;
    }
    const QByteArray data = file.read(maxBytes + 1);
    if (data.size() > maxBytes) {
        if (error)
            *error = QStringLiteral("larger than %1 bytes").arg(maxBytes);
        return false;
    }
    QJsonParseError parseError;
    const QJsonDocument doc = QJsonDocument::fromJson(data, &parseError);
    if (parseError.error != QJsonParseError::NoError) {
        if (error)
            *error = QStringLiteral("invalid JSON at offset %1: %2").arg(parseError.offset).arg(parseError.errorString());
        return false;
    }
    if (!doc.isObject()) {
        if (error)
            *error = QStringLiteral("the top level is not an object");
        return false;
    }
    if (out)
        *out = doc.object().toVariantMap();
    return true;
}

bool writeJsonObject(const QString &path, const QVariantMap &object, QFileDevice::Permissions permissions,
                     QString *error)
{
    const QString dir = QFileInfo(path).absolutePath();
    if (!QFileInfo(dir).isDir()) {
        if (!QDir().mkpath(dir)) {
            if (error)
                *error = QStringLiteral("cannot create the directory");
            return false;
        }
        QFile::setPermissions(dir, QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner);
    }
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly)) {
        if (error)
            *error = QStringLiteral("cannot be written");
        return false;
    }
    file.setPermissions(permissions);
    file.write(QJsonDocument(QJsonObject::fromVariantMap(object)).toJson(QJsonDocument::Indented));
    if (!file.commit()) {
        if (error)
            *error = QStringLiteral("cannot be written");
        return false;
    }
    return true;
}

QString configDirectory()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + QLatin1Char('/')
        + QStringLiteral(EYOT_CONFIG_DIRNAME);
}

QString stateDirectory()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericStateLocation) + QLatin1Char('/')
        + QStringLiteral(EYOT_CONFIG_DIRNAME);
}

} // namespace Eyot
