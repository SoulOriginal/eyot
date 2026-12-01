// SPDX-License-Identifier: GPL-3.0-or-later
#include "audiooutputwatch.h"

#include <QElapsedTimer>
#include <QMetaEnum>
#include <QString>

#ifdef EYOT_HAVE_PULSEAUDIOQT
#include <PulseAudioQt/Context>
#include <PulseAudioQt/Port>
#include <PulseAudioQt/Server>
#include <PulseAudioQt/Sink>
#endif

namespace Eyot {

namespace {

qint64 monotonicMs()
{
    static QElapsedTimer clock;
    if (!clock.isValid())
        clock.start();
    return clock.elapsed();
}

} // namespace

AudioOutputWatch::AudioOutputWatch(QObject *parent)
    : QObject(parent)
{
}

AudioOutputWatch::~AudioOutputWatch()
{
    stop();
}

bool AudioOutputWatch::available()
{
#ifdef EYOT_HAVE_PULSEAUDIOQT
    return true;
#else
    return false;
#endif
}

void AudioOutputWatch::setEnabled(bool enabled)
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

void AudioOutputWatch::start()
{
#ifdef EYOT_HAVE_PULSEAUDIOQT
    // The context is a process-wide singleton shared with the OSD source; the id must be set
    // before its first use, whoever comes first.
    static bool named = false;
    if (!named) {
        PulseAudioQt::Context::setApplicationId(QStringLiteral(EYOT_APP_ID));
        named = true;
    }
    PulseAudioQt::Context *context = PulseAudioQt::Context::instance();
    if (!context || !context->server())
        return;
    monotonicMs();
    m_serverConnections << connect(context, &PulseAudioQt::Context::sinkAdded, this, [this](PulseAudioQt::Sink *sink) {
        if (sink)
            m_appeared.insert(sink->name(), monotonicMs());
    });
    m_serverConnections << connect(context, &PulseAudioQt::Context::sinkRemoved, this, [this](PulseAudioQt::Sink *sink) {
        if (sink)
            m_appeared.remove(sink->name());
    });
    m_serverConnections << connect(context->server(), &PulseAudioQt::Server::defaultSinkChanged, this, [this] {
        bindDefault();
        schedule();
    });
    bindDefault();
    schedule();
#endif
}

void AudioOutputWatch::stop()
{
    for (const QMetaObject::Connection &c : std::as_const(m_serverConnections))
        disconnect(c);
    m_serverConnections.clear();
    for (const QMetaObject::Connection &c : std::as_const(m_sinkConnections))
        disconnect(c);
    m_sinkConnections.clear();
    m_sink = nullptr;
    m_appeared.clear();
    m_pending = false;
    if (!m_current.isEmpty()) {
        m_current.clear();
        Q_EMIT currentChanged();
    }
}

void AudioOutputWatch::bindDefault()
{
#ifdef EYOT_HAVE_PULSEAUDIOQT
    PulseAudioQt::Server *server = PulseAudioQt::Context::instance()->server();
    PulseAudioQt::Sink *sink = server ? server->defaultSink() : nullptr;
    if (m_sink == sink)
        return;
    for (const QMetaObject::Connection &c : std::as_const(m_sinkConnections))
        disconnect(c);
    m_sinkConnections.clear();
    m_sink = sink;
    if (!sink)
        return;
    auto changed = [this] { schedule(); };
    m_sinkConnections << connect(sink, &PulseAudioQt::Device::activePortIndexChanged, this, changed);
    m_sinkConnections << connect(sink, &PulseAudioQt::Device::portsChanged, this, changed);
    m_sinkConnections << connect(sink, &PulseAudioQt::Device::descriptionChanged, this, changed);
#endif
}

void AudioOutputWatch::schedule()
{
    if (m_pending)
        return;
    m_pending = true;
    QMetaObject::invokeMethod(this, &AudioOutputWatch::flush, Qt::QueuedConnection);
}

void AudioOutputWatch::flush()
{
    m_pending = false;
    if (!m_enabled)
        return;
#ifdef EYOT_HAVE_PULSEAUDIOQT
    const QVariantMap now = describe(m_sink);
    if (now.isEmpty())
        return;         // no default for the moment: keep the last one
    const QString name = QStringLiteral("name");
    const QString port = QStringLiteral("portName");
    if (m_current.isEmpty()) {
        m_current = now;            // the baseline
        Q_EMIT currentChanged();
        return;
    }
    const QVariantMap previous = m_current;
    const bool device = now.value(name) != previous.value(name);
    const bool portSwitch = !device && now.value(port) != previous.value(port);
    m_current = now;
    Q_EMIT currentChanged();
    if (device)
        Q_EMIT outputChanged(now, previous, QStringLiteral("device"));
    else if (portSwitch)
        Q_EMIT outputChanged(now, previous, QStringLiteral("port"));
#endif
}

QVariantMap AudioOutputWatch::describe(PulseAudioQt::Sink *sink) const
{
    QVariantMap out;
#ifdef EYOT_HAVE_PULSEAUDIOQT
    if (!sink || sink->name().isEmpty())
        return out;
    const QVariantMap props = sink->pulseProperties();
    out.insert(QStringLiteral("name"), sink->name());
    out.insert(QStringLiteral("description"), sink->description());
    out.insert(QStringLiteral("formFactor"), sink->formFactor());
    out.insert(QStringLiteral("bus"), props.value(QStringLiteral("device.bus")).toString());
    out.insert(QStringLiteral("api"), props.value(QStringLiteral("device.api")).toString());
    out.insert(QStringLiteral("virtual"), sink->isVirtualDevice());
    out.insert(QStringLiteral("iconName"), sink->iconName());
    QString portName;
    QString portDescription;
    QString portType;
    const QList<PulseAudioQt::Port *> ports = sink->ports();
    const quint32 active = sink->activePortIndex();
    if (active < quint32(ports.size()) && ports.at(qsizetype(active))) {
        const PulseAudioQt::Port *p = ports.at(qsizetype(active));
        portName = p->name();
        portDescription = p->description();
        const QMetaEnum types = QMetaEnum::fromType<PulseAudioQt::Port::Type>();
        portType = QString::fromLatin1(types.valueToKey(p->type()));
    }
    out.insert(QStringLiteral("portName"), portName);
    out.insert(QStringLiteral("portDescription"), portDescription);
    out.insert(QStringLiteral("portType"), portType);
    out.insert(QStringLiteral("portCount"), int(ports.size()));
    const auto it = m_appeared.constFind(sink->name());
    out.insert(QStringLiteral("age"), it == m_appeared.cend() ? qint64(-1) : monotonicMs() - it.value());
#else
    Q_UNUSED(sink)
#endif
    return out;
}

} // namespace Eyot
