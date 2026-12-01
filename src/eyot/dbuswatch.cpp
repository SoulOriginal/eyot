// SPDX-License-Identifier: GPL-3.0-or-later
#include "dbuswatch.h"

#include "dbustyping.h"
#include "jsconvert.h"
#include "payload.h"

#include <QDBusConnectionInterface>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusServiceWatcher>
#include <QDBusVariant>
#include <QJSEngine>
#include <QPointer>
#include <QQmlEngine>

#include <cmath>

namespace Eyot {

namespace {

const QString kProperties = QStringLiteral("org.freedesktop.DBus.Properties");

QVariantMap errorObject(const QString &name, const QString &message)
{
    return {{QStringLiteral("name"), name}, {QStringLiteral("message"), message}};
}

QString guessSignature(const QVariant &in)
{
    QVariant v = in;
    if (v.metaType().id() == qMetaTypeId<QJSValue>())
        v = v.value<QJSValue>().toVariant();
    switch (v.metaType().id()) {
    case QMetaType::Bool:
        return QStringLiteral("b");
    case QMetaType::QString:
        return QStringLiteral("s");
    case QMetaType::Int:
        return QStringLiteral("i");
    case QMetaType::UInt:
        return QStringLiteral("u");
    case QMetaType::LongLong:
        return QStringLiteral("x");
    case QMetaType::ULongLong:
        return QStringLiteral("t");
    case QMetaType::Double: {
        const double d = v.toDouble();
        return std::isfinite(d) && std::floor(d) == d && std::fabs(d) <= 2147483647.0 ? QStringLiteral("i")
                                                                                       : QStringLiteral("d");
    }
    case QMetaType::QStringList:
        return QStringLiteral("as");
    case QMetaType::QVariantMap:
        return QStringLiteral("a{sv}");
    case QMetaType::QVariantList: {
        const QVariantList list = v.toList();
        bool strings = !list.isEmpty();
        for (const QVariant &e : list)
            strings = strings && e.metaType().id() == QMetaType::QString;
        return strings ? QStringLiteral("as") : QStringLiteral("av");
    }
    default:
        return QStringLiteral("v");
    }
}

QVariantList demarshalAll(const QList<QVariant> &args)
{
    QVariantList out;
    out.reserve(args.size());
    for (const QVariant &a : args)
        out.append(demarshal(a));
    return out;
}

} // namespace

// --- DBusWatch ---------------------------------------------------------------

DBusWatch::DBusWatch(QObject *parent)
    : QObject(parent)
{
}

DBusWatch::~DBusWatch()
{
    unsubscribe();
}

QDBusConnection DBusWatch::connection() const
{
    return m_bus == SystemBus ? QDBusConnection::systemBus() : QDBusConnection::sessionBus();
}

void DBusWatch::classBegin()
{
}

void DBusWatch::componentComplete()
{
    m_complete = true;
    restart();
}

#define EYOT_SETTER(Type, member, setter, signal)                                                                      \
    void DBusWatch::setter(Type value)                                                                                 \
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
EYOT_SETTER(const QString &, m_interface, setInterfaceName, interfaceNameChanged)
EYOT_SETTER(const QStringList &, m_signalNames, setSignalNames, signalNamesChanged)
EYOT_SETTER(bool, m_watchProperties, setWatchProperties, watchPropertiesChanged)
EYOT_SETTER(bool, m_enabled, setEnabled, enabledChanged)

#undef EYOT_SETTER

void DBusWatch::setTimeout(int ms)
{
    ms = std::max(100, ms);
    if (m_timeout == ms)
        return;
    m_timeout = ms;
    Q_EMIT timeoutChanged();
}

void DBusWatch::restart()
{
    if (!m_complete)
        return;
    unsubscribe();
    ++m_generation;
    if (!m_properties.isEmpty()) {
        const QStringList gone = m_properties.keys();
        m_properties.clear();
        Q_EMIT propertiesUpdated({}, gone);
    }
    setOwner(QString());
    if (m_enabled)
        subscribe();
}

void DBusWatch::subscribe()
{
    QDBusConnection bus = connection();
    if (!bus.isConnected()) {
        qWarning("eyot: DBusWatch: the %s bus is not available", m_bus == SystemBus ? "system" : "session");
        return;
    }
    m_subscribed = true;

    for (const QString &name : std::as_const(m_signalNames)) {
        if (m_interface.isEmpty())
            break;
        const QString member = name == QLatin1String("*") ? QString() : name;
        if (bus.connect(m_service, m_path, m_interface, member, this, SLOT(onSignal(QDBusMessage))))
            m_connectedSignals.append(member);
        else
            qWarning("eyot: DBusWatch: cannot subscribe to %s.%s", qPrintable(m_interface), qPrintable(name));
    }
    if (m_watchProperties && !m_path.isEmpty() && !m_interface.isEmpty()) {
        m_connectedProperties = bus.connect(m_service, m_path, kProperties, QStringLiteral("PropertiesChanged"),
                                            {m_interface}, QString(), this, SLOT(onPropertiesChanged(QDBusMessage)));
    }

    if (m_service.isEmpty()) {
        Q_EMIT ownerChanged();
        return;
    }
    // Follow the owner: properties are fetched whenever it (re)appears.
    m_ownerWatcher = new QDBusServiceWatcher(m_service, bus, QDBusServiceWatcher::WatchForOwnerChange, this);
    connect(m_ownerWatcher, &QDBusServiceWatcher::serviceOwnerChanged, this,
            [this](const QString &, const QString &, const QString &newOwner) { setOwner(newOwner); });
    lookUpOwner();
}

void DBusWatch::unsubscribe()
{
    if (!m_subscribed)
        return;
    m_subscribed = false;
    QDBusConnection bus = connection();
    for (const QString &member : std::as_const(m_connectedSignals))
        bus.disconnect(m_service, m_path, m_interface, member, this, SLOT(onSignal(QDBusMessage)));
    m_connectedSignals.clear();
    if (m_connectedProperties) {
        bus.disconnect(m_service, m_path, kProperties, QStringLiteral("PropertiesChanged"), {m_interface}, QString(),
                       this, SLOT(onPropertiesChanged(QDBusMessage)));
        m_connectedProperties = false;
    }
    delete m_ownerWatcher;
    m_ownerWatcher = nullptr;
}

void DBusWatch::lookUpOwner()
{
    if (m_service.startsWith(QLatin1Char(':'))) {
        // A unique name owns itself; the watcher reports when it leaves.
        QDBusPendingCall call = connection().interface()->asyncCall(QStringLiteral("NameHasOwner"), m_service);
        auto *w = new QDBusPendingCallWatcher(call, this);
        const quint64 generation = m_generation;
        connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, generation] {
            w->deleteLater();
            const QDBusPendingReply<bool> reply = *w;
            if (generation == m_generation && !reply.isError() && reply.value())
                setOwner(m_service);
        });
        return;
    }
    QDBusPendingCall call = connection().interface()->asyncCall(QStringLiteral("GetNameOwner"), m_service);
    auto *w = new QDBusPendingCallWatcher(call, this);
    const quint64 generation = m_generation;
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, generation] {
        w->deleteLater();
        const QDBusPendingReply<QString> reply = *w;
        if (generation == m_generation && !reply.isError())
            setOwner(reply.value());
    });
}

