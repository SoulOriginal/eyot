// SPDX-License-Identifier: GPL-3.0-or-later
#include "keyschema.h"

#include <QDBusMetaType>
#include <QHash>
#include <QJsonArray>
#include <QJsonValue>
#include <QRegularExpression>
#include <QStringList>

#include <cmath>
#include <limits>


namespace eyotctl {

namespace {

const QHash<QString, KeyType> &activitySchema()
{
    static const QHash<QString, KeyType> schema = {
        {QStringLiteral("kind"), KeyType::String},
        {QStringLiteral("priority"), KeyType::String},
        {QStringLiteral("relevance"), KeyType::Double},
        {QStringLiteral("title"), KeyType::String},
        {QStringLiteral("subtitle"), KeyType::String},
        {QStringLiteral("body"), KeyType::String},
        {QStringLiteral("icon"), KeyType::String},
        {QStringLiteral("image"), KeyType::String},
        {QStringLiteral("progress"), KeyType::Double},
        {QStringLiteral("indeterminate"), KeyType::Bool},
        {QStringLiteral("accent"), KeyType::String},
        {QStringLiteral("countdown"), KeyType::Int64},
        {QStringLiteral("countup"), KeyType::Int64},
        {QStringLiteral("leading"), KeyType::Slot},
        {QStringLiteral("trailing"), KeyType::Slot},
        {QStringLiteral("minimal"), KeyType::Slot},
        {QStringLiteral("expanded"), KeyType::Expanded},
        {QStringLiteral("actions"), KeyType::Actions},
        {QStringLiteral("defaultAction"), KeyType::String},
        {QStringLiteral("timeout"), KeyType::Double},
        {QStringLiteral("staleAfter"), KeyType::Double},
        {QStringLiteral("dismissAfterEnd"), KeyType::Double},
        {QStringLiteral("ttl"), KeyType::Double},
        {QStringLiteral("bound"), KeyType::Bool},
        {QStringLiteral("mergeKey"), KeyType::String},
        {QStringLiteral("sticky"), KeyType::Bool},
        {QStringLiteral("alert"), KeyType::Bool},
        {QStringLiteral("private"), KeyType::Bool},
        {QStringLiteral("token"), KeyType::String},
        {QStringLiteral("created"), KeyType::Int64},
        {QStringLiteral("updated"), KeyType::Int64},
        {QStringLiteral("state"), KeyType::String},
        // Flash
        {QStringLiteral("duration"), KeyType::Double},
        // End options
        {QStringLiteral("status"), KeyType::String},
        {QStringLiteral("dismissAfter"), KeyType::Double},
        {QStringLiteral("final"), KeyType::Activity},
    };
    return schema;
}

const QHash<QString, KeyType> &actionSchema()
{
    static const QHash<QString, KeyType> schema = {
        {QStringLiteral("id"), KeyType::String},
        {QStringLiteral("label"), KeyType::String},
        {QStringLiteral("icon"), KeyType::String},
        {QStringLiteral("style"), KeyType::String},
        {QStringLiteral("toggled"), KeyType::Bool},
    };
    return schema;
}

// The type of a slot's "value" follows the slot's "type".
KeyType slotValueType(const QString &slotType)
{
    if (slotType == QLatin1String("progress") || slotType == QLatin1String("ring"))
        return KeyType::Double;
    if (slotType == QLatin1String("countdown"))
        return KeyType::Int64;
    if (slotType == QLatin1String("text") || slotType == QLatin1String("icon")
        || slotType == QLatin1String("image") || slotType == QLatin1String("glyph"))
        return KeyType::String;
    return KeyType::Unknown;
}

bool convert(const QJsonValue &value, KeyType type, const QString &path, QVariant *out, QString *error);

bool convertGeneric(const QJsonValue &value, const QString &path, QVariant *out, QString *error)
{
    switch (value.type()) {
    case QJsonValue::Null:
    case QJsonValue::Undefined:
        *error = QStringLiteral("%1: null is not allowed (D-Bus has no null value)").arg(path);
        return false;
    case QJsonValue::Bool:
        *out = value.toBool();
        return true;
    case QJsonValue::String:
        *out = value.toString();
        return true;
    case QJsonValue::Double: {
        const double d = value.toDouble();
        const qint64 i = value.toInteger(std::numeric_limits<qint64>::min());
        if (i != std::numeric_limits<qint64>::min() && double(i) == d)
            *out = qlonglong(i);
        else
            *out = d;
        return true;
    }
    case QJsonValue::Object: {
        QVariantMap map;
        const QJsonObject object = value.toObject();
        for (auto it = object.begin(); it != object.end(); ++it) {
            QVariant v;
            if (!convertGeneric(it.value(), path + QLatin1Char('.') + it.key(), &v, error))
                return false;
            map.insert(it.key(), v);
        }
        *out = map;
        return true;
    }
    case QJsonValue::Array: {
        const QJsonArray array = value.toArray();
        bool allStrings = true;
        bool allObjects = !array.isEmpty();
        for (const QJsonValue &v : array) {
            allStrings = allStrings && v.isString();
            allObjects = allObjects && v.isObject();
        }
        if (allStrings) {
            QStringList list;
            for (const QJsonValue &v : array)
                list << v.toString();
            *out = list; // as
            return true;
        }
        if (allObjects) {
            QList<QVariantMap> list;
            for (qsizetype i = 0; i < array.size(); ++i) {
                QVariant v;
                if (!convertGeneric(array.at(i), QStringLiteral("%1[%2]").arg(path).arg(i), &v, error))
                    return false;
                list << v.toMap();
            }
            *out = actionsVariant(list); // aa{sv}
            return true;
        }
        QVariantList list; // av
        for (qsizetype i = 0; i < array.size(); ++i) {
            QVariant v;
            if (!convertGeneric(array.at(i), QStringLiteral("%1[%2]").arg(path).arg(i), &v, error))
                return false;
            list << v;
        }
        *out = list;
        return true;
    }
    }
    *error = QStringLiteral("%1: unsupported value").arg(path);
    return false;
}

bool convertSchemaMap(const QJsonObject &object, const QHash<QString, KeyType> &schema,
                      const QString &path, QVariantMap *out, QString *error)
{
    for (auto it = object.begin(); it != object.end(); ++it) {
        const QString keyPath = path.isEmpty() ? it.key() : path + QLatin1Char('.') + it.key();
        QVariant v;
        if (!convert(it.value(), schema.value(it.key(), KeyType::Unknown), keyPath, &v, error))
            return false;
        out->insert(it.key(), v);
    }
    return true;
}

bool convertSlot(const QJsonValue &value, const QString &path, QVariant *out, QString *error)
{
    if (!value.isObject())
        return convertGeneric(value, path, out, error); // the host reports the wrong type
    const QJsonObject object = value.toObject();
    const QHash<QString, KeyType> schema = {
        {QStringLiteral("type"), KeyType::String},
        {QStringLiteral("value"), slotValueType(object.value(QLatin1String("type")).toString())},
        {QStringLiteral("color"), KeyType::String},
    };
    QVariantMap map;
    if (!convertSchemaMap(object, schema, path, &map, error))
        return false;
    *out = map;
    return true;
}

bool convertRegion(const QJsonValue &value, const QString &path, QVariant *out, QString *error)
{
    if (!value.isArray())
        return convertSlot(value, path, out, error);
    const QJsonArray array = value.toArray();
    QList<QVariantMap> items;
    for (qsizetype i = 0; i < array.size(); ++i) {
        QVariant v;
        if (!convertSlot(array.at(i), QStringLiteral("%1[%2]").arg(path).arg(i), &v, error))
            return false;
        if (v.metaType().id() != QMetaType::QVariantMap) {
            *error = QStringLiteral("%1[%2]: a slot must be an object").arg(path).arg(i);
            return false;
        }
        items << v.toMap();
    }
    *out = actionsVariant(items);
    return true;
}

bool convertExpanded(const QJsonValue &value, const QString &path, QVariant *out, QString *error)
{
    if (!value.isObject())
        return convertGeneric(value, path, out, error);
    const QJsonObject object = value.toObject();
    QVariantMap map;
    for (auto it = object.begin(); it != object.end(); ++it) {
        const QString keyPath = path + QLatin1Char('.') + it.key();
        QVariant v;
        bool ok = false;
        if (it.key() == QLatin1String("layout"))
            ok = convert(it.value(), KeyType::String, keyPath, &v, error);
        else if (it.key() == QLatin1String("leading") || it.key() == QLatin1String("trailing")
                 || it.key() == QLatin1String("center") || it.key() == QLatin1String("bottom"))
            ok = convertRegion(it.value(), keyPath, &v, error);
        else
            ok = convertGeneric(it.value(), keyPath, &v, error);
        if (!ok)
            return false;
        map.insert(it.key(), v);
    }
    *out = map;
    return true;
}

bool convertActions(const QJsonValue &value, const QString &path, QVariant *out, QString *error)
{
    if (!value.isArray())
        return convertGeneric(value, path, out, error);
    const QJsonArray array = value.toArray();
    QList<QVariantMap> actions;
    for (qsizetype i = 0; i < array.size(); ++i) {
        const QString itemPath = QStringLiteral("%1[%2]").arg(path).arg(i);
        if (!array.at(i).isObject()) {
            *error = QStringLiteral("%1: an action must be an object").arg(itemPath);
            return false;
        }
        QVariantMap map;
        if (!convertSchemaMap(array.at(i).toObject(), actionSchema(), itemPath, &map, error))
            return false;
        actions << map;
    }
    *out = actionsVariant(actions);
    return true;
}

bool convert(const QJsonValue &value, KeyType type, const QString &path, QVariant *out, QString *error)
{
    switch (type) {
    case KeyType::Double:
        if (value.isDouble()) {
            *out = value.toDouble();
            return true;
        }
        break;
    case KeyType::Int64:
        if (value.isDouble()) {
            const double d = value.toDouble();
            const qint64 exact = value.toInteger(std::numeric_limits<qint64>::min());
            if (exact != std::numeric_limits<qint64>::min()) {
                *out = qlonglong(exact);
                return true;
            }
            if (!std::isfinite(d) || std::fabs(d) > 9.2e18) {
                *error = QStringLiteral("%1: number out of range for an int64").arg(path);
                return false;
            }
            *out = qlonglong(std::llround(d));
            return true;
        }
        break;
    case KeyType::String:
    case KeyType::Bool:
    case KeyType::Unknown:
        break;
    case KeyType::Slot:
        return convertSlot(value, path, out, error);
    case KeyType::Expanded:
        return convertExpanded(value, path, out, error);
    case KeyType::Actions:
        return convertActions(value, path, out, error);
    case KeyType::Activity:
        if (value.isObject()) {
            QVariantMap map;
            if (!convertSchemaMap(value.toObject(), activitySchema(), path, &map, error))
                return false;
            *out = map;
            return true;
        }
        break;
    }
    // Strings stay strings and booleans stay booleans (the host never converts
    // them); a value of the wrong JSON type is passed on as it is, and the
    // host answers InvalidArgument.
    return convertGeneric(value, path, out, error);
}

} // namespace

KeyType activityKeyType(const QString &key)
{
    return activitySchema().value(key, KeyType::Unknown);
}

bool jsonToActivity(const QJsonObject &object, QVariantMap *out, QString *error)
{
    return convertSchemaMap(object, activitySchema(), QString(), out, error);
}

bool parseAction(const QString &text, QVariantMap *action, QString *error)
{
    const qsizetype first = text.indexOf(QLatin1Char(':'));
    if (first <= 0) {
        *error = QStringLiteral("--action needs ID:LABEL[:ICON], got \"%1\"").arg(text);
        return false;
    }
    const QString id = text.left(first);
    QString rest = text.mid(first + 1);
    QString icon;
    const qsizetype last = rest.lastIndexOf(QLatin1Char(':'));
    if (last >= 0) {
        icon = rest.mid(last + 1);
        rest = rest.left(last);
    }
    static const QRegularExpression idSyntax(QStringLiteral("^[A-Za-z0-9._:-]{1,32}$"));
    if (!idSyntax.match(id).hasMatch()) {
        *error = QStringLiteral("--action: \"%1\" is not a valid action id "
                                "(1 to 32 characters of A-Z a-z 0-9 . _ : -)").arg(id);
        return false;
    }
    if (rest.isEmpty()) {
        *error = QStringLiteral("--action %1: the label is empty").arg(text);
        return false;
    }
    action->insert(QStringLiteral("id"), id);
    action->insert(QStringLiteral("label"), rest);
    if (!icon.isEmpty())
        action->insert(QStringLiteral("icon"), icon);
    return true;
}

QVariant actionsVariant(const QList<QVariantMap> &actions)
{
    return QVariant::fromValue(actions);
}

void registerDBusTypes()
{
    qDBusRegisterMetaType<QList<QVariantMap>>();
}

bool isValidId(const QString &id)
{
    static const QRegularExpression syntax(QStringLiteral("^[A-Za-z0-9._:-]{1,64}$"));
    return syntax.match(id).hasMatch();
}

} // namespace eyotctl
