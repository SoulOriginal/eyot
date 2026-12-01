// SPDX-License-Identifier: GPL-3.0-or-later
#include "jsconvert.h"

#include <QDBusObjectPath>
#include <QDBusSignature>
#include <QDBusVariant>
#include <QJSEngine>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

namespace Eyot {

QJSValue toJs(QJSEngine *engine, const QVariant &value)
{
    const int type = value.metaType().id();
    if (!value.isValid())
        return QJSValue(QJSValue::UndefinedValue);
    if (type == qMetaTypeId<QJSValue>())
        return value.value<QJSValue>();
    if (type == qMetaTypeId<QDBusVariant>())
        return toJs(engine, qvariant_cast<QDBusVariant>(value).variant());
    if (type == qMetaTypeId<QDBusObjectPath>() || type == qMetaTypeId<QDBusSignature>()) {
        QJSValue obj = engine->newObject();
        const bool path = type == qMetaTypeId<QDBusObjectPath>();
        obj.setProperty(QStringLiteral("$dbusType"), path ? QStringLiteral("o") : QStringLiteral("g"));
        obj.setProperty(QStringLiteral("value"), path ? qvariant_cast<QDBusObjectPath>(value).path()
                                                      : qvariant_cast<QDBusSignature>(value).signature());
        return obj;
    }

    switch (type) {
    case QMetaType::Bool:
        return QJSValue(value.toBool());
    case QMetaType::UChar:
    case QMetaType::Short:
    case QMetaType::UShort:
    case QMetaType::Int:
    case QMetaType::UInt:
    case QMetaType::LongLong:
    case QMetaType::ULongLong:
    case QMetaType::Float:
    case QMetaType::Double:
        return QJSValue(value.toDouble());
    case QMetaType::QString:
        return QJSValue(value.toString());
    case QMetaType::QStringList: {
        const QStringList list = value.toStringList();
        QJSValue arr = engine->newArray(uint(list.size()));
        for (qsizetype i = 0; i < list.size(); ++i)
            arr.setProperty(quint32(i), list.at(i));
        return arr;
    }
    case QMetaType::QVariantList: {
        const QVariantList list = value.toList();
        QJSValue arr = engine->newArray(uint(list.size()));
        for (qsizetype i = 0; i < list.size(); ++i)
            arr.setProperty(quint32(i), toJs(engine, list.at(i)));
        return arr;
    }
    case QMetaType::QVariantMap: {
        const QVariantMap map = value.toMap();
        QJSValue obj = engine->newObject();
        for (auto it = map.cbegin(); it != map.cend(); ++it)
            obj.setProperty(it.key(), toJs(engine, it.value()));
        return obj;
    }
    default:
        break;
    }
    return engine->toScriptValue(value);
}

} // namespace Eyot
