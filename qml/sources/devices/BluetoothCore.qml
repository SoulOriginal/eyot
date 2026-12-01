// SPDX-License-Identifier: GPL-3.0-or-later
//
// Bluetooth devices (settings sources.bluetooth): BlueZ's objects turned into
// flashes — a paired device connected (with its battery level when known) or disconnected, and
// a low battery of a connected device. The rules are in bluetooth.mjs; Bluetooth.qml feeds
// `reset`, `added`, `removed` and `changed` from the bus.
//
// Connections that come close together share one pop-up: while the "connected" flash is on
// screen, another connection adds its name to it, and a battery level that arrives a moment
// after the connection completes it in place (same merge key).

import QtQuick
import ".."
import "bluetooth.mjs" as B

EyotSource {
    id: bluetooth

    sourceId: "bluetooth"

    property var state: B.initialState()
    readonly property var options: B.optionsOf(bluetooth.sourceSettings)
    // The connection flash on screen: {id, type, devices: [{path, name, icon, battery, low}]}.
    property var connectionFlash: null

    function reset(objects) {
        bluetooth.state = B.reset(objects, bluetooth.options).state;
        bluetooth.connectionFlash = null;
    }

    function added(path, interfaces) {
        return bluetooth._apply(B.interfacesAdded(bluetooth.state, path, interfaces, bluetooth.options));
    }

    function removed(path, names) {
        return bluetooth._apply(B.interfacesRemoved(bluetooth.state, path, names));
    }

    function changed(path, iface, props, invalidated) {
        return bluetooth._apply(B.propertiesChanged(bluetooth.state, path, iface, props, invalidated,
                                                     bluetooth.options));
    }

    function _apply(r) {
        bluetooth.state = r.state;
        const lowPaths = r.events.filter(e => e.type === "lowBattery").map(e => e.path);
        for (const e of r.events) {
            if (e.type === "battery" && lowPaths.indexOf(e.path) >= 0)
                continue;       // the warning says it
            bluetooth._show(e);
        }
        return r.events;
    }

    function _ring(battery) {
        return battery >= 0 ? { type: "ring", value: Math.max(0, Math.min(1, battery / 100)) } : { type: "none" };
    }

    function _connectionProps(type, devices) {
        const one = devices.length === 1 ? devices[0] : null;
        let names = devices.slice(0, 3).map(d => d.name).join(", ");
        if (devices.length > 3)
            names += " " + qsTr("+%1").arg(devices.length - 3);
        // A pop-up shows its title in the pill; the subtitle and the ring are extras.
        let title;
        let subtitle = "";
        if (type === "disconnected") {
            title = qsTr("%1 disconnected").arg(names);
        } else if (one && one.battery >= 0 && one.low) {
            title = qsTr("%1 connected · battery low, %2 %").arg(names).arg(one.battery);
            subtitle = qsTr("Battery %1 %").arg(one.battery);
        } else if (one && one.battery >= 0) {
            title = qsTr("%1 connected · %2 %").arg(names).arg(one.battery);
            subtitle = qsTr("Battery %1 %").arg(one.battery);
        } else {
            title = qsTr("%1 connected").arg(names);
        }
        return {
            kind: "status",
            mergeKey: "eyot.bluetooth.connection",
            icon: one ? one.icon : B.FALLBACK_ICON,
            title: title,
            subtitle: subtitle,
            trailing: one && type === "connected" ? bluetooth._ring(one.battery) : { type: "none" }
        };
    }

    function _flashConnection(type, devices) {
        const id = bluetooth.flash(bluetooth._connectionProps(type, devices));
        bluetooth.connectionFlash = id !== "" ? { id: id, type: type, devices: devices } : null;
    }

    function _show(e) {
        const f = bluetooth.connectionFlash;
        switch (e.type) {
        case "connected":
        case "disconnected": {
            const entry = { path: e.path, name: e.name, icon: e.icon,
                            battery: e.battery === undefined ? -1 : e.battery, low: !!e.low };
            let devices = [entry];
            if (f && f.type === e.type)
                devices = f.devices.filter(d => d.path !== e.path).concat([entry]);
            bluetooth._flashConnection(e.type, devices);
            break;
        }
        case "battery":
            // Completes the "connected" pop-up of this device while it is on screen.
            if (f && f.type === "connected" && f.devices.length === 1 && f.devices[0].path === e.path) {
                const d = Object.assign({}, f.devices[0], { battery: e.battery });
                bluetooth._flashConnection("connected", [d]);
            }
            break;
        case "lowBattery":
            bluetooth.flash({
                kind: "status",
                priority: "normal",
                mergeKey: "eyot.bluetooth.battery",
                icon: e.icon,
                title: qsTr("%1 battery low · %2 %").arg(e.name).arg(e.battery),
                subtitle: qsTr("Below %1 %").arg(e.threshold),
                trailing: bluetooth._ring(e.battery)
            });
            if (f && f.devices.some(d => d.path === e.path))
                bluetooth.connectionFlash = null;
            break;
        }
    }

    onClosed: (id, reason) => {
        if (bluetooth.connectionFlash && bluetooth.connectionFlash.id === id)
            bluetooth.connectionFlash = null;
    }
}
