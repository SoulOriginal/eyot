// SPDX-License-Identifier: GPL-3.0-or-later
//
// Media equaliser: `bars` rounded bars in the accent colour. It moves
// only while `playing` and visible, at most 20 frames per second (10 on battery), and comes to
// rest `timeout` ms after the last restart (0 = no limit). At rest it shows a still pose.
pragma ComponentBehavior: Bound
import QtQuick

Item {
    id: root

    property int bars: 4
    property real barWidth: 3
    property real gap: 2
    property real maxHeight: 12
    property color color: "white"
    property bool playing: false
    property bool onBattery: false
    property int timeout: 30000
    // Real spectrum of the media source ({running, levels}): while it runs its levels are
    // drawn and no frame timer of our own runs.
    property var spectrum: null
    // Hover and a new track, a change of `playing` or a jump of `position` (ms) restart the
    // timeout; the regular position ticks of a playing track do not.
    property bool hovered: false
    property string trackKey: ""
    property real position: -1
    property real _lastPosition: -1
    property double _lastPositionAt: 0
    readonly property bool external: spectrum !== null && spectrum !== undefined && spectrum.running === true
                                     && spectrum.levels !== undefined && spectrum.levels.length > 0

    readonly property var restPose: [0.45, 0.8, 0.6, 1.0, 0.5, 0.85, 0.35, 0.65,
                                     0.55, 0.9, 0.4, 0.75, 0.5, 0.95, 0.3, 0.7]
    property var levels: restPose
    readonly property bool animating: playing && visible && (frames.running || external)

    implicitWidth: bars > 0 ? bars * barWidth + (bars - 1) * gap : 0
    implicitHeight: maxHeight

    function restart() {
        if (root.playing && root.visible && root.timeout > 0)
            limit.restart();
    }
    onPlayingChanged: restart()
    onTrackKeyChanged: restart()
    onHoveredChanged: if (hovered) restart()
    onPositionChanged: {
        const now = Date.now();
        if (position >= 0 && _lastPosition >= 0) {
            const expected = _lastPosition + (playing ? now - _lastPositionAt : 0);
            if (Math.abs(position - expected) > 2000)
                restart();
        }
        _lastPosition = position;
        _lastPositionAt = now;
    }

    Row {
        anchors.centerIn: parent
        spacing: root.gap
        Repeater {
            model: root.bars
            Rectangle {
                required property int index
                objectName: "eqBar" + index
                width: root.barWidth
                readonly property var source: root.external ? root.spectrum.levels : root.levels
                height: Math.max(root.barWidth, root.maxHeight * Math.max(0, Math.min(1, Number(source[index % source.length]) || 0)))
                anchors.verticalCenter: parent.verticalCenter
                radius: root.barWidth / 2
                color: root.color
            }
        }
    }

    Timer {
        id: frames
        interval: root.onBattery ? 100 : 50
        repeat: true
        running: root.playing && root.visible && root.bars > 0 && !root.external && (root.timeout <= 0 || limit.running)
        onTriggered: {
            const l = [];
            const t = Date.now() / 1000;
            for (let i = 0; i < root.bars; ++i)
                l.push(0.25 + 0.75 * Math.abs(Math.sin(t * (2.1 + i * 0.37) + i * 1.3)) * (0.6 + 0.4 * Math.random()));
            root.levels = l;
        }
        onRunningChanged: if (!running) root.levels = root.restPose
    }
    Timer {
        id: limit
        interval: Math.max(1, root.timeout)
        running: root.playing && root.visible && root.timeout > 0
    }
}
