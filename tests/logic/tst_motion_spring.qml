// SPDX-License-Identifier: GPL-3.0-or-later
//
// Spring solver and Bezier fit.
import QtQuick
import QtTest
import "../../qml/logic/motion/spring.mjs" as Spring

TestCase {
    name: "MotionSpring"

    function maxProgress(p, v0, until) {
        let best = -Infinity;
        for (let i = 0; i <= 4000; ++i)
            best = Math.max(best, Spring.progressAt(p, v0, until * i / 4000));
        return best;
    }

    // Table: d / bounce -> zeta, k, c, overshoot, settle to 0.1 %
    function test_profiles_table_data() {
        return [
            { tag: "smooth", d: 0.5, b: 0, zeta: 1.0, k: 157.9, c: 25.13, over: 0, settle: 0.74 },
            { tag: "bouncy", d: 0.5, b: 0.3, zeta: 0.7, k: 157.9, c: 17.59, over: 0.046, settle: 0.82 },
            { tag: "snappy", d: 0.3, b: 0.1, zeta: 0.9, k: 438.6, c: 37.70, over: 0.0015, settle: 0.40 }
        ];
    }
    function test_profiles_table(row) {
        const p = Spring.springParams(row.d, row.b);
        fuzzyCompare(p.zeta, row.zeta, 1e-9, "zeta");
        fuzzyCompare(p.k, row.k, 0.06, "k");
        fuzzyCompare(p.c, row.c, 0.006, "c");
        const over = maxProgress(p, 0, 2) - 1;
        fuzzyCompare(Math.max(0, over), row.over, 0.0006, "overshoot");
        // settle time = animation length, two decimals as in the table
        fuzzyCompare(Spring.settleTime(p, 0), row.settle, 0.0151, "settle");
    }

    // Once settled, the motion stays within 0.1 % of the span
    function test_settled_stays_within_epsilon_data() {
        return [
            { tag: "smooth", d: 0.5, b: 0, v0: 0, profile: true },
            { tag: "bouncy", d: 0.5, b: 0.3, v0: 0, profile: true },
            { tag: "snappy", d: 0.3, b: 0.1, v0: 0, profile: true },
            { tag: "bouncy-v0", d: 0.5, b: 0.3, v0: 6 },
            { tag: "smooth-v0-back", d: 0.5, b: 0, v0: -4 },
            { tag: "overdamped", d: 0.4, b: -0.3, v0: 0 }
        ];
    }
    function test_settled_stays_within_epsilon(row) {
        const p = Spring.springParams(row.d, row.b);
        const T = Spring.settleTime(p, row.v0);
        verify(T > 0.1 && T < 2.5, "settle time " + T);
        for (let i = 0; i <= 2000; ++i) {
            const t = T + 3 * i / 2000;
            verify(Math.abs(Spring.displacement(p, row.v0, t).u) <= Spring.SETTLE_EPSILON + 1e-12,
                   "moved after settling at t=" + t);
        }
        // and every built-in profile ends within one second at factor 1 from rest
        if (row.profile)
            verify(T <= 1.0, "longer than one second: " + T);
    }

    function test_initial_conditions() {
        const cases = [[0.5, 0, 0], [0.5, 0.3, 3], [0.3, 0.1, -2], [0.4, -0.3, 5]];
        for (const c of cases) {
            const p = Spring.springParams(c[0], c[1]);
            const s = Spring.displacement(p, c[2], 0);
            fuzzyCompare(s.u, -1, 1e-12, "u(0)");
            fuzzyCompare(s.v, c[2], 1e-9, "u'(0)");
            // the derivative matches a finite difference
            const h = 1e-6;
            const t = 0.137;
            const fd = (Spring.displacement(p, c[2], t + h).u - Spring.displacement(p, c[2], t - h).u) / (2 * h);
            fuzzyCompare(Spring.displacement(p, c[2], t).v, fd, 1e-5, "velocity");
        }
    }

    // Fit error <= 0.5 % of the span, Qt-compatible point list
    function test_fit_data() {
        const rows = [];
        const profiles = [["smooth", 0.5, 0], ["bouncy", 0.5, 0.3], ["snappy", 0.3, 0.1]];
        for (const pr of profiles) {
            for (const v0 of [0, 2.5, -3, 8, 20, -10, 140, -400]) {
                rows.push({ tag: pr[0] + " v0=" + v0, d: pr[1], b: pr[2], v0: v0 });
            }
        }
        return rows;
    }
    function test_fit(row) {
        const p = Spring.springParams(row.d, row.b);
        const T = Spring.settleTime(p, row.v0);
        const fit = Spring.fitBezier(p, row.v0, T);
        verify(fit.maxError <= Spring.FIT_TOLERANCE, "error " + fit.maxError);
        compare(fit.points.length % 6, 0, "groups of three points");
        compare(fit.points.length / 6, fit.segments);
        compare(fit.points[fit.points.length - 2], 1, "ends at x = 1");
        compare(fit.points[fit.points.length - 1], 1, "ends at y = 1");
        let prevX = 0;
        for (let i = 0; i < fit.points.length; i += 6) {
            const c1x = fit.points[i], c2x = fit.points[i + 2], x = fit.points[i + 4];
            verify(prevX < c1x && c1x < c2x && c2x < x, "x strictly increasing in segment " + i / 6);
            prevX = x;
        }
        verify(fit.segments >= 1 && fit.segments <= Spring.MAX_SEGMENTS, "segments " + fit.segments);
    }

    // Qt's Easing.BezierSpline holds at most ten segments: a longer list corrupts the heap when
    // the curve is first evaluated (crash in a later free). No fit may exceed it, whatever the
    // profile the settings allow (duration 0.05-5 s, bounce 0-0.95) and the retarget velocity.
    function test_fit_never_exceeds_qt_segment_limit_data() {
        const rows = [];
        for (const d of [0.05, 0.3, 0.5, 2, 5]) {
            for (const b of [0, 0.3, 0.6, 0.9, 0.95]) {
                rows.push({ tag: "d=" + d + " b=" + b, d: d, b: b });
            }
        }
        return rows;
    }
    function test_fit_never_exceeds_qt_segment_limit(row) {
        compare(Spring.MAX_SEGMENTS, 10);
        const p = Spring.springParams(row.d, row.b);
        for (const v0 of [0, 3, -3, 40, -40, 400, -400]) {
            const fit = Spring.fitBezier(p, v0, Spring.settleTime(p, v0));
            verify(fit.segments >= 1 && fit.segments <= Spring.MAX_SEGMENTS,
                   "v0=" + v0 + ": " + fit.segments + " segments");
            compare(fit.points.length, fit.segments * 6, "v0=" + v0);
            compare(fit.points[fit.points.length - 2], 1, "ends at x = 1");
            compare(fit.points[fit.points.length - 1], 1, "ends at y = 1");
            verify(isFinite(fit.maxError), "v0=" + v0 + ": finite error");
        }
    }

    // the built-in profiles keep the error within the limit at every cached velocity
    function test_builtin_profiles_fit_within_limit() {
        const profiles = [[0.5, 0], [0.5, 0.3], [0.3, 0.1], [0.35, 0]];
        for (const pr of profiles) {
            const p = Spring.springParams(pr[0], pr[1]);
            for (let v0 = -400; v0 <= 400; v0 += 20) {
                const fit = Spring.fitBezier(p, v0, Spring.settleTime(p, v0));
                verify(fit.segments <= Spring.MAX_SEGMENTS, pr + " v0=" + v0 + ": " + fit.segments);
                verify(fit.maxError <= Spring.FIT_TOLERANCE, pr + " v0=" + v0 + ": error " + fit.maxError);
            }
        }
    }

    // "typically 4-8 segments" for transitions from rest
    function test_segment_count_from_rest() {
        const profiles = [[0.5, 0], [0.5, 0.3], [0.3, 0.1]];
        for (const pr of profiles) {
            const p = Spring.springParams(pr[0], pr[1]);
            const fit = Spring.fitBezier(p, 0, Spring.settleTime(p, 0));
            verify(fit.segments >= 3 && fit.segments <= 8, "segments " + fit.segments + " for " + pr);
        }
    }

    // Everywhere: a spring that needs more than one Qt curve is played as a chain of them, so
    // the error stays within 0.5 % of the span for every profile the settings allow (duration
    // 0.05-5 s, bounce 0-0.9), measured on the chain as Qt plays it, with no more pieces than needed
    function test_chain_fit_within_limit_data() {
        const rows = [];
        for (const d of [0.05, 0.3, 0.5, 2, 5]) {
            for (const b of [0, 0.3, 0.6, 0.9])
                rows.push({ tag: "d=" + d + " b=" + b, d: d, b: b });
        }
        return rows;
    }
    function test_chain_fit_within_limit(row) {
        const p = Spring.springParams(row.d, row.b);
        const velocities = row.d <= 0.5 ? [0, 3, -3, 40, -40, 140, -140] : [0, 3, -3, 40, -40];
        for (const v0 of velocities) {
            const T = Spring.settleTime(p, v0);
            const chain = Spring.fitChunks(p, v0, T);
            const tag = "v0=" + v0 + ": ";
            verify(chain.pieces.length >= 1 && chain.pieces.length <= Spring.MAX_PIECES, tag + chain.pieces.length);
            compare(chain.pieces.length, Math.ceil(chain.segments / Spring.MAX_SEGMENTS), tag + "no spare pieces");
            // independent check: each piece evaluated like Qt, mapped back to the spring's time
            const yAt = tau => tau >= 1 ? 1 : Spring.progressAt(p, v0, tau * T);
            let worst = 0;
            const n = 1500;
            for (let i = 0; i <= n; ++i) {
                const x = i / n;
                const k = chain.pieces.findIndex(c => x <= c.x1);
                const c = chain.pieces[k];
                const y = c.y0 + (c.y1 - c.y0) * Spring.evalSpline(c.points, (x - c.x0) / (c.x1 - c.x0));
                worst = Math.max(worst, Math.abs(y - yAt(x)));
            }
            verify(worst <= Spring.FIT_TOLERANCE, tag + "error " + worst);
            verify(chain.maxError <= Spring.FIT_TOLERANCE, tag + "reported error " + chain.maxError);
            // contiguous pieces, each a valid Qt curve from (0, 0) to (1, 1)
            compare(chain.pieces[0].x0, 0);
            compare(chain.pieces[0].y0, 0);
            compare(chain.pieces[chain.pieces.length - 1].x1, 1);
            compare(chain.pieces[chain.pieces.length - 1].y1, 1);
            for (let k = 0; k < chain.pieces.length; ++k) {
                const c = chain.pieces[k];
                verify(c.points.length / 6 <= Spring.MAX_SEGMENTS, tag + "piece " + k);
                compare(c.points[c.points.length - 2], 1, tag + "piece " + k + " ends at x = 1");
                compare(c.points[c.points.length - 1], 1, tag + "piece " + k + " ends at y = 1");
                verify(Math.abs(c.y1 - c.y0) > 1e-9, tag + "piece " + k + " rises");
                if (k > 0) {
                    compare(c.x0, chain.pieces[k - 1].x1, tag + "contiguous");
                    compare(c.y0, chain.pieces[k - 1].y1, tag + "continuous");
                }
            }
        }
    }

    // a chain's joints: no step in progress and none in its slope
    function test_chain_is_smooth_at_joints() {
        const p = Spring.springParams(0.5, 0.9);
        const T = Spring.settleTime(p, 0);
        const chain = Spring.fitChunks(p, 0, T);
        verify(chain.pieces.length >= 3, "pieces " + chain.pieces.length);
        for (let k = 1; k < chain.pieces.length; ++k) {
            const x = chain.pieces[k].x0;
            const before = Spring.chainAt(chain.pieces, x - 1e-9);
            const after = Spring.chainAt(chain.pieces, x + 1e-9);
            fuzzyCompare(after.y, before.y, 1e-6, "value at joint " + k);
            fuzzyCompare(after.slope, before.slope, 1e-4 * T, "slope at joint " + k);
            // and the slope is the spring's own (dy/dx = v T)
            fuzzyCompare(after.slope, Spring.displacement(p, 0, x * T).v * T, 1e-4 * T, "analytic slope " + k);
        }
    }

    // the usual springs stay one curve: the chain is the single fit
    function test_chain_of_one_is_the_single_fit() {
        for (const pr of [[0.5, 0], [0.5, 0.3], [0.3, 0.1], [0.35, 0]]) {
            const p = Spring.springParams(pr[0], pr[1]);
            for (const v0 of [0, 2, -5, 40]) {
                const T = Spring.settleTime(p, v0);
                const chain = Spring.fitChunks(p, v0, T);
                compare(chain.pieces.length, 1, pr + " v0=" + v0);
                compare(chain.pieces[0].points, Spring.fitBezier(p, v0, T).points, pr + " v0=" + v0);
            }
        }
    }

    function test_spline_slope() {
        const p = Spring.springParams(0.5, 0.3);
        const T = Spring.settleTime(p, 2);
        const fit = Spring.fitBezier(p, 2, T);
        // at the start the slope is exactly the initial velocity (dy/dx = v0 T)
        fuzzyCompare(Spring.splineAt(fit.points, 0).slope, 2 * T, 1e-6);
        // elsewhere it is the derivative of the played value
        for (const x of [0.05, 0.13, 0.3, 0.61]) {
            const h = 1e-5;
            const fd = (Spring.evalSpline(fit.points, x + h) - Spring.evalSpline(fit.points, x - h)) / (2 * h);
            fuzzyCompare(Spring.splineAt(fit.points, x).slope, fd, 1e-3 * T, "x=" + x);
        }
    }

    function test_eval_spline() {
        // a straight line written as one cubic segment
        const line = [1 / 3, 1 / 3, 2 / 3, 2 / 3, 1, 1];
        fuzzyCompare(Spring.evalSpline(line, 0.25), 0.25, 1e-9);
        fuzzyCompare(Spring.evalSpline(line, 0.8), 0.8, 1e-9);
        compare(Spring.evalSpline(line, 0), 0);
        compare(Spring.evalSpline(line, 1), 1);
        // two segments: second one picked by x
        const two = [0.1, 0.2, 0.2, 0.4, 0.3, 0.6, 0.5, 0.733, 0.8, 0.867, 1, 1];
        verify(Spring.evalSpline(two, 0.3) > 0.59 && Spring.evalSpline(two, 0.3) < 0.61);
    }

    function test_bad_input_is_safe() {
        const p = Spring.springParams(NaN, undefined);
        compare(p.duration, 0.5);
        compare(p.bounce, 0);
        const q = Spring.springParams(0, 5);
        verify(q.duration > 0);
        verify(q.zeta > 0);
    }
}
