// SPDX-License-Identifier: GPL-3.0-or-later
#include "filewatch.h"

#include <QDir>
#include <QFileInfo>
#include <QSet>

namespace Eyot {

FileWatch::FileWatch(int debounceMs, QObject *parent)
    : QObject(parent)
{
    m_debounce.setSingleShot(true);
    m_debounce.setInterval(debounceMs);
    connect(&m_debounce, &QTimer::timeout, this, &FileWatch::changed);
    connect(&m_watcher, &QFileSystemWatcher::fileChanged, this, &FileWatch::onEvent);
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, &FileWatch::onEvent);
}

void FileWatch::setFiles(const QStringList &files)
{
    if (m_files == files)
        return;
    m_files = files;
    rearm();
}

void FileWatch::setDirectories(const QStringList &directories)
{
    if (m_directories == directories)
        return;
    m_directories = directories;
    rearm();
}

QStringList FileWatch::watchedPaths() const
{
    QStringList all = m_watcher.files() + m_watcher.directories();
    all.sort();
    return all;
}

void FileWatch::onEvent(const QString &path)
{
    // After a rename over the file the old inode may still be watched (it is
    // released only when the last reader closes it). Dropping and re-adding
    // the path binds the watch to the inode the name points to now.
    if (m_watcher.files().contains(path))
        m_watcher.removePath(path);
    rearm();
    m_debounce.start();
}

QString FileWatch::nearestExisting(const QString &path)
{
    // Stop at the home directory: watching "/" or "/home" would wake us for
    // unrelated changes and is never needed for files under the home.
    const QString home = QDir::homePath();
    QString dir = QFileInfo(path).absolutePath();
    while (!dir.isEmpty() && !QFileInfo(dir).isDir()) {
        if (dir == home || dir == QLatin1String("/"))
            return {};
        dir = QFileInfo(dir).absolutePath();
    }
    return dir;
}

void FileWatch::rearm()
{
    QSet<QString> wanted;
    for (const QString &f : std::as_const(m_files)) {
        const QFileInfo fi(f);
        if (fi.isFile())
            wanted.insert(fi.absoluteFilePath());
        // The parent directory is needed only while the file is missing.
        else if (const QString dir = nearestExisting(f); !dir.isEmpty())
            wanted.insert(dir);
    }
    for (const QString &d : std::as_const(m_directories)) {
        const QFileInfo fi(d);
        if (fi.isDir())
            wanted.insert(fi.absoluteFilePath());
        else if (const QString dir = nearestExisting(d); !dir.isEmpty())
            wanted.insert(dir);
    }

    const QStringList current = m_watcher.files() + m_watcher.directories();
    QStringList stale;
    for (const QString &p : current) {
        if (!wanted.contains(p))
            stale.append(p);
    }
    if (!stale.isEmpty())
        m_watcher.removePaths(stale);

    QStringList missing;
    for (const QString &p : std::as_const(wanted)) {
        if (!current.contains(p))
            missing.append(p);
    }
    if (!missing.isEmpty())
        m_watcher.addPaths(missing);
}

} // namespace Eyot
