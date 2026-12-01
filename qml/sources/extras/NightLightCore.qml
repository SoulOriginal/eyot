// SPDX-License-Identifier: GPL-3.0-or-later
//
// Night Light (settings sources.nightlight): a flash when KWin's Night Light starts
// or stops running (switched on or off, suspended or resumed) and, with `transitions`, when the
// evening or the morning transition begins. The first state after start-up (or after KWin comes
// back) is taken silently. NightLight.qml feeds `propertiesChanged`; the rules are in
// nightlight.mjs. A short single-shot timer lets a burst of property changes settle; nothing
// runs between changes.

import QtQuick
import ".."
import "nightlight.mjs" as N

EyotSource {
    id: night

    sourceId: "nightlight"

    // function(seconds since the epoch) → short local time; tests inject a fixed one.
    property var formatTime: null

    // Everything known about KWin's Night Light (merged property changes).
    property var props: ({})
    // The snapshot of the last announcement; null until the first complete state.
    property var announced: null

    readonly property bool transitionsOn: night.sourceSettings.transitions !== false

    function _time(seconds) {
        if (night.formatTime)
            return String(night.formatTime(seconds));
        return new Date(seconds * 1000).toLocaleTimeString(Qt.locale(), Locale.ShortFormat);
    }

    function propertiesChanged(changed) {
        night.props = Object.assign({}, night.props, changed || {});
        if (!N.complete(night.props))
            return;
        if (night.announced === null) {
            night.announced = N.snapshot(night.props);     // the first state: silently
            return;
        }
        settleTimer.restart();
    }

    // KWin left the bus: the next state is taken silently again.
    function lost() {
        settleTimer.stop();
        night.props = {};
        night.announced = null;
    }

    // Compares now (the tests call it directly instead of waiting for the timer).
    function settle() {
        settleTimer.stop();
        if (night.announced === null)
            return "";
        const current = N.snapshot(night.props);
        const e = N.settle(night.announced, current, { transitions: night.transitionsOn });
        night.announced = current;
        return e ? night._announce(e) : "";
    }

    function _announce(e) {
        const p = { kind: "status", mergeKey: "eyot.nightlight" };
        switch (e.type) {
        case "on":
            p.icon = "redshift-status-on";
            p.title = qsTr("Night Light on");
            if (e.constant || e.night)
                p.subtitle = e.target > 0 ? qsTr("Warm colours · %1 K").arg(e.target) : qsTr("Warm colours");
            else if (e.nextStart > 0)
                p.subtitle = qsTr("Warm colours from %1").arg(night._time(e.nextStart));
            break;
        case "off":
            p.icon = "redshift-status-off";
            p.title = qsTr("Night Light off");
            break;
        case "paused":
            p.icon = "redshift-status-off";
            p.title = qsTr("Night Light suspended");
            break;
        case "evening":
            p.icon = "redshift-status-on";
            p.title = qsTr("Night Light: evening");
            p.subtitle = e.until > 0 ? qsTr("Warmer colours until %1").arg(night._time(e.until))
                                     : qsTr("Warmer colours");
            break;
        case "morning":
            p.icon = "redshift-status-day";
            p.title = qsTr("Night Light: morning");
            p.subtitle = e.until > 0 ? qsTr("Day colours by %1").arg(night._time(e.until)) : qsTr("Day colours");
            break;
        default:
            return "";
        }
        return night.flash(p);
    }

    readonly property Timer settleTimer: Timer {
        interval: N.SETTLE_MS
        repeat: false
        onTriggered: night.settle()
    }
}
