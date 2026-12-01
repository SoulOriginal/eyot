// SPDX-License-Identifier: GPL-3.0-or-later
#include "objectmanagerwatch.h"

#include "payload.h"

#include <QDBusConnectionInterface>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusServiceWatcher>

#include <algorithm>

namespace Eyot {

namespace {

const QString kObjectManager = QStringLiteral("org.freedesktop.DBus.ObjectManager");
const QString kProperties = QStringLiteral("org.freedesktop.DBus.Properties");

} // namespace

ObjectManagerWatch::ObjectManagerWatch(QObject *parent)
    : QObject(parent)
{
}

ObjectManagerWatch::~ObjectManagerWatch()
{
    unsubscribe();
}

QDBusConnection ObjectManagerWatch::connection() const
{
    return m_bus == SystemBus ? QDBusConnection::systemBus() : QDBusConnection::sessionBus();
}

void ObjectManagerWatch::classBegin()
{
}

void ObjectManagerWatch::componentComplete()
{
    m_complete = true;
    restart();
}

#define EYOT_SETTER(Type, member, setter, signal)                                                                      \
    void ObjectManagerWatch::setter(Type value)                                                                        \
    {                                                                                                                  \
        if (member == value)                                                                                           \
            return;                                                                                                    \
        member = value;                                                                                                \
        Q_EMIT signal();                                                                                               \
        restart();                                                                                                     \
    }

EYOT_SETTER(Bus, m_bus, setBus, busChanged)
EYOT_SETTER(const QString &, m_service, setService, serviceChanged)
EYOT_SETTER(const QString &, m_path, setPath, pathChanged)
EYOT_SETTER(const QStringList &, m_interfaces, setInterfaces, interfacesChanged)
EYOT_SETTER(bool, m_bytesAsText, setBytesAsText, bytesAsTextChanged)
EYOT_SETTER(bool, m_enabled, setEnabled, enabledChanged)

#undef EYOT_SETTER

void ObjectManagerWatch::setTimeout(int ms)
{
    ms = std::max(100, ms);
    if (m_timeout == ms)
        return;
    m_timeout = ms;
    Q_EMIT timeoutChanged();
}

void ObjectManagerWatch::restart()
{
    if (!m_complete)
        return;
    unsubscribe();
    ++m_generation;
    setOwner(QString());
    setError(QString());
    if (m_enabled && !m_service.isEmpty() && !m_path.isEmpty() && !m_interfaces.isEmpty())
        subscribe();
}

void ObjectManagerWatch::subscribe()
{
    QDBusConnection bus = connection();
    if (!bus.isConnected()) {
        setError(QStringLiteral("the %1 bus is not available")
                     .arg(m_bus == SystemBus ? QStringLiteral("system") : QStringLiteral("session")));
        return;
    }
    m_subscribed = true;
    // The match rules go out before GetManagedObjects on the same connection, so no
    // change between the snapshot and the first signal can be lost.
    bus.connect(m_service, m_path, kObjectManager, QStringLiteral("InterfacesAdded"), this,
                SLOT(onInterfacesAdded(QDBusMessage)));
    bus.connect(m_service, m_path, kObjectManager, QStringLiteral("InterfacesRemoved"), this,
                SLOT(onInterfacesRemoved(QDBusMessage)));
    for (const QString &iface : std::as_const(m_interfaces)) {
        if (bus.connect(m_service, QString(), kProperties, QStringLiteral("PropertiesChanged"), {iface}, QString(), this,
                        SLOT(onPropertiesChanged(QDBusMessage))))
            m_propertyMatches.append(iface);
    }
    m_ownerWatcher = new QDBusServiceWatcher(m_service, bus, QDBusServiceWatcher::WatchForOwnerChange, this);
    connect(m_ownerWatcher, &QDBusServiceWatcher::serviceOwnerChanged, this,
            [this](const QString &, const QString &, const QString &newOwner) { setOwner(newOwner); });

    QDBusPendingCall call = bus.interface()->asyncCall(QStringLiteral("GetNameOwner"), m_service);
    auto *w = new QDBusPendingCallWatcher(call, this);
    const quint64 generation = m_generation;
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, generation] {
        w->deleteLater();
        const QDBusPendingReply<QString> reply = *w;
        // Not owned: NameOwnerChanged reports it when it comes.
        if (generation == m_generation && !reply.isError())
            setOwner(reply.value());
    });
}

