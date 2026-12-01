// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QDBusContext>
#include <QObject>
#include <QSet>
#include <QStringList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class QDBusServiceWatcher;

namespace Eyot {

class NotificationTap;

// The object exported at /NotificationWatcher on the tap's own connection (not a QML type).
class NotificationTapObject : public QObject, protected QDBusContext
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.kde.NotificationWatcher")

public:
    explicit NotificationTapObject(NotificationTap *tap);

public Q_SLOTS:
    void Notify(uint id, const QString &appName, uint replacesId, const QString &appIcon, const QString &summary,
                const QString &body, const QStringList &actions, const QVariantMap &hints, int timeout);
    void CloseNotification(uint id);

private:
    NotificationTap *m_tap;
};

// Follows the notifications of ONE application, so a source can offer the
// application's own notification actions (for example KDE Connect's "Mute
// Call" is reachable only through its call notification).
//
//   NotificationTap {
//       enabled: ...
//       appName: "kdeconnect"            // the x-kde-appname hint of KNotification
//       eventIds: ["callReceived"]       // x-kde-eventId hints to keep ([] = all)
//       onNotified: (id, replacesId, eventId, summary, body, actions) => ...
//       onClosed: id => ...
//   }
//
// While enabled it opens a session-bus connection of its own, exports
// org.kde.NotificationWatcher at /NotificationWatcher there and calls
// org.kde.NotificationManager.RegisterWatcher() on the notification server.
// A connection of its own keeps it apart from the notification mirror's
// watcher, which uses the same object path on the host's main
// connection. Every other notification is dropped as soon as it arrives:
// nothing of it is kept or passed on. Calls from anybody but the current
// owner of org.freedesktop.Notifications are ignored. Plasma's notifications
// are never closed, consumed or delayed. When the server restarts the tap
// registers again; when it is disabled or destroyed it unregisters, removes
// the object and closes its connection.
class NotificationTap : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged)
    Q_PROPERTY(QString appName READ appName WRITE setAppName NOTIFY appNameChanged)
    Q_PROPERTY(QStringList eventIds READ eventIds WRITE setEventIds NOTIFY eventIdsChanged)
    Q_PROPERTY(bool registered READ registered NOTIFY registeredChanged)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)

public:
    explicit NotificationTap(QObject *parent = nullptr);
    ~NotificationTap() override;

    bool enabled() const { return m_enabled; }
    void setEnabled(bool enabled);
    QString appName() const { return m_appName; }
    void setAppName(const QString &name);
    QStringList eventIds() const { return m_eventIds; }
    void setEventIds(const QStringList &ids);
    bool registered() const { return m_registered; }
    QString error() const { return m_error; }

    // org.kde.NotificationManager.InvokeAction(u id, s action) for a
    // notification this tap reported (others are refused); false if refused.
    Q_INVOKABLE bool invokeAction(uint id, const QString &action);

    // Whether a notification passes the filter (also used by the tests).
    static bool matches(const QVariantMap &hints, const QString &appName, const QStringList &eventIds);

    // Called by the exported object; `sender` is the caller's unique name.
    void deliverNotify(const QString &sender, uint id, uint replacesId, const QString &summary, const QString &body,
                       const QStringList &actions, const QVariantMap &hints);
    void deliverClose(const QString &sender, uint id);

Q_SIGNALS:
    void enabledChanged();
    void appNameChanged();
    void eventIdsChanged();
    void registeredChanged();
    void errorChanged();
    // A notification of the application (new or replaced). `actions` is the
    // flat [key, label, key, label, ...] list of the notification.
    void notified(uint id, uint replacesId, const QString &eventId, const QString &summary, const QString &body,
                  const QStringList &actions);
    // A notification reported by `notified` was closed (by its application,
    // the user or the server).
    void closed(uint id);

private Q_SLOTS:
    void onNotificationClosed(uint id, uint reason);

private:
    void start();
    void stop();
    void lookUpServer();
    void registerWithServer();
    void setRegistered(bool registered);
    void setError(const QString &error);

    bool m_enabled = false;
    QString m_appName;
    QStringList m_eventIds;
    bool m_registered = false;
    QString m_error;
    QString m_connectionName;       // "" while not connected
    QString m_server;               // unique name of the notification server
    NotificationTapObject *m_object = nullptr;
    QDBusServiceWatcher *m_serverWatcher = nullptr;
    QSet<uint> m_ids;               // notifications reported and not closed yet
    quint64 m_generation = 0;
};

} // namespace Eyot
