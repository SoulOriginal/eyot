// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QList>
#include <QObject>
#include <QPointer>
#include <QTimer>

#include <QJSEngine>

class QJSEngine;
class QQuickWindow;

namespace Eyot {

// Gives memory back once the island has come to rest.
//
// Every frame of a burst of at least ten frames (a transition, not a clock
// tick) restarts a single-shot timer; when no frame
// has been rendered for `delay`, the JavaScript engine collects the garbage of
// the transition (presentations, retired content items), the scene graph drops
// what it keeps only for speed (QQuickWindow::releaseResources(): renderer
// buffer pools, shader caches, unused images in the pixmap cache) and the C
// library returns the freed heap to the system (malloc_trim). That costs one
// timer event per burst of frames and nothing at rest. EYOT_IDLE_RECLAIM=0
// turns it off, EYOT_IDLE_RECLAIM=nogc keeps everything but the collection.
class IdleReclaim : public QObject
{
    Q_OBJECT
public:
    explicit IdleReclaim(int delayMs, QObject *parent = nullptr);

    static bool enabledByEnvironment();
    // The engine whose garbage is collected at rest (none: no collection).
    void setEngine(QJSEngine *engine) { m_engine = engine; }
    // Watches every top-level Qt Quick window; called again (one second
    // later) whenever an output appears, as a new output gets a new surface.
    void watchWindows();
    int reclaims() const { return m_reclaims; }

private:
    void watch(QQuickWindow *window);
    void reclaim();

    QTimer m_timer;
    QList<QPointer<QQuickWindow>> m_windows;
    QPointer<QJSEngine> m_engine;
    int m_reclaims = 0;
    int m_burstFrames = 0;
    static constexpr int kMinBurstFrames = 10;
    bool m_watchingScreens = false;
};

} // namespace Eyot
