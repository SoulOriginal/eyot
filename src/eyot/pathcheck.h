// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QString>


namespace Eyot {

// File checks for client images and icon files. They need
// the file system, so they run in C++ before the activity reaches the
// validator in activity.mjs.
struct PathCheck {
    bool ok = false;
    QString canonical;  // the path with symbolic links resolved
    QString reason;     // why it was refused (no payload text)
};

constexpr qint64 kMaxImageBytes = 4 * 1024 * 1024;

// The path must be absolute; after resolving symbolic links it must be a
// regular file outside /proc, /sys and /dev, at most `maxBytes`, and PNG, JPEG
// or SVG by content. The file is opened non-blocking and only its first bytes
// are read, so FIFOs and devices cannot stall the caller.
PathCheck checkImageFile(const QString &path, qint64 maxBytes = kMaxImageBytes);

} // namespace Eyot
