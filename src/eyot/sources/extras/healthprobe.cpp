// SPDX-License-Identifier: GPL-3.0-or-later
#include "healthprobe.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QPointer>
#include <QRegularExpression>
#include <QSet>
#include <QSocketNotifier>
#include <QThreadPool>
#include <QTimer>

#include <fcntl.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/sysmacros.h>
#include <unistd.h>

namespace Eyot {

namespace {

constexpr int kMountSettleMs = 2000;     // mounts come in bursts
constexpr qint64 kMaxSysfsBytes = 4096;

// Local block file systems; network, virtual and image file systems are never checked.
const QStringList &localTypes()
{
    static const QStringList types{
        QStringLiteral("ext2"),  QStringLiteral("ext3"),    QStringLiteral("ext4"),   QStringLiteral("btrfs"),
        QStringLiteral("xfs"),   QStringLiteral("f2fs"),    QStringLiteral("jfs"),    QStringLiteral("reiserfs"),
        QStringLiteral("bcachefs"), QStringLiteral("zfs"),  QStringLiteral("nilfs2"), QStringLiteral("vfat"),
        QStringLiteral("exfat"), QStringLiteral("ntfs"),    QStringLiteral("ntfs3"),  QStringLiteral("fuseblk"),
        QStringLiteral("hfsplus")};
    return types;
}

QString readSmall(const QString &path, bool *ok = nullptr)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) {
        if (ok)
            *ok = false;
        return QString();
    }
    const QByteArray data = f.read(kMaxSysfsBytes);
    if (ok)
        *ok = f.error() == QFileDevice::NoError;
    return QString::fromUtf8(data).trimmed();
}

// A device that is runtime-suspended (a sleeping GPU, a drive in standby)
// must not be woken by reading its sensors.
bool suspended(const QString &dir)
{
    return readSmall(dir + QStringLiteral("/device/power/runtime_status")) == QLatin1String("suspended");
}

double milliCelsius(const QString &path, bool *ok)
{
    bool read = false;
    const QString text = readSmall(path, &read);
    bool number = false;
    const qlonglong v = text.toLongLong(&number);
    *ok = read && number;
    return *ok ? double(v) / 1000.0 : 0.0;
}

double plausibleCritical(double c)
{
    return c > 20.0 && c < 200.0 ? c : 0.0;
}

QString unescapeMountField(const QByteArray &field)
{
    // mountinfo escapes space, tab, newline and backslash as \ooo.
    QByteArray out;
    out.reserve(field.size());
    for (int i = 0; i < field.size(); ++i) {
        if (field.at(i) == '\\' && i + 3 < field.size()) {
            const QByteArray oct = field.mid(i + 1, 3);
            bool ok = false;
            const int c = oct.toInt(&ok, 8);
            if (ok && oct.size() == 3 && c >= 0 && c < 256) {
                out.append(char(c));
                i += 3;
                continue;
            }
        }
        out.append(field.at(i));
    }
    return QString::fromUtf8(out);
}

bool onUsb(const QString &sysfsRoot, uint major, uint minor)
{
    const QString link = QStringLiteral("%1/dev/block/%2:%3").arg(sysfsRoot).arg(major).arg(minor);
    const QString target = QFileInfo(link).canonicalFilePath();
    return target.contains(QLatin1String("/usb"));
}

bool userMediaMount(const QString &mountPoint)
{
    return mountPoint.startsWith(QLatin1String("/run/media/")) || mountPoint.startsWith(QLatin1String("/media/"));
}

} // namespace

HealthProbe::HealthProbe(QObject *parent)
    : QObject(parent)
{
    // Debug builds of a session (EYOT_DEBUG=1) may read sensors from a fake
    // sysfs tree, for demonstrations and live checks without real hardware.
    const QString fake = qEnvironmentVariable("EYOT_HEALTH_SYSFS");
    if (qEnvironmentVariable("EYOT_DEBUG") == QLatin1String("1") && QDir::isAbsolutePath(fake))
        m_sysfsRoot = QDir::cleanPath(fake);
}

HealthProbe::~HealthProbe()
{
    ++m_diskGeneration;
    ++m_temperatureGeneration;
    watchMounts(false);
}

