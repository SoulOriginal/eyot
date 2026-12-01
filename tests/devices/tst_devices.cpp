// SPDX-License-Identifier: GPL-3.0-or-later
//
// ObjectManagerWatch on a private session bus against a fake object manager: the snapshot,
// interfaces added and removed, property changes (filtered by interface, invalidated ones read
// again), the service leaving and coming back, signals from impostors, and byte arrays as text.

#include "objectmanagerwatch.h"

#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusMessage>
#include <QDBusMetaType>
#include <QDBusObjectPath>
#include <QProcess>
#include <QSignalSpy>
#include <QTest>

using namespace Eyot;

typedef QMap<QString, QVariantMap> InterfaceMap;
typedef QMap<QDBusObjectPath, InterfaceMap> ObjectMap;
Q_DECLARE_METATYPE(InterfaceMap)
Q_DECLARE_METATYPE(ObjectMap)

namespace {

const QString kService = QStringLiteral("org.example.Devices");
const QString kRoot = QStringLiteral("/org/example");
const QString kDevice = QStringLiteral("org.example.Device1");
const QString kOther = QStringLiteral("org.example.Other1");

} // namespace

// The object manager of the fake service.
class FakeManager : public QObject
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.freedesktop.DBus.ObjectManager")

public:
    ObjectMap objects;

public Q_SLOTS:
    ObjectMap GetManagedObjects() { return objects; }

Q_SIGNALS:
    void InterfacesAdded(const QDBusObjectPath &path, const InterfaceMap &interfaces);
    void InterfacesRemoved(const QDBusObjectPath &path, const QStringList &interfaces);
};

// One object with a readable property, for Properties.Get after an invalidation.
class FakeDevice : public QObject
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.example.Device1")
    Q_PROPERTY(int Level READ level)

public:
    int level() const { return 42; }
};

class TestDevices : public QObject
{
    Q_OBJECT

private:
    QProcess m_daemon;
    QString m_address;

    static QDBusConnection client(const QString &name)
    {
        return QDBusConnection::connectToBus(QString::fromUtf8(qgetenv("DBUS_SESSION_BUS_ADDRESS")), name);
    }

    static ObjectMap initialObjects()
    {
        ObjectMap o;
        o.insert(QDBusObjectPath(kRoot + QStringLiteral("/dev1")),
                 {{kDevice, {{QStringLiteral("Name"), QStringLiteral("first")}, {QStringLiteral("Connected"), false}}},
                  {kOther, {{QStringLiteral("Noise"), 1}}}});
        o.insert(QDBusObjectPath(kRoot + QStringLiteral("/other")), {{kOther, {{QStringLiteral("Noise"), 2}}}});
        return o;
    }

    static void emitProperties(QDBusConnection &bus, const QString &path, const QString &iface,
                               const QVariantMap &changed, const QStringList &invalidated = {})
    {
        QDBusMessage m = QDBusMessage::createSignal(path, QStringLiteral("org.freedesktop.DBus.Properties"),
                                                    QStringLiteral("PropertiesChanged"));
        m << iface << changed << invalidated;
        QVERIFY(bus.send(m));
    }

    static void start(ObjectManagerWatch &watch)
    {
        watch.classBegin();
        watch.setBus(ObjectManagerWatch::SessionBus);
        watch.setService(kService);
        watch.setPath(kRoot);
        watch.setInterfaces({kDevice});
        watch.componentComplete();
    }

private Q_SLOTS:
    void initTestCase()
    {
        qDBusRegisterMetaType<InterfaceMap>();
        qDBusRegisterMetaType<ObjectMap>();
        // Never the user's session bus: our own daemon, no activation.
        m_daemon.setProgram(QStringLiteral("dbus-daemon"));
        m_daemon.setArguments({QStringLiteral("--config-file=" EYOT_TEST_BUS_CONFIG), QStringLiteral("--nofork"),
                               QStringLiteral("--print-address=1")});
        m_daemon.start();
        if (!m_daemon.waitForStarted(5000))
            QSKIP("dbus-daemon is not available");
        QVERIFY(m_daemon.waitForReadyRead(5000));
        m_address = QString::fromUtf8(m_daemon.readLine()).trimmed();
        QVERIFY(!m_address.isEmpty());
        qputenv("DBUS_SESSION_BUS_ADDRESS", m_address.toUtf8());
        qputenv("DBUS_SYSTEM_BUS_ADDRESS", "unix:path=/nonexistent/eyot-test");
        QVERIFY(QDBusConnection::sessionBus().isConnected());
    }

