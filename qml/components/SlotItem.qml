// SPDX-License-Identifier: GPL-3.0-or-later
//
// Draws one content slot {type, value, color}: text, icon, image, progress, ring,
// countdown/countup, glyph, spinner or nothing. `size` is the square of graphic slots; text
// slots take their natural width.
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import "../views/slots.mjs" as Slots

Item {
    id: root

    property var slot: null
    property var st: null
    property real size: 22
    property real fontSize: 13
    property int fontWeight: 600
    property color textColor: st ? st.color.foreground : "white"
    property color accentColor: st ? st.color.accent : "white"
    property real imageRadius: 6
    property bool shortForm: false
    property var fixedNow: null
    property var motionOptions: null
    property bool spin: true
    // rings: stroke (≤ 0 = ring.width), track alpha and the value in the middle (the card's ring)
    property real ringWidth: 0
    property real ringTrackAlpha: 0.25
    property bool ringLabel: false

    readonly property string type: slot && slot.type ? slot.type : "none"
    readonly property var value: slot ? slot.value : undefined
    readonly property string glyphName: type === "glyph" ? String(value)
                                      : type === "spinner" ? "spinner"
                                      : type === "icon" ? Slots.glyphForIcon(value) : ""
    readonly property bool isText: type === "text" || type === "countdown" || type === "countup"

    function resolveColor(c, dataDefault) {
        if (!c || c === "auto")
            return dataDefault ? accentColor : textColor;
        if (c === "positive")
            return st ? st.color.positive : "#30d158";
        if (c === "negative")
            return st ? st.color.negative : "#ff453a";
        if (c === "dim")
            return st ? st.color.foregroundDim : "#99ffffff";
        if (c === "warning")
            return st ? st.color.warning : "#ffd60a";
        return c;
    }
    readonly property color slotColor: resolveColor(slot ? slot.color : "auto",
                                                    type === "ring" || type === "progress" || type === "spinner")

    implicitWidth: type === "none" ? 0
                 : isText ? Math.ceil(textItem.implicitWidth)
                 : type === "progress" ? size * 2 : size
    implicitHeight: isText ? Math.ceil(textItem.implicitHeight) : (type === "none" ? 0 : size)

    // text, countdown, countup
    Loader {
        id: textLoader
        anchors.verticalCenter: parent.verticalCenter
        active: root.isText
        sourceComponent: root.type === "text" ? plainText : timeText
    }
    readonly property Item textItem: textLoader.item ? textLoader.item as Item : emptyText
    Text { id: emptyText; visible: false }

    Component {
        id: plainText
        Text {
            text: String(root.value === undefined ? "" : root.value)
            color: root.slotColor
            font.pixelSize: root.fontSize
            font.weight: root.fontWeight
            font.family: root.st ? root.st.font.family : ""
            font.features: root.st && root.st.font.tabularDigits ? { "tnum": 1 } : {}
            maximumLineCount: 1
            elide: Text.ElideRight
            width: Math.min(implicitWidth, root.width > 0 ? root.width : implicitWidth)
        }
    }
    Component {
        id: timeText
        TimeText {
            type: root.type
            value: Number(root.value) || 0
            shortForm: root.shortForm
            fixedNow: root.fixedNow
            color: root.slotColor
            font.pixelSize: root.fontSize
            font.weight: root.fontWeight
            font.family: root.st ? root.st.font.family : ""
            font.features: { "tnum": 1 }
        }
    }

    // glyphs (named, spinner, well-known icons)
    Loader {
        anchors.centerIn: parent
        active: root.glyphName !== ""
        sourceComponent: Glyph {
            name: root.glyphName
            color: root.slotColor
            size: root.type === "glyph" || root.type === "spinner" ? root.size * 0.82 : root.size * 0.9
            spin: root.spin
        }
    }

    // theme icon or file
    Loader {
        anchors.centerIn: parent
        active: root.type === "icon" && root.glyphName === ""
        sourceComponent: Item {
            width: root.size
            height: root.size
            Image {
                id: icon
                anchors.fill: parent
                source: {
                    const v = String(root.value || "");
                    return v.charAt(0) === "/" ? "file://" + v : "image://icon/" + v;
                }
                sourceSize: Qt.size(Math.ceil(root.size * 2), Math.ceil(root.size * 2))
                asynchronous: true
                fillMode: Image.PreserveAspectFit
                smooth: true
                visible: status === Image.Ready
            }
            Glyph {
                anchors.centerIn: parent
                visible: icon.status === Image.Error
                name: "dot"
                color: root.slotColor
                size: root.size * 0.8
            }
        }
    }

    // image cropped to a rounded square
    Loader {
        anchors.centerIn: parent
        active: root.type === "image"
        sourceComponent: Item {
            width: root.size
            height: root.size
            Image {
                id: art
                width: root.size
                height: root.size
                visible: false
                source: {
                    const v = String(root.value || "");
                    return v.charAt(0) === "/" ? "file://" + v : v;
                }
                sourceSize: Qt.size(256, 256)
                asynchronous: true
                fillMode: Image.PreserveAspectCrop
                smooth: true
                mipmap: true
            }
            Rectangle {
                anchors.fill: parent
                radius: root.imageRadius
                color: Qt.rgba(root.textColor.r, root.textColor.g, root.textColor.b, 0.12)
                visible: art.status !== Image.Ready
            }
            Shape {
                anchors.fill: parent
                visible: art.status === Image.Ready
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeColor: "transparent"
                    fillItem: art
                    // the fill item's texture is mapped at its natural size: scale it to cover
                    // the square and centre it (crop)
                    readonly property real iw: Math.max(1, art.implicitWidth)
                    readonly property real ih: Math.max(1, art.implicitHeight)
                    readonly property real k: root.size / Math.min(iw, ih)
                    fillTransform: PlanarTransform.fromAffineMatrix(k, 0, 0, k, (root.size - iw * k) / 2, (root.size - ih * k) / 2)
                    PathRectangle {
                        width: root.size
                        height: root.size
                        radius: root.imageRadius
                    }
                }
            }
        }
    }

    Loader {
        anchors.centerIn: parent
        active: root.type === "ring"
        sourceComponent: Ring {
            size: root.size
            value: Number(root.value) || 0
            color: root.slotColor
            trackColor: Qt.rgba(root.slotColor.r, root.slotColor.g, root.slotColor.b, root.ringTrackAlpha)
            lineWidth: root.ringWidth > 0 ? root.ringWidth : (root.st ? root.st.ring.width : 3)
            label: root.ringLabel ? qsTr("%1%").arg(Math.round(Math.max(0, Math.min(1, Number(root.value) || 0)) * 100)) : ""
            labelColor: root.textColor
            fontFamily: root.st ? root.st.font.family : ""
            motionOptions: root.motionOptions
        }
    }

    Loader {
        anchors.verticalCenter: parent.verticalCenter
        width: root.width
        active: root.type === "progress"
        sourceComponent: Bar {
            value: Number(root.value) || 0
            color: root.slotColor
            thickness: root.st ? root.st.hud.barHeight : 4
            motionOptions: root.motionOptions
        }
    }
}