void ObjectManagerWatch::unsubscribe()
{
    if (!m_subscribed)
        return;
    m_subscribed = false;
    QDBusConnection bus = connection();
    bus.disconnect(m_service, m_path, kObjectManager, QStringLiteral("InterfacesAdded"), this,
                   SLOT(onInterfacesAdded(QDBusMessage)));
    bus.disconnect(m_service, m_path, kObjectManager, QStringLiteral("InterfacesRemoved"), this,
                   SLOT(onInterfacesRemoved(QDBusMessage)));
    for (const QString &iface : std::as_const(m_propertyMatches))
        bus.disconnect(m_service, QString(), kProperties, QStringLiteral("PropertiesChanged"), {iface}, QString(), this,
                       SLOT(onPropertiesChanged(QDBusMessage)));
    m_propertyMatches.clear();
    delete m_ownerWatcher;
    m_ownerWatcher = nullptr;
}

void ObjectManagerWatch::setOwner(const QString &owner)
{
    if (m_owner == owner)
        return;
    m_owner = owner;
    // A new owner is a new service instance: its objects are read again; until then the
    // old ones are gone.
    ++m_generation;
    const bool hadObjects = !m_objects.isEmpty() || m_ready;
    m_objects.clear();
    setReady(false);
    Q_EMIT ownerChanged();
    if (hadObjects) {
        Q_EMIT objectsChanged();
        Q_EMIT reset({});
    }
    if (!m_owner.isEmpty())
        fetchAll();
}

void ObjectManagerWatch::setReady(bool ready)
{
    if (m_ready == ready)
        return;
    m_ready = ready;
    Q_EMIT readyChanged();
}

void ObjectManagerWatch::setError(const QString &error)
{
    if (m_error == error)
        return;
    m_error = error;
    Q_EMIT errorChanged();
}

void ObjectManagerWatch::refresh()
{
    if (!m_owner.isEmpty())
        fetchAll();
}

void ObjectManagerWatch::fetchAll()
{
    QDBusMessage msg = QDBusMessage::createMethodCall(m_owner, m_path, kObjectManager, QStringLiteral("GetManagedObjects"));
    QDBusPendingCall call = connection().asyncCall(msg, m_timeout);
    auto *w = new QDBusPendingCallWatcher(call, this);
    const quint64 generation = m_generation;
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, generation] {
        w->deleteLater();
        if (generation != m_generation)
            return;
        const QDBusMessage reply = w->reply();
        if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty()) {
            setError(reply.type() == QDBusMessage::ErrorMessage ? reply.errorName() + QStringLiteral(": ")
                                                                      + reply.errorMessage()
                                                                : QStringLiteral("GetManagedObjects: no reply"));
            return;
        }
        const QVariantMap all = demarshal(reply.arguments().constFirst()).toMap();
        QVariantMap objects;
        for (auto it = all.cbegin(); it != all.cend(); ++it) {
            const QVariantMap ifaces = wanted(it.value());
            if (!ifaces.isEmpty())
                objects.insert(it.key(), ifaces);
        }
        m_objects = objects;
        setError(QString());
        setReady(true);
        Q_EMIT objectsChanged();
        Q_EMIT reset(m_objects);
    });
}

void ObjectManagerWatch::fetchProperty(const QString &path, const QString &interfaceName, const QString &name)
{
    QDBusMessage msg = QDBusMessage::createMethodCall(m_owner, path, kProperties, QStringLiteral("Get"));
    msg << interfaceName << name;
    QDBusPendingCall call = connection().asyncCall(msg, m_timeout);
    auto *w = new QDBusPendingCallWatcher(call, this);
    const quint64 generation = m_generation;
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, generation, path, interfaceName, name] {
        w->deleteLater();
        const QDBusMessage reply = w->reply();
        if (generation != m_generation || reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty())
            return;
        QVariantMap ifaces = m_objects.value(path).toMap();
        if (!ifaces.contains(interfaceName))
            return;         // removed meanwhile
        QVariantMap props = ifaces.value(interfaceName).toMap();
        const QVariant value = convert(demarshal(reply.arguments().constFirst()));
        props.insert(name, value);
        ifaces.insert(interfaceName, props);
        m_objects.insert(path, ifaces);
        Q_EMIT objectsChanged();
        Q_EMIT propertiesChanged(path, interfaceName, {{name, value}}, {});
    });
}