    void cleanupTestCase()
    {
        if (m_daemon.state() != QProcess::NotRunning) {
            m_daemon.terminate();
            m_daemon.waitForFinished(5000);
        }
    }

    void followsObjects()
    {
        QDBusConnection service = client(QStringLiteral("service-a"));
        QVERIFY(service.isConnected());
        FakeManager manager;
        manager.objects = initialObjects();
        FakeDevice device;
        QVERIFY(service.registerObject(kRoot, &manager, QDBusConnection::ExportAllSlots | QDBusConnection::ExportAllSignals));
        QVERIFY(service.registerObject(kRoot + QStringLiteral("/dev1"), &device,
                                       QDBusConnection::ExportAllProperties));
        QVERIFY(service.registerService(kService));

        ObjectManagerWatch watch;
        QSignalSpy reset(&watch, &ObjectManagerWatch::reset);
        QSignalSpy added(&watch, &ObjectManagerWatch::interfacesAdded);
        QSignalSpy removed(&watch, &ObjectManagerWatch::interfacesRemoved);
        QSignalSpy changed(&watch, &ObjectManagerWatch::propertiesChanged);
        start(watch);

        // The snapshot, limited to the interfaces of interest.
        QTRY_COMPARE(reset.count(), 1);
        QVERIFY(watch.ready());
        QCOMPARE(watch.owner(), service.baseService());
        QVariantMap all = reset.at(0).at(0).toMap();
        QCOMPARE(all.keys(), QStringList{kRoot + QStringLiteral("/dev1")});
        QVariantMap dev1 = all.value(kRoot + QStringLiteral("/dev1")).toMap();
        QCOMPARE(dev1.keys(), QStringList{kDevice});
        QCOMPARE(dev1.value(kDevice).toMap().value(QStringLiteral("Name")).toString(), QStringLiteral("first"));

        // A property of the watched interface.
        emitProperties(service, kRoot + QStringLiteral("/dev1"), kDevice, {{QStringLiteral("Connected"), true}});
        QTRY_COMPARE(changed.count(), 1);
        QCOMPARE(changed.at(0).at(0).toString(), kRoot + QStringLiteral("/dev1"));
        QCOMPARE(changed.at(0).at(1).toString(), kDevice);
        QCOMPARE(changed.at(0).at(2).toMap().value(QStringLiteral("Connected")).toBool(), true);
        QCOMPARE(watch.objects().value(kRoot + QStringLiteral("/dev1")).toMap().value(kDevice).toMap()
                     .value(QStringLiteral("Connected")).toBool(), true);

        // Other interfaces, unknown paths and paths outside the manager are not reported.
        emitProperties(service, kRoot + QStringLiteral("/dev1"), kOther, {{QStringLiteral("Noise"), 3}});
        emitProperties(service, kRoot + QStringLiteral("/nobody"), kDevice, {{QStringLiteral("Connected"), true}});
        emitProperties(service, QStringLiteral("/elsewhere/dev1"), kDevice, {{QStringLiteral("Connected"), true}});
        // An invalidated property is read again.
        emitProperties(service, kRoot + QStringLiteral("/dev1"), kDevice, {}, {QStringLiteral("Level")});
        QTRY_COMPARE(changed.count(), 3);
        QCOMPARE(changed.at(1).at(3).toStringList(), QStringList{QStringLiteral("Level")});
        QCOMPARE(changed.at(2).at(2).toMap().value(QStringLiteral("Level")).toInt(), 42);

        // Interfaces added: only the watched ones.
        Q_EMIT manager.InterfacesAdded(QDBusObjectPath(kRoot + QStringLiteral("/dev2")),
                                       {{kDevice, {{QStringLiteral("Name"), QStringLiteral("second")}}},
                                        {kOther, {{QStringLiteral("Noise"), 4}}}});
        Q_EMIT manager.InterfacesAdded(QDBusObjectPath(kRoot + QStringLiteral("/other2")), {{kOther, {}}});
        QTRY_COMPARE(added.count(), 1);
        QCOMPARE(added.at(0).at(0).toString(), kRoot + QStringLiteral("/dev2"));
        QCOMPARE(added.at(0).at(1).toMap().keys(), QStringList{kDevice});
        QVERIFY(watch.objects().contains(kRoot + QStringLiteral("/dev2")));

        // Signals of the same shape from another connection are not the service's.
        QDBusConnection impostor = client(QStringLiteral("impostor"));
        emitProperties(impostor, kRoot + QStringLiteral("/dev2"), kDevice, {{QStringLiteral("Name"), QStringLiteral("fake")}});

        // Interfaces removed: the object goes with its last watched interface.
        Q_EMIT manager.InterfacesRemoved(QDBusObjectPath(kRoot + QStringLiteral("/dev2")), {kOther});
        Q_EMIT manager.InterfacesRemoved(QDBusObjectPath(kRoot + QStringLiteral("/dev2")), {kDevice, kOther});
        QTRY_COMPARE(removed.count(), 1);
        QCOMPARE(removed.at(0).at(1).toStringList(), QStringList{kDevice});
        QVERIFY(!watch.objects().contains(kRoot + QStringLiteral("/dev2")));
        QCOMPARE(changed.count(), 3);
        QCOMPARE(added.count(), 1);

        // The service leaves: an empty set; it comes back: the whole set again.
        QVERIFY(service.unregisterService(kService));
        QTRY_COMPARE(reset.count(), 2);
        QVERIFY(reset.at(1).at(0).toMap().isEmpty());
        QVERIFY(!watch.ready());
        QVERIFY(watch.objects().isEmpty());
        QVERIFY(service.registerService(kService));
        QTRY_COMPARE(reset.count(), 3);
        QVERIFY(watch.ready());
        QVERIFY(reset.at(2).at(0).toMap().contains(kRoot + QStringLiteral("/dev1")));

        // Turned off: nothing is held or reported.
        watch.setEnabled(false);
        QTRY_COMPARE(reset.count(), 4);
        QVERIFY(watch.objects().isEmpty());
        emitProperties(service, kRoot + QStringLiteral("/dev1"), kDevice, {{QStringLiteral("Connected"), false}});
        QTest::qWait(150);
        QCOMPARE(changed.count(), 3);
        watch.setEnabled(true);
        QTRY_COMPARE(reset.count(), 5);

        QVERIFY(service.unregisterService(kService));
        service.unregisterObject(kRoot + QStringLiteral("/dev1"));
        service.unregisterObject(kRoot);
        QDBusConnection::disconnectFromBus(QStringLiteral("impostor"));
        QDBusConnection::disconnectFromBus(QStringLiteral("service-a"));
    }

