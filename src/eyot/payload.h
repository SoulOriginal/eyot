// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QString>
#include <QVariant>

namespace Eyot {

// Limits of one API call.
struct PayloadLimits {
    qint64 maxBytes = 16384;  // measured size of all arguments
    int maxDepth = 6;         // nested maps and arrays (variants do not count)
    int maxEntries = 256;     // entries of all maps and arrays together
};

// Turns values received from QtDBus into plain QVariant trees (QVariantMap,
// QVariantList, QStringList, scalars) while measuring them.
//
// Nested containers inside a QVariant arrive from QtDBus as QDBusArgument;
// they are walked here, so the limits apply before anything is built and a
// call that breaks them is rejected without being normalised.
//
// Strict mode (API payloads) keeps object paths and signatures as their QtDBus
// types, so that the validator sees a non-string and rejects them where a
// string is expected; Unix file descriptors fail. Lenient mode (the D-Bus
// bridge for built-in sources) turns object paths and signatures into strings
// and has no limits.
class PayloadWalker
{
public:
    enum class Mode { Strict, Lenient };
    enum class Error { None, TooLarge, TooDeep, TooManyEntries, BadType };

    explicit PayloadWalker(Mode mode = Mode::Strict, PayloadLimits limits = {});

    // Adds one top-level argument. Returns false once a limit is exceeded or a
    // forbidden type is met; *out is then left untouched.
    bool add(const QVariant &in, QVariant *out);
    bool addString(const QString &s);

    Error error() const { return m_error; }
    QString errorText() const;
    qint64 bytes() const { return m_bytes; }
    int entries() const { return m_entries; }

private:
    QVariant walk(const QVariant &v, int depth);
    QVariant walkArgument(const QVariant &v, int depth);
    bool countBytes(qint64 n);
    bool countEntry();
    bool enter(int depth);
    void fail(Error e);

    Mode m_mode;
    PayloadLimits m_limits;
    Error m_error = Error::None;
    qint64 m_bytes = 0;
    int m_entries = 0;
};

// Lenient demarshalling for the bridge (no limits).
QVariant demarshal(const QVariant &in);

} // namespace Eyot
