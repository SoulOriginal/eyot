// SPDX-License-Identifier: GPL-3.0-or-later
//
// A number moved by a spring: each move plays the fitted Easing.BezierSpline
// curves of its role, so the animation driver runs it natively and nothing runs while it rests.
// A spring that needs more than one Qt curve (at most ten segments each) plays its pieces one
// after another. A linear clock runs beside them in the same animation group, so the value and
// the time it belongs to always come from the same frame. A new target in flight starts from the
// current value with the velocity of the curve at that animation time: neither the value nor
// its speed jumps. The same target again changes nothing; a sub-pixel move is applied directly.
pragma ComponentBehavior: Bound
import QtQuick
import "../logic/motion/motion.mjs" as Motion

QtObject {
    id: root

    /** The animated value (bind geometry to it). */
    property real value: 0
    /** Where the value is going (or rests). */
    property real target: 0
    /** One device pixel in logical units: smaller moves jump. */
    property real pixel: 1
    // stays true through a new target in flight: the animations stop and start again within one
    // call, and a `running` that dropped to false for that moment told the view the transition
    // was over (it ended a shared element's flight midway, set the rest mask, could let a
    // pending surface resize through)
    readonly property bool running: anim.running || _restarting
    property bool _restarting: false

    property real _from: 0
    property var _curve: null
    /** Animation time of the running move in ms (advanced with the value, frame by frame). */
    property real _clock: 0

    signal settled()

    /** Sets the value at once and stops any motion. */
    function jump(v) {
        anim.stop();
        root.target = v;
        root._from = v;
        root._curve = null;
        root._clock = 0;
        root.value = v;
    }

    /** Moves to `to` with the curve of `role` ("grow", "shrink", ...) under motion options. */
    function moveTo(to, role, options) {
        if (!isFinite(to))
            return;
        const r = Motion.retarget({
            running: anim.running,
            from: root._from,
            to: root.target,
            current: root.value,
            curve: root._curve,
            elapsedMs: root._clock
        }, to, root.pixel);
        if (r.action === "none")
            return;
        if (r.action === "jump") {
            root.jump(to);
            return;
        }
        const c = Motion.roleCurve(role, r.v0, options);
        if (c.instant) {
            root.jump(to);
            return;
        }
        root._restarting = anim.running;
        anim.stop();
        root._from = r.from;
        root.target = to;
        root._curve = c;
        root._clock = 0;
        const span = to - r.from;
        const used = c.pieces.length;
        for (let k = 0; k < root._pieces.length; ++k) {
            const a = root._pieces[k];
            if (k < used) {
                const piece = c.pieces[k];
                a.easing.bezierCurve = piece.points;
                a.from = r.from + span * piece.y0;
                a.to = k === used - 1 ? to : r.from + span * piece.y1;
                a.duration = c.pieceMs[k];
            } else {
                // spare pieces hold the target for no time
                a.from = to;
                a.to = to;
                a.duration = 0;
            }
        }
        clock.to = c.duration;
        clock.duration = c.duration;
        anim.start();
        root._restarting = false;
    }

    /** Moves to `to` unless it is already there or going there. */
    function setTarget(to, role, options) {
        if (Math.abs(to - root.target) < 1e-6 && (anim.running || Math.abs(root.value - to) < 1e-6))
            return;
        root.moveTo(to, role, options);
    }

    component Piece: NumberAnimation {
        target: root
        property: "value"
        easing.type: Easing.BezierSpline
    }

    /** The piece animations (Spring.MAX_PIECES), played in order. */
    readonly property var _pieces: [p0, p1, p2, p3, p4, p5, p6, p7]

    property ParallelAnimation _anim: ParallelAnimation {
        id: anim
        onFinished: root.settled()

        SequentialAnimation {
            Piece { id: p0 }
            Piece { id: p1 }
            Piece { id: p2 }
            Piece { id: p3 }
            Piece { id: p4 }
            Piece { id: p5 }
            Piece { id: p6 }
            Piece { id: p7 }
        }
        NumberAnimation {
            id: clock
            target: root
            property: "_clock"
            from: 0
        }
    }
}