void DBusWatch::setOwner(const QString &owner)
{
    if (m_owner == owner)
        return;
    m_owner = owner;
    if (m_owner.isEmpty() && !m_properties.isEmpty()) {
        const QStringList gone = m_properties.keys();
        m_properties.clear();
        Q_EMIT propertiesUpdated({}, gone);
    }
    Q_EMIT ownerChanged();
    if (!m_owner.isEmpty() && m_watchProperties)
        fetchAll();
}

void DBusWatch::refreshProperties()
{
    if (!m_owner.isEmpty())
        fetchAll();
}

void DBusWatch::fetchAll()
{
    if (m_path.isEmpty() || m_interface.isEmpty())
        return;
    QDBusMessage msg = QDBusMessage::createMethodCall(m_owner, m_path, kProperties, QStringLiteral("GetAll"));
    msg << m_interface;
    QDBusPendingCall call = connection().asyncCall(msg, m_timeout);
    auto *w = new QDBusPendingCallWatcher(call, this);
    const quint64 generation = m_generation;
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, generation] {
        w->deleteLater();
        const QDBusMessage reply = w->reply();
        if (generation != m_generation || reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty())
            return;
        const QVariantMap all = demarshal(reply.arguments().constFirst()).toMap();
        QStringList gone;
        for (auto it = m_properties.cbegin(); it != m_properties.cend(); ++it) {
            if (!all.contains(it.key()))
                gone.append(it.key());
        }
        m_properties = all;
        Q_EMIT propertiesUpdated(all, gone);
    });
}

void DBusWatch::fetchOne(const QString &name)
{
    if (m_owner.isEmpty() && !m_service.isEmpty())
        return;
    const QString target = m_owner.isEmpty() ? m_service : m_owner;
    if (target.isEmpty())
        return;
    QDBusMessage msg = QDBusMessage::createMethodCall(target, m_path, kProperties, QStringLiteral("Get"));
    msg << m_interface << name;
    QDBusPendingCall call = connection().asyncCall(msg, m_timeout);
    auto *w = new QDBusPendingCallWatcher(call, this);
    const quint64 generation = m_generation;
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, generation, name] {
        w->deleteLater();
        const QDBusMessage reply = w->reply();
        if (generation != m_generation || reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty())
            return;
        const QVariant value = demarshal(reply.arguments().constFirst());
        m_properties.insert(name, value);
        Q_EMIT propertiesUpdated({{name, value}}, {});
    });
}

