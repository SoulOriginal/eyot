// SPDX-License-Identifier: GPL-3.0-or-later
//
// The network source on a bus: qml/sources/network/Network.qml with the
// host's DBusWatch against a fake NetworkManager on a private bus that stands in for the
// system bus (our own dbus-daemon with tests/dbus/session.conf, no activation). Checks the
// wiring: the manager's properties, one watch per active connection, StateChanged reasons,
// the access point read with a byte-array SSID, the wired device's carrier, connections
// that are not ours dropping their watch, and the daemon leaving and coming back. The rules
// themselves are tested in tests/logic/tst_network_*.qml. Invented data only.

#include "dbuswatch.h"

#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QDBusVirtualObject>
#include <QProcess>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QTest>

using namespace Eyot;

namespace {

const QString kService = QStringLiteral("org.freedesktop.NetworkManager");
const QString kRoot = QStringLiteral("/org/freedesktop/NetworkManager");
const QString kManager = QStringLiteral("org.freedesktop.NetworkManager");
const QString kActive = QStringLiteral("org.freedesktop.NetworkManager.Connection.Active");
const QString kAccessPoint = QStringLiteral("org.freedesktop.NetworkManager.AccessPoint");
const QString kWired = QStringLiteral("org.freedesktop.NetworkManager.Device.Wired");
const QString kProperties = QStringLiteral("org.freedesktop.DBus.Properties");

QString ac(int n)
{
    return kRoot + QStringLiteral("/ActiveConnection/") + QString::number(n);
}

QString device(int n)
{
    return kRoot + QStringLiteral("/Devices/") + QString::number(n);
}

QString accessPoint(int n)
{
    return kRoot + QStringLiteral("/AccessPoint/") + QString::number(n);
}

QVariant paths(const QStringList &list)
{
    QList<QDBusObjectPath> out;
    for (const QString &p : list)
        out.append(QDBusObjectPath(p));
    return QVariant::fromValue(out);
}

// A NetworkManager stand-in: objects are (path, interface) → properties, served through
// org.freedesktop.DBus.Properties; changes are announced with PropertiesChanged.
class FakeNetworkManager : public QDBusVirtualObject
{
public:
    QHash<QString, QHash<QString, QVariantMap>> objects;
    QDBusConnection bus = QDBusConnection(QString());
    int getAllCalls = 0;

    QString introspect(const QString &) const override
    {
        return QString();
    }

    bool handleMessage(const QDBusMessage &message, const QDBusConnection &connection) override
    {
        if (message.interface() != kProperties)
            return false;
        const QList<QVariant> args = message.arguments();
        const auto object = objects.constFind(message.path());
        if (object == objects.cend() || args.isEmpty() || !object->contains(args.at(0).toString())) {
            connection.send(message.createErrorReply(QStringLiteral("org.freedesktop.DBus.Error.UnknownObject"),
                                                     QStringLiteral("no such object")));
            return true;
        }
        const QVariantMap props = object->value(args.at(0).toString());
        if (message.member() == QLatin1String("GetAll")) {
            ++getAllCalls;
            connection.send(message.createReply(QVariant::fromValue(props)));
        } else if (message.member() == QLatin1String("Get") && args.size() > 1) {
            connection.send(message.createReply(QVariant::fromValue(QDBusVariant(props.value(args.at(1).toString())))));
        } else {
            return false;
        }
        return true;
    }

    void set(const QString &path, const QString &iface, const QVariantMap &changes, bool announce = true)
    {
        QVariantMap &props = objects[path][iface];
        for (auto it = changes.cbegin(); it != changes.cend(); ++it)
            props.insert(it.key(), it.value());
        if (!announce)
            return;
        QDBusMessage signal = QDBusMessage::createSignal(path, kProperties, QStringLiteral("PropertiesChanged"));
        signal << iface << changes << QStringList();
        bus.send(signal);
    }

    void remove(const QString &path)
    {
        objects.remove(path);
    }

