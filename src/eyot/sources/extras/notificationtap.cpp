// SPDX-License-Identifier: GPL-3.0-or-later
#include "notificationtap.h"

#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusServiceWatcher>

namespace Eyot {

namespace {

const QString kServer = QStringLiteral("org.freedesktop.Notifications");
const QString kServerPath = QStringLiteral("/org/freedesktop/Notifications");
const QString kServerInterface = QStringLiteral("org.freedesktop.Notifications");
const QString kManager = QStringLiteral("org.kde.NotificationManager");
const QString kWatcherPath = QStringLiteral("/NotificationWatcher");
const QString kAppHint = QStringLiteral("x-kde-appname");
const QString kEventHint = QStringLiteral("x-kde-eventId");

constexpr int kMaxActions = 16;      // key/label pairs kept per notification
constexpr int kMaxText = 1000;       // characters of summary and body passed on

QDBusMessage managerCall(const QString &method)
{
    return QDBusMessage::createMethodCall(kServer, kServerPath, kManager, method);
}

} // namespace

// --- exported object ---------------------------------------------------------

NotificationTapObject::NotificationTapObject(NotificationTap *tap)
    : QObject(tap)
    , m_tap(tap)
{
}

void NotificationTapObject::Notify(uint id, const QString &appName, uint replacesId, const QString &appIcon,
                                   const QString &summary, const QString &body, const QStringList &actions,
                                   const QVariantMap &hints, int timeout)
{
    Q_UNUSED(appName)
    Q_UNUSED(appIcon)
    Q_UNUSED(timeout)
    m_tap->deliverNotify(calledFromDBus() ? message().service() : QString(), id, replacesId, summary, body, actions,
                         hints);
}

void NotificationTapObject::CloseNotification(uint id)
{
    m_tap->deliverClose(calledFromDBus() ? message().service() : QString(), id);
}

// --- NotificationTap -----------------------------------------------------------

NotificationTap::NotificationTap(QObject *parent)
    : QObject(parent)
{
}

NotificationTap::~NotificationTap()
{
    stop();
}

void NotificationTap::setEnabled(bool enabled)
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

void NotificationTap::setAppName(const QString &name)
{
    if (m_appName == name)
        return;
    m_appName = name;
    m_ids.clear();
    Q_EMIT appNameChanged();
}

void NotificationTap::setEventIds(const QStringList &ids)
{
    if (m_eventIds == ids)
        return;
    m_eventIds = ids;
    Q_EMIT eventIdsChanged();
}

bool NotificationTap::matches(const QVariantMap &hints, const QString &appName, const QStringList &eventIds)
{
    if (appName.isEmpty() || hints.value(kAppHint).toString() != appName)
        return false;
    return eventIds.isEmpty() || eventIds.contains(hints.value(kEventHint).toString());
}

void NotificationTap::start()
{
    stop();
    ++m_generation;
    // A connection of our own: the notification mirror exports the same
    // object path on the host's main connection.
    const QString name = QStringLiteral("eyot-notification-tap-%1-%2")
                             .arg(reinterpret_cast<quintptr>(this), 0, 16)
                             .arg(m_generation);
    QDBusConnection bus = QDBusConnection::connectToBus(QDBusConnection::SessionBus, name);
    if (!bus.isConnected()) {
        QDBusConnection::disconnectFromBus(name);
        setError(QStringLiteral("no session bus"));
        return;
    }
    m_connectionName = name;
    if (!m_object)
        m_object = new NotificationTapObject(this);
    if (!bus.registerObject(kWatcherPath, m_object, QDBusConnection::ExportAllSlots)) {
        setError(QStringLiteral("cannot export %1").arg(kWatcherPath));
        return;
    }
    bus.connect(kServer, kServerPath, kServerInterface, QStringLiteral("NotificationClosed"), this,
                SLOT(onNotificationClosed(uint,uint)));
    m_serverWatcher = new QDBusServiceWatcher(kServer, bus, QDBusServiceWatcher::WatchForOwnerChange, this);
    connect(m_serverWatcher, &QDBusServiceWatcher::serviceOwnerChanged, this,
            [this](const QString &, const QString &, const QString &newOwner) {
                m_server = newOwner;
                m_ids.clear();
                setRegistered(false);
                if (!newOwner.isEmpty())
                    registerWithServer();
            });
    lookUpServer();
}

void NotificationTap::stop()
{
    ++m_generation;
    delete m_serverWatcher;
    m_serverWatcher = nullptr;
    if (!m_connectionName.isEmpty()) {
        QDBusConnection bus(m_connectionName);
        if (m_registered && bus.isConnected())
            bus.send(managerCall(QStringLiteral("UnRegisterWatcher")));
        bus.disconnect(kServer, kServerPath, kServerInterface, QStringLiteral("NotificationClosed"), this,
                       SLOT(onNotificationClosed(uint,uint)));
        bus.unregisterObject(kWatcherPath);
        // Leaving the bus also drops the registration if the call above is
        // still queued: the server forgets watchers that disconnect.
        QDBusConnection::disconnectFromBus(m_connectionName);
        m_connectionName.clear();
    }
    m_server.clear();
    m_ids.clear();
    setRegistered(false);
}

void NotificationTap::lookUpServer()
{
    QDBusConnection bus(m_connectionName);
    QDBusMessage call = QDBusMessage::createMethodCall(QStringLiteral("org.freedesktop.DBus"),
                                                       QStringLiteral("/org/freedesktop/DBus"),
                                                       QStringLiteral("org.freedesktop.DBus"),
                                                       QStringLiteral("GetNameOwner"));
    call << kServer;
    auto *w = new QDBusPendingCallWatcher(bus.asyncCall(call), this);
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

void NotificationTap::registerWithServer()
{
    QDBusConnection bus(m_connectionName);
    auto *w = new QDBusPendingCallWatcher(bus.asyncCall(managerCall(QStringLiteral("RegisterWatcher"))), this);
    const quint64 generation = m_generation;
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, generation] {
        w->deleteLater();
        if (generation != m_generation)
            return;
        const QDBusPendingReply<> reply = *w;
        if (reply.isError()) {
            // Another notification server, or one without the watcher
            // interface: stay quiet and say why.
            setError(QStringLiteral("the notification server refused RegisterWatcher: %1")
                         .arg(reply.error().message().isEmpty() ? reply.error().name() : reply.error().message()));
            setRegistered(false);
            return;
        }
        setError(QString());
        setRegistered(true);
    });
}