void HealthProbe::setDisks(bool on)
{
    if (m_disks == on)
        return;
    m_disks = on;
    restartDisks();
    Q_EMIT disksChanged();
}

void HealthProbe::setTemperatures(bool on)
{
    if (m_temperatures == on)
        return;
    m_temperatures = on;
    restartTemperatures();
    Q_EMIT temperaturesChanged();
}

void HealthProbe::setDiskInterval(int seconds)
{
    seconds = qBound(10, seconds, 24 * 3600);
    if (m_diskInterval == seconds)
        return;
    m_diskInterval = seconds;
    if (m_diskTimer)
        m_diskTimer->setInterval(seconds * 1000);
    Q_EMIT diskIntervalChanged();
}

void HealthProbe::setTemperatureInterval(int seconds)
{
    seconds = qBound(5, seconds, 3600);
    if (m_temperatureInterval == seconds)
        return;
    m_temperatureInterval = seconds;
    if (m_temperatureTimer)
        m_temperatureTimer->setInterval(seconds * 1000);
    Q_EMIT temperatureIntervalChanged();
}

void HealthProbe::setSysfsRoot(const QString &root)
{
    if (m_sysfsRoot == root)
        return;
    m_sysfsRoot = root;
    Q_EMIT sysfsRootChanged();
}

void HealthProbe::setMountInfo(const QString &path)
{
    if (m_mountInfo == path)
        return;
    m_mountInfo = path;
    if (m_disks) {
        watchMounts(false);
        watchMounts(true);
    }
    Q_EMIT mountInfoChanged();
}

void HealthProbe::checkNow(const QString &what)
{
    if (m_disks && (what.isEmpty() || what == QLatin1String("disks")))
        runDisks();
    if (m_temperatures && (what.isEmpty() || what == QLatin1String("temperatures")))
        runTemperatures();
}

void HealthProbe::restartDisks()
{
    ++m_diskGeneration;
    m_diskBusy = false;
    delete m_diskTimer;
    m_diskTimer = nullptr;
    watchMounts(false);
    if (!m_disks)
        return;
    m_diskTimer = new QTimer(this);
    m_diskTimer->setInterval(m_diskInterval * 1000);
    connect(m_diskTimer, &QTimer::timeout, this, &HealthProbe::runDisks);
    m_diskTimer->start();
    watchMounts(true);
    runDisks();
}

void HealthProbe::restartTemperatures()
{
    ++m_temperatureGeneration;
    m_temperatureBusy = false;
    delete m_temperatureTimer;
    m_temperatureTimer = nullptr;
    if (!m_temperatures)
        return;
    m_temperatureTimer = new QTimer(this);
    m_temperatureTimer->setInterval(m_temperatureInterval * 1000);
    connect(m_temperatureTimer, &QTimer::timeout, this, &HealthProbe::runTemperatures);
    m_temperatureTimer->start();
    runTemperatures();
}

void HealthProbe::watchMounts(bool on)
{
    if (!on) {
        delete m_mountNotifier;
        m_mountNotifier = nullptr;
        delete m_mountSettle;
        m_mountSettle = nullptr;
        if (m_mountFd >= 0) {
            ::close(m_mountFd);
            m_mountFd = -1;
        }
        return;
    }
    // The kernel flags a change of the mount table with POLLPRI|POLLERR on
    // an open mountinfo file: an event, not a poll.
    m_mountFd = ::open(QFile::encodeName(m_mountInfo).constData(), O_RDONLY | O_CLOEXEC);
    if (m_mountFd < 0)
        return;
    m_mountSettle = new QTimer(this);
    m_mountSettle->setSingleShot(true);
    m_mountSettle->setInterval(kMountSettleMs);
    connect(m_mountSettle, &QTimer::timeout, this, &HealthProbe::runDisks);
    m_mountNotifier = new QSocketNotifier(m_mountFd, QSocketNotifier::Exception, this);
    connect(m_mountNotifier, &QSocketNotifier::activated, this, [this] {
        if (m_mountSettle)
            m_mountSettle->start();
    });
}

