// SPDX-License-Identifier: GPL-3.0-or-later
//
// Countdown or elapsed time: "m:ss" ("h:mm:ss" from one hour), or the short form
// of the circle ("25m", seconds below one minute). It ticks only while visible, armed to the
// next change of the shown text, never periodically for nothing.
pragma ComponentBehavior: Bound
import QtQuick
import "../views/slots.mjs" as Slots

Text {
    id: root

    property string type: "countdown"   // or "countup"
    property double value: 0            // target (countdown) or start (countup), Unix ms
    property bool shortForm: false
    property var fixedNow: null          // ms; set for previews and tests, disables ticking
    property double _now: Date.now()

    readonly property double nowMs: fixedNow !== null && fixedNow !== undefined ? Number(fixedNow) : _now

    text: type === "countup" ? Slots.formatCountup(value, nowMs, shortForm)
                             : Slots.formatCountdown(value, nowMs, shortForm)

    function arm() {
        if (fixedNow !== null && fixedNow !== undefined) {
            tick.stop();
            return;
        }
        root._now = Date.now();
        const next = Slots.nextTick(type, value, root._now, shortForm);
        if (next > 0 && root.visible) {
            tick.interval = Math.max(20, next + 15);
            tick.restart();
        } else {
            tick.stop();
        }
    }

    onVisibleChanged: arm()
    onValueChanged: arm()
    onShortFormChanged: arm()
    onFixedNowChanged: arm()
    Component.onCompleted: arm()

    Timer {
        id: tick
        repeat: false
        onTriggered: root.arm()
    }
}
