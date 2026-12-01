// SPDX-License-Identifier: GPL-3.0-or-later
//
// A transient in the main pill (hud): icon, bar and value for volume or
// brightness (above 100 % in the warning colour), or, for layout, mute and other flashes, the
// compact composition in one line: leading slot, title, " · subtitle" (dim, elides first) and
// the trailing slot (a ring, a glyph). Value changes animate in place with the HUD value spring.
pragma ComponentBehavior: Bound
import QtQuick
import "../components"
import "slots.mjs" as Slots

DissolveItem {
    id: root

    property var st: null
    property var activity: null
    property var fixedNow: null
    property var motionOptions: null

    readonly property var model: activity ? Slots.hudModel(activity) : null
    readonly property bool hasBar: model !== null && model.value >= 0
    readonly property string valueLabel: !model ? ""
        : (model.text !== "" && titleMetrics.advanceWidth <= valueMetrics.advanceWidth + 0.5)
          ? model.text : String(Math.round(model.raw * 100))
    readonly property real pad: st ? st.shape.paddingX : 14
    readonly property real iconSize: st ? st.shape.height - 2 * st.shape.contentInset - 2 : 22
    readonly property color fg: st ? st.color.foreground : "white"
    readonly property color accent: activity && typeof activity.accent === "string" && activity.accent.charAt(0) === "#"
                                    ? activity.accent : (st ? st.color.accent : "white")

    implicitHeight: st ? st.shape.height : 37
    // the text layout: subtitle (compact.showSubtitle, not for a private transient) and trailing slot
    readonly property string subtitleText: !model || hasBar || !st || st.compact.showSubtitle === false
                                           || activity.private === true ? "" : model.subtitle
    readonly property var trailing: activity && !hasBar ? Slots.trailingSlot(activity) : null
    readonly property bool hasTrailing: trailing !== null && trailing.type !== "none"
    readonly property real trailingRoom: hasTrailing ? 10 + trail.implicitWidth : 0
    readonly property real textRoom: Math.max(0, width - label.x - pad - trailingRoom)
    implicitWidth: hasBar ? (st ? st.hud.width : 200)
                          : Math.min(Math.ceil(2 * pad + icon.implicitWidth + 10 + label.implicitWidth
                                               + (subtitleText !== "" ? subtitle.implicitWidth : 0) + trailingRoom),
                                     Math.max(st ? st.compact.maxWidth : 440,
                                              Math.ceil(2 * pad + icon.implicitWidth + 10 + label.implicitWidth + trailingRoom)))

    Accessible.role: Accessible.StaticText
    Accessible.name: model ? (model.text !== "" ? model.text + (subtitleText !== "" ? ", " + subtitleText : "")
                                                : qsTr("%1%").arg(Math.round(model.raw * 100))) : ""

    function nudge() {
        bar.nudge();
    }

    SlotItem {
        id: icon
        x: root.pad
        anchors.verticalCenter: parent.verticalCenter
        slot: root.model ? root.model.leading : null
        st: root.st
        size: root.iconSize
        textColor: root.fg
        accentColor: root.fg
        motionOptions: root.motionOptions
    }

    Bar {
        id: bar
        objectName: "hudBar"
        visible: root.hasBar
        anchors.verticalCenter: parent.verticalCenter
        x: icon.x + icon.implicitWidth + 10
        width: Math.max(10, valueText.x - x - 10)
        value: root.model && root.model.value >= 0 ? root.model.value : 0
        thickness: root.st ? root.st.hud.barHeight : 4
        color: root.model && root.model.over ? (root.st ? root.st.color.warning : "yellow") : root.fg
        motionOptions: root.motionOptions
    }
    Text {
        id: valueText
        objectName: "hudValue"
        visible: root.hasBar
        anchors.verticalCenter: parent.verticalCenter
        // The value slot is reserved at the width of "100 %": a title that fits there is shown
        // (e.g. "80 %"), a longer one (an OSD sentence like "Volume 80 %") falls back to the
        // number, so the text never runs into the bar; elide is the last guard.
        x: root.width - root.pad - width
        width: Math.ceil(valueMetrics.advanceWidth)
        horizontalAlignment: Text.AlignRight
        elide: Text.ElideLeft
        maximumLineCount: 1
        text: root.valueLabel
        color: root.fg
        font.pixelSize: root.st ? root.st.font.titleSize : 13
        font.weight: 600
        font.family: root.st ? root.st.font.family : ""
        font.features: { "tnum": 1 }
        TextMetrics {
            id: valueMetrics
            font: valueText.font
            text: qsTr("%1%").arg(100)
        }
        TextMetrics {
            id: titleMetrics
            font: valueText.font
            text: root.model ? root.model.text : ""
        }
    }
    Text {
        id: label
        objectName: "hudLabel"
        visible: !root.hasBar
        anchors.verticalCenter: parent.verticalCenter
        x: icon.x + icon.implicitWidth + 10
        width: Math.min(implicitWidth, root.textRoom)
        text: root.model ? root.model.text : ""
        color: root.fg
        font.pixelSize: root.st ? root.st.font.titleSize : 13
        font.weight: 600
        font.family: root.st ? root.st.font.family : ""
        elide: Text.ElideRight
        maximumLineCount: 1
    }
    Text {
        id: subtitle
        objectName: "hudSubtitle"
        visible: !root.hasBar && root.subtitleText !== "" && width > 24
        anchors.verticalCenter: parent.verticalCenter
        x: label.x + Math.ceil(label.width)
        width: Math.max(0, Math.min(implicitWidth, root.textRoom - Math.ceil(label.width)))
        text: root.subtitleText !== "" ? " · " + root.subtitleText : ""
        color: root.st ? root.st.color.foregroundDim : "#99ffffff"
        font.pixelSize: root.st ? root.st.font.subtitleSize : 12
        font.family: root.st ? root.st.font.family : ""
        elide: Text.ElideRight
        maximumLineCount: 1
    }
    SlotItem {
        id: trail
        objectName: "hudTrailing"
        visible: root.hasTrailing
        x: root.width - root.pad - Math.ceil(implicitWidth)
        anchors.verticalCenter: parent.verticalCenter
        slot: root.hasTrailing ? root.trailing : null
        st: root.st
        size: root.iconSize
        textColor: root.fg
        accentColor: root.accent
        motionOptions: root.motionOptions
    }
}
