// SPDX-License-Identifier: GPL-3.0-or-later
//
// Bluetooth devices on the bus: BlueZ's object manager on the system bus, read
// once when BlueZ is there and then followed through InterfacesAdded/Removed and
// PropertiesChanged of the adapters, devices and batteries. Without BlueZ nothing happens; the
// watch never starts BlueZ by activation.

import QtQuick
import Eyot.Host

BluetoothCore {
    id: source

    readonly property ObjectManagerWatch watch: ObjectManagerWatch {
        id: bluez
        bus: ObjectManagerWatch.SystemBus
        service: "org.bluez"
        path: "/"
        interfaces: ["org.bluez.Adapter1", "org.bluez.Device1", "org.bluez.Battery1"]
        enabled: source.enabled
        onReset: objects => source.reset(objects)
        onInterfacesAdded: (path, interfaces) => source.added(path, interfaces)
        onInterfacesRemoved: (path, names) => source.removed(path, names)
        onPropertiesChanged: (path, interfaceName, changed, invalidated) =>
                             source.changed(path, interfaceName, changed, invalidated)
        onErrorChanged: if (bluez.error !== "") Host.report("bluetooth", "BlueZ: " + bluez.error)
    }
}
