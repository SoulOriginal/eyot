// SPDX-License-Identifier: GPL-3.0-or-later
//
// C++ parts of the extras sources without a bus: the health probe's mount
// table parsing, disk and sensor readings over a fake sysfs tree, the notification tap's filter
// and the checks on received files.

#include "healthprobe.h"
#include "localfiles.h"
#include "notificationtap.h"

#include <QDir>
#include <QFile>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>

using Eyot::HealthProbe;
using Eyot::LocalFiles;
using Eyot::NotificationTap;

class TestExtras : public QObject
{
    Q_OBJECT

    QTemporaryDir m_dir;

    QString path(const QString &rel) const { return m_dir.filePath(rel); }

    void write(const QString &rel, const QByteArray &data)
    {
        const QString p = path(rel);
        QVERIFY(QDir().mkpath(QFileInfo(p).absolutePath()));
        QFile f(p);
        QVERIFY(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
        f.write(data);
    }

    void link(const QString &target, const QString &rel)
    {
        const QString p = path(rel);
        QVERIFY(QDir().mkpath(QFileInfo(p).absolutePath()));
        QVERIFY(QFile::link(target, p));
    }

    static QVariantMap byId(const QVariantList &list, const QString &id)
    {
        for (const QVariant &v : list)
            if (v.toMap().value(QStringLiteral("id")).toString() == id)
                return v.toMap();
        return {};
    }

private Q_SLOTS:
    void initTestCase() { QVERIFY(m_dir.isValid()); }

    void mountInfoIsParsed()
    {
        const QByteArray text =
            "23 1 0:28 /@ / rw,relatime shared:1 - btrfs /dev/test-root rw,ssd\n"
            "31 23 0:28 /@home /home rw,relatime shared:2 - btrfs /dev/test-root rw,ssd\n"
            "40 23 8:17 / /mnt/My\\040Disk ro,relatime shared:3 - ext4 /dev/test-data ro\n"
            "41 23 0:40 / /tmp rw,nosuid shared:4 - tmpfs tmpfs rw\n"
            "garbage line\n";
        const QList<HealthProbe::Mount> m = HealthProbe::parseMountInfo(text);
        QCOMPARE(m.size(), 4);
        QCOMPARE(m.at(0).mountPoint, QStringLiteral("/"));
        QCOMPARE(m.at(0).fstype, QStringLiteral("btrfs"));
        QCOMPARE(m.at(0).source, QStringLiteral("/dev/test-root"));
        QCOMPARE(m.at(0).major, 0u);
        QCOMPARE(m.at(0).minor, 28u);
        QCOMPARE(m.at(2).mountPoint, QStringLiteral("/mnt/My Disk"));
        QVERIFY(m.at(2).readOnly);
        QVERIFY(!m.at(0).readOnly);
        QVERIFY(HealthProbe::localFilesystem(QStringLiteral("ext4")));
        QVERIFY(!HealthProbe::localFilesystem(QStringLiteral("nfs4")));
        QVERIFY(!HealthProbe::localFilesystem(QStringLiteral("fuse.sshfs")));
        QVERIFY(!HealthProbe::localFilesystem(QStringLiteral("tmpfs")));
    }

    void disksAreDedupedAndFiltered()
    {
        // Real directories as mount points (statvfs needs them), invented devices.
        const QString a = path(QStringLiteral("mnt/a"));
        const QString b = path(QStringLiteral("mnt/a/sub"));
        const QString usb = path(QStringLiteral("mnt/usb"));
        const QString media = QStringLiteral("/run/media/user/STICK");
        QVERIFY(QDir().mkpath(b));
        QVERIFY(QDir().mkpath(usb));
        // /sys/dev/block/<major>:<minor> links to the device; a USB disk has "/usb" in the path.
        QVERIFY(QDir().mkpath(path(QStringLiteral("sys/devices/pci0000:00/usb1/1-1/block/sdx"))));
        link(path(QStringLiteral("sys/devices/pci0000:00/usb1/1-1/block/sdx")), QStringLiteral("sys/dev/block/8:32"));
        QByteArray text;
        text += "1 0 0:50 / " + a.toUtf8() + " rw - btrfs /dev/eyot-test-one rw\n";
        text += "2 1 0:51 /sub " + b.toUtf8() + " rw - btrfs /dev/eyot-test-one rw\n";     // same device
        text += "3 1 8:32 / " + usb.toUtf8() + " rw - ext4 /dev/eyot-test-usb rw\n";       // on USB
        text += "4 1 8:48 / " + media.toUtf8() + " rw - vfat /dev/eyot-test-stick rw\n";  // user media
        text += "5 1 0:52 / " + path(QStringLiteral("mnt")).toUtf8() + " ro - ext4 /dev/eyot-test-ro ro\n";
        text += "6 1 0:53 / " + path(QStringLiteral("mnt")).toUtf8() + " rw - nfs4 server:/x rw\n";
        write(QStringLiteral("mountinfo"), text);
        const QVariantList disks = HealthProbe::readDisks(path(QStringLiteral("mountinfo")), path(QStringLiteral("sys")));
        QCOMPARE(disks.size(), 1);
        const QVariantMap d = disks.first().toMap();
        QCOMPARE(d.value(QStringLiteral("mount")).toString(), a);
        QVERIFY(d.value(QStringLiteral("size")).toDouble() > 0);
        QVERIFY(d.value(QStringLiteral("avail")).toDouble() >= 0);
        QVERIFY(HealthProbe::readDisks(path(QStringLiteral("missing")), path(QStringLiteral("sys"))).isEmpty());
    }

    void temperaturesFromHwmonAndThermalZones()
    {
        const QString sys = QStringLiteral("sensors/sys");
        // CPU with a critical temperature and a label.
        write(sys + QStringLiteral("/class/hwmon/hwmon0/name"), "coretemp\n");
        write(sys + QStringLiteral("/class/hwmon/hwmon0/temp1_input"), "97000\n");
        write(sys + QStringLiteral("/class/hwmon/hwmon0/temp1_crit"), "100000\n");
        write(sys + QStringLiteral("/class/hwmon/hwmon0/temp1_label"), "Package id 0\n");
        write(sys + QStringLiteral("/class/hwmon/hwmon0/temp2_input"), "not a number\n");
        // A sleeping GPU: never read.
        write(sys + QStringLiteral("/class/hwmon/hwmon1/name"), "amdgpu\n");
        write(sys + QStringLiteral("/class/hwmon/hwmon1/temp1_input"), "40000\n");
        write(sys + QStringLiteral("/class/hwmon/hwmon1/device/power/runtime_status"), "suspended\n");
        // Disk drives: never read.
        write(sys + QStringLiteral("/class/hwmon/hwmon2/name"), "drivetemp\n");
        write(sys + QStringLiteral("/class/hwmon/hwmon2/temp1_input"), "35000\n");
        // An implausible critical value is dropped.
        write(sys + QStringLiteral("/class/hwmon/hwmon3/name"), "acpitz\n");
        write(sys + QStringLiteral("/class/hwmon/hwmon3/temp1_input"), "45000\n");
        write(sys + QStringLiteral("/class/hwmon/hwmon3/temp1_crit"), "255000\n");
        // Thermal zones: acpitz is reported by hwmon already; x86_pkg_temp is not.
        write(sys + QStringLiteral("/class/thermal/thermal_zone0/type"), "acpitz\n");
        write(sys + QStringLiteral("/class/thermal/thermal_zone0/temp"), "45000\n");
        write(sys + QStringLiteral("/class/thermal/thermal_zone1/type"), "x86_pkg_temp\n");
        write(sys + QStringLiteral("/class/thermal/thermal_zone1/temp"), "88000\n");
        write(sys + QStringLiteral("/class/thermal/thermal_zone1/trip_point_0_type"), "passive\n");
        write(sys + QStringLiteral("/class/thermal/thermal_zone1/trip_point_0_temp"), "80000\n");
        write(sys + QStringLiteral("/class/thermal/thermal_zone1/trip_point_1_type"), "critical\n");
        write(sys + QStringLiteral("/class/thermal/thermal_zone1/trip_point_1_temp"), "105000\n");
        write(sys + QStringLiteral("/class/thermal/thermal_zone2/type"), "disabled_zone\n");
        write(sys + QStringLiteral("/class/thermal/thermal_zone2/mode"), "disabled\n");
        write(sys + QStringLiteral("/class/thermal/thermal_zone2/temp"), "99000\n");

        const QVariantList t = HealthProbe::readTemperatures(path(sys));
        QCOMPARE(t.size(), 3);
        const QVariantMap cpu = byId(t, QStringLiteral("coretemp/hwmon0/1"));
        QCOMPARE(cpu.value(QStringLiteral("chip")).toString(), QStringLiteral("coretemp"));
        QCOMPARE(cpu.value(QStringLiteral("label")).toString(), QStringLiteral("Package id 0"));
        QCOMPARE(cpu.value(QStringLiteral("celsius")).toDouble(), 97.0);
        QCOMPARE(cpu.value(QStringLiteral("critical")).toDouble(), 100.0);
        QCOMPARE(byId(t, QStringLiteral("acpitz/hwmon3/1")).value(QStringLiteral("critical")).toDouble(), 0.0);
        const QVariantMap pkg = byId(t, QStringLiteral("x86_pkg_temp/thermal_zone1"));
        QCOMPARE(pkg.value(QStringLiteral("celsius")).toDouble(), 88.0);
        QCOMPARE(pkg.value(QStringLiteral("critical")).toDouble(), 105.0);
        QVERIFY(HealthProbe::readTemperatures(path(QStringLiteral("nothing"))).isEmpty());
    }

    void probeReportsOnlyWhatIsOn()
    {
        write(QStringLiteral("probe/sys/class/hwmon/hwmon0/name"), "coretemp\n");
        write(QStringLiteral("probe/sys/class/hwmon/hwmon0/temp1_input"), "50000\n");
        write(QStringLiteral("probe/mountinfo"), "");
        HealthProbe probe;
        probe.setSysfsRoot(path(QStringLiteral("probe/sys")));
        probe.setMountInfo(path(QStringLiteral("probe/mountinfo")));
        QSignalSpy disks(&probe, &HealthProbe::disksChecked);
        QSignalSpy temps(&probe, &HealthProbe::temperaturesChecked);
        probe.checkNow();
        QTest::qWait(100);
        QCOMPARE(disks.count() + temps.count(), 0);           // both off: nothing runs
        probe.setTemperatures(true);                           // checks at once
        QVERIFY(temps.wait(2000));
        QCOMPARE(temps.first().first().toList().size(), 1);
        QCOMPARE(disks.count(), 0);
        probe.setDisks(true);
        QVERIFY(disks.wait(2000));
        QCOMPARE(disks.first().first().toList().size(), 0);
        probe.setTemperatures(false);
        probe.setDisks(false);
        probe.checkNow();
        QTest::qWait(100);
        QCOMPARE(temps.count(), 1);
        QCOMPARE(disks.count(), 1);
    }

    void tapFilter()
    {
        const QVariantMap call{{QStringLiteral("x-kde-appname"), QStringLiteral("kdeconnect")},
                               {QStringLiteral("x-kde-eventId"), QStringLiteral("callReceived")}};
        const QVariantMap other{{QStringLiteral("x-kde-appname"), QStringLiteral("someapp")}};
        const QStringList calls{QStringLiteral("callReceived")};
        QVERIFY(NotificationTap::matches(call, QStringLiteral("kdeconnect"), calls));
        QVERIFY(NotificationTap::matches(call, QStringLiteral("kdeconnect"), {}));
        QVERIFY(!NotificationTap::matches(call, QStringLiteral("kdeconnect"), {QStringLiteral("missedCall")}));
        QVERIFY(!NotificationTap::matches(other, QStringLiteral("kdeconnect"), calls));
        QVERIFY(!NotificationTap::matches(call, QString(), calls));
        QVERIFY(!NotificationTap::matches({}, QStringLiteral("kdeconnect"), {}));
        // Not registered: nothing passes and no action can be invoked.
        NotificationTap tap;
        QSignalSpy notified(&tap, &NotificationTap::notified);
        tap.setAppName(QStringLiteral("kdeconnect"));
        tap.deliverNotify(QStringLiteral(":1.5"), 3, 0, QStringLiteral("Phone"), QString(),
                          {QStringLiteral("1"), QStringLiteral("Mute")}, call);
        QCOMPARE(notified.count(), 0);
        QVERIFY(!tap.invokeAction(3, QStringLiteral("1")));
    }

    void receivedFiles()
    {
        LocalFiles files;
        write(QStringLiteral("files/report.pdf"), "%PDF-1.4\n");
        write(QStringLiteral("files/run.sh"), "#!/bin/sh\n");
        write(QStringLiteral("files/app.desktop"), "[Desktop Entry]\n");
        QFile::setPermissions(path(QStringLiteral("files/run.sh")), QFile::ReadOwner | QFile::WriteOwner);
        link(path(QStringLiteral("files/report.pdf")), QStringLiteral("files/link.pdf"));

        QVariantMap pdf = files.inspect(QUrl::fromLocalFile(path(QStringLiteral("files/report.pdf"))).toString());
        QVERIFY(pdf.value(QStringLiteral("ok")).toBool());
        QCOMPARE(pdf.value(QStringLiteral("name")).toString(), QStringLiteral("report.pdf"));
        QCOMPARE(pdf.value(QStringLiteral("folder")).toString(), QFileInfo(path(QStringLiteral("files"))).canonicalFilePath());
        QCOMPARE(pdf.value(QStringLiteral("icon")).toString(), QStringLiteral("application-pdf"));
        QVERIFY(pdf.value(QStringLiteral("openable")).toBool());
        // a symbolic link resolves to its target
        QCOMPARE(files.inspect(path(QStringLiteral("files/link.pdf"))).value(QStringLiteral("path")).toString(),
                 pdf.value(QStringLiteral("path")).toString());
        // scripts and desktop entries are never opened, even without the executable bit
        QVERIFY(!files.inspect(path(QStringLiteral("files/run.sh"))).value(QStringLiteral("openable")).toBool());
        QVERIFY(!files.inspect(path(QStringLiteral("files/app.desktop"))).value(QStringLiteral("openable")).toBool());
        QVERIFY(!files.open(path(QStringLiteral("files/run.sh"))));
        // not files
        QVERIFY(!files.inspect(path(QStringLiteral("files"))).value(QStringLiteral("ok")).toBool());
        QVERIFY(!files.inspect(path(QStringLiteral("files/missing.txt"))).value(QStringLiteral("ok")).toBool());
        QVERIFY(!files.inspect(QStringLiteral("https://example.org/report.pdf")).value(QStringLiteral("ok")).toBool());
        QVERIFY(!files.inspect(QStringLiteral("file://otherhost/etc/hostname")).value(QStringLiteral("ok")).toBool());
        QVERIFY(!files.inspect(QStringLiteral("/proc/self/status")).value(QStringLiteral("ok")).toBool());
        QVERIFY(!files.inspect(QStringLiteral("relative/report.pdf")).value(QStringLiteral("ok")).toBool());
        QVERIFY(!files.inspect(QString()).value(QStringLiteral("ok")).toBool());
    }
};

QTEST_GUILESS_MAIN(TestExtras)
#include "tst_extras.moc"
