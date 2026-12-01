// SPDX-License-Identifier: GPL-3.0-or-later
//
// Circular progress ring (`ring`): a faint full track and the value arc from the
// top, clockwise, with round caps. Value changes move with the HUD value spring.
// `label` (for example "4%") is drawn in the middle of a ring large enough to hold it.
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes

Item {
    id: root

    property real value: 0
    property color color: "white"
    property color trackColor: Qt.rgba(color.r, color.g, color.b, color.a * 0.25)
    property real lineWidth: 3
    property real size: 22
    property var motionOptions: null
    property string label: ""
    property color labelColor: "white"
    property string fontFamily: ""

    implicitWidth: size
    implicitHeight: size

    SpringValue {
        id: shown
        Component.onCompleted: jump(Math.max(0, Math.min(1, root.value)))
    }
    onValueChanged: shown.moveTo(Math.max(0, Math.min(1, value)), "hudValue", motionOptions)

    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            fillColor: "transparent"
            strokeColor: root.trackColor
            strokeWidth: root.lineWidth
            PathAngleArc {
                centerX: root.width / 2
                centerY: root.height / 2
                radiusX: (root.size - root.lineWidth) / 2
                radiusY: radiusX
                startAngle: 0
                sweepAngle: 360
            }
        }
        ShapePath {
            fillColor: "transparent"
            strokeColor: shown.value > 0.001 ? root.color : "transparent"
            strokeWidth: root.lineWidth
            capStyle: ShapePath.RoundCap
            PathAngleArc {
                centerX: root.width / 2
                centerY: root.height / 2
                radiusX: (root.size - root.lineWidth) / 2
                radiusY: radiusX
                startAngle: -90
                sweepAngle: 360 * Math.max(0, Math.min(1, shown.value))
            }
        }
    }

    Text {
        anchors.centerIn: parent
        visible: root.label !== "" && implicitWidth <= root.size - 2 * root.lineWidth - 4
        text: root.label
        color: root.labelColor
        font.pixelSize: Math.max(9, Math.round(root.size * 0.27))
        font.weight: 600
        font.family: root.fontFamily
        font.features: { "tnum": 1 }
    }
}
