// SPDX-License-Identifier: GPL-3.0-or-later
//
// Retargeting in flight, numerically: a move interrupted at any animation
// time continues from the value on screen with the speed on screen. Neither the value nor its
// derivative jumps, for one-curve springs and for springs played as a chain of curves, under
// any animation factor.
import QtQuick
import QtTest
import "../../qml/logic/motion/motion.mjs" as Motion
import "../../qml/logic/motion/spring.mjs" as Spring

TestCase {
    name: "MotionRetarget"

    // the default profiles and a very bouncy one that needs a chain of Qt curves
    function test_value_and_speed_continue_data() {
        const bouncy = { springs: { bouncy: { duration: 0.5, bounce: 0.9 } } };
        return [
            { tag: "grow-shrink", input: {}, first: "grow", second: "shrink" },
            { tag: "grow-grow", input: {}, first: "grow", second: "grow" },
            { tag: "shrink-grow", input: {}, first: "shrink", second: "grow" },
            { tag: "hover-hover", input: {}, first: "hover", second: "hover" },
            { tag: "grow-shrink f2", input: { factor: 2 }, first: "grow", second: "shrink" },
            { tag: "grow-grow f0.5", input: { factor: 0.5 }, first: "grow", second: "grow" },
            { tag: "chain grow-grow", input: bouncy, first: "grow", second: "grow" },
            { tag: "chain grow-shrink", input: bouncy, first: "grow", second: "shrink" }
        ];
    }
    function test_value_and_speed_continue(row) {
        const o = Motion.options(row.input);
        const from = 100, to = 400;
        const c = Motion.roleCurve(row.first, 0, o);
        // the top speed of the first move: the scale a speed jump is measured against
        let peak = 0;
        for (let t = 0; t <= c.duration; t += 2)
            peak = Math.max(peak, Math.abs(Motion.playedAt(c, t).velocity * (to - from)));
        verify(peak > 300, "moving: " + peak);
        // interruption times across the move, and around every joint of a chain
        const times = [];
        for (let i = 0; i < 48; ++i)
            times.push(Math.round(c.duration * i / 48) + (i % 3));
        let joint = 0;
        for (let k = 0; k + 1 < c.pieces.length; ++k) {
            joint += c.pieceMs[k];
            times.push(joint - 1, joint, joint + 1);
        }
        let checked = 0;
        for (const t of times) {
            const played = Motion.playedAt(c, t);
            const current = from + (to - from) * played.progress;
            const speed = played.velocity * (to - from);
            for (const target of [from, 700, current + 60, current - 60]) {
                const span = target - current;
                if (Math.abs(span) < 20)
                    continue;
                const r = Motion.retarget({ running: true, from: from, to: to, current: current,
                                            curve: c, elapsedMs: t }, target, 1);
                const tag = "t=" + t + " to " + target.toFixed(1) + ": ";
                compare(r.action, "spring", tag);
                compare(r.from, current, tag + "starts from the value on screen");
                const next = Motion.roleCurve(row.second, r.v0, o);
                const start = Motion.playedAt(next, 0);
                compare(start.progress, 0, tag + "no step in the value");
                const continued = start.velocity * span;
                verify(Math.abs(continued - speed) <= 0.005 * peak,
                       tag + "speed " + speed.toFixed(2) + " -> " + continued.toFixed(2) + " px/s");
                ++checked;
            }
        }
        verify(checked > 100, "checked " + checked);
    }

    // within a chain the joints between Qt curves are invisible: no step in value or speed
    function test_chain_joints_continue() {
        const o = Motion.options({ springs: { bouncy: { duration: 0.3, bounce: 0.9 } } });
        const c = Motion.roleCurve("grow", 0, o);
        verify(c.pieces.length > 1, "pieces " + c.pieces.length);
        let peak = 0;
        for (let t = 0; t <= c.duration; t += 1)
            peak = Math.max(peak, Math.abs(Motion.playedAt(c, t).velocity));
        let joint = 0;
        for (let k = 0; k + 1 < c.pieces.length; ++k) {
            joint += c.pieceMs[k];
            const before = Motion.playedAt(c, joint - 1e-6);
            const after = Motion.playedAt(c, joint);
            fuzzyCompare(after.progress, before.progress, 1e-6, "value at joint " + k);
            verify(Math.abs(after.velocity - before.velocity) <= 0.005 * peak,
                   "speed at joint " + k + ": " + before.velocity + " -> " + after.velocity);
        }
    }

    // the speed handed over is the one of the curve as played at the animation time, which may
    // differ from the analytic spring between knots
    function test_velocity_is_the_played_one() {
        const o = Motion.options();
        const c = Motion.roleCurve("grow", 0, o);
        for (const t of [0, 40, 90, 170, 300, 500]) {
            const played = Motion.playedAt(c, t);
            const h = 0.01;
            const fd = (Motion.playedAt(c, t + h).progress - Motion.playedAt(c, Math.max(0, t - h)).progress)
                    / ((t + h - Math.max(0, t - h)) / 1000);
            fuzzyCompare(played.velocity, fd, 0.02, "t=" + t);
            fuzzyCompare(played.progress, Motion.progressAt(c, t), Spring.FIT_TOLERANCE + 0.004, "t=" + t);
        }
        // at the start it is the curve's own initial velocity
        const moving = Motion.roleCurve("grow", 3, o);
        fuzzyCompare(Motion.playedAt(moving, 0).velocity, 3, Motion.V0_STEP, "initial velocity");
        // a finished or instant move stands still
        compare(Motion.playedAt(c, c.duration).velocity, 0);
        compare(Motion.playedAt(Motion.roleCurve("grow", 3, Motion.options({ factor: 0 })), 0).velocity, 0);
    }
}
