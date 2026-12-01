// SPDX-License-Identifier: GPL-3.0-or-later
#include "apiservice.h"

#include "dbustyping.h"
#include "debugservice.h"
#include "jsconvert.h"
#include "payload.h"

#include "eyot1_adaptor.h"

#include <QDBusConnectionInterface>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusServiceWatcher>
#include <QJSEngine>

namespace Eyot {

namespace {

const QString kErrorPrefix = QStringLiteral(EYOT_DBUS_INTERFACE ".Error.");
const QString kFailed = QStringLiteral("org.freedesktop.DBus.Error.Failed");

bool isKnownError(const QString &name)
{
    static const QStringList names = {
        QStringLiteral("InvalidArgument"), QStringLiteral("UnknownActivity"), QStringLiteral("NotOwner"),
        QStringLiteral("PayloadTooLarge"), QStringLiteral("RateLimited"),     QStringLiteral("LimitReached"),
        QStringLiteral("Disabled"),
    };
    return names.contains(name);
}

} // namespace

ApiService::ApiService(QJSEngine *engine, QObject *parent)
    : QObject(parent)
    , m_engine(engine)
    , m_bus(QStringLiteral("eyot-not-connected"))
{
    m_clock.start();
    DBusTyping::registerTypes();
}

ApiService::~ApiService()
{
    unexport();
}

bool ApiService::attachModel(const QJSValue &model, QString *error)
{
    if (!m_engine) {
        *error = QStringLiteral("no JavaScript engine");
        return false;
    }
    for (const char *method : {"show", "update", "end", "flash", "list", "state", "disconnect"}) {
        if (!model.property(QString::fromLatin1(method)).isCallable()) {
            *error = QStringLiteral("the model has no method %1()").arg(QString::fromLatin1(method));
            return false;
        }
    }
    m_model = model;
    m_modelAttached = true;
    QJSValue state;
    if (callModel("state", {}, &state))
        m_state = DBusTyping::stateToDBus(state.toVariant().toMap());
    return true;
}

bool ApiService::exportOn(const QDBusConnection &bus, bool debugInterface, QString *error)
{
    m_bus = bus;
    new Eyot1Adaptor(this);  // child of this object; QtDBus finds it there
    if (!m_bus.registerObject(QStringLiteral(EYOT_DBUS_PATH), this, QDBusConnection::ExportAdaptors)) {
        *error = QStringLiteral("cannot export %1: %2").arg(QStringLiteral(EYOT_DBUS_PATH), m_bus.lastError().message());
        return false;
    }
    if (debugInterface) {
        m_debug = new DebugService(this);
        if (!m_bus.registerObject(QStringLiteral(EYOT_DBUS_PATH "/Debug"), QStringLiteral(EYOT_DBUS_INTERFACE ".Debug"),
                                  m_debug, QDBusConnection::ExportAllSlots))
            qWarning("eyot: cannot export the debug interface");
    }
    m_clients = new QDBusServiceWatcher(this);
    m_clients->setConnection(m_bus);
    m_clients->setWatchMode(QDBusServiceWatcher::WatchForUnregistration);
    connect(m_clients, &QDBusServiceWatcher::serviceUnregistered, this, &ApiService::clientGone);
    m_exported = true;
    return true;
}

void ApiService::unexport()
{
    if (!m_exported)
        return;
    m_exported = false;
    if (m_debug)
        m_bus.unregisterObject(QStringLiteral(EYOT_DBUS_PATH "/Debug"));
    m_bus.unregisterObject(QStringLiteral(EYOT_DBUS_PATH));
}

// --- helpers ---------------------------------------------------------------

bool ApiService::callModel(const char *method, const QJSValueList &args, QJSValue *result)
{
    if (!m_modelAttached)
        return false;
    const QJSValue fn = m_model.property(QString::fromLatin1(method));
    if (!fn.isCallable())
        return false;
    const QJSValue r = fn.callWithInstance(m_model, args);
    if (m_engine->hasError() || r.isError()) {
        // A bug in the model, not the client's fault. No payload text.
        const QJSValue e = m_engine->hasError() ? m_engine->catchError() : r;
        qWarning("eyot: model.%s() threw %s%s%s", method, qPrintable(e.property(QStringLiteral("name")).toString()),
                 m_debugLog ? ": " : "", m_debugLog ? qPrintable(e.property(QStringLiteral("message")).toString()) : "");
        return false;
    }
    if (result)
        *result = r;
    return true;
}

void ApiService::fail(const QString &method, const QString &error, const QString &message)
{
    // Method, sender and error name only, never payload text.
    if (m_debugLog)
        qInfo("eyot: %s from %s rejected: %s", qPrintable(method), qPrintable(QDBusContext::message().service()),
              qPrintable(error));
    sendErrorReply(error, message);
}

void ApiService::failFromModel(const QString &method)
{
    const QString name = m_model.property(QStringLiteral("lastError")).toString();
    const QString message = m_model.property(QStringLiteral("lastErrorMessage")).toString();
    if (isKnownError(name))
        fail(method, kErrorPrefix + name, message.isEmpty() ? name : message);
    else
        fail(method, kFailed, QStringLiteral("Internal error"));
}

bool ApiService::admit(const QString &method, const QString &caller)
{
    if (caller.isEmpty()) {
        fail(method, QStringLiteral("org.freedesktop.DBus.Error.AccessDenied"), QStringLiteral("No sender"));
        return false;
    }
    watchClient(caller);
    // One bucket per connection, 20 calls/s, burst 40; no effect when empty.
    if (!m_rate.take(caller, m_clock.elapsed())) {
        fail(method, kErrorPrefix + QStringLiteral("RateLimited"), QStringLiteral("Too many calls; retry later"));
        return false;
    }
    return true;
}

bool ApiService::walk(const QString &method, const QString &id, const QVariantMap &map, QVariantMap *plain)
{
    // Sizes and structure are checked before anything is normalised.
    PayloadWalker walker;
    walker.addString(id);
    QVariant out;
    if (!walker.add(QVariant(map), &out)) {
        const QString error = walker.error() == PayloadWalker::Error::BadType ? QStringLiteral("InvalidArgument")
                                                                              : QStringLiteral("PayloadTooLarge");
        fail(method, kErrorPrefix + error, walker.errorText());
        return false;
    }
    *plain = out.toMap();
    return true;
}

// --- methods ---------------------------------------------------------------

QString ApiService::Show(const QString &id, const QVariantMap &activity)
{
    const QString method = QStringLiteral("Show");
    const QString caller = message().service();
    QVariantMap props;
    if (!admit(method, caller) || !walk(method, id, activity, &props))
        return {};
    props.insert(QStringLiteral("id"), id);  // the argument wins over a key
    QJSValue r;
    if (!callModel("show", {toJs(m_engine, props), QJSValue(caller)}, &r)) {
        fail(method, kFailed, QStringLiteral("Internal error"));
        return {};
    }
    const QString newId = r.isString() ? r.toString() : QString();
    if (newId.isEmpty())
        failFromModel(method);
    return newId;
}

void ApiService::Update(const QString &id, const QVariantMap &changes)
{
    const QString method = QStringLiteral("Update");
    const QString caller = message().service();
    QVariantMap props;
    if (!admit(method, caller) || !walk(method, id, changes, &props))
        return;
    QJSValue r;
    if (!callModel("update", {QJSValue(id), toJs(m_engine, props), QJSValue(caller)}, &r)) {
        fail(method, kFailed, QStringLiteral("Internal error"));
        return;
    }
    if (!r.toBool())
        failFromModel(method);
}

void ApiService::End(const QString &id, const QVariantMap &options)
{
    const QString method = QStringLiteral("End");
    const QString caller = message().service();
    QVariantMap opts;
    if (!admit(method, caller) || !walk(method, id, options, &opts))
        return;
    QJSValue r;
    if (!callModel("end", {QJSValue(id), toJs(m_engine, opts), QJSValue(caller)}, &r)) {
        fail(method, kFailed, QStringLiteral("Internal error"));
        return;
    }
    if (!r.toBool())
        failFromModel(method);
}

QString ApiService::Flash(const QVariantMap &hud)
{
    const QString method = QStringLiteral("Flash");
    const QString caller = message().service();
    QVariantMap props;
    if (!admit(method, caller) || !walk(method, QString(), hud, &props))
        return {};
    QJSValue r;
    if (!callModel("flash", {toJs(m_engine, props), QJSValue(caller)}, &r)) {
        fail(method, kFailed, QStringLiteral("Internal error"));
        return {};
    }
    const QString newId = r.isString() ? r.toString() : QString();
    if (newId.isEmpty())
        failFromModel(method);
    return newId;
}

QList<QVariantMap> ApiService::List()
{
    const QString method = QStringLiteral("List");
    const QString caller = message().service();
    if (!admit(method, caller))
        return {};
    QJSValue r;
    if (!callModel("list", {QJSValue(caller)}, &r)) {
        fail(method, kFailed, QStringLiteral("Internal error"));
        return {};
    }
    QList<QVariantMap> out;
    const QVariantList all = r.toVariant().toList();
    for (const QVariant &entry : all)
        out.append(DBusTyping::activityToDBus(entry.toMap()));
    return out;
}

QVariantMap ApiService::GetState()
{
    return m_state.isEmpty() ? DBusTyping::stateToDBus({}) : m_state;
}

QVariantMap ApiService::GetCapabilities()
{
    QVariantMap caps;
    QJSValue r;
    if (callModel("capabilities", {}, &r))
        caps = r.toVariant().toMap();
    QStringList features = m_features;
    for (const QString &f : caps.value(QStringLiteral("features")).toStringList()) {
        if (!features.contains(f))
            features.append(f);
    }
    QVariantMap out;
    out.insert(QStringLiteral("apiVersion"), kApiRevision);
    out.insert(QStringLiteral("maxPayloadBytes"), uint(PayloadLimits().maxBytes));
    out.insert(QStringLiteral("maxActions"), uint(caps.value(QStringLiteral("maxActions"), 3).toUInt()));
    out.insert(QStringLiteral("kinds"), caps.value(QStringLiteral("kinds")).toStringList());
    out.insert(QStringLiteral("contentTypes"), caps.value(QStringLiteral("contentTypes")).toStringList());
    out.insert(QStringLiteral("features"), features);
    return out;
}

// --- debug -----------------------------------------------------------------

bool ApiService::simulateUserEvent(const QVariantMap &event, QString *error, QString *message)
{
    const QString type = event.value(QStringLiteral("type")).toString();
    const QString id = event.value(QStringLiteral("id")).toString();
    QVariantMap userEvent;
    if (type == QLatin1String("action")) {
        userEvent = {{QStringLiteral("type"), type},
                     {QStringLiteral("id"), id},
                     {QStringLiteral("actionId"), event.value(QStringLiteral("action")).toString()}};
    } else if (type == QLatin1String("click")) {
        userEvent = {{QStringLiteral("type"), QStringLiteral("activate")}, {QStringLiteral("id"), id}};
    } else if (type == QLatin1String("dismiss")) {
        userEvent = {{QStringLiteral("type"), type}, {QStringLiteral("id"), id}};
    } else {
        *error = kErrorPrefix + QStringLiteral("InvalidArgument");
        *message = QStringLiteral("type: expected action, click or dismiss");
        return false;
    }
    QJSValue exists;
    if (!callModel("hasActivity", {QJSValue(id)}, &exists)) {
        *error = kFailed;
        *message = QStringLiteral("Internal error");
        return false;
    }
    if (!exists.toBool()) {
        *error = kErrorPrefix + QStringLiteral("UnknownActivity");
        *message = QStringLiteral("No activity with this id");
        return false;
    }
    if (!callModel("handleUser", {toJs(m_engine, userEvent)}, nullptr)) {
        *error = kFailed;
        *message = QStringLiteral("Internal error");
        return false;
    }
    return true;
}

// --- clients ---------------------------------------------------------------

void ApiService::watchClient(const QString &name)
{
    if (!m_clients || m_watched.contains(name))
        return;
    m_watched.insert(name);
    m_clients->addWatchedService(name);
    // A one-shot client may have left before the watch was in place; ask
    // once, asynchronously, whether it is still there.
    QDBusPendingCall call = m_bus.interface()->asyncCall(QStringLiteral("NameHasOwner"), name);
    auto *watcher = new QDBusPendingCallWatcher(call, this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this, name](QDBusPendingCallWatcher *w) {
        const QDBusPendingReply<bool> reply = *w;
        if (!reply.isError() && !reply.value())
            clientGone(name);
        w->deleteLater();
    });
}

