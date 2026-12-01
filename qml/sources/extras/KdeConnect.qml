// SPDX-License-Identifier: GPL-3.0-or-later
//
// KDE Connect on the bus. The daemon (org.kde.kdeconnect) is never started by the
// island: while it runs, its paired and reachable devices are read once and then followed
// through its signals (devices, calls, battery, shared files). The daemon's call notification
// is followed through a NotificationTap only while a reachable device can ring and the "Mute"
// button is wanted; files are checked and opened through LocalFiles.

import QtQuick
import Eyot.Host
import "kdeconnect.mjs" as K

KdeConnectCore {
    id: source

    inspectFile: target => source.files.inspect(target)

    readonly property string service: "org.kde.kdeconnect"
    readonly property string propertiesInterface: "org.freedesktop.DBus.Properties"

    // Reads a device (properties, loaded plugins) and its battery.
    function refresh(id) {
        if (!K.validDeviceId(id))
            return;
        const path = K.devicePath(id);
        source.daemon.callAt(path, source.propertiesInterface, "GetAll", ["org.kde.kdeconnect.device"], "s",
                             (error, values) => {
            if (error || !values || !values[0]) {
                source.deviceGone(id);
                return;
            }
            const props = values[0];
            source.daemon.callAt(path, "org.kde.kdeconnect.device", "loadedPlugins", [], "", (e2, v2) => {
                source.deviceUpdated(id, props, e2 || !v2 ? [] : v2[0]);
                const d = source.devices[id];
                if (!d || !d.reachable || !d.plugins.battery || !source.batteryOn)
                    return;
                source.daemon.callAt(path + "/battery", source.propertiesInterface, "GetAll",
                                     ["org.kde.kdeconnect.device.battery"], "s", (e3, v3) => {
                    if (!e3 && v3 && v3[0] && v3[0].hasBattery !== false)
                        source.batteryChanged(id, v3[0].isCharging === true, Number(v3[0].charge));
                });
            });
        });
    }

    function refreshAll() {
        source.daemon.call("devices", [true, true], "bb", (error, values) => {
            if (error || !values)
                return;
            const ids = values[0] || [];
            const seen = {};
            for (let i = 0; i < Math.min(ids.length, 64); i++) {
                const id = String(ids[i]);
                seen[id] = true;
                source.refresh(id);
            }
            for (const id of Object.keys(source.devices))
                if (!seen[id])
                    source.deviceGone(id);
        });
    }

    function _deviceOf(info, plugin) {
        const p = K.parsePath(info ? info.path : "");
        return p && p.plugin === plugin ? p.id : "";
    }

    onRingRequested: id => source.daemon.callAt(K.devicePath(id) + "/findmyphone",
                                                "org.kde.kdeconnect.device.findmyphone", "ring", [], "",
                                                error => source.ringResult(id, error === null))
    onMuteRequested: (notificationId, key) => source.muteSent(source.tap.invokeAction(notificationId, key))
    onOpenRequested: path => source.files.open(path)
    onShowRequested: path => source.files.showInFolder(path)

    readonly property LocalFiles files: LocalFiles {}

    readonly property NotificationTap tap: NotificationTap {
        enabled: source.tapWanted
        appName: "kdeconnect"
        eventIds: ["callReceived"]
        onNotified: (id, replacesId, eventId, summary, body, actions) =>
            source.notificationShown(id, eventId, summary, actions)
        onClosed: id => source.notificationClosed(id)
        onErrorChanged: if (error !== "") Host.report("kdeconnect", error)
    }

    readonly property DBusWatch daemon: DBusWatch {
        service: source.service
        path: "/modules/kdeconnect"
        interfaceName: "org.kde.kdeconnect.daemon"
        signalNames: ["deviceAdded", "deviceRemoved", "deviceVisibilityChanged"]
        onSignalReceived: (name, args, info) => {
            const id = args.length > 0 ? String(args[0]) : "";
            if (name === "deviceRemoved")
                source.deviceGone(id);
            else if (name === "deviceVisibilityChanged" && args.length > 1 && args[1] !== true)
                source.deviceGone(id);
            else
                source.refresh(id);
        }
        onAvailableChanged: available ? source.refreshAll() : source.serviceLost()
    }

    // A device's own signals (any device path): reachability, pairing, name, plugins.
    readonly property DBusWatch deviceSignals: DBusWatch {
        service: source.service
        interfaceName: "org.kde.kdeconnect.device"
        signalNames: ["reachableChanged", "pairStateChanged", "nameChanged", "typeChanged", "pluginsChanged"]
        onSignalReceived: (name, args, info) => {
            const id = source._deviceOf(info, "");
            if (id !== "")
                source.refresh(id);
        }
    }

    readonly property DBusWatch telephonySignals: DBusWatch {
        enabled: source.callsOn
        service: source.service
        interfaceName: "org.kde.kdeconnect.device.telephony"
        signalNames: ["callReceived"]
        onSignalReceived: (name, args, info) => {
            const id = source._deviceOf(info, "telephony");
            if (id !== "" && args.length >= 3)
                source.callReceived(id, String(args[0]), String(args[1]), String(args[2]));
        }
    }

    readonly property DBusWatch batterySignals: DBusWatch {
        enabled: source.batteryOn
        service: source.service
        interfaceName: "org.kde.kdeconnect.device.battery"
        signalNames: ["refreshed"]
        onSignalReceived: (name, args, info) => {
            const id = source._deviceOf(info, "battery");
            if (id !== "" && args.length >= 2)
                source.batteryChanged(id, args[0] === true, Number(args[1]));
        }
    }

    readonly property DBusWatch shareSignals: DBusWatch {
        enabled: source.filesOn
        service: source.service
        interfaceName: "org.kde.kdeconnect.device.share"
        signalNames: ["shareReceived"]
        onSignalReceived: (name, args, info) => {
            const id = source._deviceOf(info, "share");
            if (id !== "" && args.length >= 1)
                source.shareReceived(id, String(args[0]));
        }
    }
}
