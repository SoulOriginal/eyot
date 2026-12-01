// SPDX-License-Identifier: GPL-3.0-or-later
//
// The status cluster of the three-part right side: privacy
// dots, Do Not Disturb, a battery ring (on battery, below 30 % or charging) and the keyboard
// layout when there is more than one. Items follow `threePart.statusItems`.
pragma ComponentBehavior: Bound
import QtQuick
import "../components"

Row {
    id: root

    property var st: null
    property var status: ({})
    property var motionOptions: null

    readonly property var items: st ? st.threePart.statusItems : []
    readonly property bool showPrivacy: items.indexOf("privacy") >= 0
    readonly property var battery: status && status.battery ? status.battery : null
    readonly property bool showBattery: items.indexOf("battery") >= 0 && battery !== null && battery.show === true
    readonly property bool showDnd: items.indexOf("dnd") >= 0 && status && status.dnd === true
    readonly property bool showLayout: items.indexOf("layout") >= 0 && status && typeof status.layout === "string"
                                       && status.layout !== "" && (status.layoutCount || 0) > 1
    readonly property color fg: st ? st.color.foreground : "white"
    readonly property color dim: st ? st.color.foregroundDim : "#bfffffff"

    spacing: 7

    Repeater {
        model: [
            { on: root.showPrivacy && root.status && root.status.mic === true, color: root.st ? root.st.color.micDot : "orange", name: qsTr("Microphone in use") },
            { on: root.showPrivacy && root.status && root.status.camera === true, color: root.st ? root.st.color.cameraDot : "green", name: qsTr("Camera in use") },
            { on: root.showPrivacy && root.status && root.status.screen === true, color: root.st ? root.st.color.screenDot : "blue", name: qsTr("Screen is being captured") }
        ]
        Rectangle {
            required property var modelData
            visible: modelData.on
            anchors.verticalCenter: parent.verticalCenter
            width: 6
            height: 6
            radius: 3
            color: modelData.color
            Accessible.role: Accessible.Indicator
            Accessible.name: modelData.name
        }
    }

    Glyph {
        visible: root.showDnd
        anchors.verticalCenter: parent.verticalCenter
        name: "moon"
        size: 15
        color: root.dim
        Accessible.role: Accessible.Indicator
        Accessible.name: qsTr("Do Not Disturb")
    }

    Item {
        visible: root.showBattery
        anchors.verticalCenter: parent.verticalCenter
        width: 18
        height: 18
        Ring {
            anchors.centerIn: parent
            size: 16
            lineWidth: 2.4
            value: root.battery ? root.battery.level : 0
            color: root.battery && root.battery.charging ? (root.st ? root.st.color.positive : "green")
                 : root.battery && root.battery.level < 0.2 ? (root.st ? root.st.color.negative : "red") : root.fg
            motionOptions: root.motionOptions
        }
        Glyph {
            anchors.centerIn: parent
            visible: root.battery !== null && root.battery.charging === true
            name: "bolt"
            size: 10
            color: root.st ? root.st.color.positive : "green"
        }
    }

    Text {
        visible: root.showLayout
        anchors.verticalCenter: parent.verticalCenter
        text: root.status && root.status.layout ? String(root.status.layout).toUpperCase() : ""
        color: root.dim
        font.pixelSize: root.st ? root.st.threePart.dateSize - 1 : 12
        font.weight: 600
        font.family: root.st ? root.st.font.family : ""
    }
}
