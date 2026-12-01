// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QHash>
#include <QJSValue>
#include <QObject>
#include <QSet>
#include <QStringList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class QDBusServiceWatcher;

namespace Eyot {

// Name and icon of an application from its desktop entry: an
// "application://<id>.desktop" URI, a desktop file id or a bare name. The
// files are small and read once per id; the result is cached for the
// session. Unknown ids give the id without ".desktop" and no icon.
class DesktopEntries : public QObject
{
    Q_OBJECT
    QML_ELEMENT

public:
    explicit DesktopEntries(QObject *parent = nullptr);

    // {id, name, icon, found}
    Q_INVOKABLE QVariantMap lookup(const QString &appUri);

    // The desktop file id of an "application://" URI or a plain id
    // ("org.kde.dolphin.desktop"); "" if it is not a plausible id.
    static QString desktopId(const QString &appUri);
    // Reads Name (localised) and Icon from the [Desktop Entry] group.
    static QVariantMap readEntry(const QString &path);

private:
    QHash<QString, QVariantMap> m_cache;
};

// Follows D-Bus peers by unique name (":1.42"): `vanished` when one leaves
// the bus. Also tells which program owns a connection, from the bus's
// process id and /proc (used to recognise the desktop portal's
// screen-cast status item without PipeWire).
class BusPeers : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QStringList names READ names WRITE setNames NOTIFY namesChanged)

public:
    explicit BusPeers(QObject *parent = nullptr);

    QStringList names() const { return m_names; }
    void setNames(const QStringList &names);

    // callback(pid, program): program is the executable's file name, "" if
    // unknown; pid 0 if the bus does not know the connection.
    Q_INVOKABLE void processOf(const QString &busName, const QJSValue &callback);

    // The executable's file name of a process of this user ("" if unknown).
    static QString programOf(uint pid);

Q_SIGNALS:
    void namesChanged();
    void vanished(const QString &name);

private:
    void checkPresent(const QString &name);

    QStringList m_names;
    QDBusServiceWatcher *m_watcher = nullptr;
};

// A desktop event sound, through libcanberra when the host is
// built with it, so the sound theme and the desktop's event volume apply.
// The audio connection exists only while a sound plays.
class EventSound : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(bool available READ available CONSTANT)
    Q_PROPERTY(bool playing READ playing NOTIFY playingChanged)

public:
    explicit EventSound(QObject *parent = nullptr);
    ~EventSound() override;

    static bool available();
    bool playing() const { return m_playing > 0; }

    // Plays an XDG sound theme event ("alarm-clock-elapsed"); false if it
    // could not be started.
    Q_INVOKABLE bool play(const QString &eventId, const QString &description = QString());

Q_SIGNALS:
    void playingChanged();

private Q_SLOTS:
    void finished();

private:
    void release();

    void *m_context = nullptr;
    int m_playing = 0;
};

} // namespace Eyot