    void serviceAppearingLater()
    {
        ObjectManagerWatch watch;
        QSignalSpy reset(&watch, &ObjectManagerWatch::reset);
        start(watch);
        QTest::qWait(150);
        QCOMPARE(reset.count(), 0);
        QVERIFY(!watch.ready());

        QDBusConnection service = client(QStringLiteral("service-b"));
        FakeManager manager;
        manager.objects = initialObjects();
        QVERIFY(service.registerObject(kRoot, &manager, QDBusConnection::ExportAllSlots | QDBusConnection::ExportAllSignals));
        QVERIFY(service.registerService(kService));
        QTRY_COMPARE(reset.count(), 1);
        QCOMPARE(reset.at(0).at(0).toMap().size(), 1);

        QVERIFY(service.unregisterService(kService));
        service.unregisterObject(kRoot);
        QDBusConnection::disconnectFromBus(QStringLiteral("service-b"));
    }

    void failingManagerIsReported()
    {
        // A service without an object manager at the path.
        QDBusConnection service = client(QStringLiteral("service-c"));
        QVERIFY(service.registerService(kService));
        ObjectManagerWatch watch;
        QSignalSpy reset(&watch, &ObjectManagerWatch::reset);
        start(watch);
        QTRY_VERIFY(!watch.error().isEmpty());
        QVERIFY(!watch.ready());
        QCOMPARE(reset.count(), 0);
        QVERIFY(service.unregisterService(kService));
        QDBusConnection::disconnectFromBus(QStringLiteral("service-c"));
    }

    void bytesAsText()
    {
        QCOMPARE(ObjectManagerWatch::bytesToText(QByteArray("/run/media/user/STICK\0", 22)).toString(),
                 QStringLiteral("/run/media/user/STICK"));
        const QVariant nested = QVariantMap{{QStringLiteral("MountPoints"),
                                             QVariantList{QByteArray("/a\0", 3), QByteArray("/b c")}},
                                            {QStringLiteral("Size"), 7}};
        const QVariantMap out = ObjectManagerWatch::bytesToText(nested).toMap();
        QCOMPARE(out.value(QStringLiteral("MountPoints")).toList().value(0).toString(), QStringLiteral("/a"));
        QCOMPARE(out.value(QStringLiteral("MountPoints")).toList().value(1).toString(), QStringLiteral("/b c"));
        QCOMPARE(out.value(QStringLiteral("Size")).toInt(), 7);
    }
};

QTEST_GUILESS_MAIN(TestDevices)
#include "tst_devices.moc"
