// SPDX-License-Identifier: GPL-3.0-or-later
//
// Content of the idle island: `threePart` (left | centre | right from
// threePart.left/center/right, the side parts mirrored so the centre stays at the exact centre
// of the screen, or in one row without mirrored widths), `clock` (the time only) or `pill`
// (empty). The time is the view's shared clock: `clockElement()` tells where it is and
// `clockHidden` hides it while the view moves it to or from another content.
pragma ComponentBehavior: Bound
import QtQuick
import "../components"
import "layout.mjs" as Layout

DissolveItem {
    id: root

    property var st: null
    property string mode: "threePart"
    property var status: ({})
    property var fixedNow: null
    property ClockSource clock: null        // shared clock {now} of the view
    property string localeName: ""
    property var motionOptions: null
    property real sideWidth: 0           // mirrored side width from the layout
    property bool clockHidden: false     // the view draws the time meanwhile

    readonly property real leftWidth: mode === "threePart" ? leftPart.implicitWidth : 0
    readonly property real centerWidth: mode === "threePart" ? centerPart.implicitWidth
                                      : mode === "clock" ? clockLabel.implicitWidth : 0
    readonly property real rightWidth: mode === "threePart" ? rightPart.implicitWidth : 0

    implicitHeight: st ? st.shape.height : 34

    component Part: Item {
        id: part
        property string kind: "none"
        property int align: Qt.AlignHCenter
        // whole pixels: the parts are placed by their widths, text between pixels is blurred
        implicitWidth: Math.ceil(kind === "date" ? date.implicitWidth
                                 : kind === "time" ? time.implicitWidth
                                 : kind === "status" ? cluster.implicitWidth : 0)
        implicitHeight: root.implicitHeight
        readonly property real contentWidth: implicitWidth
        readonly property real contentX: align === Qt.AlignLeft ? 0
                                       : align === Qt.AlignRight ? Math.round(width - contentWidth)
                                       : Math.round((width - contentWidth) / 2)
        readonly property real clockX: time.x
        readonly property real clockY: time.y
        ClockText {
            id: date
            visible: part.kind === "date"
            capitalize: true
            x: part.contentX
            anchors.verticalCenter: parent.verticalCenter
            format: root.st ? root.st.threePart.dateFormat : "ddd, d MMMM"
            now: root.clock ? root.clock.now : 0
            localeName: root.localeName
            color: root.st ? root.st.color.foreground : "white"
            opacity: root.st ? root.st.threePart.dateOpacity : 0.75
            font.pixelSize: root.st ? root.st.threePart.dateSize : 13
            font.family: root.st ? root.st.font.family : ""
        }
        ClockText {
            id: time
            visible: part.kind === "time"
            opacity: root.clockHidden ? 0 : 1
            x: part.contentX
            anchors.verticalCenter: parent.verticalCenter
            format: root.st ? root.st.threePart.timeFormat : "hh:mm"
            now: root.clock ? root.clock.now : 0
            localeName: root.localeName
            color: root.st ? root.st.color.foreground : "white"
            font.pixelSize: root.st ? root.st.threePart.timeSize : 16
            font.weight: root.st ? root.st.threePart.timeWeight : 600
            font.family: root.st ? root.st.font.family : ""
            font.features: { "tnum": 1 }
        }
        StatusCluster {
            id: cluster
            visible: part.kind === "status"
            x: part.contentX
            anchors.verticalCenter: parent.verticalCenter
            st: root.st
            status: root.status
            motionOptions: root.motionOptions
        }
    }

    readonly property real pad: st ? st.shape.paddingX : 16
    readonly property real gap: st ? st.shape.partGap : 12
    readonly property real side: st && st.threePart.mirrorWidths ? sideWidth : -1
    // left edges of the parts: mirrored around the middle, or one row (layout.mjs)
    readonly property var positions: st ? Layout.threePartPositions(st, width, leftPart.width, centerPart.width,
                                                                    rightPart.width)
                                        : ({ left: 0, center: 0, right: 0 })

    /** Where the time is, in this content's coordinates ({x, y}), or null. */
    function clockElement() {
        if (mode === "clock")
            return { x: clockLabel.x, y: clockLabel.y };
        if (mode !== "threePart")
            return null;
        for (const p of [leftPart, centerPart, rightPart]) {
            if (p.kind === "time")
                return { x: p.x + p.clockX, y: p.y + p.clockY };
        }
        return null;
    }

    Part {
        id: leftPart
        visible: root.mode === "threePart"
        kind: root.st ? root.st.threePart.left : "date"
        align: Qt.AlignRight
        x: root.positions.left
        width: root.side >= 0 ? root.side : implicitWidth
        height: root.height
    }
    Part {
        id: centerPart
        visible: root.mode === "threePart"
        kind: root.st ? root.st.threePart.center : "time"
        x: root.positions.center
        width: implicitWidth
        height: root.height
    }
    Part {
        id: rightPart
        visible: root.mode === "threePart"
        kind: root.st ? root.st.threePart.right : "status"
        align: Qt.AlignLeft
        width: root.side >= 0 ? root.side : implicitWidth
        x: root.positions.right
        height: root.height
    }

    ClockText {
        id: clockLabel
        visible: root.mode === "clock"
        opacity: root.clockHidden ? 0 : 1
        x: Math.round((root.width - implicitWidth) / 2)
        anchors.verticalCenter: parent.verticalCenter
        format: root.st ? root.st.threePart.timeFormat : "hh:mm"
        now: root.clock ? root.clock.now : 0
        localeName: root.localeName
        color: root.st ? root.st.color.foreground : "white"
        font.pixelSize: root.st ? root.st.threePart.timeSize : 16
        font.weight: root.st ? root.st.threePart.timeWeight : 600
        font.family: root.st ? root.st.font.family : ""
        font.features: { "tnum": 1 }
    }
}