bool NotificationTap::invokeAction(uint id, const QString &action)
{
    if (!m_registered || action.isEmpty() || !m_ids.contains(id))
        return false;
    QDBusMessage call = managerCall(QStringLiteral("InvokeAction"));
    call << id << action;
    return QDBusConnection(m_connectionName).send(call);
}

void NotificationTap::deliverNotify(const QString &sender, uint id, uint replacesId, const QString &summary,
                                    const QString &body, const QStringList &actions, const QVariantMap &hints)
{
    if (!m_registered || sender.isEmpty() || sender != m_server)
        return;
    if (!matches(hints, m_appName, m_eventIds))
        return;     // not ours: dropped here, nothing is kept
    QStringList kept = actions.mid(0, 2 * kMaxActions);
    if (kept.size() % 2)
        kept.removeLast();
    m_ids.insert(id);
    if (replacesId > 0)
        m_ids.insert(replacesId);
    Q_EMIT notified(id, replacesId, hints.value(kEventHint).toString(), summary.left(kMaxText), body.left(kMaxText),
                    kept);
}

void NotificationTap::deliverClose(const QString &sender, uint id)
{
    if (!m_registered || sender.isEmpty() || sender != m_server)
        return;
    if (m_ids.remove(id))
        Q_EMIT closed(id);
}

void NotificationTap::onNotificationClosed(uint id, uint reason)
{
    Q_UNUSED(reason)
    // The match rule names the server; QtDBus delivers only its signals.
    if (m_ids.remove(id))
        Q_EMIT closed(id);
}

void NotificationTap::setRegistered(bool registered)
{
    if (m_registered == registered)
        return;
    m_registered = registered;
    Q_EMIT registeredChanged();
}

void NotificationTap::setError(const QString &error)
{
    if (m_error == error)
        return;
    m_error = error;
    Q_EMIT errorChanged();
}

} // namespace Eyot
