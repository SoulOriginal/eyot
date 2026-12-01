// SPDX-License-Identifier: GPL-3.0-or-later
//
// DBusNameWatch on a private session bus: names present at the start, names
// that appear and vanish later, and names outside the namespace that share
// its prefix (players started after the host must show up).

#include "dbuswatch.h"

#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QProcess>
#include <QSignalSpy>
#include <QTest>

using namespace Eyot;

class TestDBusWatch : public QObject
{
    Q_OBJECT

private:
    QProcess m_daemon;
    QString m_address;

    static QDBusConnection client(const QString &address, const QString &name)
    {
        return QDBusConnection::connectToBus(address, name);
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
        qputenv("DBUS_SESSION_BUS_ADDRESS", m_address.toUtf8());
        QVERIFY(QDBusConnection::sessionBus().isConnected());
    }

    void cleanupTestCase()
    {
        QDBusConnection::disconnectFromBus(QStringLiteral("early"));
        QDBusConnection::disconnectFromBus(QStringLiteral("late"));
        QDBusConnection::disconnectFromBus(QStringLiteral("other"));
        if (m_daemon.state() != QProcess::NotRunning) {
            m_daemon.terminate();
            m_daemon.waitForFinished(5000);
        }
    }

    void namesAppearingLaterAreReported()
    {
        QDBusConnection early = client(m_address, QStringLiteral("early"));
        QVERIFY(early.isConnected());
        QVERIFY(early.registerService(QStringLiteral("org.example.Player.early")));

        DBusNameWatch watch;
        QSignalSpy appeared(&watch, &DBusNameWatch::nameAppeared);
        QSignalSpy vanished(&watch, &DBusNameWatch::nameVanished);
        watch.classBegin();
        watch.setNameNamespace(QStringLiteral("org.example.Player"));
        watch.componentComplete();

        // The initial ListNames.
        QTRY_COMPARE(appeared.count(), 1);
        QCOMPARE(appeared.at(0).at(0).toString(), QStringLiteral("org.example.Player.early"));

        // A name with the same prefix but outside the namespace is not reported.
        QDBusConnection other = client(m_address, QStringLiteral("other"));
        QVERIFY(other.registerService(QStringLiteral("org.example.Playerx.other")));
        // A name in the namespace that appears after the start is.
        QDBusConnection late = client(m_address, QStringLiteral("late"));
        QVERIFY(late.registerService(QStringLiteral("org.example.Player.late")));
        QTRY_COMPARE(appeared.count(), 2);
        QCOMPARE(appeared.at(1).at(0).toString(), QStringLiteral("org.example.Player.late"));
        QCOMPARE(appeared.at(1).at(1).toString(), late.baseService());
        QVERIFY(watch.names().contains(QStringLiteral("org.example.Player.late")));
        QVERIFY(!watch.names().contains(QStringLiteral("org.example.Playerx.other")));

        // And its disappearance.
        QVERIFY(late.unregisterService(QStringLiteral("org.example.Player.late")));
        QTRY_COMPARE(vanished.count(), 1);
        QCOMPARE(vanished.at(0).at(0).toString(), QStringLiteral("org.example.Player.late"));
        QVERIFY(other.unregisterService(QStringLiteral("org.example.Playerx.other")));
        QTest::qWait(200);
        QCOMPARE(vanished.count(), 1);
        QCOMPARE(appeared.count(), 2);
    }
};

QTEST_GUILESS_MAIN(TestDBusWatch)
#include "tst_dbuswatch.moc"
