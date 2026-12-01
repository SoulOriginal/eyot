// SPDX-License-Identifier: GPL-3.0-or-later
//
// Displays (settings sources.display): a monitor connected or disconnected, as a
// flash with the monitor's model. Display.qml feeds `screensChanged` with the screens Qt knows;
// the rules are in display.mjs.
//
// The first list is the baseline. A change is reported after the list has been quiet for
// `settleMs`, compared with the list before the burst: a monitor that drops out and comes
// back at once (mode switch, output re-created) is not news.

import QtQuick
import ".."
import "display.mjs" as D

EyotSource {
    id: display

    sourceId: "display"

    property int settleMs: 1500
    readonly property var options: D.optionsOf(display.sourceSettings)
    // The screens now (null until the first list) and before the burst being settled.
    property var current: null
    property var before: null

    function screensChanged(screens) {
        const now = D.snapshot(screens);
        if (display.current === null) {
            display.current = now;
            return;
        }
        if (display.before === null)
            display.before = display.current;
        display.current = now;
        settle.restart();
    }

    function flush() {
        settle.stop();
        if (display.before === null)
            return null;
        const r = D.diff(display.before, display.current, display.options);
        display.before = null;
        if (r.added.length > 0 || r.removed.length > 0)
            display.flash(display._props(r));
        return r;
    }

    readonly property Timer settleTimer: Timer {
        id: settle
        interval: display.settleMs
        onTriggered: display.flush()
    }

    function _labels(list) {
        return list.map(s => s.label).join(", ");
    }

    function _props(r) {
        // A pop-up shows its title in the pill; the subtitle is an extra.
        const props = { kind: "status", mergeKey: "eyot.display" };
        const one = r.added.length + r.removed.length === 1 ? (r.added[0] || r.removed[0]) : null;
        props.icon = one && one.internal ? "computer-laptop" : "video-display";
        if (r.added.length > 0 && r.removed.length > 0) {
            props.title = qsTr("Displays changed");
            props.subtitle = qsTr("+ %1 · − %2").arg(display._labels(r.added)).arg(display._labels(r.removed));
        } else if (one) {
            props.title = r.added.length === 1 ? qsTr("%1 connected").arg(one.label) : qsTr("%1 disconnected").arg(one.label);
            props.subtitle = one.label !== one.name ? one.name : "";
        } else if (r.added.length > 0) {
            props.title = qsTr("%n displays connected", "", r.added.length);
            props.subtitle = display._labels(r.added);
        } else {
            props.title = qsTr("%n displays disconnected", "", r.removed.length);
            props.subtitle = display._labels(r.removed);
        }
        return props;
    }
}
