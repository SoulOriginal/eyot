// SPDX-License-Identifier: GPL-3.0-or-later
//
// The panel widget's interface (io.github.eyotisland.Eyot1.Panel) on a private session
// bus: anchors per connection, their checks and limits, release, owners leaving the bus, the
// requests to the host and the properties with their PropertiesChanged.

#include "panelservice.h"

#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusMessage>
#include <QDBusReply>
#include <QDBusVariant>
#include <QProcess>
#include <QSignalSpy>
#include <QTest>

using namespace Eyot;

namespace {

const QString kService = QStringLiteral("io.github.eyotisland.Test");
const QString kPath = QStringLiteral(EYOT_DBUS_PATH "/Panel");
const QString kInterface = QStringLiteral(EYOT_DBUS_INTERFACE ".Panel");
const QString kErrors = QStringLiteral(EYOT_DBUS_INTERFACE ".Error.");

QVariantMap place(int x, const QString &edge = QStringLiteral("top"))
{
    return {{QStringLiteral("x"), x},
            {QStringLiteral("y"), 4},
            {QStringLiteral("width"), 120},
            {QStringLiteral("height"), 26},
            {QStringLiteral("thickness"), 34},
            {QStringLiteral("edge"), edge},
            {QStringLiteral("screen"), QStringLiteral("Virtual-1")},
            {QStringLiteral("screenWidth"), 1920},
            {QStringLiteral("screenHeight"), 1200},
            {QStringLiteral("floating"), false}};
}

} // namespace

class TestPanel : public QObject
{
    Q_OBJECT

private:
    QProcess m_daemon;
    QString m_address;
    PanelService *m_service = nullptr;
    int m_clients = 0;

    QDBusConnection client()
    {
        return QDBusConnection::connectToBus(m_address, QStringLiteral("client%1").arg(++m_clients));
    }

    static QDBusMessage call(const QDBusConnection &bus, const QString &method, const QVariantList &args = {})
    {
        QDBusMessage m = QDBusMessage::createMethodCall(kService, kPath, kInterface, method);
        m.setArguments(args);
        return bus.call(m, QDBus::BlockWithGui, 5000);
    }

    static QVariant property(const QDBusConnection &bus, const QString &name)
    {
        QDBusMessage m = QDBusMessage::createMethodCall(kService, kPath, QStringLiteral("org.freedesktop.DBus.Properties"),
                                                        QStringLiteral("Get"));
        m.setArguments({kInterface, name});
        const QDBusMessage r = bus.call(m, QDBus::BlockWithGui, 5000);
        if (r.type() != QDBusMessage::ReplyMessage || r.arguments().isEmpty())
            return {};
        return r.arguments().at(0).value<QDBusVariant>().variant();
    }

private Q_SLOTS:
    void initTestCase()
    {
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

        QDBusConnection host = QDBusConnection::connectToBus(m_address, QStringLiteral("host"));
        QVERIFY(host.isConnected());
        m_service = new PanelService(this);
        QString error;
        QVERIFY2(m_service->exportOn(host, &error), qPrintable(error));
        QVERIFY(host.registerService(kService));
    }

    void cleanupTestCase()
    {
        delete m_service;
        m_service = nullptr;
        QDBusConnection::disconnectFromBus(QStringLiteral("host"));
        for (int i = 1; i <= m_clients; ++i)
            QDBusConnection::disconnectFromBus(QStringLiteral("client%1").arg(i));
        if (m_daemon.state() != QProcess::NotRunning) {
            m_daemon.terminate();
            m_daemon.waitForFinished(5000);
        }
    }