void HealthProbe::runDisks()
{
    if (!m_disks || m_diskBusy)
        return;
    m_diskBusy = true;
    const quint64 generation = m_diskGeneration;
    const QString mountInfo = m_mountInfo;
    const QString sysfs = m_sysfsRoot;
    QPointer<HealthProbe> self(this);
    QThreadPool::globalInstance()->start([self, generation, mountInfo, sysfs] {
        const QVariantList result = readDisks(mountInfo, sysfs);
        QMetaObject::invokeMethod(QCoreApplication::instance(), [self, generation, result] {
            if (!self || generation != self->m_diskGeneration)
                return;
            self->m_diskBusy = false;
            Q_EMIT self->disksChecked(result);
        }, Qt::QueuedConnection);
    });
}

void HealthProbe::runTemperatures()
{
    if (!m_temperatures || m_temperatureBusy)
        return;
    m_temperatureBusy = true;
    const quint64 generation = m_temperatureGeneration;
    const QString sysfs = m_sysfsRoot;
    QPointer<HealthProbe> self(this);
    QThreadPool::globalInstance()->start([self, generation, sysfs] {
        const QVariantList result = readTemperatures(sysfs);
        QMetaObject::invokeMethod(QCoreApplication::instance(), [self, generation, result] {
            if (!self || generation != self->m_temperatureGeneration)
                return;
            self->m_temperatureBusy = false;
            Q_EMIT self->temperaturesChecked(result);
        }, Qt::QueuedConnection);
    });
}

// --- readings ------------------------------------------------------------------

QList<HealthProbe::Mount> HealthProbe::parseMountInfo(const QByteArray &text)
{
    // "36 25 0:28 /@ / rw,relatime shared:1 - btrfs /dev/vda1 rw,ssd"
    QList<Mount> out;
    for (const QByteArray &line : text.split('\n')) {
        const QList<QByteArray> f = line.split(' ');
        const int dash = f.indexOf("-");
        if (f.size() < 7 || dash < 6 || dash + 2 >= f.size())
            continue;
        Mount m;
        const QList<QByteArray> dev = f.at(2).split(':');
        if (dev.size() != 2)
            continue;
        m.major = dev.at(0).toUInt();
        m.minor = dev.at(1).toUInt();
        m.mountPoint = unescapeMountField(f.at(4));
        m.readOnly = f.at(5).split(',').contains("ro");
        m.fstype = QString::fromUtf8(f.at(dash + 1));
        m.source = unescapeMountField(f.at(dash + 2));
        if (!m.mountPoint.startsWith(QLatin1Char('/')))
            continue;
        out.append(m);
    }
    return out;
}

bool HealthProbe::localFilesystem(const QString &fstype)
{
    return localTypes().contains(fstype);
}

QVariantList HealthProbe::readDisks(const QString &mountInfoPath, const QString &sysfsRoot)
{
    QFile f(mountInfoPath);
    if (!f.open(QIODevice::ReadOnly))
        return {};
    const QList<Mount> mounts = parseMountInfo(f.readAll());

    // One entry per device; the shortest mount point names it.
    QHash<QString, Mount> byDevice;
    QStringList order;
    for (const Mount &m : mounts) {
        if (m.readOnly || !localFilesystem(m.fstype) || userMediaMount(m.mountPoint))
            continue;
        uint major = m.major;
        uint minor = m.minor;
        struct stat st{};
        if (m.source.startsWith(QLatin1String("/dev/")) && ::stat(QFile::encodeName(m.source).constData(), &st) == 0
            && S_ISBLK(st.st_mode)) {
            major = ::major(st.st_rdev);
            minor = ::minor(st.st_rdev);
        }
        if (onUsb(sysfsRoot, major, minor))
            continue;
        const QString key = m.source.startsWith(QLatin1String("/dev/"))
                                ? m.source
                                : QStringLiteral("%1:%2").arg(major).arg(minor);
        auto it = byDevice.find(key);
        if (it == byDevice.end()) {
            byDevice.insert(key, m);
            order.append(key);
        } else if (m.mountPoint.size() < it->mountPoint.size()) {
            *it = m;
        }
    }

    QVariantList out;
    for (const QString &key : std::as_const(order)) {
        const Mount &m = byDevice.value(key);
        struct statvfs vfs{};
        if (::statvfs(QFile::encodeName(m.mountPoint).constData(), &vfs) != 0)
            continue;
        const double size = double(vfs.f_blocks) * double(vfs.f_frsize);
        const double avail = double(vfs.f_bavail) * double(vfs.f_frsize);
        if (size <= 0)
            continue;
        out.append(QVariantMap{{QStringLiteral("mount"), m.mountPoint},
                               {QStringLiteral("source"), m.source},
                               {QStringLiteral("fstype"), m.fstype},
                               {QStringLiteral("size"), size},
                               {QStringLiteral("avail"), avail}});
    }
    return out;
}

