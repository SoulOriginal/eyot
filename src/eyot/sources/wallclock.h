// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QObject>
#include <QtQml/qqmlregistration.h>

class QSocketNotifier;

namespace Eyot {

// Tells when the wall clock jumps: it was set (NTP step, manual
// change) or the machine resumed from suspend. Timers run on the monotonic
// clock, which stands still during suspend, so clocks on screen re-arm on
// this signal instead of polling.
//
// A CLOCK_REALTIME timerfd armed far in the future with
// TFD_TIMER_CANCEL_ON_SET: the kernel cancels it whenever the realtime clock
// changes discontinuously; nothing wakes up otherwise.
class WallClock : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(bool active READ active WRITE setActive NOTIFY activeChanged)
    Q_PROPERTY(bool available READ available CONSTANT)

public:
    explicit WallClock(QObject *parent = nullptr);
    ~WallClock() override;

    bool active() const { return m_active; }
    void setActive(bool active);
    bool available() const;

Q_SIGNALS:
    void activeChanged();
    // The wall clock jumped; re-read the time.
    void changed();

private:
    void open();
    void close();
    bool arm();
    void readEvent();

    bool m_active = false;
    int m_fd = -1;
    QSocketNotifier *m_notifier = nullptr;
};

} // namespace Eyot