QVariant ObjectManagerWatch::bytesToText(const QVariant &value)
{
    switch (value.metaType().id()) {
    case QMetaType::QByteArray: {
        QByteArray bytes = value.toByteArray();
        const qsizetype nul = bytes.indexOf('\0');
        if (nul >= 0)
            bytes.truncate(nul);
        return QString::fromLocal8Bit(bytes);
    }
    case QMetaType::QVariantMap: {
        QVariantMap out = value.toMap();
        for (auto it = out.begin(); it != out.end(); ++it)
            it.value() = bytesToText(it.value());
        return out;
    }
    case QMetaType::QVariantList: {
        QVariantList out = value.toList();
        for (QVariant &e : out)
            e = bytesToText(e);
        return out;
    }
    default:
        return value;
    }
}

QVariant ObjectManagerWatch::convert(const QVariant &value) const
{
    return m_bytesAsText ? bytesToText(value) : value;
}

QVariantMap ObjectManagerWatch::wanted(const QVariant &interfaces) const
{
    const QVariantMap in = interfaces.toMap();
    QVariantMap out;
    for (auto it = in.cbegin(); it != in.cend(); ++it) {
        if (m_interfaces.contains(it.key()))
            out.insert(it.key(), convert(it.value()).toMap());
    }
    return out;
}

void ObjectManagerWatch::onInterfacesAdded(const QDBusMessage &message)
{
    const QList<QVariant> args = message.arguments();
    if (!m_ready || message.service() != m_owner || args.size() < 2)
        return;
    const QString path = demarshal(args.at(0)).toString();
    const QVariantMap added = wanted(demarshal(args.at(1)));
    if (path.isEmpty() || added.isEmpty())
        return;
    QVariantMap ifaces = m_objects.value(path).toMap();
    for (auto it = added.cbegin(); it != added.cend(); ++it)
        ifaces.insert(it.key(), it.value());
    m_objects.insert(path, ifaces);
    Q_EMIT objectsChanged();
    Q_EMIT interfacesAdded(path, added);
}

void ObjectManagerWatch::onInterfacesRemoved(const QDBusMessage &message)
{
    const QList<QVariant> args = message.arguments();
    if (!m_ready || message.service() != m_owner || args.size() < 2)
        return;
    const QString path = demarshal(args.at(0)).toString();
    const QStringList names = demarshal(args.at(1)).toStringList();
    QVariantMap ifaces = m_objects.value(path).toMap();
    QStringList removed;
    for (const QString &name : names) {
        if (m_interfaces.contains(name)) {
            removed.append(name);
            ifaces.remove(name);
        }
    }
    if (removed.isEmpty())
        return;
    if (ifaces.isEmpty())
        m_objects.remove(path);
    else
        m_objects.insert(path, ifaces);
    Q_EMIT objectsChanged();
    Q_EMIT interfacesRemoved(path, removed);
}

void ObjectManagerWatch::onPropertiesChanged(const QDBusMessage &message)
{
    const QList<QVariant> args = message.arguments();
    if (!m_ready || message.service() != m_owner || args.size() < 2)
        return;
    const QString iface = args.at(0).toString();
    if (!m_interfaces.contains(iface))
        return;
    const QString path = message.path();
    if (!path.startsWith(m_path == QLatin1String("/") ? m_path : m_path + QLatin1Char('/')))
        return;     // not one of the manager's objects
    const QVariantMap changed = convert(demarshal(args.at(1))).toMap();
    const QStringList invalidated = args.size() > 2 ? demarshal(args.at(2)).toStringList() : QStringList();
    QVariantMap ifaces = m_objects.value(path).toMap();
    if (!ifaces.contains(iface))
        return;     // InterfacesAdded comes first for every managed object
    QVariantMap props = ifaces.value(iface).toMap();
    for (auto it = changed.cbegin(); it != changed.cend(); ++it)
        props.insert(it.key(), it.value());
    for (const QString &name : invalidated)
        props.remove(name);
    ifaces.insert(iface, props);
    m_objects.insert(path, ifaces);
    Q_EMIT objectsChanged();
    Q_EMIT propertiesChanged(path, iface, changed, invalidated);
    for (const QString &name : invalidated)
        fetchProperty(path, iface, name);
}

} // namespace Eyot
