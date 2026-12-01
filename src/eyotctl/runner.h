// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QString>
#include <QStringList>
#include <QVariantMap>

namespace eyotctl {

// "eyotctl run": starts CMD at once, shows an indeterminate activity while it
// runs (best effort: without the island the command still runs), forwards
// SIGINT, SIGTERM and SIGHUP sent by other processes, ends the activity with
// success, error or cancelled and returns CMD's exit status (127 if it was
// not found, 128 + N if it was killed by signal N).
int runCommand(const QStringList &command, const QString &id, QVariantMap activity);

} // namespace eyotctl
