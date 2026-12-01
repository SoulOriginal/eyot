// SPDX-License-Identifier: GPL-3.0-or-later
//
// Profiles, roles, animation factor, retargeting and dissolve timings. The last tests play real NumberAnimations with the fitted curves.
import QtQuick
import QtTest
import "../../qml/logic/motion/motion.mjs" as Motion
import "../../qml/logic/motion/spring.mjs" as Spring

TestCase {
    id: tc
    name: "MotionProfiles"

    function test_default_roles() {
        const o = Motion.options();
        compare(Motion.profile("grow", o).name, "bouncy");
        compare(Motion.profile("shrink", o).name, "smooth");
        compare(Motion.profile("content", o).name, "smooth");
        compare(Motion.profile("hudInOut", o).name, "smooth");
        compare(Motion.profile("hudValue", o).name, "snappy");
        compare(Motion.profile("hover", o).name, "snappy");
        compare(Motion.profile("split", o).name, "bouncy");
        compare(Motion.profile("bouncy", o).bounce, 0.3);
        compare(Motion.profile("snappy", o).duration, 0.3);
        compare(Motion.profile("no-such-profile", o).name, "no-such-profile");
        compare(Motion.profile("no-such-profile", o).bounce, 0, "unknown falls back to smooth");
    }

    function test_tokens_override_profiles_and_roles() {
        const o = Motion.options({
            springs: { gentle: { duration: 0.7, bounce: 0.1 }, bouncy: { duration: 0.6, bounce: 0.2 } },
            roles: { grow: "gentle", hover: "missing" }
        });
        compare(Motion.profile("grow", o).duration, 0.7);
        compare(Motion.profile("split", o).duration, 0.6);
        compare(Motion.profile("hover", o).name, "snappy", "a role naming a missing profile keeps the default");
    }

    // No overshoot replaces bouncy by smooth
    function test_overshoot_off() {
        const o = Motion.options({ overshoot: false });
        const grow = Motion.profile("grow", o);
        const smooth = Motion.profile("smooth", o);
        compare(grow.bounce, 0);
        compare(grow.duration, smooth.duration);
        const c = Motion.roleCurve("grow", 0, o);
        let peak = 0;
        for (let i = 0; i <= 200; ++i)
            peak = Math.max(peak, Spring.evalSpline(c.points, i / 200));
        verify(peak <= 1.0 + 1e-9, "no overshoot, peak " + peak);
    }

    // Durations scale with the factor, the curve shape does not
    function test_factor_scales_duration() {
        const one = Motion.roleCurve("grow", 0, Motion.options({ factor: 1 }));
        const two = Motion.roleCurve("grow", 0, Motion.options({ factor: 2 }));
        const half = Motion.roleCurve("grow", 0, Motion.options({ factor: 0.5 }));
        fuzzyCompare(one.duration, 820, 6);
        fuzzyCompare(two.duration, 2 * one.duration, 2);
        fuzzyCompare(half.duration, one.duration / 2, 2);
        compare(two.points, one.points, "same curve, only time scales");
        verify(!one.instant);
    }

    // Factor 0, motion off and reduce motion are instant
    function test_instant_cases() {
        for (const input of [{ factor: 0 }, { enabled: false }, { reduce: true }, { factor: -1 }]) {
            const c = Motion.roleCurve("grow", 3, Motion.options(input));
            verify(c.instant, JSON.stringify(input));
            compare(c.duration, 0);
            compare(Motion.progressAt(c, 0), 1);
            compare(Motion.velocityAt(c, 0), 0);
        }
        const d = Motion.dissolve({}, Motion.options({ factor: 0 }));
        compare(d.outMs, 0);
        compare(d.inMs, 0);
        compare(d.delayMs, 0);
    }

    function test_cache() {
        Motion.clearCache();
        Motion.roleCurve("grow", 0, Motion.options({ factor: 1 }));
        compare(Motion.cacheSize(), 1);
        Motion.roleCurve("grow", 0, Motion.options({ factor: 3 }));
        Motion.roleCurve("split", 0, Motion.options());
        compare(Motion.cacheSize(), 1, "factor and role aliases reuse the curve");
        Motion.roleCurve("grow", 1.002, Motion.options());
        Motion.roleCurve("grow", 0.998, Motion.options());
        compare(Motion.cacheSize(), 2, "v0 is quantised");
        Motion.roleCurve("shrink", 0, Motion.options());
        compare(Motion.cacheSize(), 3);
    }

    function test_cache_is_bounded() {
        Motion.clearCache();
        const o = Motion.options();
        for (let i = 0; i < Motion.CACHE_LIMIT + 20; ++i)
            Motion.roleCurve("grow", (i % 2 ? 1 : -1) * (100 + i * 20), o);
        verify(Motion.cacheSize() <= Motion.CACHE_LIMIT, "cache " + Motion.cacheSize());
    }

    // fine enough that a retarget hands its speed over without a visible jump
    function test_quantise_v0() {
        compare(Motion.quantiseV0(0.005), 0);
        compare(Motion.quantiseV0(-0.005), 0);
        compare(Motion.quantiseV0(0.1), 0.09375);
        compare(Motion.quantiseV0(1.13), 1.125);
        compare(Motion.quantiseV0(1000), Motion.V0_MAX);
        compare(Motion.quantiseV0(-13.4), -13.40625);
        compare(Motion.quantiseV0(57), 57);
        compare(Motion.quantiseV0(NaN), 0);
        for (let v = -400; v <= 400; v += 0.37) {
            const q = Motion.quantiseV0(v);
            verify(Math.abs(q - v) <= Math.max(Motion.V0_STEP / 2, 0.002 * Math.abs(v)) + 1e-12,
                   v + " -> " + q);
        }
    }

    // the velocity in real time is kept under any factor
    function test_initial_velocity_with_factor() {
        for (const f of [0.5, 1, 2]) {
            const c = Motion.roleCurve("smooth", 4, Motion.options({ factor: f }));
            fuzzyCompare(Motion.velocityAt(c, 0), 4, 0.15, "factor " + f);
            fuzzyCompare(Motion.progressAt(c, 0), 0, 1e-9);
            fuzzyCompare(Motion.progressAt(c, c.duration), 1, 1e-9);
        }
    }

    // Retargeting
    function test_retarget_same_target_keeps_running() {
        const c = Motion.roleCurve("grow", 0, Motion.options());
        const r = Motion.retarget({ running: true, from: 100, to: 300, current: 180, curve: c, elapsedMs: 100 }, 300, 1);
        compare(r.action, "none");
    }

    function test_retarget_sub_pixel_jumps() {
        const r = Motion.retarget({ running: false, from: 0, to: 200, current: 200 }, 200.6, 1);
        compare(r.action, "jump");
        compare(r.from, 200.6);
        const r2 = Motion.retarget({ running: false, from: 0, to: 200, current: 200 }, 200.6, 0.5);
        compare(r2.action, "spring", "1.2 device pixels at scale 2");
    }

    function test_retarget_keeps_velocity() {
        const o = Motion.options();
        const c = Motion.roleCurve("grow", 0, o);
        const from = 120, to = 360, elapsed = 90;
        const played = Motion.playedAt(c, elapsed);
        const current = from + (to - from) * played.progress;
        const pxPerSecond = played.velocity * (to - from);
        verify(pxPerSecond > 500, "moving fast: " + pxPerSecond);
        const r = Motion.retarget({ running: true, from: from, to: to, current: current, curve: c, elapsedMs: elapsed }, 200, 1);
        compare(r.action, "spring");
        compare(r.from, current);
        const next = Motion.roleCurve("shrink", r.v0, o);
        const newSpan = 200 - current;
        const continued = Motion.playedAt(next, 0).velocity * newSpan;
        verify(Math.abs(continued - pxPerSecond) <= 0.005 * Math.abs(pxPerSecond),
               "velocity " + pxPerSecond + " -> " + continued);
        // a slower retarget to a farther target
        const r2 = Motion.retarget({ running: true, from: 0, to: 100, current: 60, curve: c, elapsedMs: 300 }, 400, 1);
        const v2 = Motion.playedAt(c, 300).velocity * 100;
        const n2 = Motion.roleCurve("grow", r2.v0, o);
        verify(Math.abs(Motion.playedAt(n2, 0).velocity * 340 - v2) <= 340 * Motion.V0_STEP / 2 + 1e-9,
               "slow retarget " + v2 + " -> " + Motion.playedAt(n2, 0).velocity * 340);
        // from rest: no initial velocity
        compare(Motion.retarget({ running: false, from: 0, to: 10, current: 10 }, 50, 1).v0, 0);
    }

    function test_time_to_reach() {
        const c = Motion.roleCurve("split", 0, Motion.options());
        const t50 = Motion.timeToReach(c, 0.5);
        const t90 = Motion.timeToReach(c, 0.9);
        verify(t50 > 0 && t50 < t90, t50 + " " + t90);
        fuzzyCompare(Motion.progressAt(c, t90), 0.9, 1e-4);
        fuzzyCompare(t90, 210, 20, "bouncy reaches 90 % in about 0.21 s");
        const two = Motion.roleCurve("split", 0, Motion.options({ factor: 2 }));
        fuzzyCompare(Motion.timeToReach(two, 0.9), 2 * t90, 2);
    }

    function test_velocity_profile() {
        const c = Motion.roleCurve("split", 0, Motion.options());
        const v = Motion.velocityProfile(c);
        // under-damped from rest: peak at atan(wd / (zeta w)) / wd, first stop at pi / wd
        const p = Spring.springParams(0.5, 0.3);
        const wd = p.omega * Math.sqrt(1 - p.zeta * p.zeta);
        fuzzyCompare(v.peakMs, 1000 * Math.atan(wd / (p.zeta * p.omega)) / wd, 4);
        fuzzyCompare(v.stopMs, 1000 * Math.PI / wd, 5);
        verify(v.peak > 5 && v.peak < 7, "peak " + v.peak);
    }

    // Dissolve timings
    function test_dissolve() {
        const d = Motion.dissolve({ contentOutTimeScale: 0.5, contentDelay: 0.08 }, Motion.options());
        fuzzyCompare(d.inMs, 740, 6);
        fuzzyCompare(d.outMs, d.inMs / 2, 1);
        compare(d.delayMs, 80);
        const slow = Motion.dissolve({}, Motion.options({ factor: 2 }));
        compare(slow.delayMs, 160);
        fuzzyCompare(slow.inMs, 2 * d.inMs, 2);
    }

    // Profile per transition and direction
    function test_role_for() {
        compare(Motion.roleFor("idle", "compact", true), "grow");
        compare(Motion.roleFor("expanded", "compact", false), "shrink");
        compare(Motion.roleFor("compact", "hud", true), "hudInOut");
        compare(Motion.roleFor("hud", "minimal", false), "hudInOut");
    }

    // The fitted curve really drives a Qt Quick animation: it overshoots like the spring and
    // lands exactly on the target.
    QtObject {
        id: probe
        property real value: 0
        property real peak: 0
        onValueChanged: peak = Math.max(peak, value)
    }
    NumberAnimation {
        id: anim
        target: probe
        property: "value"
    }

    function test_number_animation_plays_curve() {
        const c = Motion.roleCurve("grow", 0, Motion.options({ factor: 0.5 }));
        probe.value = 0;
        probe.peak = 0;
        anim.easing.bezierCurve = c.points;
        compare(anim.easing.type, Easing.BezierSpline);
        anim.from = 0;
        anim.to = 100;
        anim.duration = c.duration;
        anim.start();
        tryVerify(() => !anim.running, 3000);
        compare(probe.value, 100);
        verify(probe.peak > 101.5 && probe.peak < 106, "overshoot " + probe.peak);
    }
}
