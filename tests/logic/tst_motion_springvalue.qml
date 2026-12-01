// SPDX-License-Identifier: GPL-3.0-or-later
//
// SpringValue as Qt Quick plays it: the value follows the curve at the
// animation's own time, a spring longer than one Qt curve plays as a chain and lands exactly on
// its target, and a retarget in flight keeps the value and the speed on screen, whatever the
// wall clock did in between.
import QtQuick
import QtTest
import "../../qml/components"
import "../../qml/logic/motion/motion.mjs" as Motion
import "../../qml/logic/motion/spring.mjs" as Spring

TestCase {
    id: tc
    name: "MotionSpringValue"
    when: windowShown
    width: 100
    height: 100

    SpringValue { id: sv; pixel: 0.5 }
    SignalSpy { id: settledSpy; target: sv; signalName: "settled" }
    SignalSpy { id: runningSpy; target: sv; signalName: "runningChanged" }

    // the value of the running move at its animation time, as the model plays it
    function expectedValue() {
        const c = sv._curve;
        return sv._from + (sv.target - sv._from) * Motion.playedAt(c, sv._clock).progress;
    }

    function speedNow() {
        return Motion.playedAt(sv._curve, sv._clock).velocity * (sv.target - sv._from);
    }

    function peakSpeed(c, span) {
        let peak = 0;
        for (let t = 0; t <= c.duration; t += 1)
            peak = Math.max(peak, Math.abs(Motion.playedAt(c, t).velocity * span));
        return peak;
    }

    function busyWait(ms) {
        const until = Date.now() + ms;
        while (Date.now() < until) {
            // the event loop (and the animation driver) stands still meanwhile
        }
    }

    function cleanup() {
        sv.jump(0);
        settledSpy.clear();
    }

    function test_one_animation_per_piece() {
        compare(sv._pieces.length, Spring.MAX_PIECES);
    }

    // the clock and the value advance in the same frame
    function test_value_follows_animation_time() {
        const o = Motion.options({ factor: 2 });
        sv.jump(100);
        sv.moveTo(400, "grow", o);
        verify(sv.running);
        let samples = 0;
        while (sv.running && samples < 200) {
            wait(7);
            if (!sv.running)
                break;
            verify(Math.abs(sv.value - expectedValue()) <= 0.01,
                   "t=" + sv._clock + ": " + sv.value + " vs " + expectedValue());
            ++samples;
        }
        verify(samples > 20, "samples " + samples);
        tryVerify(() => !sv.running, 3000);
        compare(sv.value, 400);
        compare(settledSpy.count, 1);
    }

    // a very bouncy spring needs several Qt curves: they play one after another without a step
    // and the move ends exactly on its target
    function test_chain_plays_to_target() {
        const o = Motion.options({ springs: { bouncy: { duration: 0.5, bounce: 0.9 } }, factor: 0.2 });
        sv.jump(0);
        sv.moveTo(300, "grow", o);
        verify(sv._curve.pieces.length > 1, "pieces " + sv._curve.pieces.length);
        const ends = [];
        let end = 0;
        for (const ms of sv._curve.pieceMs)
            ends.push(end += ms);
        const seen = {};
        let samples = 0;
        while (sv.running) {
            wait(5);
            if (!sv.running)
                break;
            verify(Math.abs(sv.value - expectedValue()) <= 0.01,
                   "t=" + sv._clock + ": " + sv.value + " vs " + expectedValue());
            seen[ends.findIndex(e => sv._clock < e)] = true;
            ++samples;
        }
        verify(samples > 20, "samples " + samples);
        for (let k = 0; k < ends.length; ++k)
            verify(seen[k], "played piece " + k);
        compare(sv.value, 300);
        compare(settledSpy.count, 1);
    }

    // Interrupted anywhere, the new move starts from the value on screen with the speed on
    // screen, even when the wall clock ran ahead of the animation (a busy main thread)
    function test_retarget_keeps_value_and_speed_data() {
        return [
            { tag: "early", at: 30, stall: 0, to: 50 },
            { tag: "fast", at: 90, stall: 0, to: 60 },
            { tag: "overshoot", at: 260, stall: 0, to: 600 },
            { tag: "stalled", at: 90, stall: 80, to: 60 },
            { tag: "stalled late", at: 200, stall: 120, to: 500 }
        ];
    }
    function test_retarget_keeps_value_and_speed(row) {
        const o = Motion.options();
        sv.jump(100);
        sv.moveTo(400, "grow", o);
        const peak = peakSpeed(sv._curve, 300);
        tryVerify(() => sv._clock >= row.at, 2000);
        verify(sv.running);
        busyWait(row.stall);
        const value = sv.value;
        const speed = speedNow();
        sv.moveTo(row.to, "shrink", o);
        verify(sv.running);
        compare(sv.value, value, "no step in the value");
        compare(sv._from, value);
        compare(sv._clock, 0);
        compare(sv._pieces[0].from, value, "the new animation starts there");
        const continued = Motion.playedAt(sv._curve, 0).velocity * (row.to - value);
        verify(Math.abs(continued - speed) <= 0.005 * peak,
               "speed " + speed.toFixed(1) + " -> " + continued.toFixed(1) + " px/s (peak " + peak.toFixed(0) + ")");
        tryVerify(() => !sv.running, 3000);
        compare(sv.value, row.to);
    }

    // the same target in flight changes nothing; a sub-pixel move jumps
    function test_same_target_and_sub_pixel() {
        const o = Motion.options();
        sv.jump(0);
        sv.moveTo(200, "grow", o);
        tryVerify(() => sv._clock > 50, 2000);
        const curve = sv._curve;
        sv.setTarget(200, "grow", o);
        verify(sv._curve === curve, "kept running");
        sv.jump(10);
        sv.moveTo(10.2, "grow", o);
        verify(!sv.running);
        compare(sv.value, 10.2);
    }

    // a new target in flight never shows the spring at rest, not even within the call: the view
    // ends a transition (shared element, mask, a pending resize) when its springs stop
    function test_retarget_keeps_running() {
        const o = Motion.options({});
        sv.jump(0);
        sv.moveTo(100, "grow", o);
        verify(sv.running);
        wait(60);
        runningSpy.clear();
        sv.moveTo(40, "shrink", o);
        sv.moveTo(120, "grow", o);
        verify(sv.running);
        compare(runningSpy.count, 0, "running stayed true through two new targets");
        tryVerify(() => !sv.running, 3000);
        compare(runningSpy.count, 1, "and fell once, at the end");
    }
}
