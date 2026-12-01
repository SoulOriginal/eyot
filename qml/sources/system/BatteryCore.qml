// SPDX-License-Identifier: GPL-3.0-or-later
//
// Battery and charging (settings sources.battery): UPower's display device turned
// into flashes (plug, unplug, fully charged, first threshold), one ongoing low-battery activity
// (second threshold, escalated to critical with an alert at the third) and the status cluster
// ring. The rules are in battery.mjs; Battery.qml feeds `propertiesChanged`.

import QtQuick
import ".."
import "battery.mjs" as B

EyotSource {
    id: battery

    sourceId: "battery"

    property var state: B.initialState()
    property var status: null

    environment: {
        const env = { onBattery: B.onBattery(battery.state) };
        if (battery.status)
            env.status = { battery: battery.status };
        return env;
    }

    readonly property var _options: ({
        thresholds: battery.sourceSettings.thresholds,
        chargeEvents: battery.sourceSettings.chargeEvents !== false
    })

    function _duration(seconds) {
        return B.formatDuration(seconds, { hm: qsTr("%1 h %2 min"), m: qsTr("%1 min") });
    }

    function _ring(level) {
        return { type: "ring", value: Math.max(0, Math.min(1, level / 100)) };
    }

    function _percent(level) {
        return qsTr("%1 %").arg(Math.round(level));
    }

    function _lowProps(e) {
        const left = battery._duration(battery._lastProps.TimeToEmpty);
        return {
            kind: "status",
            priority: e.critical ? "critical" : "high",
            sticky: true,
            leading: { type: "glyph", value: "battery" },
            title: e.critical ? qsTr("Battery critically low") : qsTr("Battery low"),
            subtitle: left !== "" ? qsTr("%1 · %2 left").arg(battery._percent(e.level)).arg(left)
                                  : battery._percent(e.level),
            trailing: battery._ring(e.level)
        };
    }

    property var _lastProps: ({})
    property bool _lowShown: false

    // props: everything known about the device (DBusWatch.properties).
    function propertiesChanged(props) {
        battery._lastProps = props || {};
        const r = B.update(battery.state, battery._lastProps, battery._options);
        battery.state = r.state;
        if (JSON.stringify(r.status) !== JSON.stringify(battery.status))
            battery.status = r.status;
        for (const e of r.events)
            battery._apply(e);
        return r.events;
    }

    function _apply(e) {
        switch (e.type) {
        case "plug": {
            const t = battery._duration(e.seconds);
            battery.flash({
                kind: "status",
                mergeKey: "eyot.battery.power",
                leading: battery._ring(e.level),
                title: (e.plugged ? (e.charging ? qsTr("Charging") : qsTr("Plugged in")) : qsTr("On battery"))
                       + " · " + battery._percent(e.level),
                subtitle: t === "" ? "" : (e.plugged ? qsTr("%1 until full").arg(t) : qsTr("%1 left").arg(t))
            });
            break;
        }
        case "full":
            battery.flash({
                kind: "status",
                mergeKey: "eyot.battery.power",
                leading: battery._ring(100),
                title: qsTr("Fully charged")
            });
            break;
        case "low":
            battery.flash({
                kind: "status",
                priority: "normal",
                mergeKey: "eyot.battery.low",
                leading: battery._ring(e.level),
                title: qsTr("Low battery · %1").arg(battery._percent(e.level))
            });
            break;
        case "lowActivity": {
            const p = battery._lowProps(e);
            if (!battery._lowShown || e.alert) {
                if (e.alert)
                    p.alert = true;
                battery._lowShown = battery.show("low", p) !== "";
            } else {
                battery.update("low", { subtitle: p.subtitle, trailing: p.trailing });
            }
            break;
        }
        case "lowEnd":
            if (battery._lowShown)
                battery.end("low", { dismissAfter: 0 });
            battery._lowShown = false;
            break;
        }
    }

    onClosed: (id, reason) => {
        if (id === battery.activityId("low"))
            battery._lowShown = false;
    }
}
