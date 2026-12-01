// SPDX-License-Identifier: GPL-3.0-or-later
//
// One resting shape of the island: a plain rounded Rectangle for the fill (at rest
// the island is drawn with rectangles) and, only when the preset asks for it, a static decor
// shader for the gradient edge, the top highlight and an outside-only shadow. Without
// the shader package the Rectangle draws a solid edge instead.
pragma ComponentBehavior: Bound
import QtQuick

Item {
    id: body

    property real radius: height / 2
    property bool attached: false
    property color fill: "black"
    property color edgeColor: "transparent"
    property real edgeWidth: 1
    property var gradient: null            // {angle (degrees), stops: [{position, color}]}
    property color highlight: "transparent"
    property color shadowColor: "transparent"
    property real shadowBlur: 0
    property real shadowOffsetY: 0
    property real pixel: 1

    readonly property real r: Math.max(0, Math.min(radius, Math.min(width, height) / 2))
    readonly property bool wantsDecor: gradient !== null || highlight.a > 0 || (shadowColor.a > 0 && shadowBlur > 0)
    property int decorStatus: ShaderEffect.Uncompiled
    readonly property bool decorOk: decorLoader.status === Loader.Ready && decorStatus !== ShaderEffect.Error

    Rectangle {
        anchors.fill: parent
        radius: body.r
        topLeftRadius: body.attached ? 0 : body.r
        topRightRadius: body.attached ? 0 : body.r
        color: body.fill
        border.width: body.wantsDecor && body.decorOk ? 0 : body.edgeWidth
        border.color: body.edgeColor
        antialiasing: true
    }

    Loader {
        id: decorLoader
        active: body.wantsDecor && body.width >= 1 && body.height >= 1
        readonly property real margin: Math.ceil(body.shadowBlur * 1.6 + Math.abs(body.shadowOffsetY) + 2)
        x: -margin
        y: -margin
        width: body.width + 2 * margin
        height: body.height + 2 * margin
        sourceComponent: ShaderEffect {
            readonly property var stops: body.gradient ? body.gradient.stops : []
            function stopColor(i) {
                if (stops.length === 0)
                    return "transparent";
                return stops[Math.min(i, stops.length - 1)].color;
            }
            function stopPosition(i) {
                if (stops.length === 0)
                    return 1;
                return i < stops.length ? stops[i].position : 1;
            }
            property size itemSize: Qt.size(width, height)
            property rect shapeRect: Qt.rect(decorLoader.margin, decorLoader.margin, body.width, body.height)
            property real radius: body.r
            property real attached: body.attached ? 1 : 0
            property color edgeColor: body.edgeColor
            property real edgeWidth: body.edgeWidth
            property real gradient: body.gradient ? 1 : 0
            property real angle: (body.gradient ? body.gradient.angle : 180) * Math.PI / 180
            property color stop0: stopColor(0)
            property color stop1: stopColor(1)
            property color stop2: stopColor(2)
            property color stop3: stopColor(3)
            property vector4d stopPos: Qt.vector4d(stopPosition(0), stopPosition(1), stopPosition(2), stopPosition(3))
            property color highlightColor: body.highlight
            property color shadowColor: body.shadowColor
            property real shadowBlur: body.shadowBlur
            property real shadowOffsetY: body.shadowOffsetY
            property real aa: body.pixel
            fragmentShader: Qt.resolvedUrl("../../shaders/decor.frag.qsb")
            onStatusChanged: {
                body.decorStatus = status;
                if (status === ShaderEffect.Error)
                    console.warn("eyot: edge shader unavailable, drawing a plain edge:", log);
            }
        }
    }
}
