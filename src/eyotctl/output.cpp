// SPDX-License-Identifier: GPL-3.0-or-later
#include "output.h"

#include <QDBusArgument>
#include <QDBusObjectPath>
#include <QDBusSignature>
#include <QDBusVariant>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>

#include <algorithm>
#include <cmath>
#include <limits>

namespace eyotctl {

namespace {

QVariant demarshalArgument(const QDBusArgument &arg)
{
    switch (arg.currentType()) {
    case QDBusArgument::BasicType:
    case QDBusArgument::VariantType:
        return demarshal(arg.asVariant());
    case QDBusArgument::ArrayType: {
        QVariantList list;
        arg.beginArray();
        while (!arg.atEnd())
            list << demarshalArgument(arg);
        arg.endArray();
        return list;
    }
    case QDBusArgument::MapType: {
        QVariantMap map;
        arg.beginMap();
        while (!arg.atEnd()) {
            arg.beginMapEntry();
            const QVariant key = demarshalArgument(arg);
            const QVariant value = demarshalArgument(arg);
            arg.endMapEntry();
            map.insert(key.toString(), value);
        }
        arg.endMap();
        return map;
    }
    case QDBusArgument::StructureType: {
        QVariantList fields;
        arg.beginStructure();
        while (!arg.atEnd())
            fields << demarshalArgument(arg);
        arg.endStructure();
        return fields;
    }
    case QDBusArgument::MapEntryType:
    case QDBusArgument::UnknownType:
        break;
    }
    return QVariant();
}

QString orderedLines(const QVariantMap &map, const QStringList &order, const QString &separator)
{
    QStringList keys;
    for (const QString &key : order) {
        if (map.contains(key))
            keys << key;
    }
    QStringList rest;
    for (auto it = map.begin(); it != map.end(); ++it) {
        if (!order.contains(it.key()))
            rest << it.key();
    }
    std::sort(rest.begin(), rest.end());
    keys << rest;

    QStringList parts;
    for (const QString &key : keys)
        parts << key + QLatin1Char('=') + valueText(map.value(key));
    return parts.join(separator);
}

} // namespace

QVariant demarshal(const QVariant &value)
{
    const int type = value.metaType().id();
    if (type == qMetaTypeId<QDBusArgument>())
        return demarshalArgument(value.value<QDBusArgument>());
    if (type == qMetaTypeId<QDBusVariant>())
        return demarshal(value.value<QDBusVariant>().variant());
    if (type == qMetaTypeId<QDBusObjectPath>())
        return value.value<QDBusObjectPath>().path();
    if (type == qMetaTypeId<QDBusSignature>())
        return value.value<QDBusSignature>().signature();
    if (type == QMetaType::QVariantMap)
        return demarshalMap(value.toMap());
    if (type == qMetaTypeId<QList<QVariantMap>>()) {
        QVariantList list;
        for (const QVariantMap &m : value.value<QList<QVariantMap>>())
            list << demarshalMap(m);
        return list;
    }
    if (type == QMetaType::QVariantList) {
        QVariantList list;
        for (const QVariant &v : value.toList())
            list << demarshal(v);
        return list;
    }
    return value;
}

QVariantMap demarshalMap(const QVariantMap &map)
{
    QVariantMap out;
    for (auto it = map.begin(); it != map.end(); ++it)
        out.insert(it.key(), demarshal(it.value()));
    return out;
}

QJsonValue toJson(const QVariant &value)
{
    switch (value.metaType().id()) {
    case QMetaType::Bool:
        return value.toBool();
    case QMetaType::UChar:
    case QMetaType::Short:
    case QMetaType::UShort:
    case QMetaType::Int:
    case QMetaType::UInt:
    case QMetaType::Long:
    case QMetaType::LongLong:
        return qint64(value.toLongLong());
    case QMetaType::ULong:
    case QMetaType::ULongLong: {
        const qulonglong u = value.toULongLong();
        if (u <= qulonglong(std::numeric_limits<qint64>::max()))
            return qint64(u);
        return double(u);
    }
    case QMetaType::Double:
    case QMetaType::Float: {
        const double d = value.toDouble();
        if (!std::isfinite(d))
            return QJsonValue(QJsonValue::Null);
        return d;
    }
    case QMetaType::QString:
        return value.toString();
    case QMetaType::QStringList: {
        QJsonArray array;
        for (const QString &s : value.toStringList())
            array.append(s);
        return array;
    }
    case QMetaType::QByteArray:
        return QString::fromLatin1(value.toByteArray().toBase64());
    case QMetaType::QVariantList: {
        QJsonArray array;
        for (const QVariant &v : value.toList())
            array.append(toJson(v));
        return array;
    }
    case QMetaType::QVariantMap: {
        QJsonObject object;
        const QVariantMap map = value.toMap();
        for (auto it = map.begin(); it != map.end(); ++it)
            object.insert(it.key(), toJson(it.value()));
        return object;
    }
    default:
        break;
    }
    const QVariant plain = demarshal(value);
    if (plain.metaType() != value.metaType())
        return toJson(plain);
    if (!value.isValid())
        return QJsonValue(QJsonValue::Null);
    return value.toString();
}

QString valueText(const QVariant &value)
{
    switch (value.metaType().id()) {
    case QMetaType::Bool:
        return value.toBool() ? QStringLiteral("true") : QStringLiteral("false");
    case QMetaType::Double:
        return QString::number(value.toDouble(), 'g', 15);
    case QMetaType::QStringList:
        return value.toStringList().join(QLatin1Char(','));
    case QMetaType::QVariantList: {
        QStringList parts;
        for (const QVariant &v : value.toList())
            parts << valueText(v);
        return parts.join(QLatin1Char(','));
    }
    case QMetaType::QVariantMap:
        return QString::fromUtf8(QJsonDocument(toJson(value).toObject()).toJson(QJsonDocument::Compact));
    default:
        return value.toString();
    }
}

QStringList stateKeyOrder()
{
    return {QStringLiteral("view"), QStringLiteral("primary"), QStringLiteral("secondary"),
            QStringLiteral("expanded"), QStringLiteral("pinned"), QStringLiteral("paused"),
            QStringLiteral("count")};
}

QStringList capsKeyOrder()
{
    return {QStringLiteral("apiVersion"), QStringLiteral("maxPayloadBytes"), QStringLiteral("maxActions"),
            QStringLiteral("kinds"), QStringLiteral("contentTypes"), QStringLiteral("features")};
}

QString keyValueLines(const QVariantMap &map, const QStringList &order)
{
    const QString lines = orderedLines(map, order, QStringLiteral("\n"));
    return lines.isEmpty() ? lines : lines + QLatin1Char('\n');
}

QString stateLine(const QVariantMap &state)
{
    return QStringLiteral("state ") + orderedLines(state, stateKeyOrder(), QStringLiteral(" "));
}

QString activityTable(const QList<QVariantMap> &activities)
{
    if (activities.isEmpty())
        return QString();
    const QStringList headers = {QStringLiteral("ID"), QStringLiteral("STATE"), QStringLiteral("KIND"),
                                 QStringLiteral("PRIORITY"), QStringLiteral("PROGRESS"), QStringLiteral("TITLE")};
    QList<QStringList> rows;
    for (const QVariantMap &a : activities) {
        QString progress = QStringLiteral("-");
        if (a.value(QStringLiteral("indeterminate")).toBool()) {
            progress = QStringLiteral("…");
        } else if (a.contains(QStringLiteral("progress"))) {
            const double p = a.value(QStringLiteral("progress")).toDouble();
            if (p >= 0)
                progress = QString::number(qRound(p * 100)) + QLatin1Char('%');
        }
        rows << QStringList{a.value(QStringLiteral("id")).toString(),
                            a.value(QStringLiteral("state")).toString(),
                            a.value(QStringLiteral("kind")).toString(),
                            a.value(QStringLiteral("priority")).toString(),
                            progress,
                            a.value(QStringLiteral("title")).toString()};
    }
    QList<qsizetype> widths;
    for (const QString &h : headers)
        widths << h.size();
    for (const QStringList &row : rows) {
        for (qsizetype i = 0; i < row.size(); ++i)
            widths[i] = std::max(widths[i], row[i].size());
    }
    auto format = [&widths](const QStringList &cells) {
        QString line;
        for (qsizetype i = 0; i < cells.size(); ++i) {
            if (i + 1 == cells.size())
                line += cells[i];
            else
                line += cells[i].leftJustified(widths[i]) + QStringLiteral("  ");
        }
        return line + QLatin1Char('\n');
    };
    QString out = format(headers);
    for (const QStringList &row : rows)
        out += format(row);
    return out;
}

} // namespace eyotctl
