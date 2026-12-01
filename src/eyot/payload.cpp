// SPDX-License-Identifier: GPL-3.0-or-later
#include "payload.h"

#include <QDBusArgument>
#include <QDBusObjectPath>
#include <QDBusSignature>
#include <QDBusUnixFileDescriptor>
#include <QDBusVariant>

#include <limits>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

namespace Eyot {

namespace {

// Wire-like costs: strings are length-prefixed and NUL-terminated, numbers
// are at most 8 bytes, every container entry is aligned.
constexpr qint64 kStringOverhead = 5;
constexpr qint64 kScalarBytes = 8;

qint64 utf8Length(QStringView s)
{
    qint64 n = 0;
    for (qsizetype i = 0; i < s.size(); ++i) {
        const char16_t c = s[i].unicode();
        if (c < 0x80) {
            n += 1;
        } else if (c < 0x800) {
            n += 2;
        } else if (QChar::isHighSurrogate(c) && i + 1 < s.size() && QChar::isLowSurrogate(s[i + 1].unicode())) {
            n += 4;
            ++i;
        } else {
            n += 3;
        }
    }
    return n;
}

} // namespace

PayloadWalker::PayloadWalker(Mode mode, PayloadLimits limits)
    : m_mode(mode)
    , m_limits(limits)
{
    if (m_mode == Mode::Lenient) {
        m_limits.maxBytes = std::numeric_limits<qint64>::max();
        m_limits.maxDepth = 64;
        m_limits.maxEntries = std::numeric_limits<int>::max();
    }
}

bool PayloadWalker::add(const QVariant &in, QVariant *out)
{
    if (m_error != Error::None)
        return false;
    QVariant result = walk(in, 0);
    if (m_error != Error::None)
        return false;
    if (out)
        *out = std::move(result);
    return true;
}

bool PayloadWalker::addString(const QString &s)
{
    if (m_error != Error::None)
        return false;
    return countBytes(utf8Length(s) + kStringOverhead);
}

QString PayloadWalker::errorText() const
{
    switch (m_error) {
    case Error::None:
        return {};
    case Error::TooLarge:
        return QStringLiteral("The arguments exceed %1 bytes").arg(m_limits.maxBytes);
    case Error::TooDeep:
        return QStringLiteral("The arguments nest deeper than %1 containers").arg(m_limits.maxDepth);
    case Error::TooManyEntries:
        return QStringLiteral("The arguments hold more than %1 container entries").arg(m_limits.maxEntries);
    case Error::BadType:
        return QStringLiteral("The arguments contain a value of an unsupported type");
    }
    return {};
}

void PayloadWalker::fail(Error e)
{
    if (m_error == Error::None)
        m_error = e;
}

bool PayloadWalker::countBytes(qint64 n)
{
    if (m_error != Error::None)
        return false;
    m_bytes += n;
    if (m_bytes > m_limits.maxBytes) {
        fail(Error::TooLarge);
        return false;
    }
    return true;
}

bool PayloadWalker::countEntry()
{
    if (m_error != Error::None)
        return false;
    ++m_entries;
    if (m_entries > m_limits.maxEntries) {
        fail(Error::TooManyEntries);
        return false;
    }
    return countBytes(kScalarBytes);
}

bool PayloadWalker::enter(int depth)
{
    if (m_error != Error::None)
        return false;
    if (depth > m_limits.maxDepth) {
        fail(Error::TooDeep);
        return false;
    }
    return true;
}

QVariant PayloadWalker::walk(const QVariant &v, int depth)
{
    if (m_error != Error::None)
        return {};

    const int type = v.metaType().id();
    if (type == qMetaTypeId<QDBusArgument>())
        return walkArgument(v, depth);
    if (type == qMetaTypeId<QDBusVariant>())
        return walk(qvariant_cast<QDBusVariant>(v).variant(), depth);
    if (type == qMetaTypeId<QDBusObjectPath>()) {
        const QString path = qvariant_cast<QDBusObjectPath>(v).path();
        countBytes(utf8Length(path) + kStringOverhead);
        return m_mode == Mode::Lenient ? QVariant(path) : v;
    }
    if (type == qMetaTypeId<QDBusSignature>()) {
        const QString sig = qvariant_cast<QDBusSignature>(v).signature();
        countBytes(utf8Length(sig) + kStringOverhead);
        return m_mode == Mode::Lenient ? QVariant(sig) : v;
    }
    if (type == qMetaTypeId<QDBusUnixFileDescriptor>()) {
        // Never hold on to a client's file descriptor.
        if (m_mode == Mode::Strict)
            fail(Error::BadType);
        return {};
    }

    switch (type) {
    case QMetaType::QString:
        countBytes(utf8Length(v.toString()) + kStringOverhead);
        return v;
    case QMetaType::QByteArray:
        countBytes(v.toByteArray().size() + 4);
        return v;
    case QMetaType::Bool:
    case QMetaType::UChar:
    case QMetaType::Short:
    case QMetaType::UShort:
    case QMetaType::Int:
    case QMetaType::UInt:
    case QMetaType::LongLong:
    case QMetaType::ULongLong:
    case QMetaType::Double:
        countBytes(kScalarBytes);
        return v;
    case QMetaType::QStringList: {
        if (!enter(depth + 1))
            return {};
        const QStringList list = v.toStringList();
        for (const QString &s : list) {
            if (!countEntry() || !countBytes(utf8Length(s) + kStringOverhead))
                return {};
        }
        return v;
    }
    case QMetaType::QVariantMap: {
        if (!enter(depth + 1))
            return {};
        const QVariantMap in = v.toMap();
        QVariantMap out;
        for (auto it = in.cbegin(); it != in.cend(); ++it) {
            if (!countEntry() || !countBytes(utf8Length(it.key()) + kStringOverhead))
                return {};
            QVariant value = walk(it.value(), depth + 1);
            if (m_error != Error::None)
                return {};
            out.insert(it.key(), std::move(value));
        }
        return out;
    }
    case QMetaType::QVariantList: {
        if (!enter(depth + 1))
            return {};
        const QVariantList in = v.toList();
        QVariantList out;
        out.reserve(in.size());
        for (const QVariant &e : in) {
            if (!countEntry())
                return {};
            QVariant value = walk(e, depth + 1);
            if (m_error != Error::None)
                return {};
            out.append(std::move(value));
        }
        return out;
    }
    default:
        break;
    }

    // QtDBus produces no other types; anything else came from C++ callers.
    if (m_mode == Mode::Strict)
        fail(Error::BadType);
    return m_mode == Mode::Lenient ? v : QVariant();
}

QVariant PayloadWalker::walkArgument(const QVariant &v, int depth)
{
    const QDBusArgument arg = qvariant_cast<QDBusArgument>(v);
    switch (arg.currentType()) {
    case QDBusArgument::MapType: {
        if (!enter(depth + 1))
            return {};
        QVariantMap out;
        arg.beginMap();
        while (!arg.atEnd()) {
            if (!countEntry())
                return {};
            arg.beginMapEntry();
            const QVariant key = arg.asVariant();
            const QVariant value = arg.asVariant();
            arg.endMapEntry();
            const QString k = key.metaType().id() == qMetaTypeId<QDBusObjectPath>()
                ? qvariant_cast<QDBusObjectPath>(key).path()
                : key.toString();
            if (!countBytes(utf8Length(k) + kStringOverhead))
                return {};
            QVariant walked = walk(value, depth + 1);
            if (m_error != Error::None)
                return {};
            out.insert(k, std::move(walked));
        }
        arg.endMap();
        return out;
    }
    case QDBusArgument::ArrayType: {
        if (!enter(depth + 1))
            return {};
        QVariantList out;
        arg.beginArray();
        while (!arg.atEnd()) {
            if (!countEntry())
                return {};
            QVariant walked = walk(arg.asVariant(), depth + 1);
            if (m_error != Error::None)
                return {};
            out.append(std::move(walked));
        }
        arg.endArray();
        return out;
    }
    case QDBusArgument::StructureType: {
        if (!enter(depth + 1))
            return {};
        QVariantList out;
        arg.beginStructure();
        while (!arg.atEnd()) {
            if (!countEntry())
                return {};
            QVariant walked = walk(arg.asVariant(), depth + 1);
            if (m_error != Error::None)
                return {};
            out.append(std::move(walked));
        }
        arg.endStructure();
        return out;
    }
    case QDBusArgument::BasicType:
    case QDBusArgument::VariantType:
        return walk(arg.asVariant(), depth);
    case QDBusArgument::MapEntryType:
    case QDBusArgument::UnknownType:
        break;
    }
    fail(Error::BadType);
    return {};
}

QVariant demarshal(const QVariant &in)
{
    PayloadWalker walker(PayloadWalker::Mode::Lenient);
    QVariant out;
    walker.add(in, &out);
    return out;
}

} // namespace Eyot
