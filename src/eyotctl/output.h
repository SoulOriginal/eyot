// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QJsonValue>
#include <QList>
#include <QString>
#include <QStringList>
#include <QVariant>
#include <QVariantMap>

namespace eyotctl {

// Turns QtDBus values (QDBusArgument, QDBusVariant, nested maps and lists)
// into plain QVariantMap / QVariantList / scalars.
QVariant demarshal(const QVariant &value);
QVariantMap demarshalMap(const QVariantMap &map);

QJsonValue toJson(const QVariant &value);

// "key=value" lines; lists are comma-separated. Keys in `order` come first,
// the rest follow alphabetically.
QString keyValueLines(const QVariantMap &map, const QStringList &order);

// One line for watch: "state view=… primary=… …".
QString stateLine(const QVariantMap &state);

// The ordered keys of GetState and GetCapabilities.
QStringList stateKeyOrder();
QStringList capsKeyOrder();

// The table printed by "eyotctl list".
QString activityTable(const QList<QVariantMap> &activities);

// A scalar or list as text.
QString valueText(const QVariant &value);

} // namespace eyotctl
