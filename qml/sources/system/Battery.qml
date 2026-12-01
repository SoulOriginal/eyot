// SPDX-License-Identifier: GPL-3.0-or-later
//
// Battery and charging on the bus: UPower's DisplayDevice on the system bus,
// read once and then followed through PropertiesChanged. Without a battery nothing is shown.

import QtQuick
import Eyot.Host

BatteryCore {
    id: source

    readonly property DBusWatch device: DBusWatch {
        id: upower
        bus: DBusWatch.SystemBus
        service: "org.freedesktop.UPower"
        path: "/org/freedesktop/UPower/devices/DisplayDevice"
        interfaceName: "org.freedesktop.UPower.Device"
        watchProperties: true
        onPropertiesUpdated: source.propertiesChanged(upower.properties)
    }
}
