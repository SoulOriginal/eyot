// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QList>
#include <QObject>
#include <QString>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

class QSocketNotifier;
class QTimer;

namespace Eyot {

// Reads free disk space and temperatures for the health source (off by default). This is the only built-in source that
// checks on a schedule: disks every `diskInterval` seconds (5 min) and shortly after the
// mount table changes, temperatures every `temperatureInterval` seconds
// (1 min), and nothing at all while the checks are off. The readings happen
// on a worker thread (a stuck file system or a slow sensor never blocks the
// GUI thread); results arrive as signals. No external programs are run.
//
// Disks: local block file systems mounted read-write (ext4, btrfs, xfs, ...),
// one entry per device (btrfs subvolumes are one), without devices on USB and
// mounts below /run/media and /media; network and virtual file systems are
// never touched. Free space is what unprivileged users may still use.
//
// Temperatures: hwmon temp*_input (with *_label and *_crit) and thermal zones
// whose type no hwmon chip already reports (with the critical trip point).
// Chips whose device is runtime-suspended are skipped, so a sleeping GPU or
// drive is never woken; `drivetemp` (disk drives) is never read.
//
// With EYOT_DEBUG=1, EYOT_HEALTH_SYSFS=<absolute directory> replaces /sys for
// the temperatures (a fake tree for demonstrations; never used otherwise).
class HealthProbe : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(bool disks READ disks WRITE setDisks NOTIFY disksChanged)
    Q_PROPERTY(bool temperatures READ temperatures WRITE setTemperatures NOTIFY temperaturesChanged)
    Q_PROPERTY(int diskInterval READ diskInterval WRITE setDiskInterval NOTIFY diskIntervalChanged)
    Q_PROPERTY(int temperatureInterval READ temperatureInterval WRITE setTemperatureInterval
                   NOTIFY temperatureIntervalChanged)
    // Roots for tests: "/sys" and "/proc/self/mountinfo" by default.
    Q_PROPERTY(QString sysfsRoot READ sysfsRoot WRITE setSysfsRoot NOTIFY sysfsRootChanged)
    Q_PROPERTY(QString mountInfo READ mountInfo WRITE setMountInfo NOTIFY mountInfoChanged)

public:
    struct Mount {
        QString mountPoint;
        QString source;
        QString fstype;
        bool readOnly = false;
        uint major = 0;
        uint minor = 0;
    };

    explicit HealthProbe(QObject *parent = nullptr);
    ~HealthProbe() override;

    bool disks() const { return m_disks; }
    void setDisks(bool on);
    bool temperatures() const { return m_temperatures; }
    void setTemperatures(bool on);
    int diskInterval() const { return m_diskInterval; }
    void setDiskInterval(int seconds);
    int temperatureInterval() const { return m_temperatureInterval; }
    void setTemperatureInterval(int seconds);
    QString sysfsRoot() const { return m_sysfsRoot; }
    void setSysfsRoot(const QString &root);
    QString mountInfo() const { return m_mountInfo; }
    void setMountInfo(const QString &path);

    // Checks what is on now (both kinds unless one is given: "disks", "temperatures").
    Q_INVOKABLE void checkNow(const QString &what = QString());

    // The pieces, for the tests. Mount points are unescaped (\040 → space).
    static QList<Mount> parseMountInfo(const QByteArray &text);
    static bool localFilesystem(const QString &fstype);
    // [{mount, source, fstype, size, avail}] (bytes) of the checked file systems.
    static QVariantList readDisks(const QString &mountInfoPath, const QString &sysfsRoot);
    // [{id, chip, label, celsius, critical}] (critical 0 when unknown).
    static QVariantList readTemperatures(const QString &sysfsRoot);

Q_SIGNALS:
    void disksChanged();
    void temperaturesChanged();
    void diskIntervalChanged();
    void temperatureIntervalChanged();
    void sysfsRootChanged();
    void mountInfoChanged();
    void disksChecked(const QVariantList &disks);
    void temperaturesChecked(const QVariantList &sensors);

private:
    void restartDisks();
    void restartTemperatures();
    void watchMounts(bool on);
    void runDisks();
    void runTemperatures();

    bool m_disks = false;
    bool m_temperatures = false;
    int m_diskInterval = 300;
    int m_temperatureInterval = 60;
    QString m_sysfsRoot = QStringLiteral("/sys");
    QString m_mountInfo = QStringLiteral("/proc/self/mountinfo");
    QTimer *m_diskTimer = nullptr;
    QTimer *m_temperatureTimer = nullptr;
    QTimer *m_mountSettle = nullptr;
    int m_mountFd = -1;
    QSocketNotifier *m_mountNotifier = nullptr;
    bool m_diskBusy = false;
    bool m_temperatureBusy = false;
    quint64 m_diskGeneration = 0;
    quint64 m_temperatureGeneration = 0;
};

} // namespace Eyot
