// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QDBusContext>
#include <QObject>
#include <QStringList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class QDBusServiceWatcher;

namespace Eyot {

class NotificationWatcher;

// The object exported at /NotificationWatcher (not a QML type).
class NotificationWatcherObject : public QObject, protected QDBusContext
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.kde.NotificationWatcher")

public:
    explicit NotificationWatcherObject(NotificationWatcher *watcher);

public Q_SLOTS:
    void Notify(uint id, const QString &appName, uint replacesId, const QString &appIcon, const QString &summary,
                const QString &body, const QStringList &actions, const QVariantMap &hints, int timeout);
    void CloseNotification(uint id);

private:
    NotificationWatcher *m_watcher;
};

// The notification mirror's link to Plasma. While
// enabled it exports org.kde.NotificationWatcher at /NotificationWatcher on
// the session bus and calls org.kde.NotificationManager.RegisterWatcher() on
// the notification server, which then forwards every notification and every
// close to it. Calls from anybody but the current owner of
// org.freedesktop.Notifications are ignored. When the server restarts the
// watcher registers again; when it is disabled or destroyed it calls
// UnRegisterWatcher() and removes the object. Plasma's own notifications are
// never touched.
class NotificationWatcher : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged)
    Q_PROPERTY(bool registered READ registered NOTIFY registeredChanged)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)

public:
    explicit NotificationWatcher(QObject *parent = nullptr);
    ~NotificationWatcher() override;

    bool enabled() const { return m_enabled; }
    void setEnabled(bool enabled);
    bool registered() const { return m_registered; }
    QString error() const { return m_error; }

    // org.kde.NotificationManager.InvokeAction(u id, s action) on the server.
    Q_INVOKABLE void invokeAction(uint id, const QString &action);

    // Called by the exported object; `sender` is the caller's unique name.
    void deliverNotify(const QString &sender, uint id, const QString &app, uint replacesId, const QString &icon,
                       const QString &summary, const QString &body, const QStringList &actions,
                       const QVariantMap &hints, int timeout);
    void deliverClose(const QString &sender, uint id);

Q_SIGNALS:
    void enabledChanged();
    void registeredChanged();
    void errorChanged();
    // hints are plain values (numbers, strings, booleans, lists, objects).
    void notified(uint id, const QString &app, uint replacesId, const QString &icon, const QString &summary,
                  const QString &body, const QStringList &actions, const QVariantMap &hints, int timeout);
    void closedByServer(uint id);

private:
    void start();
    void stop();
    void lookUpServer();
    void registerWithServer();
    void setRegistered(bool registered);
    void setError(const QString &error);

    bool m_enabled = false;
    bool m_registered = false;
    bool m_exported = false;
    QString m_error;
    QString m_server;               // unique name of the notification server
    quint64 m_generation = 0;
    NotificationWatcherObject *m_object = nullptr;
    QDBusServiceWatcher *m_serverWatcher = nullptr;
};

} // namespace Eyot
