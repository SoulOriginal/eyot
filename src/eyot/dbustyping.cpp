// SPDX-License-Identifier: GPL-3.0-or-later
#include "dbustyping.h"

#include <QDBusMetaType>
#include <QDBusObjectPath>
#include <QDBusSignature>
#include <QDBusVariant>
#include <QJSValue>

#include <cmath>
#include <limits>

namespace Eyot::DBusTyping {

namespace {

QVariant plain(const QVariant &v)
{
    if (v.metaType().id() == qMetaTypeId<QJSValue>())
        return v.value<QJSValue>().toVariant();
    return v;
}

bool isNumber(const QVariant &v)
{
    switch (v.metaType().id()) {
    case QMetaType::Int:
    case QMetaType::UInt:
    case QMetaType::LongLong:
    case QMetaType::ULongLong:
    case QMetaType::Double:
    case QMetaType::Float:
    case QMetaType::Short:
    case QMetaType::UShort:
    case QMetaType::UChar:
        return true;
    default:
        return false;
    }
}

bool isMapList(const QVariantList &list)
{
    if (list.isEmpty())
        return false;
    for (const QVariant &e : list) {
        if (plain(e).metaType().id() != QMetaType::QVariantMap)
            return false;
    }
    return true;
}

bool isStringList(const QVariantList &list)
{
    for (const QVariant &e : list) {
        if (plain(e).metaType().id() != QMetaType::QString)
            return false;
    }
    return true;
}

qlonglong toInt64(const QVariant &v)
{
    const double d = v.toDouble();
    if (!std::isfinite(d))
        return 0;
    if (d >= 9.2e18)
        return std::numeric_limits<qlonglong>::max();
    if (d <= -9.2e18)
        return std::numeric_limits<qlonglong>::min();
    return qlonglong(std::llround(d));
}

bool droppedKey(const QString &key)
{
    return key == QLatin1String("token") || key == QLatin1String("owner") || key == QLatin1String("alert")
        || key.startsWith(QLatin1Char('_')) || key.startsWith(QLatin1Char('$'));
}

QVariant generic(const QVariant &in);

QVariantMap genericMap(const QVariantMap &in)
{
    QVariantMap out;
    for (auto it = in.cbegin(); it != in.cend(); ++it) {
        if (droppedKey(it.key()))
            continue;
        QVariant v = generic(it.value());
        if (v.isValid())
            out.insert(it.key(), v);
    }
    return out;
}

QList<QVariantMap> mapList(const QVariantList &list, QVariantMap (*convert)(const QVariantMap &))
{
    QList<QVariantMap> out;
    for (const QVariant &e : list)
        out.append(convert(plain(e).toMap()));
    return out;
}

QVariant generic(const QVariant &in)
{
    const QVariant v = plain(in);
    const int type = v.metaType().id();
    if (!v.isValid() || v.isNull())
        return {};
    if (type == QMetaType::Bool || type == QMetaType::QString)
        return v;
    if (isNumber(v))
        return QVariant(v.toDouble());
    if (type == QMetaType::QStringList)
        return v;
    if (type == QMetaType::QVariantMap)
        return genericMap(v.toMap());
    if (type == QMetaType::QVariantList) {
        const QVariantList list = v.toList();
        if (list.isEmpty())
            return QVariant(QStringList());
        if (isStringList(list)) {
            QStringList out;
            for (const QVariant &e : list)
                out.append(plain(e).toString());
            return out;
        }
        if (isMapList(list))
            return QVariant::fromValue(mapList(list, genericMap));
        QVariantList out;
        for (const QVariant &e : list) {
            QVariant g = generic(e);
            if (g.isValid())
                out.append(QVariant::fromValue(QDBusVariant(g)));
        }
        return out;
    }
    return v.toString();
}

QVariantMap slotToDBus(const QVariantMap &slot)
{
    QVariantMap out = genericMap(slot);
    const QString type = slot.value(QStringLiteral("type")).toString();
    const auto value = slot.constFind(QStringLiteral("value"));
    if (value != slot.cend() && isNumber(plain(value.value()))) {
        if (type == QLatin1String("countdown"))
            out.insert(QStringLiteral("value"), toInt64(plain(value.value())));
        else
            out.insert(QStringLiteral("value"), plain(value.value()).toDouble());
    }
    return out;
}

QVariant regionToDBus(const QVariant &region)
{
    const QVariant v = plain(region);
    if (v.metaType().id() == QMetaType::QVariantList)
        return QVariant::fromValue(mapList(v.toList(), slotToDBus));
    if (v.metaType().id() == QMetaType::QVariantMap)
        return slotToDBus(v.toMap());
    return generic(v);
}

QVariantMap actionToDBus(const QVariantMap &action)
{
    return genericMap(action);
}

} // namespace

void registerTypes()
{
    qDBusRegisterMetaType<QList<QVariantMap>>();
}

QVariantMap activityToDBus(const QVariantMap &activity)
{
    static const QStringList int64Keys = {QStringLiteral("created"), QStringLiteral("updated"),
                                          QStringLiteral("countdown"), QStringLiteral("countup")};
    static const QStringList slotKeys = {QStringLiteral("leading"), QStringLiteral("trailing"),
                                         QStringLiteral("minimal")};
    static const QStringList regionKeys = {QStringLiteral("leading"), QStringLiteral("trailing"),
                                           QStringLiteral("center"), QStringLiteral("bottom")};
    QVariantMap out;
    for (auto it = activity.cbegin(); it != activity.cend(); ++it) {
        const QString &key = it.key();
        if (droppedKey(key))
            continue;
        const QVariant v = plain(it.value());
        if (!v.isValid() || v.isNull())
            continue;
        if (int64Keys.contains(key) && isNumber(v)) {
            out.insert(key, toInt64(v));
        } else if (slotKeys.contains(key) && v.metaType().id() == QMetaType::QVariantMap) {
            out.insert(key, slotToDBus(v.toMap()));
        } else if (key == QLatin1String("expanded") && v.metaType().id() == QMetaType::QVariantMap) {
            const QVariantMap card = v.toMap();
            QVariantMap typed;
            for (auto c = card.cbegin(); c != card.cend(); ++c) {
                if (droppedKey(c.key()))
                    continue;
                QVariant r = regionKeys.contains(c.key()) ? regionToDBus(c.value()) : generic(c.value());
                if (r.isValid())
                    typed.insert(c.key(), r);
            }
            out.insert(key, typed);
        } else if (key == QLatin1String("actions") && v.metaType().id() == QMetaType::QVariantList) {
            out.insert(key, QVariant::fromValue(mapList(v.toList(), actionToDBus)));
        } else {
            QVariant g = generic(v);
            if (g.isValid())
                out.insert(key, g);
        }
    }
    return out;
}

QVariantMap stateToDBus(const QVariantMap &state)
{
    QVariantMap out;
    const QString view = plain(state.value(QStringLiteral("view"))).toString();
    out.insert(QStringLiteral("view"), view.isEmpty() ? QStringLiteral("idle") : view);
    out.insert(QStringLiteral("primary"), plain(state.value(QStringLiteral("primary"))).toString());
    QStringList secondary;
    const QVariant sec = plain(state.value(QStringLiteral("secondary")));
    if (sec.metaType().id() == QMetaType::QStringList) {
        secondary = sec.toStringList();
    } else {
        const QVariantList list = sec.toList();
        for (const QVariant &e : list)
            secondary.append(plain(e).toString());
    }
    out.insert(QStringLiteral("secondary"), secondary);
    out.insert(QStringLiteral("expanded"), plain(state.value(QStringLiteral("expanded"))).toBool());
    out.insert(QStringLiteral("pinned"), plain(state.value(QStringLiteral("pinned"))).toBool());
    out.insert(QStringLiteral("paused"), plain(state.value(QStringLiteral("paused"))).toBool());
    const double count = plain(state.value(QStringLiteral("count"))).toDouble();
    out.insert(QStringLiteral("count"), uint(std::isfinite(count) && count > 0 ? std::llround(count) : 0));
    return out;
}

namespace {

int completeTypeLength(const QString &sig, qsizetype pos)
{
    if (pos >= sig.size())
        return -1;
    const QChar c = sig.at(pos);
    static const QString basic = QStringLiteral("ybnqiuxtdsoghv");
    if (basic.contains(c))
        return 1;
    if (c == QLatin1Char('a')) {
        const int inner = completeTypeLength(sig, pos + 1);
        return inner < 0 ? -1 : inner + 1;
    }
    if (c == QLatin1Char('(') || c == QLatin1Char('{')) {
        const QChar close = c == QLatin1Char('(') ? QLatin1Char(')') : QLatin1Char('}');
        qsizetype p = pos + 1;
        int members = 0;
        while (p < sig.size() && sig.at(p) != close) {
            const int len = completeTypeLength(sig, p);
            if (len < 0)
                return -1;
            p += len;
            ++members;
        }
        if (p >= sig.size() || members == 0 || (c == QLatin1Char('{') && members != 2))
            return -1;
        return int(p - pos + 1);
    }
    return -1;
}

QVariant guessed(const QVariant &in)
{
    const QVariant v = plain(in);
    const int type = v.metaType().id();
    if (type == qMetaTypeId<QDBusVariant>())
        return qvariant_cast<QDBusVariant>(v).variant();
    if (isNumber(v) && type != QMetaType::Double && type != QMetaType::Float)
        return v;
    if (type == QMetaType::Double) {
        const double d = v.toDouble();
        if (std::isfinite(d) && std::floor(d) == d && std::fabs(d) <= 2147483647.0)
            return int(d);
        return d;
    }
    if (type == QMetaType::QVariantMap) {
        QVariantMap out;
        const QVariantMap in = v.toMap();
        for (auto it = in.cbegin(); it != in.cend(); ++it)
            out.insert(it.key(), guessed(it.value()));
        return out;
    }
    if (type == QMetaType::QVariantList) {
        const QVariantList list = v.toList();
        if (!list.isEmpty() && isStringList(list)) {
            QStringList out;
            for (const QVariant &e : list)
                out.append(plain(e).toString());
            return out;
        }
        QVariantList out;
        for (const QVariant &e : list)
            out.append(QVariant::fromValue(QDBusVariant(guessed(e))));
        return out;
    }
    return v;
}

} // namespace

QStringList splitSignature(const QString &signature, bool *ok)
{
    QStringList out;
    qsizetype pos = 0;
    while (pos < signature.size()) {
        const int len = completeTypeLength(signature, pos);
        if (len < 0) {
            if (ok)
                *ok = false;
            return {};
        }
        out.append(signature.mid(pos, len));
        pos += len;
    }
    if (ok)
        *ok = true;
    return out;
}

bool toDBus(const QVariant &value, const QString &signature, QVariant *out, QString *error)
{
    const QVariant v = plain(value);
    auto fail = [&](const QString &msg) {
        if (error)
            *error = msg;
        return false;
    };
    if (signature.isEmpty())
        return fail(QStringLiteral("empty signature"));

    const QChar c = signature.at(0);
    if (signature.size() == 1) {
        bool okNumber = true;
        switch (c.toLatin1()) {
        case 'y': *out = QVariant::fromValue(uchar(v.toUInt(&okNumber))); break;
        case 'b': *out = v.toBool(); break;
        case 'n': *out = QVariant::fromValue(short(v.toInt(&okNumber))); break;
        case 'q': *out = QVariant::fromValue(ushort(v.toUInt(&okNumber))); break;
        case 'i': *out = int(std::lround(v.toDouble(&okNumber))); break;
        case 'u': *out = uint(std::llround(v.toDouble(&okNumber))); break;
        case 'x': *out = toInt64(v); break;
        case 't': *out = qulonglong(std::max<qlonglong>(0, toInt64(v))); break;
        case 'd': *out = v.toDouble(&okNumber); break;
        case 's': *out = v.toString(); break;
        case 'o': *out = QVariant::fromValue(QDBusObjectPath(v.toString())); break;
        case 'g': *out = QVariant::fromValue(QDBusSignature(v.toString())); break;
        case 'v': *out = QVariant::fromValue(QDBusVariant(guessed(v))); break;
        default: return fail(QStringLiteral("unsupported type %1").arg(signature));
        }
        if (!okNumber)
            return fail(QStringLiteral("value is not a number for type %1").arg(signature));
        return true;
    }

    if (signature == QLatin1String("as")) {
        QStringList list;
        const QVariantList in = v.toList();
        for (const QVariant &e : in)
            list.append(plain(e).toString());
        *out = list;
        return true;
    }
    if (signature == QLatin1String("ao")) {
        QList<QDBusObjectPath> list;
        const QVariantList in = v.toList();
        for (const QVariant &e : in)
            list.append(QDBusObjectPath(plain(e).toString()));
        *out = QVariant::fromValue(list);
        return true;
    }
    if (signature == QLatin1String("ay")) {
        *out = v.metaType().id() == QMetaType::QByteArray ? v.toByteArray() : v.toString().toUtf8();
        return true;
    }
    if (signature == QLatin1String("av")) {
        QVariantList list;
        const QVariantList in = v.toList();
        for (const QVariant &e : in)
            list.append(QVariant::fromValue(QDBusVariant(guessed(e))));
        *out = list;
        return true;
    }
    if (signature == QLatin1String("a{sv}")) {
        QVariantMap map;
        const QVariantMap in = v.toMap();
        for (auto it = in.cbegin(); it != in.cend(); ++it)
            map.insert(it.key(), guessed(it.value()));
        *out = map;
        return true;
    }
    return fail(QStringLiteral("unsupported type %1").arg(signature));
}

bool toDBusVariant(const QVariant &value, const QString &innerSignature, QVariant *out, QString *error)
{
    if (innerSignature.isEmpty()) {
        *out = QVariant::fromValue(QDBusVariant(guessed(value)));
        return true;
    }
    QVariant inner;
    if (!toDBus(value, innerSignature, &inner, error))
        return false;
    *out = QVariant::fromValue(QDBusVariant(inner));
    return true;
}

} // namespace Eyot::DBusTyping