    void stateChanged(const QString &path, uint state, uint reason)
    {
        QDBusMessage signal = QDBusMessage::createSignal(path, kActive, QStringLiteral("StateChanged"));
        signal << state << reason;
        bus.send(signal);
    }
};

QVariantMap manager(const QStringList &active, uint state = 70, uint connectivity = 4)
{
    return {
        {QStringLiteral("State"), state},
        {QStringLiteral("Connectivity"), connectivity},
        {QStringLiteral("NetworkingEnabled"), true},
        {QStringLiteral("WirelessEnabled"), true},
        {QStringLiteral("WirelessHardwareEnabled"), true},
        {QStringLiteral("WwanEnabled"), true},
        {QStringLiteral("WwanHardwareEnabled"), true},
        {QStringLiteral("RadioFlags"), uint(1)},
        {QStringLiteral("ActiveConnections"), paths(active)},
        {QStringLiteral("PrimaryConnection"), QVariant::fromValue(QDBusObjectPath(active.value(0, QStringLiteral("/"))))},
        {QStringLiteral("ConnectivityCheckUri"), QStringLiteral("http://check.example.org/online.txt")},
    };
}

QVariantMap connection(const QString &type, const QString &id, uint state, const QString &devicePath,
                       const QString &specific = QStringLiteral("/"), uint flags = 0)
{
    return {
        {QStringLiteral("Id"), id},
        {QStringLiteral("Uuid"), QStringLiteral("u-") + id},
        {QStringLiteral("Type"), type},
        {QStringLiteral("State"), state},
        {QStringLiteral("StateFlags"), flags},
        {QStringLiteral("Vpn"), type == QLatin1String("vpn")},
        {QStringLiteral("Devices"), paths({devicePath})},
        {QStringLiteral("SpecificObject"), QVariant::fromValue(QDBusObjectPath(specific))},
    };
}

} // namespace

class TestNetwork : public QObject
{
    Q_OBJECT

private:
    QProcess m_daemon;
    QString m_address;
    FakeNetworkManager m_nm;
    QDBusConnection m_nmBus = QDBusConnection(QString());
    QQmlEngine *m_engine = nullptr;
    QObject *m_harness = nullptr;
    QObject *m_source = nullptr;

    QVariantList calls() const
    {
        return m_harness->property("calls").toList();
    }

    QStringList titles(const QString &op) const
    {
        QStringList out;
        for (const QVariant &c : calls()) {
            const QVariantMap m = c.toMap();
            if (m.value(QStringLiteral("op")).toString() == op)
                out.append(m.value(QStringLiteral("props")).toMap().value(QStringLiteral("title")).toString());
        }
        return out;
    }

    QVariantMap lastProps(const QString &op) const
    {
        QVariantMap out;
        for (const QVariant &c : calls()) {
            const QVariantMap m = c.toMap();
            if (m.value(QStringLiteral("op")).toString() == op)
                out = m.value(QStringLiteral("props")).toMap();
        }
        return out;
    }

    QVariantMap networkStatus() const
    {
        return m_source->property("environment").toMap().value(QStringLiteral("status")).toMap()
            .value(QStringLiteral("network")).toMap();
    }

    void startNm()
    {
        m_nmBus = QDBusConnection::connectToBus(m_address, QStringLiteral("fake-nm"));
        QVERIFY(m_nmBus.isConnected());
        m_nm.bus = m_nmBus;
        QVERIFY(m_nmBus.registerVirtualObject(kRoot, &m_nm, QDBusConnection::SubPath));
        QVERIFY(m_nmBus.registerService(kService));
    }

    void stopNm()
    {
        m_nmBus.unregisterService(kService);
        m_nmBus.unregisterObject(kRoot);
        QDBusConnection::disconnectFromBus(QStringLiteral("fake-nm"));
    }

    void createSource()
    {
        QQmlComponent component(m_engine, QUrl::fromLocalFile(QStringLiteral(EYOT_NETWORK_TEST_DIR "/harness.qml")));
        m_harness = component.create();
        if (!m_harness)
            qWarning() << component.errors();
        QVERIFY(m_harness);
        m_source = m_harness->property("source").value<QObject *>();
        QVERIFY(m_source);
    }

    void destroySource()
    {
        delete m_harness;
        m_harness = nullptr;
        m_source = nullptr;
    }

    // Moves the source's clock on and lets its settle timer's work happen at once.
    void advance(int ms)
    {
        m_harness->setProperty("offset", m_harness->property("offset").toDouble() + ms);
        QMetaObject::invokeMethod(m_source, "tick");
    }

