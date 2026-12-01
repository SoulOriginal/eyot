// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QDBusContext>
#include <QObject>
#include <QVariantMap>

namespace Eyot {

// io.github.eyotisland.Eyot1.Debug, exported at <object path>/Debug only when
// EYOT_DEBUG=1. Not part of the stable API: counters for
// the performance tests (frames per window, mask and blur updates, and what
// the QML layer reports through the probe given to Host.setDebugProbe()).
class DebugService : public QObject, protected QDBusContext
{
    Q_OBJECT
public:
    explicit DebugService(QObject *parent = nullptr);

public Q_SLOTS:
    QVariantMap Counters();
    void Reset();
    // A user action on an activity for the API tests: {type: "action", id,
    // action}, {type: "click", id} or {type: "dismiss", id}.
    void SimulateUserEvent(const QVariantMap &event);
};

} // namespace Eyot
