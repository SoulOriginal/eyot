// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QFileSystemWatcher>
#include <QObject>
#include <QStringList>
#include <QTimer>

namespace Eyot {

// Watches files and directories without polling (inotify through
// QFileSystemWatcher) and survives atomic saves.
//
// An atomic save (temporary file + rename) replaces the inode, so a watch on
// the file is lost with the old inode; QFileSystemWatcher then drops the path.
// After every event the watches are re-armed: a file that exists again is
// watched again, and a file or directory that does not exist (yet) is covered
// by a watch on its nearest existing parent directory until it appears.
// Directory watches report entries being created, removed or renamed; file
// watches report in-place writes. Events are debounced into one changed().
class FileWatch : public QObject
{
    Q_OBJECT
public:
    explicit FileWatch(int debounceMs, QObject *parent = nullptr);

    void setFiles(const QStringList &files);
    void setDirectories(const QStringList &directories);
    QStringList watchedPaths() const;

Q_SIGNALS:
    void changed();

private:
    void onEvent(const QString &path);
    void rearm();
    static QString nearestExisting(const QString &path);

    QFileSystemWatcher m_watcher;
    QTimer m_debounce;
    QStringList m_files;
    QStringList m_directories;
};

} // namespace Eyot