void DBusWatch::onSignal(const QDBusMessage &message)
{
    const QVariantMap info = {
        {QStringLiteral("sender"), message.service()},
        {QStringLiteral("path"), message.path()},
        {QStringLiteral("interface"), message.interface()},
        {QStringLiteral("member"), message.member()},
    };
    Q_EMIT signalReceived(message.member(), demarshalAll(message.arguments()), info);
}

void DBusWatch::onPropertiesChanged(const QDBusMessage &message)
{
    const QList<QVariant> args = message.arguments();
    if (args.size() < 2 || args.at(0).toString() != m_interface)
        return;
    const QVariantMap changed = demarshal(args.at(1)).toMap();
    const QStringList invalidated = args.size() > 2 ? demarshal(args.at(2)).toStringList() : QStringList();
    for (auto it = changed.cbegin(); it != changed.cend(); ++it)
        m_properties.insert(it.key(), it.value());
    for (const QString &name : invalidated)
        m_properties.remove(name);
    Q_EMIT propertiesUpdated(changed, invalidated);
    for (const QString &name : invalidated)
        fetchOne(name);
}

void DBusWatch::call(const QString &method, const QVariantList &args, const QString &signature, const QJSValue &callback)
{
    callAt(m_path, m_interface, method, args, signature, callback);
}

void DBusWatch::callAt(const QString &path, const QString &interfaceName, const QString &method,
                       const QVariantList &args, const QString &signature, const QJSValue &callback)
{
    const QString target = m_owner.isEmpty() ? m_service : m_owner;
    if (target.isEmpty() || path.isEmpty() || method.isEmpty()) {
        invoke(callback, errorObject(QStringLiteral("org.freedesktop.DBus.Error.InvalidArgs"),
                                     QStringLiteral("service, path and method are required")), {});
        return;
    }
    QStringList types;
    if (!signature.isEmpty()) {
        bool ok = false;
        types = DBusTyping::splitSignature(signature, &ok);
        if (!ok || types.size() != args.size()) {
            invoke(callback, errorObject(QStringLiteral("org.freedesktop.DBus.Error.InvalidSignature"),
                                         QStringLiteral("the signature does not match the arguments")), {});
            return;
        }
    }
    QVariantList typed;
    for (qsizetype i = 0; i < args.size(); ++i) {
        QVariant out;
        QString error;
        const QString type = types.isEmpty() ? guessSignature(args.at(i)) : types.at(i);
        if (!DBusTyping::toDBus(args.at(i), type, &out, &error)) {
            invoke(callback, errorObject(QStringLiteral("org.freedesktop.DBus.Error.InvalidArgs"), error), {});
            return;
        }
        typed.append(out);
    }
    QDBusMessage msg = QDBusMessage::createMethodCall(target, path, interfaceName, method);
    msg.setArguments(typed);
    sendCall(msg, callback);
}

void DBusWatch::setRemoteProperty(const QString &name, const QVariant &value, const QString &signature,
                                  const QJSValue &callback)
{
    const QString target = m_owner.isEmpty() ? m_service : m_owner;
    QVariant variant;
    QString error;
    if (target.isEmpty() || !DBusTyping::toDBusVariant(value, signature, &variant, &error)) {
        invoke(callback, errorObject(QStringLiteral("org.freedesktop.DBus.Error.InvalidArgs"),
                                     error.isEmpty() ? QStringLiteral("no service") : error), {});
        return;
    }
    QDBusMessage msg = QDBusMessage::createMethodCall(target, m_path, kProperties, QStringLiteral("Set"));
    msg.setArguments({m_interface, name, variant});
    sendCall(msg, callback);
}

void DBusWatch::sendCall(const QDBusMessage &message, const QJSValue &callback)
{
    QDBusPendingCall call = connection().asyncCall(message, m_timeout);
    auto *w = new QDBusPendingCallWatcher(call, this);
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, callback] {
        w->deleteLater();
        const QDBusMessage reply = w->reply();
        if (reply.type() == QDBusMessage::ErrorMessage)
            invoke(callback, errorObject(reply.errorName(), reply.errorMessage()), {});
        else
            invoke(callback, QVariant(), demarshalAll(reply.arguments()));
    });
}

void DBusWatch::invoke(const QJSValue &callback, const QVariant &error, const QVariantList &values)
{
    if (!callback.isCallable())
        return;
    QJSEngine *engine = qjsEngine(this);
    if (!engine)
        return;
    const QJSValue result = QJSValue(callback).call({error.isValid() ? toJs(engine, error) : QJSValue(QJSValue::NullValue),
                                                     toJs(engine, values)});
    if (result.isError())
        qWarning("eyot: DBusWatch callback failed: %s", qPrintable(result.toString()));
}

