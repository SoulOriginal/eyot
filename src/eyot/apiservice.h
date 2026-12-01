// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "ratelimit.h"

#include <QDBusConnection>
#include <QDBusContext>
#include <QElapsedTimer>
#include <QJSValue>
#include <QObject>
#include <QSet>
#include <QStringList>
#include <QVariantMap>

class QDBusServiceWatcher;
class QJSEngine;

namespace Eyot {

class DebugService;

// Implementation of the public interface.
//
// The adaptor generated from dbus/io.github.eyotisland.Eyot1.xml calls the
// slots below. This class does what needs the bus: the rate limit per
// connection, the payload walk (size, depth and entry limits, and turning
// nested QDBusArgument values into plain dictionaries and lists), D-Bus error
// names, targeted signals, StateChanged and PropertiesChanged, and following
// clients that leave the bus. Values, ownership, owner tokens, listeners,
// limits and the queue are the model's (IslandModel over activity.mjs and
// queue.mjs), which it calls synchronously:
//
//   show(props, caller) -> id | ""        props.id = the id argument
//   update(id, props, caller) -> bool     props.token / options.token: owner token
//   end(id, options, caller) -> bool
//   flash(props, caller) -> id | ""
//   list(caller) -> [dict]
//   state() -> {view, primary, secondary, expanded, pinned, paused, count}
//   capabilities() -> {kinds, contentTypes, maxActions, ...}
//   disconnect(caller)                    the connection left the bus
//   lastError, lastErrorMessage           set after a failed call
//
// `caller` is the sender's unique bus name. The model's closed(id, reason,
// caller) and actionInvoked(id, action, caller) come once per receiver and
// are sent to that connection only; stateChanged(state) is broadcast. Main.qml
// forwards them through Host.
class ApiService : public QObject, protected QDBusContext
{
    Q_OBJECT
    Q_PROPERTY(uint Version READ version CONSTANT)
    Q_PROPERTY(QString View READ view)
    Q_PROPERTY(QString PrimaryActivity READ primaryActivity)
    Q_PROPERTY(uint ActivityCount READ activityCount)
    Q_PROPERTY(bool Paused READ paused)

public:
    // Revision of io.github.eyotisland.Eyot1 implemented here.
    static constexpr uint kApiRevision = 2;

    explicit ApiService(QJSEngine *engine, QObject *parent = nullptr);
    ~ApiService() override;

    bool attachModel(const QJSValue &model, QString *error);
    bool hasModel() const { return m_modelAttached; }

    // Exports the object (adaptor, and the debug object with EYOT_DEBUG=1).
    bool exportOn(const QDBusConnection &bus, bool debugInterface, QString *error);
    void unexport();

    void setFeatures(const QStringList &features) { m_features = features; }
    void setDebugLogging(bool on) { m_debugLog = on; }

    // Debug interface (EYOT_DEBUG=1): a user action on an activity, as if
    // done with the pointer: {type: "action", id, action} (a button),
    // {type: "click", id} (a click on its body), {type: "dismiss", id} (the
    // context menu's "Dismiss"). On failure *error is a D-Bus error name.
    bool simulateUserEvent(const QVariantMap &event, QString *error, QString *message);

    // Notifications from the model.
    void activityClosed(const QString &id, const QString &reason, const QString &caller);
    void actionInvoked(const QString &id, const QString &action, const QString &caller);
    void publishState(const QVariantMap &state);

    uint version() const { return kApiRevision; }
    QString view() const;
    QString primaryActivity() const;
    uint activityCount() const;
    bool paused() const;

public Q_SLOTS:
    QString Show(const QString &id, const QVariantMap &activity);
    void Update(const QString &id, const QVariantMap &changes);
    void End(const QString &id, const QVariantMap &options);
    QString Flash(const QVariantMap &hud);
    QList<QVariantMap> List();
    QVariantMap GetState();
    QVariantMap GetCapabilities();

private:
    bool callModel(const char *method, const QJSValueList &args, QJSValue *result);
    void failFromModel(const QString &method);
    void fail(const QString &method, const QString &error, const QString &message);
    bool admit(const QString &method, const QString &caller);
    bool walk(const QString &method, const QString &id, const QVariantMap &map, QVariantMap *plain);
    void watchClient(const QString &name);
    void clientGone(const QString &name);
    void sendTargeted(const QString &to, const QString &member, const QVariantList &args);

    QJSEngine *m_engine = nullptr;
    QJSValue m_model;
    bool m_modelAttached = false;
    QDBusConnection m_bus;
    bool m_exported = false;
    DebugService *m_debug = nullptr;
    QDBusServiceWatcher *m_clients = nullptr;
    QSet<QString> m_watched;
    RateLimiter m_rate;
    QElapsedTimer m_clock;
    bool m_debugLog = false;
    QStringList m_features;
    QVariantMap m_state;
};

} // namespace Eyot
