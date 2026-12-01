// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QDBusConnection>
#include <QDBusMessage>
#include <QJSValue>
#include <QObject>
#include <QQmlParserStatus>
#include <QStringList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class QDBusServiceWatcher;

namespace Eyot {

// The D-Bus bridge for built-in sources.
//
//   DBusWatch {
//       bus: DBusWatch.SessionBus            // or SystemBus
//       service: "org.mpris.MediaPlayer2.x"  // "" = any sender (signals only)
//       path: "/org/mpris/MediaPlayer2"      // "" = any path (signals only)
//       interfaceName: "org.mpris.MediaPlayer2.Player"
//       signalNames: ["Seeked"]              // "*" = every signal of the interface
//       watchProperties: true                // GetAll + PropertiesChanged
//       onSignalReceived: (name, args, info) => ...
//       onPropertiesUpdated: (changed, invalidated) => ...
//   }
//
// Everything is asynchronous and event-driven: subscriptions are match rules,
// the initial property values and calls go through QDBusPendingCallWatcher, and
// the owner of a well-known name is followed with NameOwnerChanged, so a
// service that restarts is picked up again. Nothing is held while `enabled` is
// false. Replies and signal arguments are demarshalled into plain JavaScript
// values: a{sv} and other dictionaries become objects, arrays and structures
// become arrays, object paths and signatures become strings.
class DBusWatch : public QObject, public QQmlParserStatus
{
    Q_OBJECT
    Q_INTERFACES(QQmlParserStatus)
    QML_ELEMENT

    Q_PROPERTY(Bus bus READ bus WRITE setBus NOTIFY busChanged)
    Q_PROPERTY(QString service READ service WRITE setService NOTIFY serviceChanged)
    Q_PROPERTY(QString path READ path WRITE setPath NOTIFY pathChanged)
    Q_PROPERTY(QString interfaceName READ interfaceName WRITE setInterfaceName NOTIFY interfaceNameChanged)
    Q_PROPERTY(QStringList signalNames READ signalNames WRITE setSignalNames NOTIFY signalNamesChanged)
    Q_PROPERTY(bool watchProperties READ watchProperties WRITE setWatchProperties NOTIFY watchPropertiesChanged)
    Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged)
    Q_PROPERTY(int timeout READ timeout WRITE setTimeout NOTIFY timeoutChanged)
    Q_PROPERTY(QString owner READ owner NOTIFY ownerChanged)
    Q_PROPERTY(bool available READ available NOTIFY ownerChanged)
    Q_PROPERTY(QVariantMap properties READ properties NOTIFY propertiesUpdated)

public:
    enum Bus { SessionBus, SystemBus };
    Q_ENUM(Bus)

    explicit DBusWatch(QObject *parent = nullptr);
    ~DBusWatch() override;

    Bus bus() const { return m_bus; }
    void setBus(Bus bus);
    QString service() const { return m_service; }
    void setService(const QString &service);
    QString path() const { return m_path; }
    void setPath(const QString &path);
    QString interfaceName() const { return m_interface; }
    void setInterfaceName(const QString &name);
    QStringList signalNames() const { return m_signalNames; }
    void setSignalNames(const QStringList &names);
    bool watchProperties() const { return m_watchProperties; }
    void setWatchProperties(bool watch);
    bool enabled() const { return m_enabled; }
    void setEnabled(bool enabled);
    int timeout() const { return m_timeout; }
    void setTimeout(int ms);
    QString owner() const { return m_owner; }
    bool available() const { return !m_owner.isEmpty() || (m_service.isEmpty() && m_enabled); }
    QVariantMap properties() const { return m_properties; }

    // Calls a method of `interfaceName` on `service`/`path`. `args` are
    // converted with `signature` (one complete type per argument, e.g. "ox");
    // without a signature strings become s, booleans b, whole numbers i and
    // other numbers d. `callback(error, values)` gets null or
    // {name, message}, and the array of out arguments.
    Q_INVOKABLE void call(const QString &method, const QVariantList &args = QVariantList(),
                          const QString &signature = QString(), const QJSValue &callback = QJSValue());
    // The same on another path and interface of the same service.
    Q_INVOKABLE void callAt(const QString &path, const QString &interfaceName, const QString &method,
                            const QVariantList &args = QVariantList(), const QString &signature = QString(),
                            const QJSValue &callback = QJSValue());
    // org.freedesktop.DBus.Properties.Set with the value typed by
    // `signature` (e.g. "d" for an MPRIS volume).
    Q_INVOKABLE void setRemoteProperty(const QString &name, const QVariant &value, const QString &signature = QString(),
                                       const QJSValue &callback = QJSValue());
    // Fetches all properties again (GetAll).
    Q_INVOKABLE void refreshProperties();

