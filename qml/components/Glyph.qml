// SPDX-License-Identifier: GPL-3.0-or-later
//
// Named glyphs drawn by the host in the slot colour (`glyph`), on a 24 x 24 grid with
// the curve renderer (antialiased without multisampling). Besides the public names the island
// uses a few private ones for HUDs and media buttons (volume, brightness, keyboard, previous,
// next, ...) and for the network source (wifi with its levels, ethernet, lock, airplane, globe). `spin` turns the spinner for at most `spinFor` ms, then it rests.
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes

Item {
    id: root

    property string name: "dot"
    property color color: "white"
    property real size: 16
    property bool spin: false
    property int spinFor: 10000

    implicitWidth: size
    implicitHeight: size

    // fill: filled outline; stroke: lines of width 2.2 with round caps (24 px grid)
    readonly property var glyphs: ({
        check: { stroke: "M5 12.5 L10 17.5 L19 7" },
        cross: { stroke: "M6.5 6.5 L17.5 17.5 M17.5 6.5 L6.5 17.5" },
        dot: { fill: "M7.5 12 A4.5 4.5 0 1 0 16.5 12 A4.5 4.5 0 1 0 7.5 12 Z" },
        dash: { stroke: "M6.5 12 L17.5 12" },
        play: { fill: "M8.2 5.2 Q7 4.6 7 6 L7 18 Q7 19.4 8.2 18.8 L18.6 12.9 Q19.8 12 18.6 11.1 Z" },
        pause: { fill: "M6.5 5.5 Q6.5 4.8 7.2 4.8 L9.8 4.8 Q10.5 4.8 10.5 5.5 L10.5 18.5 Q10.5 19.2 9.8 19.2 L7.2 19.2 Q6.5 19.2 6.5 18.5 Z M13.5 5.5 Q13.5 4.8 14.2 4.8 L16.8 4.8 Q17.5 4.8 17.5 5.5 L17.5 18.5 Q17.5 19.2 16.8 19.2 L14.2 19.2 Q13.5 19.2 13.5 18.5 Z" },
        previous: { fill: "M5.5 5.5 L8 5.5 L8 18.5 L5.5 18.5 Z M19 6.2 Q19 5.2 18.1 5.7 L9.4 11.2 Q8.4 12 9.4 12.8 L18.1 18.3 Q19 18.8 19 17.8 Z" },
        next: { fill: "M18.5 5.5 L16 5.5 L16 18.5 L18.5 18.5 Z M5 6.2 Q5 5.2 5.9 5.7 L14.6 11.2 Q15.6 12 14.6 12.8 L5.9 18.3 Q5 18.8 5 17.8 Z" },
        moon: { fill: "M14.6 3.6 A8.6 8.6 0 1 0 20.4 15.6 A7 7 0 0 1 14.6 3.6 Z" },
        mic: { fill: "M9 6 A3 3 0 0 1 15 6 L15 11.5 A3 3 0 0 1 9 11.5 Z", stroke: "M5.8 11.2 A6.2 6.2 0 0 0 18.2 11.2 M12 17.6 L12 20.5" },
        "mic-muted": { fill: "M9 6 A3 3 0 0 1 15 6 L15 11.5 A3 3 0 0 1 9 11.5 Z", stroke: "M5.8 11.2 A6.2 6.2 0 0 0 18.2 11.2 M12 17.6 L12 20.5 M4.5 4.5 L19.5 19.5" },
        camera: { fill: "M4.5 7 L13.5 7 Q16 7 16 9.5 L16 14.5 Q16 17 13.5 17 L4.5 17 Q2 17 2 14.5 L2 9.5 Q2 7 4.5 7 Z M17 10.4 L21.2 7.9 Q22 7.5 22 8.4 L22 15.6 Q22 16.5 21.2 16.1 L17 13.6 Z" },
        screen: { stroke: "M5 4.8 L19 4.8 Q20.5 4.8 20.5 6.3 L20.5 14.7 Q20.5 16.2 19 16.2 L5 16.2 Q3.5 16.2 3.5 14.7 L3.5 6.3 Q3.5 4.8 5 4.8 Z M9 19.8 L15 19.8 M12 16.2 L12 19.8" },
        bell: { fill: "M12 3 A6 6 0 0 1 18 9 L18 13 L19.8 15.8 Q20.3 16.8 19.2 16.8 L4.8 16.8 Q3.7 16.8 4.2 15.8 L6 13 L6 9 A6 6 0 0 1 12 3 Z M9.6 18.3 L14.4 18.3 A2.4 2.4 0 0 1 9.6 18.3 Z" },
        bolt: { fill: "M13.3 2.5 L5.2 13.2 Q4.7 13.9 5.6 13.9 L10.6 13.9 L9.5 21 Q9.4 21.8 10 21.1 L18.8 10.6 Q19.3 9.9 18.4 9.9 L13.4 9.9 L14.2 3 Q14.3 2.1 13.3 2.5 Z" },
        warning: { stroke: "M10.6 4.6 Q12 2.4 13.4 4.6 L20.6 17.6 Q21.8 19.8 19.3 19.8 L4.7 19.8 Q2.2 19.8 3.4 17.6 Z M12 9.5 L12 13.6 M12 16.6 L12 16.7" },
        timer: { stroke: "M4.7 13.2 A7.3 7.3 0 1 0 19.3 13.2 A7.3 7.3 0 1 0 4.7 13.2 M12 9.2 L12 13.2 L14.6 15 M9.6 2.9 L14.4 2.9" },
        battery: { stroke: "M4.5 7.5 L16.5 7.5 Q18 7.5 18 9 L18 15 Q18 16.5 16.5 16.5 L4.5 16.5 Q3 16.5 3 15 L3 9 Q3 7.5 4.5 7.5 Z M21 10.3 L21 13.7" },
        spinner: { stroke: "M12 4 A8 8 0 1 1 4 12" },
        volume: { fill: "M3.5 9.8 Q3.5 9 4.3 9 L7.3 9 L11.3 5.6 Q12.2 4.9 12.2 6 L12.2 18 Q12.2 19.1 11.3 18.4 L7.3 15 L4.3 15 Q3.5 15 3.5 14.2 Z", stroke: "M15.4 9.2 A4 4 0 0 1 15.4 14.8 M17.9 6.6 A7.6 7.6 0 0 1 17.9 17.4" },
        "volume-muted": { fill: "M3.5 9.8 Q3.5 9 4.3 9 L7.3 9 L11.3 5.6 Q12.2 4.9 12.2 6 L12.2 18 Q12.2 19.1 11.3 18.4 L7.3 15 L4.3 15 Q3.5 15 3.5 14.2 Z", stroke: "M15.6 9.6 L20.4 14.4 M20.4 9.6 L15.6 14.4" },
        brightness: { fill: "M8.2 12 A3.8 3.8 0 1 0 15.8 12 A3.8 3.8 0 1 0 8.2 12 Z", stroke: "M12 2.8 L12 4.6 M12 19.4 L12 21.2 M2.8 12 L4.6 12 M19.4 12 L21.2 12 M5.5 5.5 L6.8 6.8 M17.2 17.2 L18.5 18.5 M5.5 18.5 L6.8 17.2 M17.2 6.8 L18.5 5.5" },
        keyboard: { stroke: "M4.5 6.5 L19.5 6.5 Q21 6.5 21 8 L21 16 Q21 17.5 19.5 17.5 L4.5 17.5 Q3 17.5 3 16 L3 8 Q3 6.5 4.5 6.5 Z M7 10 L7.1 10 M10.3 10 L10.4 10 M13.6 10 L13.7 10 M16.9 10 L17 10 M8 14 L16 14" },
        power: { stroke: "M12 3.5 L12 11 M7.2 6.3 A7.4 7.4 0 1 0 16.8 6.3" },
        wifi: { fill: "M10.4 18.6 A1.6 1.6 0 1 0 13.6 18.6 A1.6 1.6 0 1 0 10.4 18.6 Z", stroke: "M8.5 15.1 A5 5 0 0 1 15.5 15.1 M5.6 12.2 A9 9 0 0 1 18.4 12.2 M2.8 9.4 A13 13 0 0 1 21.2 9.4" },
        "wifi-2": { fill: "M10.4 18.6 A1.6 1.6 0 1 0 13.6 18.6 A1.6 1.6 0 1 0 10.4 18.6 Z", stroke: "M8.5 15.1 A5 5 0 0 1 15.5 15.1 M5.6 12.2 A9 9 0 0 1 18.4 12.2" },
        "wifi-1": { fill: "M10.4 18.6 A1.6 1.6 0 1 0 13.6 18.6 A1.6 1.6 0 1 0 10.4 18.6 Z", stroke: "M8.5 15.1 A5 5 0 0 1 15.5 15.1" },
        "wifi-0": { fill: "M10.4 18.6 A1.6 1.6 0 1 0 13.6 18.6 A1.6 1.6 0 1 0 10.4 18.6 Z" },
        "wifi-off": { fill: "M10.4 18.6 A1.6 1.6 0 1 0 13.6 18.6 A1.6 1.6 0 1 0 10.4 18.6 Z", stroke: "M8.5 15.1 A5 5 0 0 1 15.5 15.1 M5.6 12.2 A9 9 0 0 1 18.4 12.2 M2.8 9.4 A13 13 0 0 1 21.2 9.4 M4 3.5 L20 20.5" },
        ethernet: { stroke: "M10.3 3.5 L13.7 3.5 Q15 3.5 15 4.8 L15 7.2 Q15 8.5 13.7 8.5 L10.3 8.5 Q9 8.5 9 7.2 L9 4.8 Q9 3.5 10.3 3.5 Z M4.3 15.5 L7.7 15.5 Q9 15.5 9 16.8 L9 19.2 Q9 20.5 7.7 20.5 L4.3 20.5 Q3 20.5 3 19.2 L3 16.8 Q3 15.5 4.3 15.5 Z M16.3 15.5 L19.7 15.5 Q21 15.5 21 16.8 L21 19.2 Q21 20.5 19.7 20.5 L16.3 20.5 Q15 20.5 15 19.2 L15 16.8 Q15 15.5 16.3 15.5 Z M12 8.5 L12 12 M6 15.5 L6 12 L18 12 L18 15.5" },
        "ethernet-off": { stroke: "M10.3 3.5 L13.7 3.5 Q15 3.5 15 4.8 L15 7.2 Q15 8.5 13.7 8.5 L10.3 8.5 Q9 8.5 9 7.2 L9 4.8 Q9 3.5 10.3 3.5 Z M4.3 15.5 L7.7 15.5 Q9 15.5 9 16.8 L9 19.2 Q9 20.5 7.7 20.5 L4.3 20.5 Q3 20.5 3 19.2 L3 16.8 Q3 15.5 4.3 15.5 Z M16.3 15.5 L19.7 15.5 Q21 15.5 21 16.8 L21 19.2 Q21 20.5 19.7 20.5 L16.3 20.5 Q15 20.5 15 19.2 L15 16.8 Q15 15.5 16.3 15.5 Z M12 8.5 L12 12 M6 15.5 L6 12 L18 12 L18 15.5 M3.5 3.5 L20.5 20.5" },
        lock: { fill: "M6.7 10.8 L17.3 10.8 Q18.6 10.8 18.6 12.1 L18.6 18.9 Q18.6 20.2 17.3 20.2 L6.7 20.2 Q5.4 20.2 5.4 18.9 L5.4 12.1 Q5.4 10.8 6.7 10.8 Z", stroke: "M8.6 10.8 L8.6 7.6 A3.4 3.4 0 0 1 15.4 7.6 L15.4 10.8" },
        airplane: { fill: "M12 2.4 Q13.3 2.4 13.3 4.4 L13.3 9.4 L20.6 13.6 Q21 13.9 21 14.3 L21 15.4 Q21 15.9 20.5 15.7 L13.3 13.5 L13.3 18 L15.5 19.6 Q15.8 19.8 15.8 20.2 L15.8 21 Q15.8 21.5 15.3 21.3 L12 20.4 L8.7 21.3 Q8.2 21.5 8.2 21 L8.2 20.2 Q8.2 19.8 8.5 19.6 L10.7 18 L10.7 13.5 L3.5 15.7 Q3 15.9 3 15.4 L3 14.3 Q3 13.9 3.4 13.6 L10.7 9.4 L10.7 4.4 Q10.7 2.4 12 2.4 Z" },
        globe: { stroke: "M3.5 12 A8.5 8.5 0 1 0 20.5 12 A8.5 8.5 0 1 0 3.5 12 M3.8 9.2 L20.2 9.2 M3.8 14.8 L20.2 14.8 M12 3.5 Q7.6 12 12 20.5 M12 3.5 Q16.4 12 12 20.5" },
        "globe-off": { stroke: "M3.5 12 A8.5 8.5 0 1 0 20.5 12 A8.5 8.5 0 1 0 3.5 12 M3.8 9.2 L20.2 9.2 M3.8 14.8 L20.2 14.8 M12 3.5 Q7.6 12 12 20.5 M12 3.5 Q16.4 12 12 20.5 M2.5 2.5 L21.5 21.5" }
    })
    readonly property var glyph: glyphs[name] || glyphs.dot

    Shape {
        id: shape
        anchors.centerIn: parent
        width: 24
        height: 24
        scale: root.size / 24
        preferredRendererType: Shape.CurveRenderer
        rotation: 0

        ShapePath {
            fillColor: root.glyph.fill ? root.color : "transparent"
            strokeColor: "transparent"
            strokeWidth: 0
            PathSvg { path: root.glyph.fill || "M0 0" }
        }
        ShapePath {
            fillColor: "transparent"
            strokeColor: root.glyph.stroke ? root.color : "transparent"
            strokeWidth: 2.2
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            PathSvg { path: root.glyph.stroke || "M0 0" }
        }

        RotationAnimator on rotation {
            from: 0
            to: 360
            duration: 900
            loops: Animation.Infinite
            running: root.spin && root.name === "spinner" && root.visible && spinLimit.running
        }
    }

    // bounded loop: the spinner rests after spinFor ms (restarted by restartSpin())
    Timer {
        id: spinLimit
        interval: root.spinFor
        running: root.spin && root.name === "spinner" && root.visible
    }

    function restartSpin() {
        spinLimit.restart();
    }
}
