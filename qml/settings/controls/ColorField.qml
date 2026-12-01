// SPDX-License-Identifier: GPL-3.0-or-later
// A colour token: a swatch that opens a colour dialog, and a check box for "auto" (follow the
// Plasma colour scheme) or "none", where the token allows it. `shown` is the colour the island
// uses (auto resolved).
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Dialogs
import QtQuick.Layouts

RowLayout {
    id: field

    required property var store
    required property string path
    property string scope: "token"
    property string special: "auto"          // "auto", "none" or ""
    property string specialText: qsTr("Follow the colour scheme")
    property color shown: "transparent"
    readonly property var current: field.store.value(field.scope, field.path)
    readonly property bool isSpecial: field.special !== "" && (field.current === field.special
                                      || (field.special === "none" && field.current === null))

    spacing: 8

    QQC2.Button {
        id: swatch
        implicitWidth: 56
        enabled: !field.isSpecial
        Accessible.name: qsTr("Choose colour")
        contentItem: Rectangle {
            radius: 3
            border.width: 1
            border.color: Qt.rgba(0.5, 0.5, 0.5, 0.6)
            color: field.isSpecial && field.special === "none" ? "transparent" : field.shown
            Rectangle {            // checkerboard hint for translucency
                anchors.fill: parent
                anchors.margins: 1
                z: -1
                radius: 2
                color: "#808080"
                opacity: 0.25
            }
        }
        onClicked: dialog.open()
    }
    QQC2.CheckBox {
        visible: field.special !== ""
        text: field.special === "none" ? qsTr("None") : field.specialText
        checked: field.isSpecial
        onToggled: field.store.set(field.scope, field.path, checked ? field.special
                                   : "#" + field.shown.toString().replace("#", "").padStart(8, "f"))
    }
    ColorDialog {
        id: dialog
        title: qsTr("Choose a colour")
        options: ColorDialog.ShowAlphaChannel
        selectedColor: field.shown
        onAccepted: {
            const c = dialog.selectedColor;
            const h = n => ("0" + Math.round(n * 255).toString(16)).slice(-2);
            field.store.set(field.scope, field.path, "#" + h(c.a) + h(c.r) + h(c.g) + h(c.b));
        }
    }
}
