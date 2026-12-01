// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QObject>
#include <QString>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

namespace Eyot {

// Files another program says it saved for the user (for example files
// received from a phone). The path or file:// URL is untrusted input: it is
// resolved, must name an existing regular file outside /proc, /sys and /dev,
// and programs, scripts and desktop entries are never opened (only shown in
// their folder). Nothing is read from the file; the icon comes from the file
// name's MIME type.
class LocalFiles : public QObject
{
    Q_OBJECT
    QML_ELEMENT

public:
    explicit LocalFiles(QObject *parent = nullptr);

    // {ok, path, name, folder, icon, openable}; ok is false for anything that
    // is not an existing regular local file (URLs of other schemes included).
    Q_INVOKABLE QVariantMap inspect(const QString &urlOrPath) const;
    // Opens the file with the user's default application (only if openable).
    Q_INVOKABLE bool open(const QString &path) const;
    // Shows the file in the file manager (org.freedesktop.FileManager1
    // ShowItems, asynchronous), or opens its folder when there is none.
    Q_INVOKABLE bool showInFolder(const QString &path);
    // The bus name of Plasma Vault's kded module: org.kde.kded6, or with
    // EYOT_DEBUG=1 a valid well-known name from EYOT_VAULT_SERVICE (a fake
    // service for demonstrations).
    Q_INVOKABLE QString vaultService() const;
};

} // namespace Eyot
