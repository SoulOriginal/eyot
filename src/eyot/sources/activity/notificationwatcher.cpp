// SPDX-License-Identifier: GPL-3.0-or-later
#include "notificationwatcher.h"

#include "payload.h"

#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusServiceWatcher>

namespace Eyot {

namespace {

const QString kServer = QStringLiteral("org.freedesktop.Notifications");
const QString kServerPath = QStringLiteral("/org/freedesktop/Notifications");
const QString kManager = QStringLiteral("org.kde.NotificationManager");
const QString kWatcherPath = QStringLiteral("/NotificationWatcher");

QDBusMessage managerCall(const QString &method)
{
    return QDBusMessage::createMethodCall(kServer, kServerPath, kManager, method);
}

} // namespace

// --- exported object ---------------------------------------------------------

NotificationWatcherObject::NotificationWatcherObject(NotificationWatcher *watcher)
    : QObject(watcher)
    , m_watcher(watcher)
{
}

void NotificationWatcherObject::Notify(uint id, const QString &appName, uint replacesId, const QString &appIcon,
                                       const QString &summary, const QString &body, const QStringList &actions,
                                       const QVariantMap &hints, int timeout)
{
    m_watcher->deliverNotify(calledFromDBus() ? message().service() : QString(), id, appName, replacesId, appIcon,
                             summary, body, actions, hints, timeout);
}

void NotificationWatcherObject::CloseNotification(uint id)
{
    m_watcher->deliverClose(calledFromDBus() ? message().service() : QString(), id);
}

// --- NotificationWatcher -----------------------------------------------------

NotificationWatcher::NotificationWatcher(QObject *parent)
    : QObject(parent)
{
}

NotificationWatcher::~NotificationWatcher()
{
    stop();
}

void NotificationWatcher::setEnabled(bool enabled)
{
    if (m_enabled == enabled)
        return;
    m_enabled = enabled;
    if (enabled)
        start();
    else
        stop();
    Q_EMIT enabledChanged();
}

void NotificationWatcher::start()
{
    stop();
    ++m_generation;
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.isConnected()) {
        setError(QStringLiteral("no session bus"));
        return;
    }
    m_serverWatcher = new QDBusServiceWatcher(kServer, bus, QDBusServiceWatcher::WatchForOwnerChange, this);
    connect(m_serverWatcher, &QDBusServiceWatcher::serviceOwnerChanged, this,
            [this](const QString &, const QString &, const QString &newOwner) {
                m_server = newOwner;
                setRegistered(false);
                if (!newOwner.isEmpty())
                    registerWithServer();
            });
    if (!m_object)
        m_object = new NotificationWatcherObject(this);
    if (!bus.registerObject(kWatcherPath, m_object, QDBusConnection::ExportAllSlots)) {
        setError(QStringLiteral("cannot export %1 on the session bus").arg(kWatcherPath));
        return;
    }
    m_exported = true;
    lookUpServer();
}

void NotificationWatcher::stop()
{
    ++m_generation;
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (m_registered && bus.isConnected())
        bus.send(managerCall(QStringLiteral("UnRegisterWatcher")));
    if (m_exported) {
        bus.unregisterObject(kWatcherPath);
        m_exported = false;
    }
    delete m_serverWatcher;
    m_serverWatcher = nullptr;
    m_server.clear();
    setRegistered(false);
}

void NotificationWatcher::lookUpServer()
{
    QDBusConnection bus = QDBusConnection::sessionBus();
    const QDBusMessage call = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.DBus"), QStringLiteral("/org/freedesktop/DBus"),
        QStringLiteral("org.freedesktop.DBus"), QStringLiteral("GetNameOwner"));
    auto *w = new QDBusPendingCallWatcher(bus.asyncCall(QDBusMessage(call) << kServer), this);
    const quint64 generation = m_generation;
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, generation] {
        w->deleteLater();
        if (generation != m_generation)
            return;
        const QDBusPendingReply<QString> reply = *w;
        if (reply.isError()) {
            // No server yet: the owner watcher registers when one appears.
            setError(QStringLiteral("no notification server on the session bus"));
            return;
        }
        m_server = reply.value();
        registerWithServer();
    });
}

void NotificationWatcher::registerWithServer()
{
    QDBusConnection bus = QDBusConnection::sessionBus();
    auto *w = new QDBusPendingCallWatcher(bus.asyncCall(managerCall(QStringLiteral("RegisterWatcher"))), this);
    const quint64 generation = m_generation;
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, generation] {
        w->deleteLater();
        if (generation != m_generation)
            return;
        const QDBusPendingReply<> reply = *w;
        if (reply.isError()) {
            // The server does not offer the watcher interface (another
            // desktop, or a later Plasma changed it): stay quiet and say why.
            setError(QStringLiteral("the notification server refused RegisterWatcher: %1")
                         .arg(reply.error().message().isEmpty() ? reply.error().name() : reply.error().message()));
            setRegistered(false);
            return;
        }
        setError(QString());
        setRegistered(true);
    });
}

void NotificationWatcher::invokeAction(uint id, const QString &action)
{
    if (!m_registered || action.isEmpty())
        return;
    QDBusMessage call = managerCall(QStringLiteral("InvokeAction"));
    call << id << action;
    QDBusConnection::sessionBus().send(call);
}

void NotificationWatcher::deliverNotify(const QString &sender, uint id, const QString &app, uint replacesId,
                                        const QString &icon, const QString &summary, const QString &body,
                                        const QStringList &actions, const QVariantMap &hints, int timeout)
{
    if (!m_registered || sender.isEmpty() || sender != m_server)
        return;
    QVariantMap plain;
    for (auto it = hints.cbegin(); it != hints.cend(); ++it) {
        // Raw pixel data is large and never shown (no remote or inline images).
        if (it.key() == QLatin1String("image-data") || it.key() == QLatin1String("image_data")
            || it.key() == QLatin1String("icon_data"))
            continue;
        plain.insert(it.key(), demarshal(it.value()));
    }
    Q_EMIT notified(id, app, replacesId, icon, summary, body, actions, plain, timeout);
}

void NotificationWatcher::deliverClose(const QString &sender, uint id)
{
    if (!m_registered || sender.isEmpty() || sender != m_server)
        return;
    Q_EMIT closedByServer(id);
}

void NotificationWatcher::setRegistered(bool registered)
{
    if (m_registered == registered)
        return;
    m_registered = registered;
    Q_EMIT registeredChanged();
}

void NotificationWatcher::setError(const QString &error)
{
    if (m_error == error)
        return;
    m_error = error;
    Q_EMIT errorChanged();
}

} // namespace Eyot
