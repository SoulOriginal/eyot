// SPDX-License-Identifier: GPL-3.0-or-later
//
// SpringValue and DissolveItem under stress (regression test of a heap corruption): every
// curve they give their animations fits Qt's Easing.BezierSpline (at most ten segments; a
// longer list makes Qt write past its tables when the curve is first evaluated; a longer spring
// is played as a chain of such curves), however bouncy the springs and however often a move is
// retargeted in flight. Run it once more
// under a heap checker to make any corruption fatal:
//   LD_PRELOAD=libc_malloc_debug.so.0 MALLOC_CHECK_=3 tests/logic/run.sh tst_spring_value.qml
import QtQuick
import QtTest
import "../../qml/components"
import "../../qml/logic/motion/motion.mjs" as Motion
import "../../qml/logic/motion/spring.mjs" as Spring

TestCase {
    id: tc
    name: "SpringValueStress"
    when: windowShown
    width: 200
    height: 200

    SpringValue { id: sv; pixel: 0.5 }
    DissolveItem { id: dissolve; width: 50; height: 50 }

    // the most swinging springs the settings window allows, and the defaults
    readonly property var springSets: [
        null,
        { smooth: { duration: 0.5, bounce: 0.6 }, bouncy: { duration: 0.5, bounce: 0.9 },
          snappy: { duration: 0.05, bounce: 0.95 } },
        { smooth: { duration: 5, bounce: 0.9 }, bouncy: { duration: 2, bounce: 0.95 },
          snappy: { duration: 0.3, bounce: 0.5 } }
    ]

    function segmentsOf(points) {
        return points.length / 6;
    }

    function test_retargets_keep_curves_within_qt_limit() {
        let seed = 7;
        const rnd = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
        const roles = ["grow", "shrink", "content", "hudInOut", "hudValue", "hover", "split"];
        let moves = 0;
        for (let round = 0; round < 300; ++round) {
            const opts = Motion.options({
                springs: springSets[round % springSets.length],
                factor: 1,
                style: round % 7 === 0 ? "simple" : "expressive"
            });
            // far moves, then small retargets mid-flight: velocities up to the clamp
            const far = rnd() < 0.3;
            const to = far ? rnd() * 400 : sv.value + (rnd() - 0.5) * 3;
            sv.moveTo(to, roles[round % roles.length], opts);
            if (sv.running) {
                ++moves;
                for (let k = 0; k < sv._pieces.length; ++k) {
                    const n = segmentsOf(sv._pieces[k].easing.bezierCurve);
                    verify(n <= Spring.MAX_SEGMENTS, "round " + round + " piece " + k + ": " + n + " segments");
                }
            }
            if (round % 10 === 0) {
                dissolve.dissolveIn(Motion.dissolve({}, opts), 0.9);
                wait(1);
                dissolve.dissolveOut(Motion.dissolve({}, opts), 0.9);
            }
            // let the animation driver evaluate the curves (Qt builds its tables then)
            wait(round % 5 === 0 ? 16 : 1);
            verify(isFinite(sv.value), "finite value");
        }
        verify(moves > 100, "moves " + moves);
        sv.jump(0);
    }
}
