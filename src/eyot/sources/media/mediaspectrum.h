// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QByteArray>
#include <QElapsedTimer>
#include <QList>
#include <QObject>
#include <QString>
#include <QtQml/qqmlregistration.h>

class QProcess;
class QSocketNotifier;
class QTimer;

namespace Eyot {

// The optional real spectrum of the media equaliser.
//
//   MediaSpectrum {
//       enabled: settings.sources.media.spectrum      // the user's switch (default off)
//       active: playing && equaliserVisible           // runs only while both hold
//       bars: 4
//       framerate: onBattery ? 10 : 20
//   }
//
// When `enabled`, `active` and `available` (the analyser `cava` is found in
// PATH) all hold, the analyser is started as a child process with a fixed
// argument array and a generated configuration that writes raw 8-bit frames
// of `bars` values to a FIFO in the host's runtime directory; the frames are
// read through a socket notifier, so nothing polls. It is stopped with SIGTERM
// (SIGKILL after 1 s) as soon as one of the conditions goes. `levels` are
// normalised to the recent overall level (0..1), so the bars do not depend on
// the volume. Nothing is installed or required at build time; without the
// analyser `available` is false and the equaliser keeps its own animation.
class MediaSpectrum : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged)
    Q_PROPERTY(bool active READ active WRITE setActive NOTIFY activeChanged)
    Q_PROPERTY(int bars READ bars WRITE setBars NOTIFY barsChanged)
    Q_PROPERTY(int framerate READ framerate WRITE setFramerate NOTIFY framerateChanged)
    Q_PROPERTY(bool available READ available NOTIFY availableChanged)
    Q_PROPERTY(bool running READ running NOTIFY runningChanged)
    Q_PROPERTY(QList<qreal> levels READ levels NOTIFY levelsChanged)
    Q_PROPERTY(QString problem READ problem NOTIFY problemChanged)

public:
    static constexpr int kMaxBars = 16;

    explicit MediaSpectrum(QObject *parent = nullptr);
    ~MediaSpectrum() override;

    bool enabled() const { return m_enabled; }
    void setEnabled(bool enabled);
    bool active() const { return m_active; }
    void setActive(bool active);
    int bars() const { return m_bars; }
    void setBars(int bars);
    int framerate() const { return m_framerate; }
    void setFramerate(int fps);
    bool available() const { return m_available; }
    bool running() const { return m_running; }
    QList<qreal> levels() const { return m_levels; }
    QString problem() const { return m_problem; }

    // The analyser configuration for `bars` mono bars at `fps`, writing raw
    // 8-bit frames to `fifo` (exposed for tests).
    static QByteArray configText(int bars, int fps, const QString &fifo);
    // One raw frame → levels scaled by the running peak `peak` (updated).
    static QList<qreal> normalise(const QByteArray &frame, qreal *peak);

Q_SIGNALS:
    void enabledChanged();
    void activeChanged();
    void barsChanged();
    void framerateChanged();
    void availableChanged();
    void runningChanged();
    void levelsChanged();
    void problemChanged();

private:
    enum class Phase { Off, LookingUp, Preparing, Running, Stopping };

    void reconcile();
    void lookUp();
    void prepare();
    void launch();
    void stop();
    void readFrames();
    void finished();
    void cleanUp();
    void setRunning(bool running);
    void setProblem(const QString &problem);
    bool wanted() const { return m_enabled && m_active && m_bars > 0; }

    bool m_enabled = false;
    bool m_active = false;
    int m_bars = 4;
    int m_framerate = 20;
    bool m_available = false;
    bool m_lookedUp = false;
    bool m_running = false;
    QString m_problem;
    QList<qreal> m_levels;

    Phase m_phase = Phase::Off;
    quint64 m_generation = 0;
    QString m_program;
    QString m_fifo;
    QString m_config;
    int m_fd = -1;
    QSocketNotifier *m_notifier = nullptr;
    QProcess *m_process = nullptr;
    QTimer *m_killTimer = nullptr;
    QByteArray m_buffer;
    qreal m_peak = 0;
    int m_startedBars = 0;
    int m_startedFps = 0;
    QElapsedTimer m_lastStart;
    int m_quickExits = 0;
    bool m_waitForEdge = false;
};

} // namespace Eyot
