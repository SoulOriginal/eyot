// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QString>
#include <QStringList>

namespace eyotctl {

// Owner tokens of the activities created by eyotctl (docs/api.md):
// one file per activity id in $XDG_STATE_HOME/eyot/ctl (default
// ~/.local/state/eyot/ctl), directory mode 0700, file mode 0600. Each call of
// eyotctl is a new D-Bus connection, so the token is what lets "update",
// "end" and "watch" reach an activity created by an earlier "show".
class TokenStore
{
public:
    TokenStore();

    QString directory() const { return m_dir; }

    // A new random token: 32 bytes from the system generator, base64url.
    static QString generate();

    // The stored token of an activity, or an empty string.
    QString load(const QString &id) const;
    // Stores (or refreshes) the token of an activity.
    bool save(const QString &id, const QString &token, QString *error) const;
    void remove(const QString &id) const;
    // Ids that have a stored token.
    QStringList ids() const;
    // Removes tokens older than the longest possible activity lifetime (ttl
    // cap of 8 hours since creation, plus a margin): such activities cannot
    // exist any more.
    void collectGarbage() const;

private:
    bool ensureDirectory(QString *error) const;
    QString pathFor(const QString &id) const;

    QString m_dir;
};

} // namespace eyotctl
