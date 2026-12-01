// SPDX-License-Identifier: GPL-3.0-or-later
//
// Linear progress bar (`progress`, HUD bar): rounded track and fill. Value changes
// move with the HUD value spring. `nudge()` pushes the bar 3 px outwards and back when
// a value at a limit arrives again.
pragma ComponentBehavior: Bound
import QtQuick

Item {
    id: root

    property real value: 0
    property color color: "white"
    property color trackColor: Qt.rgba(color.r, color.g, color.b, 0.22)
    property real thickness: 4
    property var motionOptions: null

    implicitHeight: thickness
    implicitWidth: 100

    SpringValue {
        id: shown
        Component.onCompleted: jump(Math.max(0, Math.min(1, root.value)))
    }
    SpringValue {
        id: push
    }
    onValueChanged: shown.moveTo(Math.max(0, Math.min(1, value)), "hudValue", motionOptions)

    function nudge() {
        const dir = root.value >= 0.5 ? 1 : -1;
        push.jump(0);
        push.moveTo(3 * dir, "hudValue", motionOptions);
        nudgeBack.restart();
    }
    Timer {
        id: nudgeBack
        interval: 90
        onTriggered: push.moveTo(0, "hudValue", root.motionOptions)
    }

    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        x: Math.min(0, push.value)
        width: root.width + Math.abs(push.value)
        height: root.thickness
        radius: height / 2
        color: root.trackColor
    }
    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        x: track.x
        width: Math.max(shown.value > 0.001 ? height : 0, track.width * Math.max(0, Math.min(1, shown.value)))
        height: root.thickness
        radius: height / 2
        color: root.color
    }
}
