// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QString>
#include <QVariantMap>

namespace Eyot::OsdRestore {

// The record that the OSD "replace" mode leaves in the state directory before
// it turns Plasma's own OSD off:
//
//   ~/.local/state/eyot/osd-restore.json
//   {"schemaVersion": 1, "file": "plasmarc", "group": "OSD", "key": "Enabled",
//    "present": true|false, "value": "<previous text value>"}
//
// "present": false means the key did not exist; restoring then deletes it
// instead of writing true.
QString recordPath();

struct Record {
    QString file = QStringLiteral("plasmarc");
    QString group = QStringLiteral("OSD");
    QString key = QStringLiteral("Enabled");
    bool present = false;
    QString value;
};

QVariantMap toMap(const Record &r);
bool fromMap(const QVariantMap &map, Record *r, QString *error);

// Writes the previous value back (with KConfig's change notification) and
// removes the record. Returns 0 on success or when there is nothing to
// restore, 1 on failure; messages go to stdout/stderr. Used by
// `eyot --restore-osd` (the uninstaller) and at start-up after a crash.
int restore(bool verbose);

} // namespace Eyot::OsdRestore
