// SPDX-License-Identifier: GPL-3.0-or-later
#include "audiovolumewatch.h"

#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QString>
#include <QTimer>

#include <cmath>

#ifdef EYOT_HAVE_PULSEAUDIOQT
#include <PulseAudioQt/Client>
#include <PulseAudioQt/Context>
#include <PulseAudioQt/Server>
#include <PulseAudioQt/Sink>
#include <PulseAudioQt/SinkInput>
#include <PulseAudioQt/Source>
#include <PulseAudioQt/VolumeObject>
#endif


namespace Eyot {

#ifdef EYOT_HAVE_PULSEAUDIOQT
namespace {

// The library's process-wide context; the first call connects to the audio server.
PulseAudioQt::Context *audioContext()
{
    static bool named = false;
    if (!named) {
        PulseAudioQt::Context::setApplicationId(QStringLiteral(EYOT_APP_ID));
        named = true;
    }
    return PulseAudioQt::Context::instance();
}

// "org.mpris.MediaPlayer2.vlc.instance42" → "vlc"; a bare name stays as it is.
QString programOf(const QString &playerName)
{
    static const QString prefix = QStringLiteral("org.mpris.MediaPlayer2.");
    QString name = playerName.startsWith(prefix) ? playerName.mid(prefix.size()) : playerName;
    const int dot = name.indexOf(QLatin1Char('.'));
    if (dot > 0)
        name.truncate(dot);
    return name.toLower();
}

PulseAudioQt::VolumeObject *streamOf(PulseAudioQt::Context *context, const QString &program, uint pid)
{
    PulseAudioQt::VolumeObject *byName = nullptr;
    const QList<PulseAudioQt::SinkInput *> inputs = context->sinkInputs();
    for (PulseAudioQt::SinkInput *input : inputs) {
        const QVariantMap props = input->properties();
        if (pid != 0 && props.value(QStringLiteral("application.process.id")).toString().toUInt() == pid)
            return input;
        if (byName || program.isEmpty())
            continue;
        const QString names[] = {
            props.value(QStringLiteral("application.process.binary")).toString(),
            props.value(QStringLiteral("application.name")).toString(),
            props.value(QStringLiteral("application.id")).toString(),
            input->client() ? input->client()->name() : QString(),
        };
        for (const QString &n : names) {
            if (!n.isEmpty() && n.toLower() == program) {
                byName = input;
                break;
            }
        }
    }
    return byName;
}

} // namespace
#endif

AudioVolumeWatch::AudioVolumeWatch(QObject *parent)
    : QObject(parent)
{
}

AudioVolumeWatch::~AudioVolumeWatch()
{
    stop();
}

bool AudioVolumeWatch::available()
{
#ifdef EYOT_HAVE_PULSEAUDIOQT
    return true;
#else
    return false;
#endif
}

void AudioVolumeWatch::setEnabled(bool enabled)
{
    if (m_enabled == enabled)
        return;
    m_enabled = enabled;
    if (enabled)
        start();
    else
        stop();
    Q_EMIT enabledChanged();
}

void AudioVolumeWatch::start()
{
#ifdef EYOT_HAVE_PULSEAUDIOQT
    PulseAudioQt::Context *context = audioContext();
    if (!context || !context->server())
        return;
    PulseAudioQt::Server *server = context->server();
    m_serverConnections << connect(server, &PulseAudioQt::Server::defaultSinkChanged, this, [this] {
        bindDefaults();
        Q_EMIT defaultDeviceChanged();
    });
    m_serverConnections << connect(server, &PulseAudioQt::Server::defaultSourceChanged, this, [this] {
        bindDefaults();
        Q_EMIT defaultDeviceChanged();
    });
    bindDefaults();
#endif
}

void AudioVolumeWatch::stop()
{
    for (const QMetaObject::Connection &c : std::as_const(m_serverConnections))
        disconnect(c);
    m_serverConnections.clear();
    unbind(m_sink);
    unbind(m_source);
}

void AudioVolumeWatch::bindDefaults()
{
#ifdef EYOT_HAVE_PULSEAUDIOQT
    PulseAudioQt::Server *server = PulseAudioQt::Context::instance()->server();
    PulseAudioQt::Sink *sink = server ? server->defaultSink() : nullptr;
    PulseAudioQt::Source *source = server ? server->defaultSource() : nullptr;
    if (m_sink.object != sink)
        bind(m_sink, sink, true);
    if (m_source.object != source)
        bind(m_source, source, false);
#endif
}

void AudioVolumeWatch::bind(Device &device, PulseAudioQt::VolumeObject *object, bool isSink)
{
    unbind(device);
#ifdef EYOT_HAVE_PULSEAUDIOQT
    device.object = object;
    if (!object)
        return;
    // The new device's current values are the baseline; only later changes are reported.
    device.percent = qRound(double(object->volume()) * 100.0 / double(PulseAudioQt::normalVolume()));
    device.muted = object->isMuted();
    auto changed = [this, &device, isSink] {
        schedule(device, isSink);
    };
    device.connections << connect(object, &PulseAudioQt::VolumeObject::volumeChanged, this, changed);
    device.connections << connect(object, &PulseAudioQt::VolumeObject::mutedChanged, this, changed);
#else
    Q_UNUSED(object)
    Q_UNUSED(isSink)
#endif
}

void AudioVolumeWatch::unbind(Device &device)
{
    for (const QMetaObject::Connection &c : std::as_const(device.connections))
        disconnect(c);
    device.connections.clear();
    device.object = nullptr;
    device.percent = -1;
    device.muted = false;
    device.pending = false;
}

bool AudioVolumeWatch::adjustApplicationVolume(const QString &playerName, int steps, int stepPercent)
{
#ifdef EYOT_HAVE_PULSEAUDIOQT
    if (steps == 0 || stepPercent <= 0 || stepPercent > 100)
        return false;
    if (m_pendingPlayer != playerName) {
        m_pendingPlayer = playerName;
        m_pendingSteps = 0;
        m_pendingPid = 0;
    }
    m_pendingSteps += steps;
    m_pendingStep = stepPercent;
    if (m_pidLookup)
        return true;                    // the pending lookup applies these steps too
    if (!playerName.startsWith(QLatin1String("org.mpris.MediaPlayer2."))) {
        applyWhenReady();
        return true;
    }
    // The player's process id, asked without blocking the GUI thread.
    m_pidLookup = true;
    QDBusMessage call = QDBusMessage::createMethodCall(QStringLiteral("org.freedesktop.DBus"),
                                                       QStringLiteral("/org/freedesktop/DBus"),
                                                       QStringLiteral("org.freedesktop.DBus"),
                                                       QStringLiteral("GetConnectionUnixProcessID"));
    call << playerName;
    auto *watcher = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(call), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this, playerName](QDBusPendingCallWatcher *w) {
        w->deleteLater();
        m_pidLookup = false;
        const QDBusPendingReply<uint> reply = *w;
        if (playerName == m_pendingPlayer)
            m_pendingPid = reply.isValid() ? reply.value() : 0;
        applyWhenReady();
    });
    return true;
