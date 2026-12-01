// SPDX-License-Identifier: GPL-3.0-or-later
//
// System health (settings sources.health, OFF by default): one ongoing activity
// while local disks are almost full and one while a component overheats. Health.qml feeds the
// readings of HealthProbe (disks every 5 min and after mounts, temperatures every minute); the
// rules are in health.mjs. A changed threshold applies at once to the last readings.

import QtQuick
import ".."
import "health.mjs" as H

EyotSource {
    id: health

    sourceId: "health"

    // function(bytes) → "12.3 GB"; tests inject a fixed one.
    property var formatSize: null

    property var state: H.initialState()
    property var lastDisks: null
    property var lastTemperatures: null
    // Shown activities, and whether the user dismissed one (it comes back only with news).
    property bool diskShown: false
    property bool diskDismissed: false
    property bool heatShown: false
    property bool heatDismissed: false

    readonly property bool diskOn: health.sourceSettings.disk !== false
    readonly property bool temperatureOn: health.sourceSettings.temperature !== false
    readonly property var options: ({
        diskPercent: health.sourceSettings.diskPercent,
        diskGiB: health.sourceSettings.diskGiB,
        tempLimit: health.sourceSettings.tempLimit
    })

    onOptionsChanged: Qt.callLater(health.reapply)
    onDiskOnChanged: if (!health.diskOn) health._clearDisks()
    onTemperatureOnChanged: if (!health.temperatureOn) health._clearHeat()

    function _size(bytes) {
        if (health.formatSize)
            return String(health.formatSize(bytes));
        return Qt.locale().formattedDataSize(Math.max(0, Math.round(bytes)), 1);
    }

    function _sensorName(hot) {
        switch (H.category(hot.chip)) {
        case "cpu": return qsTr("CPU");
        case "gpu": return qsTr("Graphics");
        case "ssd": return qsTr("SSD");
        case "memory": return qsTr("Memory");
        case "wifi": return qsTr("Wi-Fi");
        case "battery": return qsTr("Battery");
        }
        return hot.label !== "" ? hot.chip + " " + hot.label : hot.chip;
    }

    // ---- disks ------------------------------------------------------------------------------

    function disksChecked(list) {
        health.lastDisks = list;
        if (!health.diskOn)
            return;
        const r = H.disks(health.state, list, health.options);
        health.state = r.state;
        health._showDisks(r.low, r.added);
    }

    function _showDisks(low, added) {
        if (low.length === 0) {
            health._clearDisks();
            return;
        }
        if (added)
            health.diskDismissed = false;
        if (health.diskDismissed)
            return;
        const lines = low.map(d => qsTr("%1: %2 free of %3").arg(d.mount).arg(health._size(d.avail))
                                                              .arg(health._size(d.size)));
        const props = {
            kind: "status",
            priority: "normal",
            icon: "drive-harddisk",
            title: qsTr("Low disk space"),
            subtitle: low.length === 1 ? qsTr("%1 · %2 free").arg(low[0].mount).arg(health._size(low[0].avail))
                                       : qsTr("%n disks almost full", "", low.length),
            body: lines.join("\n")
        };
        if (!health.diskShown || added) {
            if (added)
                props.alert = true;
            health.diskShown = health.show("disk", props) !== "";
        } else {
            health.update("disk", { subtitle: props.subtitle, body: props.body });
        }
    }

    function _clearDisks() {
        health.state = Object.assign({}, health.state, { low: {} });
        health.diskDismissed = false;
        if (health.diskShown)
            health.end("disk", { dismissAfter: 0 });
        health.diskShown = false;
    }

    // ---- temperatures -----------------------------------------------------------------------

    function temperaturesChecked(list) {
        health.lastTemperatures = list;
        if (!health.temperatureOn)
            return;
        const r = H.temperatures(health.state, list, health.options);
        health.state = r.state;
        health._showHeat(r.hot, r.started, r.ended);
    }

    function _showHeat(hot, started, ended) {
        if (!hot) {
            if (ended && health.heatShown)
                health.end("heat", { final: { subtitle: qsTr("Cooled down") }, status: "success", dismissAfter: 3 });
            else if (health.heatShown)
                health.end("heat", { dismissAfter: 0 });
            health.heatShown = false;
            health.heatDismissed = false;
            return;
        }
        if (started)
            health.heatDismissed = false;
        if (health.heatDismissed)
            return;
        const subtitle = qsTr("%1 · %2 °C").arg(health._sensorName(hot)).arg(Math.round(hot.celsius));
        if (!health.heatShown || started) {
            health.heatShown = health.show("heat", {
                kind: "status",
                priority: "high",
                alert: started,
                leading: { type: "glyph", value: "warning" },
                title: qsTr("Overheating"),
                subtitle: subtitle,
                body: qsTr("Warning limit %1 °C").arg(Math.round(hot.limit))
            }) !== "";
        } else {
            health.update("heat", { subtitle: subtitle, body: qsTr("Warning limit %1 °C").arg(Math.round(hot.limit)) });
        }
    }

    function _clearHeat() {
        health.state = Object.assign({}, health.state, { sensors: {} });
        health.heatDismissed = false;
        if (health.heatShown)
            health.end("heat", { dismissAfter: 0 });
        health.heatShown = false;
    }

    // Thresholds changed: judge the last readings again (a new limit is not "news" for alerts).
    function reapply() {
        if (health.lastDisks !== null && health.diskOn) {
            const r = H.disks(health.state, health.lastDisks, health.options);
            health.state = r.state;
            health._showDisks(r.low, r.added);
        }
    }

    onClosed: (id, reason) => {
        if (id === health.activityId("disk")) {
            health.diskShown = false;
            if (reason === "dismissed")
                health.diskDismissed = true;
        } else if (id === health.activityId("heat")) {
            health.heatShown = false;
            if (reason === "dismissed")
                health.heatDismissed = true;
        }
    }
}
