// SPDX-License-Identifier: GPL-3.0-or-later
//
// Night Light on the bus: KWin's org.kde.KWin.NightLight properties, read once and
// then followed through PropertiesChanged. Without KWin (another compositor) nothing happens.

import QtQuick
import Eyot.Host

NightLightCore {
    id: source

    readonly property DBusWatch kwin: DBusWatch {
        service: "org.kde.KWin.NightLight"
        path: "/org/kde/KWin/NightLight"
        interfaceName: "org.kde.KWin.NightLight"
        watchProperties: true
        onPropertiesUpdated: (changed, invalidated) => source.propertiesChanged(changed)
        onAvailableChanged: if (!available) source.lost()
    }
}