    void normaliseChecksTheDictionary()
    {
        QString error;
        QVariantMap a = PanelService::normalise(QStringLiteral("42"), place(900), &error);
        QVERIFY2(!a.isEmpty(), qPrintable(error));
        QCOMPARE(a.value(QStringLiteral("x")).toInt(), 900);
        QCOMPARE(a.value(QStringLiteral("edge")).toString(), QStringLiteral("top"));
        QCOMPARE(a.value(QStringLiteral("screenX")).toInt(), 0); // optional, defaults to 0

        QVariantMap p = place(10);
        p.insert(QStringLiteral("x"), 10.4); // whole doubles are rounded
        QCOMPARE(PanelService::normalise(QStringLiteral("a"), p, &error).value(QStringLiteral("x")).toInt(), 10);
        p.insert(QStringLiteral("x"), qQNaN());
        QVERIFY(PanelService::normalise(QStringLiteral("a"), p, &error).isEmpty());
        p = place(10);
        p.insert(QStringLiteral("x"), QStringLiteral("10"));
        QVERIFY(PanelService::normalise(QStringLiteral("a"), p, &error).isEmpty());
        p = place(10);
        p.remove(QStringLiteral("width"));
        QVERIFY(PanelService::normalise(QStringLiteral("a"), p, &error).isEmpty());
        QVERIFY(error.contains(QStringLiteral("width")));
        p = place(10);
        p.insert(QStringLiteral("width"), 0);
        QVERIFY(PanelService::normalise(QStringLiteral("a"), p, &error).isEmpty());
        QVERIFY(PanelService::normalise(QStringLiteral("a"), place(10, QStringLiteral("middle")), &error).isEmpty());
        QVERIFY(PanelService::normalise(QString(), place(10), &error).isEmpty());
        QVERIFY(PanelService::normalise(QStringLiteral("a b"), place(10), &error).isEmpty());
        QVERIFY(PanelService::normalise(QString(65, QLatin1Char('a')), place(10), &error).isEmpty());
        p = place(10);
        p.insert(QStringLiteral("floating"), 1);
        QVERIFY(PanelService::normalise(QStringLiteral("a"), p, &error).isEmpty());
        // clickThrough is a boolean, off unless given
        QCOMPARE(PanelService::normalise(QStringLiteral("a"), place(10), &error).value(QStringLiteral("clickThrough")),
                 QVariant(false));
        p = place(10);
        p.insert(QStringLiteral("clickThrough"), true);
        QCOMPARE(PanelService::normalise(QStringLiteral("a"), p, &error).value(QStringLiteral("clickThrough")),
                 QVariant(true));
        p.insert(QStringLiteral("clickThrough"), 1);
        QVERIFY(PanelService::normalise(QStringLiteral("a"), p, &error).isEmpty());
        QVERIFY(error.contains(QStringLiteral("clickThrough")));
        p = place(10);
        p.insert(QStringLiteral("futureKey"), QStringLiteral("ignored"));
        QVERIFY(!PanelService::normalise(QStringLiteral("a"), p, &error).contains(QStringLiteral("futureKey")));
    }

    void anchorsBelongToTheirConnection()
    {
        QSignalSpy changed(m_service, &PanelService::anchorsChanged);
        QString bName;
        {
        QDBusConnection a = client();
        QDBusConnection b = client();
        bName = QStringLiteral("client%1").arg(m_clients);

        QCOMPARE(call(a, QStringLiteral("SetAnchor"), {QStringLiteral("7"), place(900)}).type(),
                 QDBusMessage::ReplyMessage);
        QCOMPARE(call(b, QStringLiteral("SetAnchor"), {QStringLiteral("7"), place(100)}).type(),
                 QDBusMessage::ReplyMessage);
        QCOMPARE(m_service->anchors().size(), 2);
        QCOMPARE(changed.count(), 2);
        const QVariantMap first = m_service->anchors().at(0).toMap();
        QCOMPARE(first.value(QStringLiteral("owner")).toString(), a.baseService());
        QCOMPARE(first.value(QStringLiteral("id")).toString(), QStringLiteral("7"));
        QCOMPARE(first.value(QStringLiteral("x")).toInt(), 900);

        // moving keeps the order; the same place again changes nothing
        QCOMPARE(call(a, QStringLiteral("SetAnchor"), {QStringLiteral("7"), place(800)}).type(),
                 QDBusMessage::ReplyMessage);
        QCOMPARE(changed.count(), 3);
        QCOMPARE(m_service->anchors().at(0).toMap().value(QStringLiteral("x")).toInt(), 800);
        call(a, QStringLiteral("SetAnchor"), {QStringLiteral("7"), place(800)});
        QCOMPARE(changed.count(), 3);

        // the other connection cannot release it
        call(b, QStringLiteral("ReleaseAnchor"), {QStringLiteral("x")});
        QCOMPARE(m_service->anchors().size(), 2);
        QCOMPARE(call(a, QStringLiteral("ReleaseAnchor"), {QStringLiteral("7")}).type(), QDBusMessage::ReplyMessage);
        QCOMPARE(m_service->anchors().size(), 1);
        QCOMPARE(m_service->anchors().at(0).toMap().value(QStringLiteral("owner")).toString(), b.baseService());
        // releasing twice is not an error
        QCOMPARE(call(a, QStringLiteral("ReleaseAnchor"), {QStringLiteral("7")}).type(), QDBusMessage::ReplyMessage);

        QDBusConnection::disconnectFromBus(QStringLiteral("client%1").arg(m_clients - 1));
        }
        // the owner leaving the bus takes its anchors along
        QDBusConnection::disconnectFromBus(bName);
        QTRY_COMPARE(m_service->anchors().size(), 0);
    }

    void badCallsAreRejected()
    {
        {
        QDBusConnection a = client();
        QDBusMessage r = call(a, QStringLiteral("SetAnchor"), {QStringLiteral("1"), place(10, QStringLiteral("up"))});
        QCOMPARE(r.type(), QDBusMessage::ErrorMessage);
        QCOMPARE(r.errorName(), kErrors + QStringLiteral("InvalidArgument"));
        QVERIFY(m_service->anchors().isEmpty());

        for (int i = 0; i < PanelService::kMaxPerConnection; ++i)
            QCOMPARE(call(a, QStringLiteral("SetAnchor"), {QString::number(i), place(i)}).type(),
                     QDBusMessage::ReplyMessage);
        r = call(a, QStringLiteral("SetAnchor"), {QStringLiteral("extra"), place(10)});
        QCOMPARE(r.errorName(), kErrors + QStringLiteral("LimitReached"));
        QCOMPARE(m_service->anchors().size(), PanelService::kMaxPerConnection);
        // a known id can still move
        QCOMPARE(call(a, QStringLiteral("SetAnchor"), {QStringLiteral("0"), place(50)}).type(),
                 QDBusMessage::ReplyMessage);
        }
        QDBusConnection::disconnectFromBus(QStringLiteral("client%1").arg(m_clients));
        QTRY_VERIFY(m_service->anchors().isEmpty());
    }

