// SPDX-License-Identifier: GPL-3.0-or-later
#include "duration.h"

#include <QRegularExpression>

#include <cmath>

namespace eyotctl {

namespace {

bool toNumber(const QString &text, double *out)
{
    static const QRegularExpression number(QStringLiteral("^[0-9]+(\\.[0-9]+)?$"));
    if (!number.match(text).hasMatch())
        return false;
    bool ok = false;
    const double value = text.toDouble(&ok);
    if (!ok || !std::isfinite(value))
        return false;
    *out = value;
    return true;
}

} // namespace

bool parseDuration(const QString &input, double *seconds)
{
    const QString text = input.trimmed();
    if (text.isEmpty())
        return false;

    double value = 0;
    if (toNumber(text, &value)) {
        *seconds = value;
        return true;
    }

    // m:ss or h:mm:ss; the leading field may be any size, the others are 00..59.
    static const QRegularExpression clock(
        QStringLiteral("^([0-9]+):([0-5][0-9])(?::([0-5][0-9]))?$"));
    const QRegularExpressionMatch c = clock.match(text);
    if (c.hasMatch()) {
        const double a = c.captured(1).toDouble();
        const double b = c.captured(2).toDouble();
        if (c.captured(3).isEmpty()) {
            *seconds = a * 60 + b;
        } else {
            *seconds = a * 3600 + b * 60 + c.captured(3).toDouble();
        }
        return true;
    }

    // 1h30m15s: each unit at most once, in this order, at least one present.
    static const QRegularExpression units(QStringLiteral(
        "^(?:([0-9]+(?:\\.[0-9]+)?)h)?(?:([0-9]+(?:\\.[0-9]+)?)m)?(?:([0-9]+(?:\\.[0-9]+)?)s)?$"));
    const QRegularExpressionMatch u = units.match(text);
    if (u.hasMatch() && !(u.captured(1).isEmpty() && u.captured(2).isEmpty() && u.captured(3).isEmpty())) {
        double total = 0;
        if (!u.captured(1).isEmpty())
            total += u.captured(1).toDouble() * 3600;
        if (!u.captured(2).isEmpty())
            total += u.captured(2).toDouble() * 60;
        if (!u.captured(3).isEmpty())
            total += u.captured(3).toDouble();
        if (!std::isfinite(total))
            return false;
        *seconds = total;
        return true;
    }
    return false;
}

bool parseProgress(const QString &input, double *value)
{
    QString text = input.trimmed();
    if (text == QLatin1String("-1")) {
        *value = -1;
        return true;
    }
    bool percent = false;
    if (text.endsWith(QLatin1Char('%'))) {
        percent = true;
        text.chop(1);
    }
    double number = 0;
    if (!toNumber(text, &number))
        return false;
    if (percent)
        number /= 100.0;
    if (number > 1.0)
        return false;
    *value = number;
    return true;
}

QString formatClock(qint64 seconds)
{
    if (seconds < 0)
        seconds = 0;
    const qint64 h = seconds / 3600;
    const qint64 m = (seconds % 3600) / 60;
    const qint64 s = seconds % 60;
    if (h > 0) {
        return QStringLiteral("%1:%2:%3")
            .arg(h)
            .arg(m, 2, 10, QLatin1Char('0'))
            .arg(s, 2, 10, QLatin1Char('0'));
    }
    return QStringLiteral("%1:%2").arg(m).arg(s, 2, 10, QLatin1Char('0'));
}

} // namespace eyotctl
