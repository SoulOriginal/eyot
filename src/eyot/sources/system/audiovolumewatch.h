// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QList>
#include <QMetaObject>
#include <QObject>
#include <QPointer>
#include <QtQml/qqmlregistration.h>

namespace PulseAudioQt {
class VolumeObject;
}

namespace Eyot {

// Volume and mute of the default output and input, from the audio server through
// PulseAudioQt (OSD replace mode). PulseAudioQt is an optional build
// dependency: without it `available` is false and nothing is ever reported.
//
//   AudioVolumeWatch {
//       enabled: replaceMode
//       onSinkChanged: (percent, muted) => ...
//       onSourceChanged: (percent, muted) => ...
//       onDefaultDeviceChanged: ...           // a new default device (not a user's volume change)
//   }
//
// Nothing connects to the audio server until the first time `enabled` becomes true. Changes
// are reported once per event-loop pass and only when the rounded percentage or the mute
// state differ from the last report; binding a new default device reports nothing.
//
// adjustApplicationVolume() is the media source's wheel fallback for players without a
// writable MPRIS Volume: it changes the volume of the player's own audio stream,
// or the default output's when the player has no stream. It needs no `enabled`.
//
// PulseAudioQt::Context is a process-wide singleton of the library: once connected (replace
// mode or a fallback) the connection to the audio server stays until the host exits; turning
// `enabled` off only drops our signal connections, so it costs no wake-ups.
class AudioVolumeWatch : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(bool available READ available CONSTANT)
    Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged)

public:
    explicit AudioVolumeWatch(QObject *parent = nullptr);
    ~AudioVolumeWatch() override;

    static bool available();
    bool enabled() const { return m_enabled; }
    void setEnabled(bool enabled);

    // Changes the volume of the audio stream of the application behind an MPRIS bus name
    // (matched by process id, then by program or application name) by `steps` ×
    // `stepPercent` % of the normal volume, within 0…100 %; without such a stream the
    // default output's. Returns false when nothing can be done (no PulseAudioQt, bad input).
    Q_INVOKABLE bool adjustApplicationVolume(const QString &playerName, int steps, int stepPercent);

Q_SIGNALS:
    void enabledChanged();
    void sinkChanged(int percent, bool muted);
    void sourceChanged(int percent, bool muted);
    void defaultDeviceChanged();

private:
    struct Device {
        QPointer<PulseAudioQt::VolumeObject> object;
        QList<QMetaObject::Connection> connections;
        int percent = -1;
        bool muted = false;
        bool pending = false;
    };

    void start();
    void stop();
    void bindDefaults();
    void bind(Device &device, PulseAudioQt::VolumeObject *object, bool isSink);
    void unbind(Device &device);
    void schedule(Device &device, bool isSink);
    void flush(Device &device, bool isSink);
    void applyPendingVolume();
    void applyWhenReady();

    bool m_enabled = false;
    Device m_sink;
    Device m_source;
    QList<QMetaObject::Connection> m_serverConnections;
    // A fallback asked for before the audio server connection was ready.
    QString m_pendingPlayer;
    int m_pendingSteps = 0;
    int m_pendingStep = 0;
    uint m_pendingPid = 0;
    bool m_pidLookup = false;
    QMetaObject::Connection m_pendingConnection;
};

} // namespace Eyot
