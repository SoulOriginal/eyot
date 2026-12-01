// SPDX-License-Identifier: GPL-3.0-or-later
//
// Removable drives on the bus: UDisks2's object manager on the system bus (drives,
// block devices, file systems, encrypted volumes), read once and then followed through
// InterfacesAdded/Removed and PropertiesChanged; "Open" and "Eject" call UDisks2's Mount,
// Unmount, Lock, PowerOff and Eject. Without UDisks2 nothing happens; the watch never starts it
// by activation (a call does, as any file manager's would).

import QtQuick
import Eyot.Host

DrivesCore {
    id: source

    readObjects: () => udisks.objects
    busCall: (path, interfaceName, method, args, signature, callback) =>
             calls.callAt(path, interfaceName, method, args, signature, callback)

    readonly property ObjectManagerWatch watch: ObjectManagerWatch {
        id: udisks
        bus: ObjectManagerWatch.SystemBus
        service: "org.freedesktop.UDisks2"
        path: "/org/freedesktop/UDisks2"
        interfaces: ["org.freedesktop.UDisks2.Drive", "org.freedesktop.UDisks2.Block",
                     "org.freedesktop.UDisks2.Filesystem", "org.freedesktop.UDisks2.Encrypted"]
        bytesAsText: true
        enabled: source.enabled
        onReset: objects => source.reset(objects)
        onInterfacesAdded: source.touch()
        onInterfacesRemoved: source.touch()
        onPropertiesChanged: source.touch()
        onErrorChanged: if (udisks.error !== "") Host.report("drives", "UDisks2: " + udisks.error)
    }

    readonly property DBusWatch methods: DBusWatch {
        id: calls
        bus: DBusWatch.SystemBus
        service: "org.freedesktop.UDisks2"
        enabled: source.enabled
        // Unmounting writes the cached data out first, which takes a while on a slow stick.
        timeout: 600000
    }
}
