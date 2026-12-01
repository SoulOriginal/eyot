// SPDX-License-Identifier: GPL-3.0-or-later
#include "cli.h"

namespace eyotctl {

bool parseArgs(const QStringList &args, const QList<OptionSpec> &specs, bool commandMode,
               ParsedArgs *out, QString *error)
{
    auto findSpec = [&specs](const QString &name) -> const OptionSpec * {
        for (const OptionSpec &spec : specs) {
            if (spec.name == name)
                return &spec;
        }
        return nullptr;
    };

    for (qsizetype i = 0; i < args.size(); ++i) {
        const QString &arg = args.at(i);
        if (arg == QLatin1String("--")) {
            const QStringList rest = args.mid(i + 1);
            if (commandMode)
                out->command = rest;
            else
                out->positionals << rest;
            return true;
        }
        if (arg == QLatin1String("-h") || arg == QLatin1String("--help")) {
            out->help = true;
            continue;
        }
        if (arg.startsWith(QLatin1String("--"))) {
            QString name = arg.mid(2);
            QString value;
            bool inlineValue = false;
            const qsizetype eq = name.indexOf(QLatin1Char('='));
            if (eq >= 0) {
                value = name.mid(eq + 1);
                name = name.left(eq);
                inlineValue = true;
            }
            const OptionSpec *spec = findSpec(name);
            if (!spec) {
                *error = QStringLiteral("unknown option --%1").arg(name);
                return false;
            }
            if (spec->takesValue) {
                if (!inlineValue) {
                    if (i + 1 >= args.size()) {
                        *error = QStringLiteral("option --%1 needs a value").arg(name);
                        return false;
                    }
                    value = args.at(++i);
                }
            } else if (inlineValue) {
                *error = QStringLiteral("option --%1 takes no value").arg(name);
                return false;
            }
            if (!spec->repeatable && out->values.contains(name)) {
                *error = QStringLiteral("option --%1 given more than once").arg(name);
                return false;
            }
            out->values[name] << value;
            continue;
        }
        if (arg.size() > 1 && arg.startsWith(QLatin1Char('-'))) {
            *error = QStringLiteral("unknown option %1 (options are spelled --name)").arg(arg);
            return false;
        }
        if (commandMode) {
            out->command = args.mid(i);
            return true;
        }
        out->positionals << arg;
    }
    return true;
}

} // namespace eyotctl
