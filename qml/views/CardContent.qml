// SPDX-License-Identifier: GPL-3.0-or-later
//
// The expanded card: `standard` (leading art or icon, title and
// subtitle, trailing data, body, progress, actions), `media` (art, title, artist, progress with
// times, round transport buttons), `list` (up to six lines), the idle card (long date and
// quick timers) and the candidates card (every candidate, a click chooses it). Inner corners
// are concentric with the card; the actions row stays at the bottom and the body elides
// above it when the card height is clamped. A HUD or a critical alert arriving while
// the card is open takes the header's place for as long as it lasts, without a shape change.
pragma ComponentBehavior: Bound
import QtQuick
import "../components"
import "../logic/motion/motion.mjs" as Motion
import "slots.mjs" as Slots
import "layout.mjs" as Layout

DissolveItem {
    id: root

    property var st: null
    property var activity: null
    property bool idleCard: false
    property int overflow: 0
    property var fixedNow: null
    property ClockSource clock: null        // shared clock {now} of the view
    property string localeName: ""
    property var motionOptions: null
    property bool hidePrivate: false
    property real cardRadius: st ? st.expanded.radius : 28
    property var spectrum: null              // media spectrum {running, levels}
    property int equaliserTimeout: 30000     // ms; 0 = no limit
    property bool onBattery: false
    property bool sharedHidden: false        // the leading slot is flying to or from the pill
    property var privacyDots: []             // host chrome: [{color, name}], at the end of the title line
    // "Dismiss all" after the card's own actions (other activities exist), or under the list
    property bool dismissAllButton: false

    // candidates card: [{id, kind, title, subtitle, leading, primary}]; null otherwise
    property var listItems: null
    // in the header while they last: a HUD and a critical alert's banner, or null
    property var hud: null
    property var banner: null

    signal action(string actionId)
    signal overflowActivated()
    signal selected(string id)
    signal bannerActivated(string id)
    signal dismissAllRequested()

    readonly property var model: activity ? Slots.cardModel(activity, { hidePrivate: hidePrivate }) : null
    readonly property var candidates: Slots.toArray(listItems)
    readonly property string layoutName: candidates ? "candidates" : idleCard ? "idle" : model ? model.layout : "standard"
    // Click zones of the built-in media card: the cover raises the player, the progress
    // bar seeks (the source handles both action ids).
    readonly property bool mediaZones: layoutName === "media" && activity !== null && activity.builtin === true
    readonly property real padX: st ? st.expanded.paddingX : 16
    readonly property real padY: st ? st.expanded.paddingY : 16
    readonly property real innerRadius: Math.max(0, cardRadius - padX)
    readonly property color fg: st ? st.color.foreground : "white"
    readonly property color dim: st ? st.color.foregroundDim : "#99ffffff"
    readonly property string priority: activity && typeof activity.priority === "string" ? activity.priority : "normal"
    readonly property bool ownAccent: activity !== null && typeof activity.accent === "string" && activity.accent.charAt(0) === "#"
    // a critical or high activity without an accent of its own: a restrained tint of its symbol
    // and its data (negative, warning); the fill and the text keep their colours
    readonly property bool urgent: !ownAccent && !idleCard && (priority === "critical" || priority === "high")
    readonly property color accent: ownAccent ? activity.accent
        : urgent && priority === "critical" ? (st ? st.color.negative : "#ff453a")
        : urgent ? (st ? st.color.warning : "#ffd60a")
        : (st ? st.color.accent : "white")
    readonly property string family: st ? st.font.family : ""
    readonly property real spacing: 8

    // idle card: quick timers in minutes; the presenter starts them on "eyot.timer.start:<min>"
    property var idleTimers: [5, 15, 25]
    // Shown on the candidates card and on activity cards other than media
    readonly property bool bulkButton: dismissAllButton && !idleCard && layoutName !== "media"
    readonly property string bulkId: "eyot.dismissAll"
    // a single action of a standard card without trailing data is its trailing element, unless
    // "Dismiss all" joins it in the bottom row
    readonly property bool actionTrailing: !idleCard && !bulkButton && model !== null && layoutName === "standard"
                                           && model.trailing === null && model.actions.length === 1
    readonly property var actionsList: idleCard
        ? (Slots.toArray(idleTimers) || []).slice(0, 3).map(m => ({
              id: "eyot.timer.start:" + m, label: qsTr("%1 min").arg(m), icon: "", style: "default", toggled: false }))
        : (model && !actionTrailing && !candidates ? model.actions : []).concat(bulkButton
              ? [{ id: bulkId, label: qsTr("Dismiss all"), icon: "", style: "default", toggled: false }] : [])

    /** The label of a card button: the host's own buttons (built-in timer) are translated here. */
    function buttonLabel(a) {
        if (!a)
            return "";
        if (activity && activity.builtin === true) {
            switch (a.id) {
            case "eyot.timer.add": return qsTr("+1 min");
            case "eyot.timer.toggle": return a.toggled ? qsTr("Resume") : qsTr("Pause");
            case "eyot.timer.cancel": return qsTr("Cancel");
            }
        }
        return a.label;
    }
    readonly property bool iconButtons: layoutName === "media"
    readonly property real actionsHeight: actionsList.length > 0 ? (iconButtons ? 40 : 34) : 0

    readonly property bool hasBody: root.model !== null && root.model.body !== "" && root.layoutName === "standard"
    // up to three lines of the body at the card's width, whatever room the card leaves it (the
    // shown body elides to its room; measuring that would feed the room back into the height)
    readonly property real bodyNaturalHeight: hasBody ? Math.min(bodyMeasure.implicitHeight, body.lineHeightPx * 3) : 0
    readonly property real middleHeight: (bodyNaturalHeight > 0 ? bodyNaturalHeight + spacing : 0)
                                         + (progressRow.visible ? progressRow.implicitHeight + spacing : 0)
    // ---- concentric safe area ------------------------------------------------------------
    readonly property real outerR: Math.max(0, Math.min(cardRadius, width / 2, height / 2))
    readonly property real cornerMargin: Math.min(padX, padY)
    readonly property real buttonRadius: Math.min(actionsHeight / 2, innerRadius)
    // a header with rows below sits at the top: its corner element moves in along the diagonal;
    // likewise the bottom row of buttons
    readonly property real topInset: candidates || idleCard || (middleHeight <= 0 && actionsHeight <= 0) ? 0
                                     : Math.round(Layout.cornerDiagonal(innerRadius, header.leadRadius))
    readonly property real bottomInset: actionsHeight > 0 && !iconButtons
                                        ? Math.round(Layout.cornerDiagonal(innerRadius, buttonRadius)) : 0
    // a card held at its minimum height centres its content
    readonly property real blockOffset: candidates ? 0 : Math.max(0, Math.floor((height - 2 * padY - contentHeight) / 2))
    readonly property real blockTop: padY + blockOffset + topInset
    readonly property real blockBottom: height - padY - blockOffset - bottomInset
    // candidates card: one row per candidate, the list scrolls when the card is clamped
    readonly property real rowHeight: 30
    readonly property real rowSpacing: 2
    readonly property real candidatesHeight: candidates ? candidates.length * (rowHeight + rowSpacing) - rowSpacing : 0
    // natural content height without the card padding (the view clamps the card)
    readonly property real contentHeight: candidates ? Math.ceil(candidatesHeight
                                                                 + (actionsHeight > 0 ? spacing + 2 + actionsHeight + bottomInset : 0))
                                          : Math.ceil(topInset + header.implicitHeight + middleHeight
                                                      + (actionsHeight > 0 ? spacing + 2 + actionsHeight : 0) + bottomInset)

    // ---- what takes the header's place for a while: a HUD, else a critical banner -----
    readonly property var hudActivity: hud && typeof hud === "object" ? hud : null
    readonly property var bannerActivity: !hudActivity && banner && typeof banner === "object" ? banner : null
    readonly property bool headerTaken: hudActivity !== null || bannerActivity !== null
    // the last ones shown, so that they can fade out with their content
    property var _lastHud: null
    property var _lastBanner: null
    onHudActivityChanged: if (hudActivity) _lastHud = hudActivity
    onBannerActivityChanged: if (bannerActivity) _lastBanner = bannerActivity
    // the header area in card coordinates (the candidates card has no header: its first row)
    readonly property rect headerRect: candidates ? Qt.rect(padX, padY, width - 2 * padX, Math.max(rowHeight, st ? st.shape.height : 34))
                                                  : Qt.rect(header.x, header.y, header.width, Math.max(header.height, st ? st.shape.height : 34))
    // cross-fade of the header and what replaces it: the outgoing time of the dissolve;
    // instant without animations
    readonly property int swapMs: motionOptions ? Motion.dissolve(st ? st.motion : {}, motionOptions).outMs : 0

    // ---- corner insets without feedback --------------------------------------------------
    // Whether the subtitle wraps depends on the width that the corner insets leave the titles,
    // and a wrapped subtitle makes the header taller, which moves the corner elements and so
    // their insets: computed from the real header, the two chase each other for ever (a second
    // line moves the trailing ring away from the corner, its inset shrinks, the titles get wider,
    // the subtitle fits one line, the header shrinks, the inset grows back ...). The insets
    // therefore come from the layout with a one-line subtitle. A wrapped subtitle only moves the
    // corner elements further from the corners, so they stay inside the safe area.
    readonly property real refHeaderHeight: idleCard ? idleHeader.implicitHeight
        : Math.max(leading.visible ? leading.implicitHeight : 0, titles.oneLineHeight,
                   trailing.visible ? trailing.implicitHeight : 0,
                   trailButton.visible ? trailButton.implicitHeight : 0)
    readonly property real refContentHeight: Math.ceil(topInset + refHeaderHeight + middleHeight
                                                       + (actionsHeight > 0 ? spacing + 2 + actionsHeight : 0) + bottomInset)
    readonly property real refCardHeight: st ? Layout.cardHeight(st, refContentHeight) : refContentHeight + 2 * padY
    readonly property real refOuterR: Math.max(0, Math.min(cardRadius, width / 2, refCardHeight / 2))
    readonly property real refHeaderTop: padY + topInset
                                         + Math.max(0, Math.floor((refCardHeight - 2 * padY - refContentHeight) / 2))

    implicitWidth: st ? st.expanded.width : 408
    implicitHeight: contentHeight + 2 * padY

    /** The leading icon or art for the shared element: {id, slot, x, y, size, radius}. */
    function sharedElement() {
        if (idleCard || !activity || !leading.visible || ["image", "icon", "glyph"].indexOf(leading.type) < 0)
            return null;
        return { id: String(activity.id), slot: leading.slot, x: header.x + leading.x,
                 y: header.y + leading.y, size: leading.size, radius: leading.imageRadius };
    }

    // ---- header ----------------------------------------------------------------------
    Item {
        id: header
        objectName: "cardHeader"
        visible: root.layoutName !== "candidates" && opacity > 0
        opacity: root.headerTaken ? 0 : 1
        Behavior on opacity {
            enabled: root.swapMs > 0
            NumberAnimation { duration: root.swapMs }
        }
        x: root.padX
        y: root.blockTop
        width: root.width - 2 * root.padX
        implicitHeight: root.idleCard ? idleHeader.implicitHeight
                       : Math.max(leading.visible ? leading.implicitHeight : 0, titles.implicitHeight,
                                  trailing.visible ? trailing.implicitHeight : 0,
                                  trailButton.visible ? trailButton.implicitHeight : 0)
        height: implicitHeight

        readonly property real leadSize: root.layoutName === "media" ? (root.st ? root.st.media.expandedArtSize : 56) : 44
        // symbols sit on a round tile (tinted by the accent); art keeps its own rounded square
        readonly property bool tiled: leading.visible && leading.type !== "image"
        readonly property real leadRadius: !leading.visible ? 0 : tiled ? leadSize / 2 : leading.imageRadius
        // insets from the header's sides that keep the corner elements concentric
        // from the one-line layout (refHeaderHeight above), never from the header's own height
        function sideInset(r, h) {
            const top = root.refHeaderTop + (root.refHeaderHeight - h) / 2;
            return Layout.cornerInset(root.refOuterR, root.refCardHeight, root.cornerMargin, r, top, top + h) - root.padX;
        }
        readonly property real leadX: leading.visible ? Math.round(sideInset(leadRadius, leadSize)) : 0
        readonly property Item trailItem: trailButton.visible ? trailButton : trailing.visible ? trailing : eq.visible ? eq : null
        readonly property real trailR: trailButton.visible ? trailButton.height / 2
                                       : trailing.visible && !trailing.isText ? trailing.implicitWidth / 2 : 0
        readonly property real trailInset: trailItem ? Math.round(sideInset(trailR, trailItem.implicitHeight)) : 0
        readonly property real trailLeft: trailItem ? width - trailInset - trailItem.width : width

        Rectangle {
            id: tile
            visible: header.tiled
            x: header.leadX
            anchors.verticalCenter: parent.verticalCenter
            width: header.leadSize
            height: header.leadSize
            radius: width / 2
            color: root.urgent || root.ownAccent ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.18)
                                                 : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.1)
        }
        SlotItem {
            id: leading
            visible: !root.idleCard && root.model !== null && root.model.leading !== null
            opacity: root.sharedHidden ? 0 : 1
            anchors.verticalCenter: parent.verticalCenter
            x: header.tiled ? header.leadX + Math.round((header.leadSize - size) / 2) : header.leadX
            slot: root.model ? root.model.leading : null
            st: root.st
            size: header.tiled ? Math.round(header.leadSize * 0.62) : header.leadSize
            textColor: root.urgent ? root.accent : root.fg
            accentColor: root.accent
            imageRadius: Math.min(root.innerRadius, header.leadSize * 0.25)
            fixedNow: root.fixedNow
            motionOptions: root.motionOptions
            MouseArea {
                anchors.fill: parent
                enabled: root.mediaZones
                cursorShape: Qt.PointingHandCursor
                onClicked: root.action("raise")
            }
        }
        Column {
            id: titles
            visible: !root.idleCard
            anchors.verticalCenter: parent.verticalCenter
            x: leading.visible ? header.leadX + header.leadSize + 12 : 0
            width: (header.trailItem ? header.trailLeft - 12 : header.width) - x
            spacing: 2
            // the height with the subtitle on one line (refHeaderHeight)
            readonly property real oneLineHeight: {
                let h = 0, n = 0;
                if (titleLine.visible) {
                    h += titleLine.height;
                    ++n;
                }
                if (subtitleText.visible) {
                    h += subtitleOneLine.implicitHeight;
                    ++n;
                }
                for (let i = 0; i < listRows.count; ++i) {
                    const row = listRows.itemAt(i);
                    if (row && row.visible) {
                        h += row.implicitHeight;
                        ++n;
                    }
                }
                return h + Math.max(0, n - 1) * spacing;
            }
            // the title line: title, the "+N" counter of other activities, privacy dots
            Item {
                id: titleLine
                width: parent.width
                height: Math.max(titleText.implicitHeight, chip.visible ? chip.height : 0)
                visible: titleText.text !== "" || chip.visible || dots.visible
                Text {
                    id: titleText
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(0, Math.min(implicitWidth, titleLine.width - (chip.visible ? chip.width + 8 : 0)
                                                               - (dots.visible ? dots.width + 10 : 0)))
                    text: root.model ? root.model.title : ""
                    color: root.fg
                    font.pixelSize: root.st ? root.st.font.titleSize + 2 : 15
                    font.weight: root.st ? root.st.font.titleWeight : 600
                    font.family: root.family
                    maximumLineCount: 1
                    elide: Text.ElideRight
                }
                Rectangle {
                    id: chip
                    visible: root.overflow > 0 && !root.idleCard
                    x: titleText.text !== "" ? Math.ceil(titleText.width) + 8 : 0
                    anchors.verticalCenter: parent.verticalCenter
                    height: Math.round(chipText.implicitHeight + 4)
                    width: Math.max(height, Math.round(chipText.implicitWidth + 12))
                    radius: height / 2
                    color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, chipMouse.pressed ? 0.26 : chipMouse.containsMouse ? 0.2 : 0.12)
                    Accessible.role: Accessible.Button
                    Accessible.name: qsTr("+%n more", "", root.overflow)
                    Accessible.onPressAction: root.overflowActivated()
                    Text {
                        id: chipText
                        anchors.centerIn: parent
                        text: qsTr("+%n more", "", root.overflow)
                        color: chipMouse.containsMouse ? root.fg : root.dim
                        font.pixelSize: root.st ? root.st.font.subtitleSize - 1 : 11
                        font.weight: 600
                        font.family: root.family
                        font.features: { "tnum": 1 }
                    }
                    MouseArea {
                        id: chipMouse
                        anchors.fill: parent
                        anchors.margins: -4
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.overflowActivated()
                    }
                }
                Row {
                    id: dots
                    readonly property var list: Slots.toArray(root.privacyDots) || []
                    visible: list.length > 0
                    x: titleLine.width - width
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4
                    Repeater {
                        model: dots.list
                        Rectangle {
                            required property var modelData
                            width: 6
                            height: 6
                            radius: 3
                            color: modelData.color
                            Accessible.role: Accessible.Indicator
                            Accessible.name: modelData.name
                        }
                    }
                }
            }
            Text {
                id: subtitleText
                objectName: "cardSubtitle"
                width: parent.width
                text: root.model ? root.model.subtitle : ""
                visible: text !== ""
                color: root.dim
                font.pixelSize: root.st ? root.st.font.subtitleSize + 1 : 13
                font.family: root.family
                maximumLineCount: 2
                wrapMode: Text.Wrap
                elide: Text.ElideRight
                // one line of it, measured only
                Text {
                    id: subtitleOneLine
                    visible: false
                    text: subtitleText.text
                    font: subtitleText.font
                    maximumLineCount: 1
                }
            }
            Repeater {
                id: listRows
                model: root.layoutName === "list" && root.model ? root.model.center : []
                Text {
                    required property var modelData
                    required property int index
                    width: titles.width
                    text: modelData.type === "text" ? String(modelData.value) : ""
                    color: index === 0 && (!root.model || root.model.title === "") ? root.fg : root.dim
                    font.pixelSize: root.st ? root.st.font.bodySize : 13
                    font.family: root.family
                    font.features: { "tnum": 1 }
                    maximumLineCount: 1
                    elide: Text.ElideRight
                }
            }
        }
        SlotItem {
            id: trailing
            visible: !root.idleCard && root.model !== null && root.model.trailing !== null
            anchors.verticalCenter: parent.verticalCenter
            x: header.width - header.trailInset - width
            width: Math.ceil(implicitWidth)
            slot: root.model ? root.model.trailing : null
            st: root.st
            size: 44
            fontSize: 22
            fontWeight: 600
            accentColor: root.accent
            // the card's ring: a visible track, a stroke a little heavier than the pill's, the value inside
            ringWidth: root.st ? Math.max(root.st.ring.width + 1, 4) : 4
            ringTrackAlpha: 0.28
            ringLabel: true
            fixedNow: root.fixedNow
            motionOptions: root.motionOptions
        }
        ActionButton {
            id: trailButton
            readonly property var act: root.actionTrailing ? root.model.actions[0] : null
            visible: act !== null
            anchors.verticalCenter: parent.verticalCenter
            x: header.width - header.trailInset - width
            width: Math.min(Math.ceil(implicitWidth), Math.round(header.width * 0.4))
            height: implicitHeight
            st: root.st
            label: root.buttonLabel(act)
            icon: act ? act.icon : ""
            buttonStyle: act ? act.style : "default"
            toggled: act ? act.toggled : false
            iconOnly: act !== null && act.label === "" && act.icon !== ""
            accentColor: root.accent
            onActivated: if (act) root.action(act.id)
        }
        Equalizer {
            id: eq
            visible: root.layoutName === "media" && !trailing.visible && (root.st ? root.st.media.eqBars > 0 : false)
            anchors.verticalCenter: parent.verticalCenter
            x: header.width - header.trailInset - implicitWidth
            bars: root.st ? root.st.media.eqBars : 4
            barWidth: root.st ? root.st.media.eqBarWidth : 3
            gap: root.st ? root.st.media.eqBarGap : 2
            maxHeight: root.st ? root.st.media.eqMaxHeight + 4 : 16
            color: root.accent
            playing: root.activity !== null && root.activity.playing === true
            timeout: root.equaliserTimeout
            spectrum: root.spectrum
            onBattery: root.onBattery
            trackKey: root.activity ? String(root.activity.title) + "|" + String(root.activity.subtitle) : ""
            position: root.activity && typeof root.activity.position === "number" ? root.activity.position : -1
            hovered: contentHover.hovered
        }

        // idle card: time and the long date
        Column {
            id: idleHeader
            visible: root.idleCard
            width: header.width
            spacing: 2
            ClockText {
                id: idleTime
                format: root.st ? root.st.threePart.timeFormat : "hh:mm"
                now: root.clock ? root.clock.now : 0
                localeName: root.localeName
                color: root.fg
                font.pixelSize: 30
                font.weight: 600
                font.family: root.family
                font.features: { "tnum": 1 }
            }
            ClockText {
                format: "dddd, d MMMM yyyy"
                now: root.clock ? root.clock.now : 0
                localeName: root.localeName
                color: root.dim
                font.pixelSize: root.st ? root.st.font.bodySize : 13
                font.family: root.family
            }
        }
    }

    // ---- middle: body, progress, overflow --------------------------------------------
    readonly property real middleTop: header.y + header.height + spacing
    readonly property real middleBottom: actionsRow.visible ? actionsRow.y - spacing - 2 : blockBottom

    Text {
        id: body
        x: root.padX
        y: root.middleTop
        width: root.width - 2 * root.padX
        // whole lines only: what does not fit is elided, the actions row always stays
        readonly property real room: root.middleBottom - y
                                     - (progressRow.visible ? progressRow.implicitHeight + root.spacing : 0)
        readonly property int lines: Math.max(0, Math.min(3, Math.floor((room + 1) / lineHeightPx)))
        height: Math.min(implicitHeight, lines * lineHeightPx)
        maximumLineCount: Math.max(1, lines)
        visible: root.hasBody && lines > 0
        readonly property real lineHeightPx: Math.ceil(fontMetrics.lineSpacing)
        text: root.model ? root.model.body : ""
        color: root.dim
        font.pixelSize: root.st ? root.st.font.bodySize : 13
        font.family: root.family
        wrapMode: Text.Wrap
        elide: Text.ElideRight
        clip: true
        FontMetrics {
            id: fontMetrics
            font: body.font
        }
        // the body's natural height up to three lines (bodyNaturalHeight), measured only
        Text {
            id: bodyMeasure
            visible: false
            width: body.width
            text: body.text
            font: body.font
            wrapMode: Text.Wrap
            maximumLineCount: 3
        }
    }

    Item {
        id: progressRow
        x: root.padX
        y: body.visible ? body.y + body.height + root.spacing : root.middleTop
        width: root.width - 2 * root.padX
        readonly property bool times: root.layoutName === "media" && root.activity !== null
                                       && typeof root.activity.length === "number" && root.activity.length > 0
        visible: root.model !== null && !root.idleCard && root.model.progress >= 0
                 && !(root.model.trailing && root.model.trailing.type === "ring")
        implicitHeight: times ? 16 : (root.st ? root.st.hud.barHeight : 4)
        height: implicitHeight

        Text {
            id: elapsed
            visible: progressRow.times
            anchors.verticalCenter: parent.verticalCenter
            text: progressRow.times ? Slots.formatSeconds(Math.floor((root.activity.position || 0) / 1000), false) : ""
            color: root.dim
            font.pixelSize: 11
            font.family: root.family
            font.features: { "tnum": 1 }
        }
        Bar {
            anchors.verticalCenter: parent.verticalCenter
            x: progressRow.times ? elapsed.width + 8 : 0
            width: progressRow.width - x - (progressRow.times ? remaining.width + 8 : 0)
            value: root.model ? Math.max(0, root.model.progress) : 0
            thickness: root.st ? root.st.hud.barHeight : 4
            color: root.layoutName === "media" ? root.fg : root.accent
            motionOptions: root.motionOptions
            MouseArea {
                anchors.fill: parent
                anchors.topMargin: -6
                anchors.bottomMargin: -6
                enabled: root.mediaZones && progressRow.times
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => root.action(Slots.seekAction(mouse.x, width))
            }
        }
        Text {
            id: remaining
            visible: progressRow.times
            anchors.verticalCenter: parent.verticalCenter
            x: progressRow.width - width
            text: progressRow.times ? "-" + Slots.formatSeconds(Math.max(0, Math.floor((root.activity.length - (root.activity.position || 0)) / 1000)), false) : ""
            color: root.dim
            font.pixelSize: 11
            font.family: root.family
            font.features: { "tnum": 1 }
        }
    }

    // ---- candidates ----------------------------------------------------------------
    ListView {
        id: candidateList
        visible: root.candidates !== null
        opacity: root.headerTaken ? 0.15 : 1
        Behavior on opacity {
            enabled: root.swapMs > 0
            NumberAnimation { duration: root.swapMs }
        }
        // rows with rounded hover backgrounds keep clear of the card's corners
        readonly property real inset: Math.round(Layout.cornerInset(root.outerR, root.height, root.cornerMargin,
                                                                    Math.min(root.rowHeight / 2, root.innerRadius),
                                                                    root.padY, root.padY + root.rowHeight))
        x: inset
        y: root.padY
        width: root.width - 2 * inset
        // above the "Dismiss all" row
        height: Math.max(0, root.height - 2 * root.padY
                            - (root.actionsHeight > 0 ? root.actionsHeight + root.spacing + 2 + root.bottomInset : 0))
        // the first row keeps clear of the privacy dots
        readonly property real dotsReserve: listDots.visible ? listDots.width + 10 : 0
        clip: true
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        spacing: root.rowSpacing
        model: root.candidates || []
        delegate: MouseArea {
            id: row
            required property var modelData
            width: candidateList.width
            height: root.rowHeight
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            Accessible.role: Accessible.Button
            Accessible.name: String(modelData.title || modelData.id)
            onClicked: root.selected(String(modelData.id))
            Rectangle {
                anchors.fill: parent
                radius: Math.min(height / 2, root.innerRadius)
                color: root.fg
                opacity: row.pressed ? 0.16 : row.containsMouse ? 0.08 : row.modelData.primary === true ? 0.05 : 0
            }
            SlotItem {
                id: rowIcon
                x: 8
                anchors.verticalCenter: parent.verticalCenter
                slot: row.modelData.leading || null
                st: root.st
                size: 18
                accentColor: root.accent
                fixedNow: root.fixedNow
                motionOptions: root.motionOptions
                spin: false
            }
            Text {
                id: rowTitle
                x: 36
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, row.width - x - 12 - candidateList.dotsReserve)
                text: String(row.modelData.title || "")
                textFormat: Text.PlainText
                color: root.fg
                font.pixelSize: root.st ? root.st.font.titleSize : 13
                font.weight: row.modelData.primary === true ? 600 : 400
                font.family: root.family
                maximumLineCount: 1
                elide: Text.ElideRight
            }
            Text {
                x: rowTitle.x + rowTitle.width
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, Math.min(implicitWidth, row.width - x - 12 - candidateList.dotsReserve))
                visible: width > 24
                text: row.modelData.subtitle ? " · " + String(row.modelData.subtitle) : ""
                textFormat: Text.PlainText
                color: root.dim
                font.pixelSize: root.st ? root.st.font.subtitleSize : 12
                font.family: root.family
                maximumLineCount: 1
                elide: Text.ElideRight
            }
        }
    }

    // privacy dots of the candidates card and the idle card: at the end of the first row
    // (their title line), or of the time line
    Row {
        id: listDots
        readonly property var list: Slots.toArray(root.privacyDots) || []
        visible: (root.candidates !== null || root.idleCard) && list.length > 0
        opacity: root.idleCard ? header.opacity : candidateList.opacity
        x: root.idleCard ? header.x + header.width - width : candidateList.x + candidateList.width - width - 12
        y: root.idleCard ? Math.round(header.y + idleHeader.y + (idleTime.height - height) / 2)
                         : Math.round(candidateList.y + (root.rowHeight - height) / 2)
        spacing: 4
        Repeater {
            model: listDots.list
            Rectangle {
                required property var modelData
                width: 6
                height: 6
                radius: 3
                color: modelData.color
                Accessible.role: Accessible.Indicator
                Accessible.name: modelData.name
            }
        }
    }

    // ---- HUD in the header -----------------------------------------------------------
    HudContent {
        id: hudRow
        visible: opacity > 0
        opacity: root.hudActivity ? 1 : 0
        Behavior on opacity {
            enabled: root.swapMs > 0
            NumberAnimation { duration: root.swapMs }
        }
        st: root.st
        activity: root._lastHud
        motionOptions: root.motionOptions
        x: root.headerRect.x - pad
        width: root.headerRect.width + 2 * pad
        y: root.headerRect.y + Math.round((root.headerRect.height - height) / 2)
        height: implicitHeight
    }

    // ---- critical alert banner in the header ----------------------------------------
    MouseArea {
        id: bannerRow
        visible: opacity > 0
        opacity: root.bannerActivity ? 1 : 0
        Behavior on opacity {
            enabled: root.swapMs > 0
            NumberAnimation { duration: root.swapMs }
        }
        readonly property var model: root._lastBanner ? Slots.compactParts(root._lastBanner, {}) : null
        readonly property color tint: root._lastBanner && typeof root._lastBanner.accent === "string"
                                      && root._lastBanner.accent.charAt(0) === "#"
                                      ? root._lastBanner.accent : (root.st ? root.st.color.negative : "#ff453a")
        x: root.headerRect.x
        y: root.headerRect.y
        width: root.headerRect.width
        height: root.headerRect.height
        enabled: root.bannerActivity !== null
        cursorShape: Qt.PointingHandCursor
        Accessible.role: Accessible.Button
        Accessible.name: model ? model.title : ""
        onClicked: if (root._lastBanner) root.bannerActivated(String(root._lastBanner.id))
        Rectangle {
            anchors.fill: parent
            radius: Math.min(height / 2, root.innerRadius)
            color: bannerRow.tint
            opacity: 0.18
        }
        SlotItem {
            id: bannerIcon
            x: 10
            anchors.verticalCenter: parent.verticalCenter
            slot: bannerRow.model ? bannerRow.model.leading : null
            st: root.st
            size: Math.min(24, bannerRow.height - 10)
            accentColor: bannerRow.tint
            fixedNow: root.fixedNow
            motionOptions: root.motionOptions
            spin: false
        }
        Column {
            anchors.verticalCenter: parent.verticalCenter
            x: bannerIcon.x + bannerIcon.implicitWidth + 10
            width: bannerRow.width - x - 10
            Text {
                width: parent.width
                text: bannerRow.model ? bannerRow.model.title : ""
                textFormat: Text.PlainText
                color: root.fg
                font.pixelSize: root.st ? root.st.font.titleSize : 13
                font.weight: 600
                font.family: root.family
                maximumLineCount: 1
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                visible: text !== ""
                text: bannerRow.model ? bannerRow.model.subtitle : ""
                textFormat: Text.PlainText
                color: root.dim
                font.pixelSize: root.st ? root.st.font.subtitleSize : 12
                font.family: root.family
                maximumLineCount: 1
                elide: Text.ElideRight
            }
        }
    }

    // ---- actions -----------------------------------------------------------------------
    Row {
        id: actionsRow
        visible: root.actionsList.length > 0
        y: root.blockBottom - root.actionsHeight
        // concentric with the card's bottom corners
        readonly property real inset: root.iconButtons ? root.padX
            : Math.round(Layout.cornerInset(root.outerR, root.height, root.cornerMargin, root.buttonRadius, y, y + root.actionsHeight))
        // whole-pixel buttons, the row centred: the last pixels of the division go to the sides
        x: Math.round((root.width - implicitWidth) / 2)
        spacing: root.iconButtons ? 22 : 8
        readonly property real buttonWidth: root.iconButtons ? 40
            : Math.floor((root.width - 2 * inset - (root.actionsList.length - 1) * spacing) / Math.max(1, root.actionsList.length))
        Repeater {
            model: root.actionsList
            ActionButton {
                required property var modelData
                st: root.st
                width: actionsRow.buttonWidth
                height: root.actionsHeight
                radius: root.iconButtons ? height / 2 : root.buttonRadius
                label: root.buttonLabel(modelData)
                icon: modelData.icon
                buttonStyle: modelData.style
                toggled: modelData.toggled
                iconOnly: root.iconButtons && modelData.icon !== ""
                accentColor: root.accent
                onActivated: modelData.id === root.bulkId && root.bulkButton ? root.dismissAllRequested()
                                                                              : root.action(modelData.id)
            }
        }
    }

    HoverHandler {
        id: contentHover
    }
}