// --- DBusNameWatch -----------------------------------------------------------

DBusNameWatch::DBusNameWatch(QObject *parent)
    : QObject(parent)
{
}

QDBusConnection DBusNameWatch::connection() const
{
    return m_bus == DBusWatch::SystemBus ? QDBusConnection::systemBus() : QDBusConnection::sessionBus();
}

void DBusNameWatch::classBegin()
{
}

void DBusNameWatch::componentComplete()
{
    m_complete = true;
    restart();
}

void DBusNameWatch::setBus(DBusWatch::Bus bus)
{
    if (m_bus == bus)
        return;
    m_bus = bus;
    Q_EMIT busChanged();
    restart();
}

void DBusNameWatch::setNameNamespace(const QString &ns)
{
    if (m_namespace == ns)
        return;
    m_namespace = ns;
    Q_EMIT nameNamespaceChanged();
    restart();
}

void DBusNameWatch::setEnabled(bool enabled)
{
    if (m_enabled == enabled)
        return;
    m_enabled = enabled;
    Q_EMIT enabledChanged();
    restart();
}

bool DBusNameWatch::inNamespace(const QString &name) const
{
    return !m_namespace.isEmpty()
        && (name == m_namespace || (name.startsWith(m_namespace) && name.size() > m_namespace.size()
                                    && name.at(m_namespace.size()) == QLatin1Char('.')));
}

void DBusNameWatch::restart()
{
    if (!m_complete)
        return;
    delete m_watcher;
    m_watcher = nullptr;
    ++m_generation;
    if (!m_names.isEmpty()) {
        const QStringList gone = m_names.keys();
        m_names.clear();
        for (const QString &n : gone)
            Q_EMIT nameVanished(n);
        Q_EMIT namesChanged();
    }
    if (!m_enabled || m_namespace.isEmpty())
        return;
    QDBusConnection bus = connection();
    if (!bus.isConnected())
        return;

    // "<namespace>.*" makes QtDBus use an arg0namespace match rule.
    // "<ns>*", not "<ns>.*": QtDBus turns a pattern ending in '*' into a
    // match rule arg0namespace='<everything before the *>'. With ".*" that
    // is "<ns>." (trailing dot), which the bus daemon matches against nothing,
    // so names that appear after the start were never reported (seen with
    // Qt 6.11 and 6.12). arg0namespace='<ns>' matches "<ns>" and "<ns>.…"
    // only; inNamespace() below still filters every name we are told about.
    m_watcher = new QDBusServiceWatcher(m_namespace + QLatin1Char('*'), bus,
                                        QDBusServiceWatcher::WatchForOwnerChange, this);
    connect(m_watcher, &QDBusServiceWatcher::serviceOwnerChanged, this, &DBusNameWatch::onOwnerChanged);

    QDBusPendingCall call = bus.interface()->asyncCall(QStringLiteral("ListNames"));
    auto *w = new QDBusPendingCallWatcher(call, this);
    const quint64 generation = m_generation;
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, generation] {
        w->deleteLater();
        const QDBusPendingReply<QStringList> reply = *w;
        if (generation != m_generation || reply.isError())
            return;
        const QStringList names = reply.value();
        for (const QString &name : names) {
            if (!inNamespace(name) || m_names.contains(name))
                continue;
            QDBusPendingCall ownerCall = connection().interface()->asyncCall(QStringLiteral("GetNameOwner"), name);
            auto *ow = new QDBusPendingCallWatcher(ownerCall, this);
            connect(ow, &QDBusPendingCallWatcher::finished, this, [this, ow, generation, name] {
                ow->deleteLater();
                const QDBusPendingReply<QString> ownerReply = *ow;
                if (generation != m_generation || ownerReply.isError() || m_names.contains(name))
                    return;
                onOwnerChanged(name, QString(), ownerReply.value());
            });
        }
    });
}

void DBusNameWatch::onOwnerChanged(const QString &name, const QString &oldOwner, const QString &newOwner)
{
    if (!inNamespace(name))
        return;
    const bool known = m_names.contains(name);
    if (newOwner.isEmpty()) {
        if (!known)
            return;
        m_names.remove(name);
        Q_EMIT nameVanished(name);
        Q_EMIT namesChanged();
        return;
    }
    const QString previous = m_names.value(name).toString();
    m_names.insert(name, newOwner);
    Q_EMIT namesChanged();
    if (!known)
        Q_EMIT nameAppeared(name, newOwner);
    else if (previous != newOwner)
        Q_EMIT nameOwnerChanged(name, oldOwner.isEmpty() ? previous : oldOwner, newOwner);
}

} // namespace Eyot
