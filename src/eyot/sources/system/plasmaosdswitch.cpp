// SPDX-License-Identifier: GPL-3.0-or-later
#include "plasmaosdswitch.h"

#include "filewatch.h"
#include "jsonfile.h"
#include "osdrestore.h"

#include <QCoreApplication>
#include <QFile>
#include <QFileInfo>
#include <QStandardPaths>

#ifdef EYOT_HAVE_KCONFIG
#include <KConfig>
#include <KConfigGroup>
#endif

namespace Eyot {

namespace {

const QString kFile = QStringLiteral("plasmarc");
const QString kGroup = QStringLiteral("OSD");
const QString kKey = QStringLiteral("Enabled");

struct Current {
    bool present = false;
    QString value;
};

#ifdef EYOT_HAVE_KCONFIG
// Only the user's own file: that is what is recorded and restored.
Current readCurrent()
{
    KConfig config(kFile, KConfig::SimpleConfig);
    const KConfigGroup group = config.group(kGroup);
    Current c;
    c.present = group.hasKey(kKey);
    if (c.present)
        c.value = group.readEntry(kKey, QString());
    return c;
}

bool isFalse(const Current &c)
{
    return c.present && c.value.trimmed().compare(QLatin1String("false"), Qt::CaseInsensitive) == 0;
}
#endif

} // namespace

PlasmaOsdSwitch::PlasmaOsdSwitch(QObject *parent)
    : QObject(parent)
{
    connect(qApp, &QCoreApplication::aboutToQuit, this, [this] {
        if (m_engaged)
            release();
    });
}

PlasmaOsdSwitch::~PlasmaOsdSwitch()
{
    if (m_engaged)
        release();
}

QString PlasmaOsdSwitch::configPath()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + QLatin1Char('/') + kFile;
}

bool PlasmaOsdSwitch::available() const
{
#ifdef EYOT_HAVE_KCONFIG
    return true;
#else
    return false;
#endif
}

bool PlasmaOsdSwitch::nativeEnabled() const
{
#ifdef EYOT_HAVE_KCONFIG
    return !isFalse(readCurrent());
#else
    return true;
#endif
}

void PlasmaOsdSwitch::setReplace(bool replace)
{
    if (m_replace == replace)
        return;
    m_replace = replace;
    Q_EMIT replaceChanged();
    if (m_complete)
        apply();
}

void PlasmaOsdSwitch::classBegin()
{
}

void PlasmaOsdSwitch::componentComplete()
{
    m_complete = true;
    apply();
}

void PlasmaOsdSwitch::apply()
{
    if (m_replace && !m_engaged) {
        engage();
    } else if (!m_replace && m_engaged) {
        release();
    } else if (!m_replace && QFileInfo(OsdRestore::recordPath()).isFile()) {
        // A record left behind by a crash (or a kill) while replace mode was on.
        release();
    }
}

bool PlasmaOsdSwitch::engage()
{
#ifdef EYOT_HAVE_KCONFIG
    const QString recordPath = OsdRestore::recordPath();
    const Current now = readCurrent();
    if (QFileInfo(recordPath).isFile()) {
        // Started again after a crash while replace mode was on: the record holds the value
        // from before Eyot. If the user turned the pop-ups on in the meantime, respect that.
        QVariantMap map;
        QString error;
        OsdRestore::Record rec;
        if (!readJsonObject(recordPath, 4096, &map, &error) || !OsdRestore::fromMap(map, &rec, &error)) {
            setError(QStringLiteral("unusable OSD record: %1").arg(error));
            return false;
        }
        if (!isFalse(now)) {
            QFile::remove(recordPath);
            setEngaged(false);
            Q_EMIT userReenabled();
            return false;
        }
    } else {
        OsdRestore::Record rec;
        rec.present = now.present;
        rec.value = now.present ? (isFalse(now) ? QStringLiteral("false") : QStringLiteral("true")) : QString();
        QString error;
        if (!writeJsonObject(recordPath, OsdRestore::toMap(rec), QFileDevice::ReadOwner | QFileDevice::WriteOwner,
                             &error)) {
            // Without a record nothing could be restored: leave Plasma alone.
            setError(QStringLiteral("cannot record the OSD setting: %1").arg(error));
            return false;
        }
        KConfig config(kFile, KConfig::SimpleConfig);
        KConfigGroup group = config.group(kGroup);
        group.writeEntry(kKey, false, KConfig::Notify);
        if (!config.sync()) {
            QFile::remove(recordPath);
            setError(QStringLiteral("cannot write %1").arg(kFile));
            return false;
        }
    }
    if (!m_watch) {
        m_watch = new FileWatch(150, this);
        connect(m_watch, &FileWatch::changed, this, &PlasmaOsdSwitch::onConfigChanged);
    }
    m_watch->setFiles({configPath()});
    setError(QString());
    setEngaged(true);
    return true;
#else
    setError(QStringLiteral("built without KConfig"));
    return false;
#endif
}

void PlasmaOsdSwitch::release()
{
    if (m_watch)
        m_watch->setFiles({});
#ifdef EYOT_HAVE_KCONFIG
    // Eyot only ever writes false. Any other value now was set by someone else (the user in
    // System Settings, most likely): keep it and just drop the record.
    if (QFileInfo(OsdRestore::recordPath()).isFile() && !isFalse(readCurrent())) {
        QFile::remove(OsdRestore::recordPath());
        setEngaged(false);
        return;
    }
#endif
    if (OsdRestore::restore(false) != 0)
        setError(QStringLiteral("cannot restore Plasma's OSD setting"));
    setEngaged(false);
}

void PlasmaOsdSwitch::onConfigChanged()
{
#ifdef EYOT_HAVE_KCONFIG
    if (!m_engaged || isFalse(readCurrent()))
        return;
    // Never fight the user: drop the record, write nothing.
    if (m_watch)
        m_watch->setFiles({});
    QFile::remove(OsdRestore::recordPath());
    setEngaged(false);
    Q_EMIT userReenabled();
#endif
}

void PlasmaOsdSwitch::setEngaged(bool engaged)
{
    if (m_engaged == engaged)
        return;
    m_engaged = engaged;
    Q_EMIT engagedChanged();
}

void PlasmaOsdSwitch::setError(const QString &error)
{
    if (m_error == error)
        return;
    m_error = error;
    Q_EMIT errorChanged();
}

} // namespace Eyot