#else
    Q_UNUSED(playerName)
    Q_UNUSED(steps)
    Q_UNUSED(stepPercent)
    return false;
#endif
}

void AudioVolumeWatch::applyWhenReady()
{
#ifdef EYOT_HAVE_PULSEAUDIOQT
    PulseAudioQt::Context *context = audioContext();
    if (!context)
        return;
    if (context->state() == PulseAudioQt::Context::State::Ready) {
        applyPendingVolume();
        return;
    }
    // The first use connects: apply once the server is ready and has listed its streams.
    if (!m_pendingConnection) {
        m_pendingConnection = connect(context, &PulseAudioQt::Context::stateChanged, this, [this, context] {
            if (context->state() != PulseAudioQt::Context::State::Ready)
                return;
            disconnect(m_pendingConnection);
            m_pendingConnection = {};
            QTimer::singleShot(250, this, &AudioVolumeWatch::applyPendingVolume);
        });
    }
#endif
}

void AudioVolumeWatch::applyPendingVolume()
{
#ifdef EYOT_HAVE_PULSEAUDIOQT
    const int steps = m_pendingSteps;
    m_pendingSteps = 0;
    PulseAudioQt::Context *context = PulseAudioQt::Context::instance();
    if (steps == 0 || !context)
        return;
    PulseAudioQt::VolumeObject *target = streamOf(context, programOf(m_pendingPlayer), m_pendingPid);
    if (!target && context->server())
        target = context->server()->defaultSink();
    if (!target)
        return;
    const qint64 normal = PulseAudioQt::normalVolume();
    const qint64 delta = normal * m_pendingStep / 100 * steps;
    // Never past 100 % by the wheel, and never down to 100 % from a higher volume going up.
    const qint64 top = qMax(normal, target->volume());
    target->setVolume(qBound<qint64>(0, target->volume() + delta, top));
#endif
}

// One report per event-loop pass: a key press changes volume and channel volumes in separate
// notifications.
void AudioVolumeWatch::schedule(Device &device, bool isSink)
{
    if (device.pending)
        return;
    device.pending = true;
    QMetaObject::invokeMethod(this, [this, &device, isSink] { flush(device, isSink); }, Qt::QueuedConnection);
}

void AudioVolumeWatch::flush(Device &device, bool isSink)
{
    device.pending = false;
#ifdef EYOT_HAVE_PULSEAUDIOQT
    if (!m_enabled || !device.object)
        return;
    const int percent = qRound(double(device.object->volume()) * 100.0 / double(PulseAudioQt::normalVolume()));
    const bool muted = device.object->isMuted();
    if (percent == device.percent && muted == device.muted)
        return;
    device.percent = percent;
    device.muted = muted;
    if (isSink)
        Q_EMIT sinkChanged(percent, muted);
    else
        Q_EMIT sourceChanged(percent, muted);
#else
    Q_UNUSED(isSink)
#endif
}

} // namespace Eyot
