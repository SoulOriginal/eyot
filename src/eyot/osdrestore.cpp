// SPDX-License-Identifier: GPL-3.0-or-later
#include "osdrestore.h"

#include "jsonfile.h"

#include <QFile>
#include <QFileInfo>

#include <cstdio>

#ifdef EYOT_HAVE_KCONFIG
#include <KConfig>
#include <KConfigGroup>
#endif

namespace Eyot::OsdRestore {

QString recordPath()
{
    return stateDirectory() + QStringLiteral("/osd-restore.json");
}

QVariantMap toMap(const Record &r)
{
    return {
        {QStringLiteral("schemaVersion"), 1},
        {QStringLiteral("file"), r.file},
        {QStringLiteral("group"), r.group},
        {QStringLiteral("key"), r.key},
        {QStringLiteral("present"), r.present},
        {QStringLiteral("value"), r.value},
    };
}

bool fromMap(const QVariantMap &map, Record *r, QString *error)
{
    auto fail = [error](const char *msg) {
        if (error)
            *error = QString::fromLatin1(msg);
        return false;
    };
    if (map.value(QStringLiteral("schemaVersion")).toInt() != 1)
        return fail("unsupported schemaVersion");
    Record rec;
    rec.file = map.value(QStringLiteral("file"), rec.file).toString();
    rec.group = map.value(QStringLiteral("group"), rec.group).toString();
    rec.key = map.value(QStringLiteral("key"), rec.key).toString();
    // Only Plasma's OSD switch is ever recorded; refuse anything else so that
    // a tampered record cannot make us write other settings.
    if (rec.file != QLatin1String("plasmarc") || rec.group != QLatin1String("OSD") || rec.key != QLatin1String("Enabled"))
        return fail("the record names an unexpected setting");
    const QVariant present = map.value(QStringLiteral("present"));
    if (present.metaType().id() != QMetaType::Bool)
        return fail("\"present\" is missing");
    rec.present = present.toBool();
    rec.value = map.value(QStringLiteral("value")).toString();
    if (rec.present && rec.value != QLatin1String("true") && rec.value != QLatin1String("false"))
        return fail("\"value\" is not true or false");
    *r = rec;
    return true;
}

int restore(bool verbose)
{
    const QString path = recordPath();
    if (!QFileInfo(path).isFile()) {
        if (verbose)
            std::fprintf(stdout, "eyot: no OSD setting to restore\n");
        return 0;
    }
    QVariantMap map;
    QString error;
    Record rec;
    if (!readJsonObject(path, 4096, &map, &error) || !fromMap(map, &rec, &error)) {
        std::fprintf(stderr, "eyot: %s: %s\n", qPrintable(path), qPrintable(error));
        return 1;
    }
#ifdef EYOT_HAVE_KCONFIG
    KConfig config(rec.file, KConfig::SimpleConfig);
    KConfigGroup group = config.group(rec.group);
    if (rec.present)
        group.writeEntry(rec.key, rec.value, KConfig::Notify);
    else
        group.deleteEntry(rec.key, KConfig::Notify);
    if (!config.sync()) {
        std::fprintf(stderr, "eyot: could not write %s\n", qPrintable(rec.file));
        return 1;
    }
    QFile::remove(path);
    if (verbose)
        std::fprintf(stdout, "eyot: Plasma's OSD setting restored\n");
    return 0;
#else
    std::fprintf(stderr, "eyot: built without KConfig, cannot restore the OSD setting\n");
    return 1;
#endif
}

} // namespace Eyot::OsdRestore
