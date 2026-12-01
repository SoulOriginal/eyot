// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QDBusConnection>
#include <QDBusMessage>
#include <QObject>
#include <QQmlParserStatus>
#include <QStringList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class QDBusServiceWatcher;

namespace Eyot {

// Follows the objects of a service that implements org.freedesktop.DBus.ObjectManager
// (BlueZ, UDisks2), limited to the interfaces a source cares about:
//
//   ObjectManagerWatch {
//       bus: ObjectManagerWatch.SystemBus
//       service: "org.bluez"
//       path: "/"                                   // where the object manager lives
//       interfaces: ["org.bluez.Device1", "org.bluez.Battery1"]
//       onReset: objects => ...                     // {path: {interface: {property: value}}}
//       onInterfacesAdded: (path, interfaces) => ...
//       onInterfacesRemoved: (path, names) => ...
//       onPropertiesChanged: (path, interfaceName, changed, invalidated) => ...
//   }
//
// Event-driven only: InterfacesAdded and InterfacesRemoved on the manager's path,
// PropertiesChanged from the service with one arg0 match rule per interface (so the
// bus daemon does not wake the host for other interfaces), and the owner of the
// name through NameOwnerChanged. Whenever the owner (re)appears, the full set is
// read once with an asynchronous GetManagedObjects and handed over with `reset`;
// signals that arrive before that reply are already part of it and are dropped.
// When the owner leaves, `reset` reports an empty set. Values are demarshalled as
// by DBusWatch; with `bytesAsText`, byte arrays (UDisks2's file paths, `ay` and
// `aay`) become strings without their terminating NUL.
class ObjectManagerWatch : public QObject, public QQmlParserStatus
{
    Q_OBJECT
    Q_INTERFACES(QQmlParserStatus)
    QML_ELEMENT

    Q_PROPERTY(Bus bus READ bus WRITE setBus NOTIFY busChanged)
    Q_PROPERTY(QString service READ service WRITE setService NOTIFY serviceChanged)
    Q_PROPERTY(QString path READ path WRITE setPath NOTIFY pathChanged)
    Q_PROPERTY(QStringList interfaces READ interfaces WRITE setInterfaces NOTIFY interfacesChanged)
    Q_PROPERTY(bool bytesAsText READ bytesAsText WRITE setBytesAsText NOTIFY bytesAsTextChanged)
    Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged)
    Q_PROPERTY(int timeout READ timeout WRITE setTimeout NOTIFY timeoutChanged)
    Q_PROPERTY(QString owner READ owner NOTIFY ownerChanged)
    // The owner is on the bus and its objects have been read.
    Q_PROPERTY(bool ready READ ready NOTIFY readyChanged)
    Q_PROPERTY(QVariantMap objects READ objects NOTIFY objectsChanged)
    // The last failed GetManagedObjects ("" after a success).
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)

public:
    enum Bus { SessionBus, SystemBus };
    Q_ENUM(Bus)

    explicit ObjectManagerWatch(QObject *parent = nullptr);
    ~ObjectManagerWatch() override;

    Bus bus() const { return m_bus; }
    void setBus(Bus bus);
    QString service() const { return m_service; }
    void setService(const QString &service);
    QString path() const { return m_path; }
    void setPath(const QString &path);
    QStringList interfaces() const { return m_interfaces; }
    void setInterfaces(const QStringList &interfaces);
    bool bytesAsText() const { return m_bytesAsText; }
    void setBytesAsText(bool on);
    bool enabled() const { return m_enabled; }
    void setEnabled(bool enabled);
    int timeout() const { return m_timeout; }
    void setTimeout(int ms);
    QString owner() const { return m_owner; }
    bool ready() const { return m_ready; }
    QVariantMap objects() const { return m_objects; }
    QString error() const { return m_error; }

    // Reads the whole set again (GetManagedObjects) and reports it with `reset`.
    Q_INVOKABLE void refresh();

    void classBegin() override;
    void componentComplete() override;

    // Byte arrays → text, recursively (exposed for the unit tests).
    static QVariant bytesToText(const QVariant &value);

Q_SIGNALS:
    void busChanged();
    void serviceChanged();
    void pathChanged();
    void interfacesChanged();
    void bytesAsTextChanged();
    void enabledChanged();
    void timeoutChanged();
    void ownerChanged();
    void readyChanged();
    void objectsChanged();
    void errorChanged();
    void reset(const QVariantMap &objects);
    void interfacesAdded(const QString &path, const QVariantMap &interfaces);
    void interfacesRemoved(const QString &path, const QStringList &interfaces);
    void propertiesChanged(const QString &path, const QString &interfaceName, const QVariantMap &changed,
                           const QStringList &invalidated);

private Q_SLOTS:
    void onInterfacesAdded(const QDBusMessage &message);
    void onInterfacesRemoved(const QDBusMessage &message);
    void onPropertiesChanged(const QDBusMessage &message);

private:
    QDBusConnection connection() const;
    void restart();
    void subscribe();
    void unsubscribe();
    void setOwner(const QString &owner);
    void setReady(bool ready);
    void setError(const QString &error);
    void fetchAll();
    void fetchProperty(const QString &path, const QString &interfaceName, const QString &name);
    QVariant convert(const QVariant &value) const;
    // {interface: {property: value}} limited to the interfaces of interest.
    QVariantMap wanted(const QVariant &interfaces) const;

    Bus m_bus = SystemBus;
    QString m_service;
    QString m_path = QStringLiteral("/");
    QStringList m_interfaces;
    bool m_bytesAsText = false;
    bool m_enabled = true;
    int m_timeout = 10000;
    bool m_complete = false;
    bool m_subscribed = false;
    QStringList m_propertyMatches;
    QDBusServiceWatcher *m_ownerWatcher = nullptr;
    QString m_owner;
    bool m_ready = false;
    QString m_error;
    QVariantMap m_objects;
    quint64 m_generation = 0;
};

} // namespace Eyot
