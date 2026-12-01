// SPDX-License-Identifier: GPL-3.0-or-later
//
// Compact presentation of one activity: the leading part (slot, title,
// " · subtitle") on the left, the trailing part on the right and, per compact.center, the
// clock or an empty gap in the middle. Part widths come from the layout (layout.mjs); the
// natural widths are measured here. A HUD shown in place (a critical activity is primary)
// takes the trailing part: its icon and a short bar, or its text. In the pill-only mode
// the trailing part may also hold the activity's buttons and, before it, the count of the other
// activities.
pragma ComponentBehavior: Bound
import QtQuick
import "../components"
import "slots.mjs" as Slots

DissolveItem {
    id: root

    property var st: null
    property var activity: null
    property var fixedNow: null
    property ClockSource clock: null        // shared clock {now} of the view
    property string localeName: ""
    property var motionOptions: null
    property real leadingPart: 0
    property real trailingPart: 0
    property var hud: null                   // a HUD shown in place, or null
    readonly property bool hideTrailing: hudModel !== null
    readonly property var hudModel: hud && typeof hud === "object" ? Slots.hudModel(hud) : null
    property bool sharedHidden: false        // the leading slot is flying to or from the card
    property bool clockHidden: false         // the view draws the clock meanwhile
    property var spectrum: null              // media spectrum {running, levels}
    property int equaliserTimeout: 30000     // ms; 0 = no limit
    property bool onBattery: false
    // pill-only mode: the activity's buttons ([{id, label, icon, style, toggled}]) and how
    // many other activities wait behind it
    property var inlineActions: []
    property int queueCount: 0

    // Click zones of the built-in media pill: the equaliser plays or pauses (the rest of
    // the pill opens the card as usual). Buttons inside the pill send their action ids too.
    signal action(string actionId)
    // the count of the other activities was clicked
    signal countActivated()

    readonly property var parts: activity && st ? Slots.compactParts(activity, st.compact) : null
    readonly property string centerMode: st ? st.compact.center : "none"
    readonly property real pad: st ? st.shape.paddingX : 12
    readonly property real slotSize: st ? st.shape.height - 2 * st.shape.contentInset : 24
    readonly property real innerGap: 8
    readonly property bool mediaEq: parts !== null && parts.trailing.type === "equalizer"
                                    && st !== null && st.media.eqBars > 0
    readonly property color accent: activity && typeof activity.accent === "string" && activity.accent.charAt(0) === "#"
                                    ? activity.accent : (st ? st.color.accent : "white")

    readonly property real titleWidth: title.text !== "" ? Math.ceil(title.implicitWidth) : 0
    readonly property real subtitleWidth: subtitle.text !== "" ? Math.ceil(subtitle.implicitWidth) : 0
    readonly property real leadingWidth: Math.ceil(lead.implicitWidth
                                                   + (titleWidth > 0 ? innerGap + titleWidth : 0)
                                                   + (subtitleWidth > 0 ? subtitleWidth : 0))
    readonly property var inlineList: Slots.toArray(inlineActions) || []
    readonly property bool hasInline: inlineList.length > 0 && hudModel === null
    // the HUD's natural width (the layout may give it less: then its text elides, hudTextRoom)
    readonly property real hudNaturalWidth: hudModel === null ? 0
        : Math.ceil(hudIcon.implicitWidth) + miniHud.spacing + (hudModel.value >= 0 ? 40 : Math.ceil(hudText.implicitWidth))
    readonly property real hudTextRoom: trailingPart - (countWidth > 0 ? countWidth + innerGap : 0)
                                        - Math.ceil(hudIcon.implicitWidth) - miniHud.spacing
    readonly property real hudShownWidth: hudModel === null ? 0
        : Math.ceil(hudIcon.implicitWidth) + miniHud.spacing
          + (hudModel.value >= 0 ? 40 : Math.min(Math.ceil(hudText.implicitWidth), Math.max(0, hudTextRoom)))
    readonly property real baseTrailingWidth: hudModel !== null ? hudNaturalWidth
                                            : hasInline ? Math.ceil(inlineRow.implicitWidth)
                                            : mediaEq ? eq.implicitWidth : Math.ceil(trail.implicitWidth)
    readonly property real countWidth: queueCount > 0 ? countChip.width : 0
    readonly property real trailingWidth: baseTrailingWidth
                                          + (countWidth > 0 ? countWidth + (baseTrailingWidth > 0 ? innerGap : 0) : 0)
    readonly property real centerWidth: centerMode === "clock" ? Math.ceil(clockLabel.implicitWidth) : 0

    // The view keeps this content as wide as the shape while the pill widens or narrows in
    // place; `layoutWidth` is the width at rest, for which the parts are laid out.
    readonly property bool followsShape: true
    property real layoutWidth: width
    /** Lays out the rows now (they do it when polished), so their widths can be measured. */
    function layoutNow() {
        miniHud.forceLayout();
        inlineRow.forceLayout();
    }
    // Where the text of the leading part must end: before the trailing part (anchored to the
    // right edge), or before the centre (which stays on the island's centre). At rest this is the
    // end of the leading part; while the shape is narrower the text is cut there.
    readonly property real partGap: st ? st.shape.partGap : 8
    readonly property real textLimit: centerMode === "clock" || centerMode === "gap"
        ? Math.floor((width - layoutWidth) / 2) + pad + leadingPart
        : width - pad - (trailingWidth > 0 ? trailingWidth + partGap : 0)
    readonly property real textRight: title.x + Math.ceil(title.width) + (subtitle.visible ? Math.ceil(subtitle.width) : 0)

    implicitHeight: st ? st.shape.height : 37

    Accessible.role: Accessible.StaticText
    Accessible.name: parts ? parts.title + (parts.subtitle !== "" ? ", " + parts.subtitle : "") : ""

    /** The leading icon or art for the shared element: {id, slot, x, y, size, radius}. */
    function sharedElement() {
        if (!activity || !parts || !lead.slot || ["image", "icon", "glyph"].indexOf(lead.type) < 0)
            return null;
        return { id: String(activity.id), slot: lead.slot, x: lead.x, y: Math.round((height - lead.size) / 2),
                 size: lead.size, radius: lead.imageRadius };
    }

    /** Where the centre clock is, in this content's coordinates ({x, y}), or null. */
    function clockElement() {
        return centerMode === "clock" ? { x: clockLabel.x, y: clockLabel.y } : null;
    }

    SlotItem {
        id: lead
        objectName: "compactLead"
        x: root.pad
        anchors.verticalCenter: parent.verticalCenter
        opacity: root.sharedHidden ? 0 : 1
        slot: root.parts ? root.parts.leading : null
        st: root.st
        size: root.slotSize
        accentColor: root.accent
        imageRadius: root.st ? root.st.media.artRadius : 6
        fixedNow: root.fixedNow
        motionOptions: root.motionOptions
    }

    // title and subtitle share the rest of the leading part and elide
    readonly property real textRoom: Math.max(0, root.leadingPart - lead.implicitWidth - root.innerGap)
    Item {
        id: textClip
        objectName: "compactText"
        width: Math.max(0, root.textLimit)
        height: parent.height
        // only while the shape is narrower than the text's layout: no clip node at rest
        clip: root.textRight > root.textLimit + 0.5
        Text {
            id: title
            x: Math.round(lead.x + lead.implicitWidth + root.innerGap)
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, root.textRoom)
            text: root.parts ? root.parts.title : ""
            color: root.st ? root.st.color.foreground : "white"
            font.pixelSize: root.st ? root.st.font.titleSize : 13
            font.weight: root.st ? root.st.font.titleWeight : 600
            font.family: root.st ? root.st.font.family : ""
            font.features: root.st && root.st.font.tabularDigits ? { "tnum": 1 } : {}
            maximumLineCount: 1
            elide: Text.ElideRight
        }
        Text {
            id: subtitle
            // on a whole pixel after the title: text between pixels is drawn blurred
            x: title.x + Math.ceil(title.width)
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, Math.min(implicitWidth, root.textRoom - Math.ceil(title.width)))
            visible: width > 24
            text: root.parts && root.parts.subtitle !== "" ? " · " + root.parts.subtitle : ""
            color: root.st ? root.st.color.foregroundDim : "#99ffffff"
            font.pixelSize: root.st ? root.st.font.subtitleSize : 12
            font.family: root.st ? root.st.font.family : ""
            maximumLineCount: 1
            elide: Text.ElideRight
        }
    }

    ClockText {
        id: clockLabel
        visible: root.centerMode === "clock"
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

    // trailing part, aligned to the right edge
    SlotItem {
        id: trail
        visible: !root.mediaEq && !root.hideTrailing && !root.hasInline
        x: root.width - root.pad - implicitWidth
        anchors.verticalCenter: parent.verticalCenter
        slot: root.parts ? root.parts.trailing : null
        st: root.st
        size: root.slotSize
        accentColor: root.accent
        fixedNow: root.fixedNow
        motionOptions: root.motionOptions
        fontSize: root.st ? root.st.font.titleSize : 13
    }
    // a HUD in place of the trailing part
    Row {
        id: miniHud
        objectName: "compactHud"
        visible: root.hudModel !== null
        x: root.width - root.pad - implicitWidth
        anchors.verticalCenter: parent.verticalCenter
        spacing: 6
        SlotItem {
            id: hudIcon
            anchors.verticalCenter: parent.verticalCenter
            slot: root.hudModel ? root.hudModel.leading : null
            st: root.st
            size: Math.round(root.slotSize * 0.8)
            textColor: root.st ? root.st.color.foreground : "white"
            accentColor: textColor
            motionOptions: root.motionOptions
        }
        Bar {
            visible: root.hudModel !== null && root.hudModel.value >= 0
            anchors.verticalCenter: parent.verticalCenter
            width: 40
            value: root.hudModel && root.hudModel.value >= 0 ? root.hudModel.value : 0
            thickness: root.st ? root.st.hud.barHeight : 4
            color: root.hudModel && root.hudModel.over ? (root.st ? root.st.color.warning : "yellow")
                                                       : (root.st ? root.st.color.foreground : "white")
            motionOptions: root.motionOptions
        }
        Text {
            id: hudText
            visible: root.hudModel !== null && root.hudModel.value < 0
            anchors.verticalCenter: parent.verticalCenter
            // within the trailing part: a long text (a layout's name) elides instead of running
            // into the centre or the title
            width: Math.max(0, Math.min(implicitWidth, root.hudTextRoom))
            elide: Text.ElideRight
            text: root.hudModel ? root.hudModel.text : ""
            textFormat: Text.PlainText
            color: root.st ? root.st.color.foreground : "white"
            font.pixelSize: root.st ? root.st.font.subtitleSize : 12
            font.weight: 600
            font.family: root.st ? root.st.font.family : ""
            maximumLineCount: 1
        }
    }
    Equalizer {
        id: eq
        visible: root.mediaEq && !root.hideTrailing
        x: root.width - root.pad - implicitWidth
        anchors.verticalCenter: parent.verticalCenter
        bars: root.st ? root.st.media.eqBars : 4
        barWidth: root.st ? root.st.media.eqBarWidth : 3
        gap: root.st ? root.st.media.eqBarGap : 2
        maxHeight: root.st ? root.st.media.eqMaxHeight : 12
        color: root.accent
        playing: root.activity !== null && root.activity.playing === true
        timeout: root.equaliserTimeout
        spectrum: root.spectrum
        onBattery: root.onBattery
        trackKey: root.activity ? String(root.activity.title) + "|" + String(root.activity.subtitle) : ""
        position: root.activity && typeof root.activity.position === "number" ? root.activity.position : -1
        hovered: contentHover.hovered
        MouseArea {
            anchors.fill: parent
            anchors.margins: -6
            enabled: eq.visible && root.activity !== null && root.activity.builtin === true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.action("playPause")
        }
    }

    // ---- pill-only mode ----------------------------------------------------------
    // the buttons of an activity that asks for an answer: a label in a capsule, or a round
    // symbol when the action has only an icon the island draws
    Row {
        id: inlineRow
        objectName: "inlineActions"
        visible: root.hasInline
        x: root.width - root.pad - Math.ceil(implicitWidth)
        anchors.verticalCenter: parent.verticalCenter
        spacing: 6
        Repeater {
            model: root.hasInline ? root.inlineList : []
            Item {
                id: button
                required property var modelData
                readonly property string glyph: Slots.glyphForIcon(modelData.icon || "")
                readonly property bool round: glyph !== "" && String(modelData.label || "") === ""
                readonly property color fg: root.st ? root.st.color.foreground : "white"
                readonly property color textColor: modelData.style === "destructive" ? (root.st ? root.st.color.negative : "#ff453a")
                                                  : modelData.toggled ? root.accent : fg
                height: Math.max(20, root.slotSize)
                width: round ? height : Math.min(120, Math.ceil(buttonLabel.implicitWidth) + 20)
                Accessible.role: Accessible.Button
                Accessible.name: String(modelData.label || modelData.id)
                Accessible.onPressAction: root.action(String(modelData.id))
                Rectangle {
                    anchors.fill: parent
                    radius: height / 2
                    antialiasing: true
                    color: Qt.rgba(button.fg.r, button.fg.g, button.fg.b,
                                   buttonMouse.pressed ? 0.3 : buttonMouse.containsMouse ? 0.22 : 0.14)
                }
                Glyph {
                    visible: button.round
                    anchors.centerIn: parent
                    name: button.glyph
                    size: Math.round(button.height * 0.6)
                    color: button.textColor
                }
                Text {
                    id: buttonLabel
                    visible: !button.round
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, button.width - 16)
                    text: String(button.modelData.label || button.modelData.id)
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: button.textColor
                    font.pixelSize: root.st ? root.st.font.subtitleSize : 12
                    font.weight: 600
                    font.family: root.st ? root.st.font.family : ""
                }
                MouseArea {
                    id: buttonMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.action(String(button.modelData.id))
                }
            }
        }
    }
    // how many other activities wait: a click shows the next one
    Rectangle {
        id: countChip
        objectName: "queueCount"
        visible: root.queueCount > 0
        readonly property real trailingShown: root.hudModel !== null ? root.hudShownWidth : root.baseTrailingWidth
        x: root.width - root.pad - trailingShown - (trailingShown > 0 ? root.innerGap : 0) - width
        anchors.verticalCenter: parent.verticalCenter
        height: Math.max(16, Math.round(root.slotSize * 0.8))
        width: Math.max(height, Math.ceil(countText.implicitWidth) + 12)
        radius: height / 2
        antialiasing: true
        readonly property color fg: root.st ? root.st.color.foreground : "white"
        color: Qt.rgba(fg.r, fg.g, fg.b, countMouse.pressed ? 0.3 : countMouse.containsMouse ? 0.22 : 0.14)
        Accessible.role: Accessible.Button
        Accessible.name: qsTr("%n more activities", "", root.queueCount)
        Accessible.onPressAction: root.countActivated()
        Text {
            id: countText
            anchors.centerIn: parent
            text: qsTr("+%1").arg(root.queueCount)
            color: root.st ? root.st.color.foreground : "white"
            font.pixelSize: root.st ? root.st.font.subtitleSize - 1 : 11
            font.weight: 600
            font.family: root.st ? root.st.font.family : ""
            font.features: { "tnum": 1 }
        }
        MouseArea {
            id: countMouse
            anchors.fill: parent
            anchors.margins: -3
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.countActivated()
        }
    }

    HoverHandler {
        id: contentHover
    }
}
