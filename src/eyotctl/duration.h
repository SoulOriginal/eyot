// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QString>

namespace eyotctl {

// Parses a duration and returns it in seconds. Accepted forms:
// "90", "1.5", "90s", "25m", "1h30m", "1h30m15s", "10:00" (m:ss) and
// "1:30:00" (h:mm:ss). Negative values are rejected.
bool parseDuration(const QString &text, double *seconds);

// Parses a progress value: "0.4", "40%" or "-1" (no progress).
bool parseProgress(const QString &text, double *value);

// Formats seconds as "m:ss", or "h:mm:ss" from one hour.
QString formatClock(qint64 seconds);

} // namespace eyotctl
