// SPDX-License-Identifier: GPL-3.0-or-later
//
// A button of the card's action row: equal-width labelled buttons, or round
// icon-only buttons in the media layout. Height at least 32 px; the corner radius is passed in
// by the card so it stays concentric with the card.
pragma ComponentBehavior: Bound
import QtQuick
import "../views/slots.mjs" as Slots

Item {
    id: root

    property var st: null
    property string label: ""
    property string icon: ""
    property string buttonStyle: "default"   // default, destructive, toggle
    property bool toggled: false
    property bool iconOnly: false
    property real radius: height / 2
    property color accentColor: st ? st.color.accent : "white"

    signal activated()

    implicitHeight: iconOnly ? 40 : 34
    implicitWidth: iconOnly ? 40 : Math.max(64, labelText.implicitWidth + 28)

    Accessible.role: Accessible.Button
    Accessible.name: label !== "" ? label : icon
    Accessible.onPressAction: root.activated()

    readonly property color fg: st ? st.color.foreground : "white"
    readonly property color textColor: buttonStyle === "destructive" ? (st ? st.color.negative : "#ff453a")
                                     : toggled ? accentColor : fg
    readonly property real baseAlpha: iconOnly ? 0.0 : 0.12

    Rectangle {
        anchors.fill: parent
        radius: Math.min(root.radius, height / 2)
        color: root.toggled ? Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, 0.22)
                            : Qt.rgba(root.fg.r, root.fg.g, root.fg.b,
                                      mouse.pressed ? root.baseAlpha + 0.14 : mouse.containsMouse ? root.baseAlpha + 0.07 : root.baseAlpha)
        antialiasing: true
    }

    Row {
        anchors.centerIn: parent
        spacing: 6
        Glyph {
            anchors.verticalCenter: parent.verticalCenter
            visible: name !== "" && Slots.glyphForIcon(root.icon) !== ""
            name: Slots.glyphForIcon(root.icon)
            size: root.iconOnly ? 24 : 16
            color: root.textColor
        }
        Text {
            id: labelText
            anchors.verticalCenter: parent.verticalCenter
            visible: !root.iconOnly && text !== ""
            text: root.label
            color: root.textColor
            font.pixelSize: root.st ? root.st.font.titleSize : 13
            font.weight: 600
            font.family: root.st ? root.st.font.family : ""
            elide: Text.ElideRight
            width: Math.min(implicitWidth, root.width - 20)
        }
    }

    scale: mouse.pressed && root.st ? root.st.motion.pressScale : 1

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        cursorShape: Qt.PointingHandCursor
        onClicked: root.activated()
    }
}
