// SPDX-License-Identifier: GPL-3.0-or-later
//
// Target sizes from the preset tokens.

import QtQuick
import QtTest

import "../../qml/logic/layout.mjs" as L
import "../../qml/logic/tokens.mjs" as T
import "../../qml/logic/engine.mjs" as E
import "fixtures.mjs" as F

TestCase {
    name: "Layout"

    readonly property real t0: F.T0
    readonly property var classic: T.defaultTokens("classic")
    readonly property var threePart: T.defaultTokens("three-part")
    readonly property var glass: T.defaultTokens("glass")

    function content(patch) {
        return Object.assign({
            title: "", subtitle: "", compactSubtitle: true, kind: "generic", progress: -1,
            leading: { type: "glyph", value: "dot" }, trailing: { type: "none", value: null },
            minimal: { type: "glyph", value: "dot" }
        }, patch || {});
    }

    function present(props, preset, envPatch) {
        let w = F.world({ preset: preset || "classic", env: Object.assign({ screenWidth: 1920 }, envPatch || {}) });
        if (props) w = F.step(E.apiShow(w, props, F.ALICE, t0));
        return E.present(w, t0, F.measure);
    }

    // Pill heights and radii per preset (shape.radius "pill" = height / 2).
    function test_pill_heights_and_radii() {
        compare(classic.shape.height, 37);
        compare(classic.shape.radius, 18.5);
        compare(threePart.shape.height, 34);
        compare(threePart.shape.radius, 17);
        compare(glass.shape.height, 36);
        compare(glass.shape.radius, 18);
        compare(glass.shape.topMargin, 8);
        const p = present({ id: "a", title: "A" });
        compare(p.main.height, 37);
        compare(p.main.radius, 18.5);
        compare(p.main.topMargin, 6);
    }

    // Widths are even integers (exact centring) and quantised by compact.widthStep.
    function test_G3_even_and_quantised() {
        for (let n = 0; n < 40; n++) {
            const c = content({ title: "x".repeat(n) });
            const t = L.compactTarget(c, classic, F.measure, {}, t0);
            compare(t.width % 2, 0, "width for title length " + n);
            compare(t.width % 8 === 0 || t.width === classic.compact.maxWidth, true);
            verify(t.width <= 360);
        }
        compare(L.quantise(129, 8, 360), 136);
        compare(L.quantise(361, 8, 359), 358);               // capped, then even
        compare(L.even(17), 18);
    }

    // Compact width: 2·paddingX + leading + partGap + trailing, each part ≥ partMinWidth.
    function test_compact_width_rule() {
        const empty = L.compactTarget(content(), classic, F.measure, {}, t0);
        // 2·12 + 52 + 8 + 52 = 136
        compare(empty.width, 136);
        compare(empty.parts.leading, 52);
        const titled = L.compactTarget(content({ title: "Backup running" }), classic, F.measure, {}, t0);
        // leading = 25 (slot) + 8 + 14·7 = 131 → 24 + 131 + 8 + 52 = 215 → 216
        compare(titled.parts.leading, 131);
        compare(titled.width, 216);
    }

    function test_compact_subtitle_only_when_it_fits_and_not_private() {
        const c = content({ title: "Song", subtitle: "Artist" });
        const withSub = L.compactTarget(c, classic, F.measure, {}, t0);
        verify(withSub.parts.showSubtitle);
        const priv = L.compactTarget(content({ title: "Song", subtitle: "Artist", compactSubtitle: false }),
                                     classic, F.measure, {}, t0);
        verify(!priv.parts.showSubtitle);
        verify(priv.width < withSub.width);
        const long = L.compactTarget(content({ title: "Song", subtitle: "x".repeat(60) }), classic, F.measure, {}, t0);
        verify(!long.parts.showSubtitle);                      // dropped before the title is elided
        compare(long.width, L.compactTarget(content({ title: "Song" }), classic, F.measure, {}, t0).width);
    }

    function test_compact_max_width_elides_title() {
        const t = L.compactTarget(content({ title: "y".repeat(200) }), classic, F.measure, {}, t0);
        compare(t.width, 360);
        verify(t.parts.titleWidth > 0 && t.parts.titleWidth < 200 * 7);
        compare(t.parts.leading + t.parts.trailing + 2 * 12 + 8, 360);
    }

    // With a centre (clock or gap) both parts take the wider part's width.
    function test_compact_center_mirrors_parts() {
        const t = L.compactTarget(content({ title: "Hello" }), threePart, F.measure,
                                  { clock: { timeText: "12:34" } }, t0, "clock");
        compare(t.parts.leading, t.parts.trailing);
        compare(t.parts.center, 35);
        const g = L.compactTarget(content({ title: "Hello" }), classic, F.measure, {}, t0, "gap");
        compare(g.parts.center, 0);                            // compact.centerGap defaults to 0
        verify(t.width <= threePart.compact.maxWidth);
    }

    // A running countdown does not change the width every second (tabular template), so
    // text-only changes never start a shape transition.
    function test_countdown_width_stable() {
        const target = t0 + 25 * 60000;
        const widths = [];
        for (let s = 0; s < 120; s += 7) {
            const c = content({ trailing: { type: "countdown", value: target } });
            widths.push(L.compactTarget(c, classic, F.measure, {}, t0 + s * 1000).width);
        }
        for (let i = 1; i < widths.length; i++) compare(widths[i], widths[0]);
        const long = content({ trailing: { type: "countdown", value: t0 + 2 * 3600000 } });
        verify(L.slotWidth(long.trailing, classic, F.measure, t0) > L.slotWidth({ type: "countdown", value: target },
                                                                                  classic, F.measure, t0));
    }

    // HUD width; other transients use their compact composition.
    function test_hud_width() {
        const bar = L.hudTarget(content({ kind: "hud", progress: 0.4 }), classic, F.measure, {}, t0);
        compare(bar.width, 200);
        const text = L.hudTarget(content({ kind: "status", title: "Do Not Disturb on" }), classic, F.measure, {}, t0);
        verify(text.width !== 200);
        compare(text.width % 2, 0);
    }

    // Circle: minimal.size square, oval up to minimal.maxWidth for wider content.
    function test_circle_sizes() {
        let t = L.circleTarget(content(), classic, F.measure, t0);
        compare(t.width, 37);
        compare(t.height, 37);
        compare(t.radius, 18.5);
        t = L.circleTarget(content({ minimal: { type: "text", value: "1234" } }), classic, F.measure, t0);
        verify(t.width > 37 && t.width <= 45);
        t = L.circleTarget(content({ minimal: { type: "text", value: "a long label" } }), classic, F.measure, t0);
        compare(t.width, 45);
        t = L.circleTarget(content({ minimal: { type: "countdown", value: t0 + 25 * 60000 } }), threePart, F.measure, t0);
        verify(t.width >= 34 && t.width <= 42);
    }

    // Circles sit minimal.gap from the pill, the first on the right, the second on the left.
    function test_circle_positions() {
        let w = F.world({ settingsPatch: { queue: { maxCircles: 2 } } });
        w = F.step(E.apiShow(w, { id: "a" }, F.ALICE, t0));
        w = F.step(E.apiShow(w, { id: "b" }, F.ALICE, t0 + 1));
        w = F.step(E.apiShow(w, { id: "c" }, F.ALICE, t0 + 2));
        const p = E.present(w, t0 + 3, F.measure);
        compare(p.circles.length, 2);
        compare(p.circles[0].offset, p.main.width / 2 + 6 + p.circles[0].width / 2);
        compare(p.circles[1].offset, -(p.main.width / 2 + 6 + p.circles[1].width / 2));
    }

    // Card: width min(expanded.width, screenWidth − 2·screenMargin); height clamped 84–160.
    function test_card_width_and_height_clamp() {
        compare(L.cardWidth(classic, { screenWidth: 1920 }), 408);
        compare(L.cardWidth(classic, { screenWidth: 400 }), 378);
        compare(L.cardWidth(classic, { screenWidth: 401 }), 378);   // even
        const small = L.cardTarget({ type: "activity", layout: "standard", regions: { center: [{ type: "text", role: "title" }],
                                     bottom: [], leading: [], trailing: [] }, actions: [] }, classic, F.measure, {});
        compare(small.height, 84);
        const body = { type: "text", role: "body", value: "word ".repeat(200) };
        const big = L.cardTarget({ type: "activity", layout: "standard", regions: { center: [], bottom: [body],
                                   leading: [], trailing: [] }, actions: [{ id: "a" }] }, classic, F.measure, {});
        compare(big.height, 160);
        verify(big.contentHeight > 160);
        compare(big.radius, 42);
        compare(big.innerRadius, 42 - 14);                     // Concentric radius
        const g = L.cardTarget({ type: "idle", timers: [5] }, glass, F.measure, {});
        compare(g.radius, 30);
    }

    function test_card_actions_grow_the_card() {
        const base = { type: "activity", layout: "standard", regions: { center: [{ type: "text", role: "title" },
                       { type: "text", role: "subtitle" }], bottom: [{ type: "text", role: "body", value: "two words" }],
                       leading: [], trailing: [] }, actions: [] };
        const a = L.cardTarget(base, classic, F.measure, {});
        const b = L.cardTarget(Object.assign({}, base, { actions: [{ id: "x" }] }), classic, F.measure, {});
        verify(b.height > a.height);
    }

    // Idle shapes.
    function test_idle_targets() {
        const env = { clock: { timeText: "09:41", dateText: "Tue, 2 June" } };
        const hidden = L.idleTarget(classic, F.measure, env);
        compare(hidden.width, 0);
        verify(!hidden.visible);
        const pillTokens = T.finalize(T.applyTokens(T.builtinFlat("classic"), { idle: { mode: "pill" } }, []));
        compare(L.idleTarget(pillTokens, F.measure, env).width, 120);
        const clock = L.idleTarget(glass, F.measure, env);
        compare(clock.width, L.quantise(2 * 14 + 35, 8, 0));
        const three = L.idleTarget(threePart, F.measure, env);
        compare(three.parts.leading, three.parts.trailing);   // mirrorWidths keeps the time centred
        compare(three.parts.center, 35);
    }

    // Attached removes the top margin and squares the top corners.
    function test_G4_attached() {
        const t = T.resolveTokens("classic", {}, { shape: { attached: true } }, null).tokens;
        compare(t.shape.topMargin, 0);
        let w = F.world({ tokens: t });
        w = F.step(E.apiShow(w, { id: "a" }, F.ALICE, t0));
        const p = E.present(w, t0, F.measure);
        compare(p.main.topMargin, 0);
        verify(p.main.squareTop);
    }

    // Constant surface size with the overshoot reserve and the screen parity.
    function test_G2_surface_size() {
        const s = L.surfaceSize(classic, 1920);
        // max(408, 360 + 2·(6 + 45)) = 462 → ceil(1.06·462) = 490
        compare(s.width, 490);
        compare(s.width % 2, 1920 % 2);
        // 6 + ceil(1.06 · (max(160, 37) + 6 + 5·30 + 12)) = 6 + 348: the longest menu fits below
        // the tallest card
        compare(s.height, 354);
        const odd = L.surfaceSize(classic, 1366 + 1);
        compare(odd.width % 2, 1);
        const g = L.surfaceSize(glass, 1920);
        verify(g.width > s.width);                             // the shadow extent is added
        compare(L.surfaceSize(classic, 300).width <= 300, true);
    }

    // Radii are clamped to min(width, height) / 2.
    function test_G5_radius_clamp() {
        const t = T.resolveTokens("classic", {}, { shape: { radius: 100 } }, null).tokens;
        compare(t.shape.radius, 18.5);
        const c = L.cardTarget({ type: "idle", timers: [] }, T.resolveTokens("classic", {}, { expanded: { radius: 120 } }, null).tokens,
                               F.measure, {});
        compare(c.radius, c.height / 2);
    }

    // The approximate measure is deterministic and role-aware.
    function test_approx_measure() {
        const m = L.approxMeasure(classic);
        compare(m("abc", "title"), Math.ceil(3 * 13 * 0.6));
        compare(m("abc", "subtitle"), Math.ceil(3 * 12 * 0.55));
        compare(L.fontSpec(classic, "time").pixelSize, 16);
    }
}
