// SPDX-License-Identifier: GPL-3.0-or-later
// Test source: status contribution and a counter of notifications.
import QtQuick
import "../../../../qml/sources"

EyotSource {
    id: echo
    sourceId: "echo"
    environment: ({ status: { echo: true }, privacy: { camera: true } })
    property var received: []
    onClosed: (id, reason) => echo.received = echo.received.concat(["closed:" + id + ":" + reason])
    onActionInvoked: (id, actionId) => echo.received = echo.received.concat(["action:" + id + ":" + actionId])
    onWheel: (id, steps) => echo.received = echo.received.concat(["wheel:" + id + ":" + steps])
}
