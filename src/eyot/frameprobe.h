// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QObject>
#include <QtGlobal>

#include <cstdio>
#include <memory>
#include <mutex>
#include <vector>

class QQuickWindow;

namespace Eyot {

// Frame recorder for the performance tests (tests/perf).
// Off unless EYOT_PERF_FRAMES names a file; then every Qt Quick
// window of the process writes one line per presented frame with the
// CLOCK_MONOTONIC times (ns) of the frame's stages, and the host writes named
// events (start-up milestones). When it is off nothing is connected and the
// only cost is one environment lookup at start-up.
//
// File format (text, one record per line, times in ns of CLOCK_MONOTONIC):
//   # eyot-frames 1
//   e <name> <t>                       event (main, engine, qml, bus, quit, ...)
//   w <window> <screen>                a window joined
//   f <window> <animating> <beforeSync> <afterSync> <beforeRender> <afterRender> <swapped> <guiCpu> <renderCpu>
// <animating> is when the GUI thread finished advancing animations for the
// frame (0 if unknown). Stage times of a stage that did not run are 0.
// <guiCpu> is the CPU time (ns) the GUI thread used since the previous
// frame's animation step (for the first frame of a burst: everything since
// the last frame, such as handling the call that started it); <renderCpu> is
// the CPU time of the render thread from synchronisation to the swap, without
// the time it waited for the compositor.
class FrameProbe : public QObject
{
    Q_OBJECT
public:
    // Creates the probe if EYOT_PERF_FRAMES is set; `mainNs` is the time
    // main() started. Safe to call before the QGuiApplication exists only for
    // now(): install() needs the application.
    static void install(qint64 mainNs);
    static bool enabled();
    // A named event at time `t` (now when 0); no-op when off.
    static void mark(const char *name, qint64 t = 0);
    // Attaches every top-level Qt Quick window not yet attached; new windows
    // are attached when they are first shown.
    static void attachWindows();
    static qint64 now();

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    explicit FrameProbe(FILE *file);
    ~FrameProbe() override;

    struct Window;
    void attach(QQuickWindow *window);
    void write(const char *line, int length);
    void close();

    static FrameProbe *s_probe;
    FILE *m_file = nullptr;
    std::mutex m_mutex;
    std::vector<std::unique_ptr<Window>> m_windows;
};

} // namespace Eyot