    void baseline()
    {
        // A wired connection that is up, with its device's carrier.
        m_nm.objects.clear();
        m_nm.set(kRoot, kManager, manager({ac(1)}), false);
        m_nm.set(ac(1), kActive, connection(QStringLiteral("802-3-ethernet"), QStringLiteral("Wired connection 1"), 2,
                                            device(1)), false);
        m_nm.set(device(1), kWired, {{QStringLiteral("Carrier"), true}, {QStringLiteral("Speed"), uint(1000)}}, false);
    }

private Q_SLOTS:
    void initTestCase()
    {
        // Never the machine's buses: our own daemon stands in for the system bus (and the
        // session bus, which nothing here should use).
        m_daemon.setProgram(QStringLiteral("dbus-daemon"));
        m_daemon.setArguments({QStringLiteral("--config-file=" EYOT_TEST_BUS_CONFIG), QStringLiteral("--nofork"),
                               QStringLiteral("--print-address=1")});
        m_daemon.start();
        if (!m_daemon.waitForStarted(5000))
            QSKIP("dbus-daemon is not available");
        QVERIFY(m_daemon.waitForReadyRead(5000));
        m_address = QString::fromUtf8(m_daemon.readLine()).trimmed();
        QVERIFY(!m_address.isEmpty());
        qputenv("DBUS_SYSTEM_BUS_ADDRESS", m_address.toUtf8());
        qputenv("DBUS_SESSION_BUS_ADDRESS", m_address.toUtf8());
        QVERIFY(QDBusConnection::systemBus().isConnected());

        qmlRegisterType<DBusWatch>("Eyot.Host", 1, 0, "DBusWatch");
        m_engine = new QQmlEngine(this);
    }

    void cleanupTestCase()
    {
        destroySource();
        delete m_engine;
        m_engine = nullptr;
        if (m_daemon.state() != QProcess::NotRunning) {
            m_daemon.terminate();
            m_daemon.waitForFinished(5000);
        }
    }

    void init()
    {
        baseline();
        startNm();
        createSource();
        // The start is read silently.
        QTRY_VERIFY(networkStatus().value(QStringLiteral("wired")).toBool());
        QCOMPARE(calls().size(), 0);
    }

    void cleanup()
    {
        destroySource();
        stopNm();
    }

    void wifiConnectsWithTheAccessPointsName()
    {
        m_nm.set(accessPoint(7), kAccessPoint,
                 {{QStringLiteral("Ssid"), QByteArray("Harbour \xe2\x9a\x93")}, {QStringLiteral("Strength"), QVariant::fromValue(uchar(72))}},
                 false);
        m_nm.set(ac(2), kActive, connection(QStringLiteral("802-11-wireless"), QStringLiteral("Harbour profile"), 1,
                                            device(2), accessPoint(7)), false);
        m_nm.set(kRoot, kManager, {{QStringLiteral("ActiveConnections"), paths({ac(1), ac(2)})}});
        QTRY_VERIFY(m_source->property("connections").toMap().contains(ac(2)));
        QTest::qWait(100);
        QCOMPARE(calls().size(), 0);                                   // still activating
        m_nm.set(ac(2), kActive, {{QStringLiteral("State"), uint(2)}});
        m_nm.stateChanged(ac(2), 2, 1);
        QTRY_COMPARE(titles(QStringLiteral("flash")), QStringList{QStringLiteral("Connected to Harbour ⚓")});
        QCOMPARE(lastProps(QStringLiteral("flash")).value(QStringLiteral("subtitle")).toString(),
                 QStringLiteral("Wi-Fi · signal 72 %"));
        QTRY_VERIFY(networkStatus().value(QStringLiteral("wifi")).toBool());
    }

    void cableUnplugged()
    {
        m_nm.set(device(1), kWired, {{QStringLiteral("Carrier"), false}});
        // the real settle timer runs
        QTRY_COMPARE_WITH_TIMEOUT(titles(QStringLiteral("flash")), QStringList{QStringLiteral("Cable unplugged")}, 5000);
        // NetworkManager gives up later: nothing more
        m_nm.stateChanged(ac(1), 4, 3);
        m_nm.set(ac(1), kActive, {{QStringLiteral("State"), uint(4)}});
        m_nm.remove(ac(1));
        m_nm.set(kRoot, kManager, {{QStringLiteral("ActiveConnections"), paths({})}});
        QTest::qWait(1500);
        QCOMPARE(titles(QStringLiteral("flash")).size(), 1);
        QTRY_COMPARE(m_source->property("paths").value<QObject *>()->property("count").toInt(), 0);
    }

    void vpnFailureReason()
    {
        m_nm.set(ac(3), kActive, connection(QStringLiteral("vpn"), QStringLiteral("Office"), 1, device(1)), false);
        m_nm.set(kRoot, kManager, {{QStringLiteral("ActiveConnections"), paths({ac(1), ac(3)})}});
        QTRY_VERIFY(m_source->property("connections").toMap().contains(ac(3)));
        m_nm.stateChanged(ac(3), 4, 10);                               // login failed
        m_nm.set(ac(3), kActive, {{QStringLiteral("State"), uint(4)}});
        QTRY_COMPARE(titles(QStringLiteral("flash")), QStringList{QStringLiteral("VPN connection failed")});
        QCOMPARE(lastProps(QStringLiteral("flash")).value(QStringLiteral("subtitle")).toString(),
                 QStringLiteral("Office · Sign-in failed"));
    }

