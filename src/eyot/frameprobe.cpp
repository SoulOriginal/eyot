// SPDX-License-Identifier: GPL-3.0-or-later
#include "frameprobe.h"

#include <QCoreApplication>
#include <QEvent>
#include <QGuiApplication>
#include <QPointer>
#include <QQuickWindow>
#include <QScreen>

#include <algorithm>
#include <atomic>
#include <ctime>

namespace Eyot {

FrameProbe *FrameProbe::s_probe = nullptr;

struct FrameProbe::Window
{
    int index = 0;
    QPointer<QQuickWindow> window;
    std::atomic<qint64> animating{0};
    std::atomic<qint64> beforeSync{0};
    std::atomic<qint64> afterSync{0};
    std::atomic<qint64> beforeRender{0};
    std::atomic<qint64> afterRender{0};
    // CPU time of the GUI thread used since the previous frame's animation
    // step, and of the render thread at the start of the frame.
    qint64 guiCpuAt = 0;
    std::atomic<qint64> guiCpu{0};
    std::atomic<qint64> renderCpuAt{0};
};

static qint64 threadCpu()
{
    timespec ts;
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &ts);
    return qint64(ts.tv_sec) * 1000000000 + ts.tv_nsec;
}

qint64 FrameProbe::now()
{
    timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return qint64(ts.tv_sec) * 1000000000 + ts.tv_nsec;
}

FrameProbe::FrameProbe(FILE *file)
    : m_file(file)
{
}

FrameProbe::~FrameProbe()
{
    close();
}

bool FrameProbe::enabled()
{
    return s_probe != nullptr;
}

void FrameProbe::install(qint64 mainNs)
{
    if (s_probe || !QCoreApplication::instance())
        return;
    const QByteArray path = qgetenv("EYOT_PERF_FRAMES");
    if (path.isEmpty())
        return;
    FILE *file = std::fopen(path.constData(), "w");
    if (!file) {
        qWarning("eyot: cannot write the frame record %s", path.constData());
        return;
    }
    // Fully buffered: one write per 64 KiB of records, flushed at exit.
    std::setvbuf(file, nullptr, _IOFBF, 64 * 1024);
    s_probe = new FrameProbe(file);
    s_probe->write("# eyot-frames 1\n", 16);
    mark("main", mainNs);
    mark("probe");
    QCoreApplication::instance()->installEventFilter(s_probe);
    QObject::connect(QCoreApplication::instance(), &QCoreApplication::aboutToQuit, s_probe, [] {
        mark("quit");
        s_probe->close();
    });
}

void FrameProbe::mark(const char *name, qint64 t)
{
    if (!s_probe)
        return;
    char line[160];
    const int n = std::snprintf(line, sizeof line, "e %s %lld\n", name, static_cast<long long>(t ? t : now()));
    s_probe->write(line, std::min<int>(n, int(sizeof line) - 1));
}

void FrameProbe::attachWindows()
{
    if (!s_probe)
        return;
    const QWindowList windows = QGuiApplication::topLevelWindows();
    for (QWindow *w : windows) {
        if (auto *q = qobject_cast<QQuickWindow *>(w))
            s_probe->attach(q);
    }
}

bool FrameProbe::eventFilter(QObject *watched, QEvent *event)
{
    if (event->type() == QEvent::Show) {
        if (auto *q = qobject_cast<QQuickWindow *>(watched))
            attach(q);
    }
    return QObject::eventFilter(watched, event);
}

void FrameProbe::attach(QQuickWindow *window)
{
    for (const auto &w : m_windows) {
        if (w->window == window)
            return;
    }
    auto state = std::make_unique<Window>();
    Window *s = state.get();
    s->index = int(m_windows.size());
    s->window = window;
    m_windows.push_back(std::move(state));

    char line[200];
    const QByteArray screen = window->screen() ? window->screen()->name().toUtf8() : QByteArray("-");
    int n = std::snprintf(line, sizeof line, "w %d %s\n", s->index, screen.isEmpty() ? "-" : screen.constData());
    write(line, std::min<int>(n, int(sizeof line) - 1));

    // Direct connections: the stage signals come from the render thread with
    // the threaded render loop and from the GUI thread with the basic one.
    const auto direct = Qt::DirectConnection;
    connect(window, &QQuickWindow::afterAnimating, this, [s] {
        s->animating.store(now(), std::memory_order_relaxed);
        const qint64 cpu = threadCpu();
        s->guiCpu.store(s->guiCpuAt ? cpu - s->guiCpuAt : 0, std::memory_order_relaxed);
        s->guiCpuAt = cpu;
    }, direct);
    connect(window, &QQuickWindow::beforeSynchronizing, this, [s] {
        s->beforeSync.store(now(), std::memory_order_relaxed);
        s->renderCpuAt.store(threadCpu(), std::memory_order_relaxed);
        s->afterSync.store(0, std::memory_order_relaxed);
        s->beforeRender.store(0, std::memory_order_relaxed);
        s->afterRender.store(0, std::memory_order_relaxed);
    }, direct);
    connect(window, &QQuickWindow::afterSynchronizing, this, [s] { s->afterSync.store(now(), std::memory_order_relaxed); }, direct);
    connect(window, &QQuickWindow::beforeRendering, this, [s] { s->beforeRender.store(now(), std::memory_order_relaxed); }, direct);
    connect(window, &QQuickWindow::afterRendering, this, [s] { s->afterRender.store(now(), std::memory_order_relaxed); }, direct);
    connect(window, &QQuickWindow::frameSwapped, this, [this, s] {
        const qint64 swapped = now();
        const qint64 renderCpu = threadCpu() - s->renderCpuAt.load(std::memory_order_relaxed);
        char rec[240];
        const int len = std::snprintf(rec, sizeof rec, "f %d %lld %lld %lld %lld %lld %lld %lld %lld\n", s->index,
                                      static_cast<long long>(s->animating.load(std::memory_order_relaxed)),
                                      static_cast<long long>(s->beforeSync.load(std::memory_order_relaxed)),
                                      static_cast<long long>(s->afterSync.load(std::memory_order_relaxed)),
                                      static_cast<long long>(s->beforeRender.load(std::memory_order_relaxed)),
                                      static_cast<long long>(s->afterRender.load(std::memory_order_relaxed)),
                                      static_cast<long long>(swapped),
                                      static_cast<long long>(s->guiCpu.load(std::memory_order_relaxed)),
                                      static_cast<long long>(renderCpu));
        write(rec, std::min<int>(len, int(sizeof rec) - 1));
    }, direct);
}

void FrameProbe::write(const char *line, int length)
{
    std::lock_guard<std::mutex> lock(m_mutex);
    if (m_file && length > 0)
        std::fwrite(line, 1, size_t(length), m_file);
}

void FrameProbe::close()
{
    std::lock_guard<std::mutex> lock(m_mutex);
    if (m_file) {
        std::fclose(m_file);
        m_file = nullptr;
    }
}

} // namespace Eyot
