// SPDX-License-Identifier: GPL-3.0-or-later
#include "wallclock.h"

#include <QSocketNotifier>

#include <cerrno>
#include <cstdint>
#include <ctime>
#include <sys/timerfd.h>
#include <unistd.h>

namespace Eyot {

WallClock::WallClock(QObject *parent)
    : QObject(parent)
{
}

WallClock::~WallClock()
{
    close();
}

bool WallClock::available() const
{
#ifdef TFD_TIMER_CANCEL_ON_SET
    return true;
#else
    return false;
#endif
}

void WallClock::setActive(bool active)
{
    if (m_active == active)
        return;
    m_active = active;
    if (active)
        open();
    else
        close();
    Q_EMIT activeChanged();
}

void WallClock::open()
{
#ifdef TFD_TIMER_CANCEL_ON_SET
    if (m_fd >= 0)
        return;
    m_fd = ::timerfd_create(CLOCK_REALTIME, TFD_NONBLOCK | TFD_CLOEXEC);
    if (m_fd < 0) {
        qWarning("eyot: wall clock watch unavailable: timerfd_create failed (errno %d)", errno);
        return;
    }
    if (!arm()) {
        close();
        return;
    }
    m_notifier = new QSocketNotifier(m_fd, QSocketNotifier::Read, this);
    connect(m_notifier, &QSocketNotifier::activated, this, &WallClock::readEvent);
#endif
}

void WallClock::close()
{
    delete m_notifier;
    m_notifier = nullptr;
    if (m_fd >= 0) {
        ::close(m_fd);
        m_fd = -1;
    }
}

bool WallClock::arm()
{
#ifdef TFD_TIMER_CANCEL_ON_SET
    // An absolute expiry that never comes: 2100-01-01, or the end of a
    // 32-bit time_t.
    itimerspec spec{};
    spec.it_value.tv_sec = sizeof(time_t) > 4 ? time_t(4102444800) : time_t(INT32_MAX);
    if (::timerfd_settime(m_fd, TFD_TIMER_ABSTIME | TFD_TIMER_CANCEL_ON_SET, &spec, nullptr) != 0) {
        qWarning("eyot: wall clock watch unavailable: timerfd_settime failed (errno %d)", errno);
        return false;
    }
    return true;
#else
    return false;
#endif
}

void WallClock::readEvent()
{
    std::uint64_t expirations = 0;
    const ssize_t n = ::read(m_fd, &expirations, sizeof expirations);
    if (n < 0 && errno == EAGAIN)
        return;
    // ECANCELED: the clock was set; anything else (a spurious expiry): re-arm too.
    const bool jumped = n < 0 && errno == ECANCELED;
    if (!arm()) {
        close();
        return;
    }
    if (jumped)
        Q_EMIT changed();
}

} // namespace Eyot
