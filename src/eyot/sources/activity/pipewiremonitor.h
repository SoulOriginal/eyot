// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QObject>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

#include <memory>

class QTimer;

namespace Eyot {

// Who captures audio and video: a PipeWire registry
// listener on its own pw_thread_loop thread. It follows the nodes that matter
// for the privacy indicators (capture streams, audio and video sources, sinks
// for monitor detection) with node info listeners for their state and
// properties, and the links between nodes. Every change is coalesced and
// handed to the GUI thread as a plain snapshot:
//
//   nodes: [{id, mediaClass, state, appName, appId, binary, pid, nodeName,
//            description, deviceApi, monitor, captureSink, virtual, portalAppId}]
//   links: [{id, output, input}]   output and input are node ids
//
// The classification (microphone, camera, screen) is pure logic in
// qml/sources/activity/privacy.mjs. Built without libpipewire, `supported`
// is false and nothing happens. While `enabled` is false no connection,
// thread or listener exists.
class PipeWireMonitor : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged)
    Q_PROPERTY(bool supported READ supported CONSTANT)
    Q_PROPERTY(bool connected READ connected NOTIFY connectedChanged)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)
    Q_PROPERTY(QVariantList nodes READ nodes NOTIFY graphChanged)
    Q_PROPERTY(QVariantList links READ links NOTIFY graphChanged)
    Q_PROPERTY(int ownPid READ ownPid CONSTANT)

public:
    explicit PipeWireMonitor(QObject *parent = nullptr);
    ~PipeWireMonitor() override;

    bool enabled() const { return m_enabled; }
    void setEnabled(bool enabled);
    static bool supported();
    bool connected() const { return m_connected; }
    QString error() const { return m_error; }
    QVariantList nodes() const { return m_nodes; }
    QVariantList links() const { return m_links; }
    int ownPid() const;

    struct Private;

Q_SIGNALS:
    void enabledChanged();
    void connectedChanged();
    void errorChanged();
    void graphChanged();

private:
    void start();
    void stop();
    void scheduleSnapshot();
    void takeSnapshot();
    void onDisconnected(const QString &reason);
    void setConnected(bool connected);
    void setError(const QString &error);

    bool m_enabled = false;
    bool m_connected = false;
    QString m_error;
    QVariantList m_nodes;
    QVariantList m_links;
    QTimer *m_coalesce = nullptr;
    QTimer *m_retry = nullptr;
    int m_retries = 0;
    std::unique_ptr<Private> d;

    friend struct Private;
};

} // namespace Eyot
