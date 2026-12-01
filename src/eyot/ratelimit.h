// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QHash>
#include <QString>

namespace Eyot {

// One token bucket per connection: refills at `rate`
// tokens per second up to `burst`; each counted call takes one token. Time is
// passed in (monotonic milliseconds), so the limiter is a pure state machine
// and needs no timer.
class RateLimiter
{
public:
    explicit RateLimiter(double ratePerSecond = 20.0, double burst = 40.0);

    // Takes one token for `client`. Returns false (and takes nothing) when the
    // bucket is empty.
    bool take(const QString &client, qint64 nowMs);

    void forget(const QString &client);
    int clientCount() const { return int(m_buckets.size()); }

private:
    struct Bucket {
        double tokens;
        qint64 lastMs;
    };
    double m_rate;
    double m_burst;
    QHash<QString, Bucket> m_buckets;
};

} // namespace Eyot
