// SPDX-License-Identifier: GPL-3.0-or-later
//
// PlasmaOsdSwitch: records the previous value before turning Plasma's
// OSD off, restores it (deleting a key that was absent), recovers after a crash, and never
// fights a user who turns the pop-ups back on.

#include "osdrestore.h"
#include "plasmaosdswitch.h"

#include <KConfig>
#include <KConfigGroup>

#include <QFile>
#include <QDir>
#include <QFileInfo>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>

using Eyot::PlasmaOsdSwitch;

class TestOsdSwitch : public QObject
{
    Q_OBJECT

    QTemporaryDir m_dir;

    static void writeEnabled(const char *value)
    {
        KConfig c(QStringLiteral("plasmarc"), KConfig::SimpleConfig);
        KConfigGroup g = c.group(QStringLiteral("OSD"));
        if (value)
            g.writeEntry("Enabled", QString::fromLatin1(value));
        else
            g.deleteEntry("Enabled");
        g.writeEntry("kbdLayoutChangedEnabled", true);
        c.sync();
    }

    static QString enabled()
    {
        KConfig c(QStringLiteral("plasmarc"), KConfig::SimpleConfig);
        const KConfigGroup g = c.group(QStringLiteral("OSD"));
        return g.hasKey("Enabled") ? g.readEntry("Enabled", QString()) : QStringLiteral("<absent>");
    }

    static bool hasRecord() { return QFileInfo(Eyot::OsdRestore::recordPath()).isFile(); }

    static std::unique_ptr<PlasmaOsdSwitch> make(bool replace)
    {
        auto s = std::make_unique<PlasmaOsdSwitch>();
        s->classBegin();
        s->setReplace(replace);
        s->componentComplete();
        return s;
    }

private Q_SLOTS:
    void initTestCase()
    {
        QVERIFY(m_dir.isValid());
        // KConfig announces writes on the session bus; keep that away from the real session.
        qputenv("DBUS_SESSION_BUS_ADDRESS", "unix:path=/nonexistent/eyot-test-bus");
        qputenv("XDG_CONFIG_HOME", QFile::encodeName(m_dir.path() + QStringLiteral("/config")));
        qputenv("XDG_STATE_HOME", QFile::encodeName(m_dir.path() + QStringLiteral("/state")));
        QVERIFY(PlasmaOsdSwitch::configPath().startsWith(m_dir.path()));
        QVERIFY(Eyot::OsdRestore::recordPath().startsWith(m_dir.path()));
    }

    void init()
    {
        QFile::remove(PlasmaOsdSwitch::configPath());
        QFile::remove(Eyot::OsdRestore::recordPath());
    }

    void engageAndRestore_data()
    {
        QTest::addColumn<QByteArray>("before");
        QTest::newRow("true") << QByteArray("true");
        QTest::newRow("false") << QByteArray("false");
        QTest::newRow("absent") << QByteArray();
    }

    void engageAndRestore()
    {
        QFETCH(QByteArray, before);
        writeEnabled(before.isNull() ? nullptr : before.constData());
        const QString expected = before.isNull() ? QStringLiteral("<absent>") : QString::fromLatin1(before);
        auto s = make(true);
        QVERIFY(s->engaged());
        QCOMPARE(enabled(), QStringLiteral("false"));
        QVERIFY(hasRecord());
        QVERIFY(!s->nativeEnabled());
        s->setReplace(false);
        QVERIFY(!s->engaged());
        QCOMPARE(enabled(), expected);
        QVERIFY(!hasRecord());
        // other keys of the group are left alone
        KConfig c(QStringLiteral("plasmarc"), KConfig::SimpleConfig);
        QVERIFY(c.group(QStringLiteral("OSD")).hasKey("kbdLayoutChangedEnabled"));
    }

    void restoresWhenDestroyed()
    {
        writeEnabled("true");
        {
            auto s = make(true);
            QCOMPARE(enabled(), QStringLiteral("false"));
        }
        QCOMPARE(enabled(), QStringLiteral("true"));
        QVERIFY(!hasRecord());
    }

    void crashRecoveryWhenReplaceIsOff()
    {
        writeEnabled(nullptr);
        {
            auto s = make(true);
            QVERIFY(hasRecord());
            // a crash: the object never gets to restore
            QFile record(Eyot::OsdRestore::recordPath());
            QVERIFY(record.open(QIODevice::ReadOnly));
            const QByteArray saved = record.readAll();
            record.close();
            s.reset();
            writeEnabled("false");
            QFile again(Eyot::OsdRestore::recordPath());
            QVERIFY(again.open(QIODevice::WriteOnly));
            again.write(saved);
        }
        auto s = make(false);
        QVERIFY(!s->engaged());
        QCOMPARE(enabled(), QStringLiteral("<absent>"));
        QVERIFY(!hasRecord());
    }

    void restartWhileReplaceStaysOn()
    {
        writeEnabled("true");
        auto first = make(true);
        // simulate a crash: keep the record, drop the object without restoring
        const QString record = Eyot::OsdRestore::recordPath();
        QFile::copy(record, record + QStringLiteral(".keep"));
        first.reset();
        QFile::remove(record);
        QFile::rename(record + QStringLiteral(".keep"), record);
        writeEnabled("false");
        auto second = make(true);
        QVERIFY(second->engaged());
        second->setReplace(false);
        QCOMPARE(enabled(), QStringLiteral("true"));
    }

    void neverFightTheUser()
    {
        writeEnabled("true");
        auto s = make(true);
        QSignalSpy spy(s.get(), &PlasmaOsdSwitch::userReenabled);
        QTest::qWait(50);
        writeEnabled("true");               // the user turns the pop-ups back on
        QVERIFY(spy.wait(3000));
        QVERIFY(!s->engaged());
        QVERIFY(!hasRecord());
        QCOMPARE(enabled(), QStringLiteral("true"));
        s->setReplace(false);               // nothing to restore, nothing written
        QCOMPARE(enabled(), QStringLiteral("true"));
    }

    void userEnabledWhileNotRunning()
    {
        writeEnabled(nullptr);
        auto s = make(true);
        const QString record = Eyot::OsdRestore::recordPath();
        QFile::copy(record, record + QStringLiteral(".keep"));
        s.reset();
        QFile::rename(record + QStringLiteral(".keep"), record);
        writeEnabled("true");               // turned on by the user, then Eyot starts in replace mode
        auto again = std::make_unique<PlasmaOsdSwitch>();
        QSignalSpy spy(again.get(), &PlasmaOsdSwitch::userReenabled);
        again->classBegin();
        again->setReplace(true);
        again->componentComplete();
        QCOMPARE(spy.count(), 1);
        QVERIFY(!again->engaged());
        QCOMPARE(enabled(), QStringLiteral("true"));
        QVERIFY(!hasRecord());
    }

    void unwritableStateLeavesPlasmaAlone()
    {
        writeEnabled("true");
        const QString stateDir = QFileInfo(Eyot::OsdRestore::recordPath()).absolutePath();
        QDir().mkpath(QFileInfo(stateDir).absolutePath());
        QDir(stateDir).removeRecursively();
        QFile blocker(stateDir);            // a file where the directory should be
        QVERIFY(blocker.open(QIODevice::WriteOnly));
        blocker.close();
        auto s = make(true);
        QVERIFY(!s->engaged());
        QVERIFY(!s->error().isEmpty());
        QCOMPARE(enabled(), QStringLiteral("true"));
        QFile::remove(stateDir);
    }
};

QTEST_GUILESS_MAIN(TestOsdSwitch)
#include "tst_osdswitch.moc"
