// SPDX-License-Identifier: GPL-3.0-or-later
//
// Animation styles: off, simple, smooth and expressive as a layer
// over the spring profiles. Run with qmltestrunner -platform offscreen.
import QtQuick
import QtTest
import "../../qml/logic/motion/motion.mjs" as Motion

TestCase {
    name: "MotionStyles"

    readonly property var tokens: ({ contentScale: 0.92, contentBlur: 12, contentDelay: 0.08, contentOutTimeScale: 0.5 })

    function test_names_and_default() {
        compare(Motion.STYLES, ["off", "simple", "smooth", "expressive"]);
        compare(Motion.DEFAULT_STYLE, "expressive");
        compare(Motion.styleName("smooth"), "smooth");
        compare(Motion.styleName("wobbly"), "expressive", "an unknown style is the default");
        compare(Motion.styleName(undefined), "expressive");
        compare(Motion.options().style, "expressive", "no setting keeps every effect (no regression)");
    }

    // Off is instant, like Plasma's factor 0
    function test_off_is_instant() {
        const o = Motion.options({ style: "off", factor: 1 });
        compare(o.factor, 0);
        verify(Motion.roleCurve("grow", 0, o).instant);
        const d = Motion.dissolve(tokens, o);
        compare(d.inMs, 0);
        compare(d.outMs, 0);
        compare(d.delayMs, 0);
        const f = o.features;
        verify(!f.goo && !f.cues && !f.shared && !f.bounce);
    }

    // Simple — one plain curve, no bounce, a cross-fade without scale or blur, no goo, no cues
    function test_simple() {
        const o = Motion.options({ style: "simple" });
        compare(o.factor, 1);
        verify(!o.overshoot);
        for (const role of ["grow", "shrink", "content", "hudInOut", "hudValue", "hover", "split"]) {
            const p = Motion.profile(role, o);
            compare(p.name, "simple", role);
            compare(p.bounce, 0, role);
            compare(p.duration, Motion.SIMPLE_SPRING.duration, role);
        }
        const grow = Motion.roleCurve("grow", 0, o);
        verify(!grow.instant);
        verify(grow.duration < Motion.roleCurve("grow", 0, Motion.options()).duration, "brisker than bouncy");
        const d = Motion.dissolve(tokens, o);
        compare(d.scale, 1);
        compare(d.blur, 0);
        compare(d.delayMs, 0, "a cross-fade: both at once");
        compare(d.outMs, d.inMs);
        const f = o.features;
        verify(!f.goo && !f.stretch && !f.cues && !f.dissolveScale && !f.dissolveBlur && !f.staggered);
        verify(f.shared, "the icon still moves into the card");
    }

    // Smooth — the profiles without bounce, the staggered dissolve as opacity only
    function test_smooth() {
        const o = Motion.options({ style: "smooth" });
        verify(!o.overshoot);
        compare(Motion.profile("grow", o).name, "bouncy", "the named profiles stay");
        compare(Motion.profile("grow", o).bounce, 0, "but without bounce");
        compare(Motion.profile("hover", o).bounce, 0);
        const d = Motion.dissolve(tokens, o);
        compare(d.scale, 1);
        compare(d.blur, 0);
        compare(d.delayMs, 80);
        verify(d.outMs < d.inMs, "outgoing content leaves faster");
        const f = o.features;
        verify(!f.goo && !f.stretch && !f.bounce);
        verify(f.cues && f.shared && f.staggered);
    }

    // Expressive — every profile at full strength
    function test_expressive() {
        const o = Motion.options({ style: "expressive" });
        verify(o.overshoot);
        compare(Motion.profile("grow", o).bounce, 0.3);
        const d = Motion.dissolve(tokens, o);
        compare(d.scale, 0.92);
        compare(d.blur, 12);
        compare(d.delayMs, 80);
        const f = o.features;
        verify(f.bounce && f.goo && f.stretch && f.cues && f.shared && f.staggered && f.dissolveScale && f.dissolveBlur);
    }

    // The other switches still apply on top of a style
    function test_switches_on_top_of_styles() {
        verify(!Motion.options({ style: "expressive", overshoot: false }).overshoot, "no overshoot wins");
        compare(Motion.options({ style: "expressive", reduce: true }).factor, 0);
        compare(Motion.options({ style: "smooth", enabled: false }).factor, 0);
        compare(Motion.options({ style: "simple", factor: 0 }).factor, 0, "Plasma's factor 0 wins");
        compare(Motion.options({ style: "smooth", factor: 2 }).factor, 2, "Plasma's speed scales every style");
        const slow = Motion.roleCurve("grow", 0, Motion.options({ style: "simple", factor: 2 }));
        const one = Motion.roleCurve("grow", 0, Motion.options({ style: "simple", factor: 1 }));
        verify(Math.abs(slow.duration - one.duration * 2) <= 1, slow.duration + " vs " + one.duration);
    }

    function test_preset_springs_do_not_override_simple() {
        const o = Motion.options({ style: "simple", springs: { bouncy: { duration: 0.9, bounce: 0.4 } },
                                   roles: { grow: "bouncy" } });
        compare(Motion.profile("grow", o).name, "simple");
        compare(Motion.profile("grow", o).bounce, 0);
    }

    function test_dissolve_tokens_are_clamped() {
        const d = Motion.dissolve({ contentScale: 0.1, contentBlur: 500 }, Motion.options());
        compare(d.scale, 0.5);
        compare(d.blur, 64);
        const plain = Motion.dissolve({}, Motion.options());
        compare(plain.scale, 0.92, "built-in defaults when the tokens are missing");
        compare(plain.blur, 12);
    }
}