    void classBegin() override;
    void componentComplete() override;

Q_SIGNALS:
    void busChanged();
    void serviceChanged();
    void pathChanged();
    void interfaceNameChanged();
    void signalNamesChanged();
    void watchPropertiesChanged();
    void enabledChanged();
    void timeoutChanged();
    void ownerChanged();
    // info: {sender, path, interface, member}
    void signalReceived(const QString &name, const QVariantList &args, const QVariantMap &info);
    void propertiesUpdated(const QVariantMap &changed, const QStringList &invalidated);

private Q_SLOTS:
    void onSignal(const QDBusMessage &message);
    void onPropertiesChanged(const QDBusMessage &message);

private:
    QDBusConnection connection() const;
    void restart();
    void subscribe();
    void unsubscribe();
    void setOwner(const QString &owner);
    void lookUpOwner();
    void fetchAll();
    void fetchOne(const QString &name);
    void sendCall(const QDBusMessage &message, const QJSValue &callback);
    void invoke(const QJSValue &callback, const QVariant &error, const QVariantList &values);

    Bus m_bus = SessionBus;
    QString m_service;
    QString m_path;
    QString m_interface;
    QStringList m_signalNames;
    bool m_watchProperties = false;
    bool m_enabled = true;
    int m_timeout = 10000;
    bool m_complete = false;
    bool m_subscribed = false;
    QStringList m_connectedSignals;
    bool m_connectedProperties = false;
    QDBusServiceWatcher *m_ownerWatcher = nullptr;
    QString m_owner;
    QVariantMap m_properties;
    quint64 m_generation = 0;
};

// Follows the names of a namespace on a bus, for example every
// "org.mpris.MediaPlayer2.*" player:
//
//   DBusNameWatch {
//       nameNamespace: "org.mpris.MediaPlayer2"
//       onNameAppeared: (name, owner) => ...
//       onNameVanished: (name) => ...
//   }
//
// The initial list comes from an asynchronous ListNames; changes come from
// NameOwnerChanged with an arg0namespace match, so other names on the bus do
// not wake the host.
class DBusNameWatch : public QObject, public QQmlParserStatus
{
    Q_OBJECT
    Q_INTERFACES(QQmlParserStatus)
    QML_ELEMENT

    Q_PROPERTY(DBusWatch::Bus bus READ bus WRITE setBus NOTIFY busChanged)
    Q_PROPERTY(QString nameNamespace READ nameNamespace WRITE setNameNamespace NOTIFY nameNamespaceChanged)
    Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged)
    Q_PROPERTY(QVariantMap names READ names NOTIFY namesChanged)

public:
    explicit DBusNameWatch(QObject *parent = nullptr);

    DBusWatch::Bus bus() const { return m_bus; }
    void setBus(DBusWatch::Bus bus);
    QString nameNamespace() const { return m_namespace; }
    void setNameNamespace(const QString &ns);
    bool enabled() const { return m_enabled; }
    void setEnabled(bool enabled);
    // well-known name -> unique owner
    QVariantMap names() const { return m_names; }

    void classBegin() override;
    void componentComplete() override;

Q_SIGNALS:
    void busChanged();
    void nameNamespaceChanged();
    void enabledChanged();
    void namesChanged();
    void nameAppeared(const QString &name, const QString &owner);
    void nameVanished(const QString &name);
    void nameOwnerChanged(const QString &name, const QString &oldOwner, const QString &newOwner);

private:
    QDBusConnection connection() const;
    void restart();
    void onOwnerChanged(const QString &name, const QString &oldOwner, const QString &newOwner);
    bool inNamespace(const QString &name) const;

    DBusWatch::Bus m_bus = DBusWatch::SessionBus;
    QString m_namespace;
    bool m_enabled = true;
    bool m_complete = false;
    QDBusServiceWatcher *m_watcher = nullptr;
    QVariantMap m_names;
    quint64 m_generation = 0;
};

} // namespace Eyot
