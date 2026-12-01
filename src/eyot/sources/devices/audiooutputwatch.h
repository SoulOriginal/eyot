// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QHash>
#include <QList>
#include <QMetaObject>
#include <QObject>
#include <QPointer>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

namespace PulseAudioQt {
class Sink;
}

namespace Eyot {

// The default sound output of the audio server, through PulseAudioQt. PulseAudioQt
// is an optional build dependency: without it `available` is false and nothing is reported.
//
//   AudioOutputWatch {
//       enabled: source.enabled
//       onOutputChanged: (output, previous, reason) => ...   // reason "device" or "port"
//   }
//
// An output is {name, description, formFactor, bus, api, virtual, iconName, portName,
// portDescription, portType, portCount, age}: `bus`/`api` are the server's device.bus and
// device.api, `portType` is the name of PulseAudioQt's port type (Headphones, Speaker, HDMI, ...),
// `age` is how long ago (ms) the device appeared while the watch ran, -1 if it was there before.
//
// Reports a new default device and a new active port of the default device (a jack switching
// from speakers to headphones). The first default seen after `enabled` turns on is the baseline
// and is not reported; while there is no default (server restart, a device switch in two steps)
// the last one is kept, so coming back to the same device and port reports nothing. Changes are
// coalesced to one report per event-loop pass. Nothing connects to the audio server until
// `enabled` is true.
class AudioOutputWatch : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(bool available READ available CONSTANT)
    Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged)
    // The default output now ({} while unknown).
    Q_PROPERTY(QVariantMap current READ current NOTIFY currentChanged)

public:
    explicit AudioOutputWatch(QObject *parent = nullptr);
    ~AudioOutputWatch() override;

    static bool available();
    bool enabled() const { return m_enabled; }
    void setEnabled(bool enabled);
    QVariantMap current() const { return m_current; }

Q_SIGNALS:
    void enabledChanged();
    void currentChanged();
    void outputChanged(const QVariantMap &output, const QVariantMap &previous, const QString &reason);

private:
    void start();
    void stop();
    void bindDefault();
    void schedule();
    void flush();
    QVariantMap describe(PulseAudioQt::Sink *sink) const;

    bool m_enabled = false;
    bool m_pending = false;
    QPointer<PulseAudioQt::Sink> m_sink;
    QList<QMetaObject::Connection> m_sinkConnections;
    QList<QMetaObject::Connection> m_serverConnections;
    // Device name → when it appeared (ms on a monotonic clock); absent = present at start.
    QHash<QString, qint64> m_appeared;
    QVariantMap m_current;
};

} // namespace Eyot
