// SPDX-License-Identifier: GPL-3.0-or-later
#include "ratelimit.h"

#include <algorithm>

namespace Eyot {

RateLimiter::RateLimiter(double ratePerSecond, double burst)
    : m_rate(ratePerSecond)
    , m_burst(burst)
{
}

bool RateLimiter::take(const QString &client, qint64 nowMs)
{
    auto it = m_buckets.find(client);
    if (it == m_buckets.end())
        it = m_buckets.insert(client, Bucket{m_burst, nowMs});

    Bucket &b = it.value();
    const qint64 elapsed = std::max<qint64>(0, nowMs - b.lastMs);
    b.tokens = std::min(m_burst, b.tokens + double(elapsed) * m_rate / 1000.0);
    b.lastMs = std::max(b.lastMs, nowMs);
    if (b.tokens < 1.0)
        return false;
    b.tokens -= 1.0;
    return true;
}

void RateLimiter::forget(const QString &client)
{
    m_buckets.remove(client);
}

} // namespace Eyot
