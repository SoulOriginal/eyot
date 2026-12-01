// SPDX-License-Identifier: GPL-3.0-or-later
#include "idlereclaim.h"

#include <QGuiApplication>
#include <QQuickWindow>

#if defined(__GLIBC__)
#include <malloc.h>
#endif

namespace Eyot {

IdleReclaim::IdleReclaim(int delayMs, QObject *parent)
    : QObject(parent)
{
    m_timer.setSingleShot(true);
    m_timer.setInterval(delayMs);
    // Coarse: the moment does not matter, merging wake-ups with others does.
    m_timer.setTimerType(Qt::VeryCoarseTimer);
    connect(&m_timer, &QTimer::timeout, this, &IdleReclaim::reclaim);
}

bool IdleReclaim::enabledByEnvironment()
{
    return qEnvironmentVariable("EYOT_IDLE_RECLAIM") != QLatin1String("0");
}

void IdleReclaim::watchWindows()
{
    const QWindowList windows = QGuiApplication::topLevelWindows();
    for (QWindow *w : windows) {
        if (auto *q = qobject_cast<QQuickWindow *>(w))
            watch(q);
    }
    if (!m_watchingScreens) {
        m_watchingScreens = true;
        connect(qGuiApp, &QGuiApplication::screenAdded, this, [this] {
            QTimer::singleShot(1000, this, &IdleReclaim::watchWindows);
        });
    }
}

void IdleReclaim::watch(QQuickWindow *window)
{
    m_windows.removeAll(nullptr);
    if (m_windows.contains(window))
        return;
    m_windows.append(window);
    // afterAnimating is emitted on the GUI thread once per frame, rendered or
    // not. Only a burst of some length arms the timer: a clock that changes
    // its text once a minute (one or two frames) allocates nothing worth
    // reclaiming and must not cost wake-ups.
    connect(window, &QQuickWindow::afterAnimating, this, [this] {
        if (++m_burstFrames >= kMinBurstFrames)
            m_timer.start();
    });
}

void IdleReclaim::reclaim()
{
    m_burstFrames = 0;
    ++m_reclaims;
    if (m_engine && qEnvironmentVariable("EYOT_IDLE_RECLAIM") != QLatin1String("nogc"))
        m_engine->collectGarbage();
    for (const QPointer<QQuickWindow> &w : std::as_const(m_windows)) {
        if (w && w->isVisible())
            w->releaseResources();
    }
#if defined(__GLIBC__)
    malloc_trim(0);
#endif
}

} // namespace Eyot