QVariantList HealthProbe::readTemperatures(const QString &sysfsRoot)
{
    QVariantList out;
    static const QRegularExpression inputRe(QStringLiteral("^temp(\\d{1,3})_input$"));
    static const QRegularExpression tripRe(QStringLiteral("^trip_point_(\\d{1,2})_type$"));

    QSet<QString> chips;
    const QDir hwmon(sysfsRoot + QStringLiteral("/class/hwmon"));
    const QStringList hwmonDirs = hwmon.entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
    for (const QString &d : hwmonDirs) {
        const QString dir = hwmon.filePath(d);
        const QString chip = readSmall(dir + QStringLiteral("/name")).left(64);
        if (!chip.isEmpty())
            chips.insert(chip);
        if (chip == QLatin1String("drivetemp") || suspended(dir))
            continue;
        const QStringList files = QDir(dir).entryList(QDir::Files, QDir::Name);
        for (const QString &file : files) {
            const QRegularExpressionMatch match = inputRe.match(file);
            if (!match.hasMatch())
                continue;
            const QString n = match.captured(1);
            bool ok = false;
            const double celsius = milliCelsius(dir + QLatin1Char('/') + file, &ok);
            if (!ok || celsius < -50.0 || celsius > 250.0)
                continue;
            bool critOk = false;
            const double crit = milliCelsius(dir + QStringLiteral("/temp%1_crit").arg(n), &critOk);
            out.append(QVariantMap{{QStringLiteral("id"), QStringLiteral("%1/%2/%3").arg(chip, d, n)},
                                   {QStringLiteral("chip"), chip},
                                   {QStringLiteral("label"), readSmall(dir + QStringLiteral("/temp%1_label").arg(n)).left(64)},
                                   {QStringLiteral("celsius"), celsius},
                                   {QStringLiteral("critical"), critOk ? plausibleCritical(crit) : 0.0}});
        }
    }

    const QDir thermal(sysfsRoot + QStringLiteral("/class/thermal"));
    const QStringList zones = thermal.entryList({QStringLiteral("thermal_zone*")}, QDir::Dirs | QDir::NoDotAndDotDot,
                                                QDir::Name);
    for (const QString &z : zones) {
        const QString dir = thermal.filePath(z);
        const QString type = readSmall(dir + QStringLiteral("/type")).left(64);
        // A zone with an hwmon chip of its own (acpitz, ...) is reported there.
        if (type.isEmpty() || chips.contains(type) || readSmall(dir + QStringLiteral("/mode")) == QLatin1String("disabled")
            || suspended(dir))
            continue;
        bool ok = false;
        const double celsius = milliCelsius(dir + QStringLiteral("/temp"), &ok);
        if (!ok || celsius < -50.0 || celsius > 250.0)
            continue;
        double crit = 0.0;
        const QStringList files = QDir(dir).entryList(QDir::Files, QDir::Name);
        for (const QString &file : files) {
            const QRegularExpressionMatch match = tripRe.match(file);
            if (!match.hasMatch() || readSmall(dir + QLatin1Char('/') + file) != QLatin1String("critical"))
                continue;
            bool tripOk = false;
            const double t = milliCelsius(dir + QStringLiteral("/trip_point_%1_temp").arg(match.captured(1)), &tripOk);
            if (tripOk)
                crit = plausibleCritical(t);
            break;
        }
        out.append(QVariantMap{{QStringLiteral("id"), QStringLiteral("%1/%2").arg(type, z)},
                               {QStringLiteral("chip"), type},
                               {QStringLiteral("label"), QString()},
                               {QStringLiteral("celsius"), celsius},
                               {QStringLiteral("critical"), crit}});
    }
    return out;
}

} // namespace Eyot
