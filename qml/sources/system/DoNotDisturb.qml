// SPDX-License-Identifier: GPL-3.0-or-later
//
// Do Not Disturb on the bus: the Inhibited property of Plasma's notification
// server, read once and then followed through PropertiesChanged.

import QtQuick
import Eyot.Host

DndCore {
    id: source

    readonly property DBusWatch notifications: DBusWatch {
        service: "org.freedesktop.Notifications"
        path: "/org/freedesktop/Notifications"
        interfaceName: "org.freedesktop.Notifications"
        watchProperties: true
        onPropertiesUpdated: (changed, invalidated) => {
            if (changed.Inhibited !== undefined)
                source.setInhibited(changed.Inhibited === true);
        }
        onAvailableChanged: if (!available) source.lost()
    }
}
