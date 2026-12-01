// SPDX-License-Identifier: GPL-3.0-or-later
//
// Placement of the island on its screen: settings, the choice of
// the top panel from what the host read from the shell, and the tokens fitted into the panel's
// band. Run with qmltestrunner -platform offscreen.
import QtQuick
import QtTest
import "../../qml/views/placement.mjs" as Placement
import "../../qml/logic/tokens.mjs" as Tokens

TestCase {
    name: "LooksPlacement"

    readonly property var screenA: ({ x: 0, y: 0, width: 1920, height: 1200 })
    readonly property var screenB: ({ x: 1920, y: 0, width: 2560, height: 1440 })

    function panel(location, thickness, screen, extra) {
        return Object.assign({ location: location, thickness: thickness, floating: false, hiding: "none",
                               screen: screen }, extra || {});
    }

    // ---- settings ----------------------------------------------------------------------------
    function test_settings_defaults_and_bad_values() {
        compare(Placement.settings(undefined), { mode: "screen-top", panelThickness: "auto", panelInset: 2,
                                               followAnchor: true });
        compare(Placement.settings({ mode: "in-top-panel", panelThickness: 30, panelInset: 3 }),
                { mode: "in-top-panel", panelThickness: 30, panelInset: 3, followAnchor: true });
        const bad = Placement.settings({ mode: "sideways", panelThickness: 3, panelInset: 40 });
        compare(bad.mode, "screen-top");
        compare(bad.panelThickness, "auto", "a thickness out of range means auto");
        compare(bad.panelInset, 2);
        compare(Placement.settings({ panelThickness: 31.6 }).panelThickness, 32, "rounded to whole pixels");
    }

    // ---- choosing the panel ------------------------------------------------------------------
    function test_top_panel_of_the_screen() {
        const panels = [panel("bottom", 80, screenA, { floating: true }), panel("top", 34, screenA),
                        panel("top", 44, screenB)];
        compare(Placement.topPanel(panels, screenA).thickness, 34);
        compare(Placement.topPanel(panels, screenA).bandTop, 0);
        compare(Placement.topPanel(panels, screenB).thickness, 44);
        compare(Placement.topPanel(panels, { x: 0, y: 1200, width: 1920, height: 1080 }), null,
                "a screen without a top panel");
        compare(Placement.topPanel([panel("bottom", 40, screenA)], screenA), null, "bottom panels do not count");
        // geometry given as an array, as some callers pass it
        compare(Placement.topPanel([panel("top", 30, [0, 0, 1920, 1200])], screenA).thickness, 30);
    }

    function test_thickest_top_panel_and_floating_gap() {
        const panels = [panel("top", 28, screenA), panel("top", 36, screenA, { floating: true })];
        const p = Placement.topPanel(panels, screenA);
        compare(p.thickness, 36);
        verify(p.floating);
        compare(p.bandTop, Placement.FLOATING_GAP, "a floating panel sits below its gap");
    }

    function test_qt_sequences_are_accepted() {
        // the host hands over a QVariantList: a sequence, not a JS array
        const seq = { length: 1, 0: panel("top", 32, screenA) };
        compare(Placement.topPanel(seq, screenA).thickness, 32);
    }

    // ---- resolving ---------------------------------------------------------------------------
    function test_screen_top_is_the_default() {
        const r = Placement.resolve({}, { ok: true, panels: [panel("top", 34, screenA)] }, screenA);
        compare(r.mode, "screen-top");
        verify(!r.active);
        compare(r.exclusiveZone, 0);
    }

    function test_in_top_panel_auto() {
        const r = Placement.resolve({ mode: "in-top-panel" }, { ok: true, panels: [panel("top", 34, screenA)] }, screenA);
        verify(r.active);
        compare(r.thickness, 34);
        compare(r.bandTop, 0);
        compare(r.exclusiveZone, -1);
        compare(r.source, "auto");
        compare(r.reason, "");
    }

    function test_in_top_panel_without_panel_falls_back() {
        const none = Placement.resolve({ mode: "in-top-panel" }, { ok: true, panels: [panel("bottom", 44, screenA)] }, screenA);
        verify(!none.active);
        compare(none.exclusiveZone, 0, "without a top panel the island stays below the panels");
        compare(none.reason, "no top panel on this screen");
        const refused = Placement.resolve({ mode: "in-top-panel" }, { ok: false, error: "Widgets are locked" }, screenA);
        verify(!refused.active);
        verify(refused.reason.indexOf("Widgets are locked") >= 0);
        const pending = Placement.resolve({ mode: "in-top-panel" }, { ok: false, pending: true, error: "" }, screenA);
        verify(!pending.active);
        compare(pending.reason, "", "nothing to report before the first answer");
        const none2 = Placement.resolve({ mode: "in-top-panel" }, { ok: false, error: "" }, screenA);
        verify(none2.reason.indexOf("could not be read") >= 0);
    }

    function test_manual_thickness_needs_no_probe() {
        const r = Placement.resolve({ mode: "in-top-panel", panelThickness: 30 }, null, screenA);
        verify(r.active);
        compare(r.thickness, 30);
        compare(r.source, "manual");
        compare(r.exclusiveZone, -1);
    }

    // ---- fitted tokens -----------------------------------------------------------------------
    function test_fit_three_part_into_34() {
        const t = Tokens.defaultTokens("three-part");
        const p = Placement.resolve({ mode: "in-top-panel" }, { ok: true, panels: [panel("top", 34, screenA)] }, screenA);
        const f = Placement.fitTokens(t, p);
        compare(f.shape.height, 30, "34 - 2 x 2 inset");
        compare(f.shape.radius, 15, "a pill stays a pill");
        compare(f.shape.topMargin, 2, "centred in the band");
        compare(f.shape.topMargin * 2 + f.shape.height, 34);
        compare(f.minimal.size, 30);
        compare(f.minimal.maxWidth, 38, "the oval keeps its extra width");
        compare(t.shape.height, 34, "the input is not changed");
        compare(f.expanded.radius, t.expanded.radius, "cards are unchanged");
        compare(f.expanded.maxHeight, t.expanded.maxHeight);
    }

    function test_fit_keeps_a_lower_pill() {
        const t = Tokens.defaultTokens("three-part");
        t.shape.height = 24;
        t.shape.radius = 12;
        const f = Placement.fitTokens(t, { active: true, thickness: 34, bandTop: 0, inset: 2 });
        compare(f.shape.height, 24, "a pill lower than the panel is not stretched");
        compare(f.shape.topMargin, 5);
        compare(f.shape.radius, 12);
    }

    function test_fit_square_radius_and_attached() {
        const t = Tokens.defaultTokens("classic");
        t.shape.radius = 8;
        t.shape.attached = true;
        t.shape.topMargin = 0;
        const f = Placement.fitTokens(t, { active: true, thickness: 28, bandTop: 0, inset: 2 });
        compare(f.shape.height, 24);
        compare(f.shape.radius, 8, "a smaller radius is kept");
        verify(!f.shape.attached, "attached makes no sense inside a panel");
        compare(f.shape.topMargin, 2);
    }

    function test_fit_thin_panel_shrinks_icons_and_text() {
        const t = Tokens.defaultTokens("classic");
        const f = Placement.fitTokens(t, { active: true, thickness: 24, bandTop: 0, inset: 2 });
        compare(f.shape.height, 20);
        compare(f.shape.contentInset, 3, "icons keep at least 14 px");
        verify(f.shape.height - 2 * f.shape.contentInset >= Placement.MIN_ICON);
        compare(f.threePart.timeSize, 12, "60 % of the pill");
        verify(f.media.eqMaxHeight <= f.shape.height - 2 * f.shape.contentInset);
        const tiny = Placement.fitTokens(t, { active: true, thickness: 16, bandTop: 0, inset: 2 });
        compare(tiny.shape.height, Placement.MIN_PILL, "never below the minimum pill");
        compare(tiny.shape.topMargin, 0);
    }

    function test_fit_floating_band() {
        const t = Tokens.defaultTokens("three-part");
        const f = Placement.fitTokens(t, { active: true, thickness: 40, bandTop: 8, inset: 2 });
        compare(f.shape.height, 34);
        compare(f.shape.topMargin, 8 + 3);
    }

    function test_inactive_placement_returns_the_same_tokens() {
        const t = Tokens.defaultTokens("glass");
        verify(Placement.fitTokens(t, { active: false }) === t);
        verify(Placement.fitTokens(t, null) === t);
    }
}
