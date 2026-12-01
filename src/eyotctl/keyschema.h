// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QJsonObject>
#include <QList>
#include <QString>
#include <QVariantMap>

namespace eyotctl {

// The D-Bus type of a known key (docs/api.md, "The activity dictionary"). Values are typed from this
// schema so that, for example, "countdown" always travels as an int64 (x) and
// "progress" as a double (d), whatever the JSON number looks like.
enum class KeyType {
    Unknown,
    String,   // s
    Double,   // d
    Int64,    // x
    Bool,     // b
    Slot,     // a{sv} content slot
    Expanded, // a{sv} expanded card
    Actions,  // aa{sv} buttons
    Activity, // a{sv} with activity keys ("final" of End)
};

KeyType activityKeyType(const QString &key);

// Converts a JSON object with activity keys into a dictionary ready for D-Bus.
// Returns false and sets *error (with the key path) when a value cannot be
// represented, for example a JSON null.
bool jsonToActivity(const QJsonObject &object, QVariantMap *out, QString *error);

// Parses "ID:LABEL[:ICON]". The label may contain ':' only if
// an icon field follows (possibly empty): "ratio:1:2:" is id "ratio",
// label "1:2", no icon.
bool parseAction(const QString &text, QVariantMap *action, QString *error);

// Wraps a list of action dictionaries so that QtDBus sends it as aa{sv}.
QVariant actionsVariant(const QList<QVariantMap> &actions);

// Registers the meta types needed for aa{sv}. Call once at start-up.
void registerDBusTypes();

// Id syntax: 1 to 64 characters of [A-Za-z0-9._:-].
bool isValidId(const QString &id);

} // namespace eyotctl