void ApiService::clientGone(const QString &name)
{
    if (!m_watched.remove(name))
        return;
    if (m_clients)
        m_clients->removeWatchedService(name);
    m_rate.forget(name);
    // Bound activities close ("disconnected"), the name stops listening.
    callModel("disconnect", {QJSValue(name)}, nullptr);
}

// --- notifications from the model ------------------------------------------

void ApiService::sendTargeted(const QString &to, const QString &member, const QVariantList &args)
{
    // Built-in sources ("builtin:<source>") get theirs inside the host.
    if (!m_exported || !to.startsWith(QLatin1Char(':')))
        return;
    QDBusMessage msg = QDBusMessage::createTargetedSignal(to, QStringLiteral(EYOT_DBUS_PATH),
                                                          QStringLiteral(EYOT_DBUS_INTERFACE), member);
    msg.setArguments(args);
    m_bus.send(msg);
}

void ApiService::activityClosed(const QString &id, const QString &reason, const QString &caller)
{
    sendTargeted(caller, QStringLiteral("ActivityClosed"), {id, reason});
}

void ApiService::actionInvoked(const QString &id, const QString &action, const QString &caller)
{
    sendTargeted(caller, QStringLiteral("ActionInvoked"), {id, action});
}

void ApiService::publishState(const QVariantMap &state)
{
    const QVariantMap next = DBusTyping::stateToDBus(state);
    if (next == m_state)
        return;
    const QVariantMap previous = m_state;
    m_state = next;
    if (!m_exported)
        return;

    QDBusMessage changed = QDBusMessage::createSignal(QStringLiteral(EYOT_DBUS_PATH), QStringLiteral(EYOT_DBUS_INTERFACE),
                                                      QStringLiteral("StateChanged"));
    changed << m_state;
    m_bus.send(changed);

    QVariantMap props;
    auto diff = [&](const char *key, const char *property, const QVariant &value) {
        const QString k = QString::fromLatin1(key);
        if (previous.value(k) != m_state.value(k))
            props.insert(QString::fromLatin1(property), value);
    };
    diff("view", "View", view());
    diff("primary", "PrimaryActivity", primaryActivity());
    diff("count", "ActivityCount", activityCount());
    diff("paused", "Paused", paused());
    if (props.isEmpty())
        return;
    QDBusMessage msg = QDBusMessage::createSignal(QStringLiteral(EYOT_DBUS_PATH),
                                                  QStringLiteral("org.freedesktop.DBus.Properties"),
                                                  QStringLiteral("PropertiesChanged"));
    msg << QStringLiteral(EYOT_DBUS_INTERFACE) << props << QStringList();
    m_bus.send(msg);
}

QString ApiService::view() const
{
    const QString v = m_state.value(QStringLiteral("view")).toString();
    return v.isEmpty() ? QStringLiteral("idle") : v;
}

QString ApiService::primaryActivity() const
{
    return m_state.value(QStringLiteral("primary")).toString();
}

uint ApiService::activityCount() const
{
    return m_state.value(QStringLiteral("count")).toUInt();
}

bool ApiService::paused() const
{
    return m_state.value(QStringLiteral("paused")).toBool();
}

} // namespace Eyot
