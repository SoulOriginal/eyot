// SPDX-License-Identifier: GPL-3.0-or-later
//
// Network on the bus: NetworkManager on the system bus. The manager's
// properties are read once and followed through PropertiesChanged; every active connection
// it lists gets a watch of its own (properties and StateChanged), a wired one also of its
// device's carrier. A Wi-Fi access point is read once per connection, so signal strength
// updates never wake the host. Connections that are not ours (external, other types) drop
// their watch after the first reading.

pragma ComponentBehavior: Bound

import QtQuick
import Eyot.Host

NetworkCore {
    id: source

    readonly property string service: "org.freedesktop.NetworkManager"

    readAccessPoint: (path, apPath) => {
        source.managerWatch.callAt(apPath, "org.freedesktop.DBus.Properties", "GetAll",
                                   ["org.freedesktop.NetworkManager.AccessPoint"], "s", (error, values) => {
            source.accessPointRead(path, apPath, !error && values && values.length > 0 ? values[0] : null);
        });
    }

    // The active connection paths being watched (kept in step with ActiveConnections, so
    // a watch lives as long as its connection).
    readonly property ListModel paths: ListModel {}

    function _syncPaths() {
        const want = source.activePaths();
        for (let i = source.paths.count - 1; i >= 0; --i) {
            if (want.indexOf(source.paths.get(i).acPath) < 0)
                source.paths.remove(i);
        }
        for (const p of want) {
            let found = false;
            for (let i = 0; i < source.paths.count && !found; ++i)
                found = source.paths.get(i).acPath === p;
            if (!found)
                source.paths.append({ acPath: p });
        }
    }

    readonly property DBusWatch managerWatch: DBusWatch {
        bus: DBusWatch.SystemBus
        enabled: source.enabled
        service: source.service
        path: "/org/freedesktop/NetworkManager"
        interfaceName: "org.freedesktop.NetworkManager"
        watchProperties: true
        onPropertiesUpdated: (changed, invalidated) => {
            if (!source.managerWatch.available)
                return;
            source.managerProps = source.managerWatch.properties;
            source._syncPaths();
            source.managerChanged(source.managerWatch.properties);
        }
        onAvailableChanged: if (!available) {
            source.paths.clear();
            source.managerLost();
        }
    }

    readonly property Instantiator watches: Instantiator {
        model: source.paths
        delegate: QtObject {
            id: entry

            required property string acPath
            // Not a connection the source tells about: the watch is dropped.
            property bool ignored: false
            property string devicePath: ""
            property bool wired: false

            function read(props) {
                if (entry.ignored || !props || props.State === undefined)
                    return;
                const flags = Number(props.StateFlags) || 0;
                const type = String(props.Type || "");
                if ((flags & 0x80) !== 0 || ["802-11-wireless", "802-3-ethernet", "vpn", "wireguard"].indexOf(type) < 0) {
                    entry.ignored = true;
                    source.connectionChanged(entry.acPath, props);
                    return;
                }
                const devices = props.Devices;
                const first = devices && typeof devices !== "string" && devices.length > 0 ? String(devices[0]) : "";
                entry.wired = type === "802-3-ethernet";
                entry.devicePath = entry.wired && source.validPath(first) ? first : "";
                source.connectionChanged(entry.acPath, props);
            }

            readonly property DBusWatch active: DBusWatch {
                bus: DBusWatch.SystemBus
                enabled: !entry.ignored
                service: source.service
                path: entry.acPath
                interfaceName: "org.freedesktop.NetworkManager.Connection.Active"
                watchProperties: true
                signalNames: ["StateChanged"]
                onPropertiesUpdated: (changed, invalidated) => entry.read(entry.active.properties)
                onSignalReceived: (name, args, info) => {
                    if (name === "StateChanged" && args.length >= 2)
                        source.connectionState(entry.acPath, Number(args[0]), Number(args[1]));
                }
            }

            readonly property DBusWatch device: DBusWatch {
                bus: DBusWatch.SystemBus
                enabled: entry.wired && entry.devicePath !== ""
                service: source.service
                path: entry.devicePath
                interfaceName: "org.freedesktop.NetworkManager.Device.Wired"
                watchProperties: true
                onPropertiesUpdated: (changed, invalidated) => {
                    if (entry.device.enabled)
                        source.wiredChanged(entry.acPath, entry.device.properties);
                }
            }
        }
    }
}
