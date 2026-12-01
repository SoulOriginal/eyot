// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QFileDevice>
#include <QString>
#include <QVariantMap>

namespace Eyot {

// Reads a JSON file whose root is an object, refusing files larger than
// maxBytes. Returns false with a short reason (no file content) otherwise.
bool readJsonObject(const QString &path, qint64 maxBytes, QVariantMap *out, QString *error);

// Writes atomically (temporary file + rename) with the given permissions,
// creating the parent directory with mode 0700 if needed.
bool writeJsonObject(const QString &path, const QVariantMap &object, QFileDevice::Permissions permissions,
                     QString *error);

// ~/.config/<name> and ~/.local/state/<name> (XDG locations).
QString configDirectory();
QString stateDirectory();

} // namespace Eyot