    void airplaneMode()
    {
        m_nm.set(kRoot, kManager, {{QStringLiteral("WirelessEnabled"), false}});
        m_nm.set(kRoot, kManager, {{QStringLiteral("WwanEnabled"), false}});
        QTRY_COMPARE_WITH_TIMEOUT(titles(QStringLiteral("flash")), QStringList{QStringLiteral("Airplane mode on")}, 5000);
        QTRY_VERIFY(networkStatus().value(QStringLiteral("airplane")).toBool());
    }

    void noInternet()
    {
        m_nm.set(kRoot, kManager, {{QStringLiteral("State"), uint(60)}, {QStringLiteral("Connectivity"), uint(3)}});
        QTRY_VERIFY(networkStatus().value(QStringLiteral("limited")).toBool());
        QCOMPARE(titles(QStringLiteral("show")).size(), 0);            // the grace period
        advance(6000);
        QCOMPARE(titles(QStringLiteral("show")), QStringList{QStringLiteral("No internet")});
        m_nm.set(kRoot, kManager, {{QStringLiteral("State"), uint(70)}, {QStringLiteral("Connectivity"), uint(4)}});
        QTRY_VERIFY(!networkStatus().value(QStringLiteral("limited")).toBool());
        bool ended = false;
        for (const QVariant &c : calls())
            ended = ended || c.toMap().value(QStringLiteral("op")).toString() == QLatin1String("end");
        QVERIFY(ended);
    }

    void connectionsThatAreNotOursDropTheirWatch()
    {
        m_nm.set(ac(4), kActive, connection(QStringLiteral("bridge"), QStringLiteral("br-demo"), 2, device(4)), false);
        m_nm.set(ac(5), kActive, connection(QStringLiteral("802-3-ethernet"), QStringLiteral("veth-demo"), 2, device(5),
                                            QStringLiteral("/"), 0x80), false);
        m_nm.set(kRoot, kManager, {{QStringLiteral("ActiveConnections"), paths({ac(1), ac(4), ac(5)})}});
        QObject *watches = m_source->property("watches").value<QObject *>();
        QVERIFY(watches);
        QTRY_COMPARE(watches->property("count").toInt(), 3);
        int ignored = 0;
        QTRY_VERIFY_WITH_TIMEOUT(([&] {
            ignored = 0;
            for (int i = 0; i < 3; ++i) {
                QObject *o = nullptr;
                QMetaObject::invokeMethod(watches, "objectAt", Q_RETURN_ARG(QObject *, o), Q_ARG(int, i));
                if (o && o->property("ignored").toBool())
                    ++ignored;
            }
            return ignored == 2;
        }()), 5000);
        // their changes wake nothing
        m_nm.set(ac(4), kActive, {{QStringLiteral("State"), uint(3)}});
        m_nm.set(kRoot, kManager, {{QStringLiteral("ActiveConnections"), paths({ac(1)})}});
        QTest::qWait(1500);
        QCOMPARE(calls().size(), 0);
    }

    void daemonLeavesAndComesBack()
    {
        m_nm.set(kRoot, kManager, {{QStringLiteral("State"), uint(60)}, {QStringLiteral("Connectivity"), uint(3)}});
        QTRY_VERIFY(networkStatus().value(QStringLiteral("limited")).toBool());
        advance(6000);
        QCOMPARE(titles(QStringLiteral("show")).size(), 1);
        stopNm();
        QTRY_VERIFY(m_source->property("environment").toMap().isEmpty());
        QCOMPARE(m_source->property("paths").value<QObject *>()->property("count").toInt(), 0);
        // back with a VPN up: a new start, silent
        m_nm.set(kRoot, kManager, manager({ac(1), ac(6)}), false);
        m_nm.set(ac(6), kActive, connection(QStringLiteral("wireguard"), QStringLiteral("Tunnel"), 2, device(6)), false);
        const int before = calls().size();
        startNm();
        QTRY_VERIFY(networkStatus().value(QStringLiteral("vpn")).toBool());
        QTest::qWait(1000);
        QCOMPARE(calls().size(), before);
    }
};

QTEST_GUILESS_MAIN(TestNetwork)
#include "tst_network.moc"
