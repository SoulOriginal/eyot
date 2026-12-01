// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QHash>
#include <QList>
#include <QString>
#include <QStringList>

namespace eyotctl {

struct OptionSpec {
    QString name;      // without the leading "--"
    bool takesValue = false;
    bool repeatable = false;
};

struct ParsedArgs {
    QHash<QString, QStringList> values; // option name → values (flags: one empty value)
    QStringList positionals;
    QStringList command; // "run": CMD and its arguments
    bool help = false;

    bool has(const QString &name) const { return values.contains(name); }
    QString value(const QString &name) const
    {
        const QStringList v = values.value(name);
        return v.isEmpty() ? QString() : v.last();
    }
};

// Parses the arguments after the command name. "--name value" and
// "--name=value" are accepted; "--" ends the options. With
// `commandAfterPositional`, the first positional and everything after it
// become ParsedArgs::command (for "run"). Returns false and sets *error on a
// usage error.
bool parseArgs(const QStringList &args, const QList<OptionSpec> &specs, bool commandMode,
               ParsedArgs *out, QString *error);

} // namespace eyotctl