    void requestsReachTheHost()
    {
        QDBusConnection a = client();
        QSignalSpy hide(m_service, &PanelService::hideRequested);
        QSignalSpy settings(m_service, &PanelService::settingsRequested);
        QSignalSpy restart(m_service, &PanelService::restartRequested);
        QCOMPARE(call(a, QStringLiteral("SetHidden"), {true}).type(), QDBusMessage::ReplyMessage);
        QCOMPARE(call(a, QStringLiteral("SetHidden"), {false}).type(), QDBusMessage::ReplyMessage);
        QCOMPARE(call(a, QStringLiteral("OpenSettings")).type(), QDBusMessage::ReplyMessage);
        QCOMPARE(call(a, QStringLiteral("Restart")).type(), QDBusMessage::ReplyMessage);
        QCOMPARE(hide.count(), 2);
        QCOMPARE(hide.at(0).at(0).toBool(), true);
        QCOMPARE(hide.at(1).at(0).toBool(), false);
        QCOMPARE(settings.count(), 1);
        QCOMPARE(restart.count(), 1);
        // Hidden only follows what the host reports, not the request
        QCOMPARE(property(a, QStringLiteral("Hidden")).toBool(), false);
    }

    void propertiesAndTheirChanges()
    {
        QDBusConnection a = client();
        QVERIFY(a.connect(kService, kPath, QStringLiteral("org.freedesktop.DBus.Properties"),
                          QStringLiteral("PropertiesChanged"), this, SLOT(propertiesChanged(QString, QVariantMap, QStringList))));
        m_changes.clear();
        m_service->setRestWidth(132);
        m_service->setRestHeight(28);
        m_service->setHiddenState(true);
        m_service->setFollowing(true);
        // one signal for changes made together
        QTRY_COMPARE(m_changes.size(), 1);
        const QVariantMap c = m_changes.at(0);
        QCOMPARE(c.value(QStringLiteral("RestWidth")).toInt(), 132);
        QCOMPARE(c.value(QStringLiteral("RestHeight")).toInt(), 28);
        QCOMPARE(c.value(QStringLiteral("Hidden")).toBool(), true);
        QCOMPARE(c.value(QStringLiteral("Following")).toBool(), true);

        QCOMPARE(property(a, QStringLiteral("RestWidth")).metaType().id(), QMetaType::Int);
        QCOMPARE(property(a, QStringLiteral("RestWidth")).toInt(), 132);
        QCOMPARE(property(a, QStringLiteral("Following")).toBool(), true);

        m_changes.clear();
        call(a, QStringLiteral("SetAnchor"), {QStringLiteral("p"), place(300)});
        QTRY_COMPARE(m_changes.size(), 1);
        QCOMPARE(m_changes.at(0).value(QStringLiteral("Anchors")).toStringList(),
                 QStringList{a.baseService() + QStringLiteral("/p")});
        QCOMPARE(property(a, QStringLiteral("Anchors")).toStringList(), QStringList{a.baseService() + QStringLiteral("/p")});

        // the same value again sends nothing
        m_changes.clear();
        m_service->setRestWidth(132);
        QTest::qWait(50);
        QCOMPARE(m_changes.size(), 0);
        call(a, QStringLiteral("ReleaseAnchor"), {QStringLiteral("p")});
        QTRY_COMPARE(m_changes.size(), 1);
        QVERIFY(m_changes.at(0).value(QStringLiteral("Anchors")).toStringList().isEmpty());
    }

    void introspectionNamesTheInterface()
    {
        QDBusConnection a = client();
        QDBusMessage m = QDBusMessage::createMethodCall(kService, kPath, QStringLiteral("org.freedesktop.DBus.Introspectable"),
                                                        QStringLiteral("Introspect"));
        const QDBusMessage r = a.call(m, QDBus::BlockWithGui, 5000);
        QCOMPARE(r.type(), QDBusMessage::ReplyMessage);
        const QString xml = r.arguments().at(0).toString();
        QVERIFY(xml.contains(QStringLiteral("<interface name=\"") + kInterface));
        QVERIFY(xml.contains(QStringLiteral("type=\"as\" name=\"Anchors\"")));
        QVERIFY(xml.contains(QStringLiteral("type=\"i\" name=\"RestWidth\"")));
    }

public Q_SLOTS:
    void propertiesChanged(const QString &interface, const QVariantMap &changed, const QStringList &)
    {
        if (interface == kInterface)
            m_changes.append(changed);
    }

private:
    QList<QVariantMap> m_changes;
};

QTEST_GUILESS_MAIN(TestPanel)
#include "tst_panel.moc"
