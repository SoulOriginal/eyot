// SPDX-License-Identifier: GPL-3.0-or-later
//
// The island on a panel widget's anchor: which anchor a screen follows,
// the anchored placement, the surface's left margin, the shapes' centres in the view, and the
// widget's own helpers (plasmoid/contents/ui/anchor.mjs). Run with qmltestrunner -platform offscreen.
import QtQuick
import QtTest
import "../../qml/views/placement.mjs" as Placement
import "../../qml/views/layout.mjs" as Layout
import "../../qml/logic/tokens.mjs" as Tokens
import "../../plasmoid/contents/ui/anchor.mjs" as Widget

TestCase {
    name: "PanelAnchor"

    readonly property var screenA: ({ x: 0, y: 0, width: 1920, height: 1200 })
    readonly property var screenB: ({ x: 1920, y: 0, width: 2560, height: 1440 })

    function anchor(extra) {
        return Object.assign({ key: ":1.5/12", id: "12", owner: ":1.5", serial: 1, screen: "Virtual-1",
                               screenX: 0, screenY: 0, screenWidth: 1920, screenHeight: 1200,
                               x: 1500, y: 4, width: 120, height: 26, thickness: 34, edge: "top",
                               floating: false }, extra || {});
    }

    // ---- which anchor a screen follows -------------------------------------------------------
    function test_anchor_for_screen_by_name_newest_first() {
        const a = anchor({ serial: 1, x: 100 });
        const b = anchor({ serial: 2, x: 900 });
        const other = anchor({ serial: 3, screen: "HDMI-A-1", screenX: 1920, screenWidth: 2560, screenHeight: 1440 });
        compare(Placement.anchorFor([a, b, other], "Virtual-1", screenA).x, 900, "the newest of the screen");
        compare(Placement.anchorFor([a, b, other], "HDMI-A-1", screenB).serial, 3);
        compare(Placement.anchorFor([a, b], "DP-2", screenB), null, "no anchor on another screen");
        compare(Placement.anchorFor([], "Virtual-1", screenA), null);
        compare(Placement.anchorFor(undefined, "Virtual-1", screenA), null);
    }

    function test_anchor_for_screen_by_geometry_without_names() {
        const a = anchor({ screen: "" });
        compare(Placement.anchorFor([a], "Virtual-1", screenA).x, 1500);
        compare(Placement.anchorFor([a], "", screenA).x, 1500);
        compare(Placement.anchorFor([a], "Virtual-1", screenB), null);
        compare(Placement.anchorFor([anchor({ screen: "", screenWidth: 0 })], "", screenA), null,
                "no geometry, no name: not matched");
    }

    // ---- the anchored placement --------------------------------------------------------------
    function test_anchored_in_a_top_panel() {
        const p = Placement.resolve({ mode: "screen-top" }, null, screenA, anchor());
        compare(p.mode, "anchored");
        compare(p.active, true);
        compare(p.source, "anchor");
        compare(p.exclusiveZone, -1);
        compare(p.thickness, 34);
        compare(p.bandTop, 0, "the band is centred on the widget: 4 + 13 - 17");
        compare(p.centreX, 1560);
        compare(p.reason, "");
        // in-top-panel with a probe answer: the anchor wins
        const probe = { ok: true, panels: [{ location: "top", thickness: 44, screen: screenA }] };
        compare(Placement.resolve({ mode: "in-top-panel" }, probe, screenA, anchor()).thickness, 34);
    }

    function test_anchored_floating_panel_and_unknown_thickness() {
        // a floating panel 8 px from the edge: the widget's middle is the band's middle
        const f = Placement.resolve({}, null, screenA, anchor({ y: 12, height: 26, thickness: 34, floating: true }));
        compare(f.bandTop, 8);
        // thickness 0: the widget's height, at least 16
        const t = Placement.resolve({}, null, screenA, anchor({ thickness: 0, height: 30, y: 2 }));
        compare(t.thickness, 30);
        compare(t.bandTop, 2);
        compare(Placement.resolve({}, null, screenA, anchor({ thickness: 0, height: 10, y: 0 })).thickness, 16);
        compare(Placement.resolve({}, null, screenA, anchor({ thickness: 900 })).thickness, Placement.MAX_THICKNESS);
        compare(Placement.resolve({}, null, screenA, anchor({ y: 0, height: 10, thickness: 40 })).bandTop, 0,
                "never above the screen");
    }

    function test_anchor_not_followed() {
        // off: the configured mode, nothing else
        const off = Placement.resolve({ mode: "screen-top", followAnchor: false }, null, screenA, anchor());
        compare(off.mode, "screen-top");
        compare(off.active, false);
        compare(off.centreX, -1);
        compare(off.reason, "");
        // a bottom panel: kept, not followed; Diagnostics says why
        const bottom = Placement.resolve({ mode: "screen-top" }, null, screenA, anchor({ edge: "bottom" }));
        compare(bottom.active, false);
        compare(bottom.centreX, -1);
        verify(bottom.reason.indexOf("not in a top panel") >= 0);
        // ... and in-top-panel still works from the probe
        const probe = { ok: true, panels: [{ location: "top", thickness: 30, screen: screenA }] };
        const p = Placement.resolve({ mode: "in-top-panel" }, probe, screenA, anchor({ edge: "left" }));
        compare(p.source, "auto");
        compare(p.thickness, 30);
        compare(p.centreX, -1);
        // the anchor goes: back to the mode
        compare(Placement.resolve({ mode: "in-top-panel", panelThickness: 28 }, null, screenA, null).source, "manual");
        compare(Placement.resolve({}, null, screenA, anchor({ width: 0 })).active, false);
    }

    function test_follow_anchor_setting() {
        compare(Placement.settings(undefined).followAnchor, true, "on by default");
        compare(Placement.settings({ followAnchor: false }).followAnchor, false);
        compare(Placement.settings({ followAnchor: "no" }).followAnchor, true, "only false turns it off");
    }

    function test_fitted_tokens_on_an_anchor() {
        const t = Placement.fitTokens(Tokens.defaultTokens("three-part"), Placement.resolve({}, null, screenA,
                                                                                         anchor({ y: 12, floating: true })));
        compare(t.shape.attached, false);
        verify(t.shape.height <= 30, "fits 34 - 2 * 2");
        compare(t.shape.topMargin, 8 + Math.floor((34 - t.shape.height) / 2));
    }

    // ---- the surface's left margin -----------------------------------------------------------
    function test_surface_left() {
        compare(Placement.surfaceLeft(-1, 600, 1920), -1, "no anchor: centred by the compositor");
        compare(Placement.surfaceLeft(960, 600, 1920), 660);
        compare(Placement.surfaceLeft(1560, 600, 1920), 1260);
        compare(Placement.surfaceLeft(1800, 600, 1920), 1320, "clamped to the right edge");
        compare(Placement.surfaceLeft(40, 600, 1920), 0, "clamped to the left edge");
        compare(Placement.surfaceLeft(500, 2000, 1920), 0, "wider than the screen");
    }

    // ---- shapes inside the surface ----------------------------------------------------------
    function test_shape_centre() {
        compare(Layout.shapeCentre(600, 120, -1), 300, "no anchor: the middle");
        compare(Layout.shapeCentre(600, 120, 300), 300);
        compare(Layout.shapeCentre(600, 120, 520), 520, "the pill sits on the anchor");
        compare(Layout.shapeCentre(600, 400, 520), 400, "a card is kept inside the surface");
        compare(Layout.shapeCentre(600, 120, 20), 60);
        compare(Layout.shapeCentre(600, 800, 520), 400, "wider than the surface: starts at its left edge");
    }

    // near a surface edge the island moves towards the middle until its shadow and circles fit
    // too, instead of being narrowed
    function test_shape_centre_keeps_room_beside() {
        compare(Layout.shapeCentre(600, 120, 20, 0, { left: 10, right: 10 }), 70);
        compare(Layout.shapeCentre(600, 120, 20, 0, { left: 10 + 40, right: 10 }), 110, "a left circle pushes it further");
        compare(Layout.shapeCentre(600, 120, 590, 0, { left: 10, right: 50 }), 490);
        compare(Layout.shapeCentre(600, 120, 300, 0, { left: 10, right: 50 }), 300, "away from the edges nothing moves");
        compare(Layout.shapeCentre(600, 120, -1, 0, { left: 100, right: 0 }), 300, "a centred island never moves");
        compare(Layout.shapeCentre(600, 580, 300, 0, { left: 20, right: 20 }), 300, "too wide: centred, inside");
        const st = { shadow: { color: "#000", blur: 10, offsetY: 4 }, minimal: { gap: 6 } };
        compare(JSON.stringify(Layout.besideReach(st, [])), JSON.stringify({ left: 14, right: 14 }));
        compare(JSON.stringify(Layout.besideReach(st, [{ side: 1, w: 30 }, { side: -1, w: 30, travel: 0.5 }])),
                JSON.stringify({ left: 14 + 18, right: 14 + 36 }));
    }

    function test_room_on_an_anchor_is_the_whole_surface() {
        const st = { shadow: { color: "#000", blur: 10, offsetY: 4 }, minimal: { gap: 6, maxWidth: 44 } };
        compare(Layout.mainRoom(st, 600, -1, 1), 2 * Math.floor(300 - 14 - 50), "centred: the tighter side");
        compare(Layout.mainRoom(st, 600, 40, 1), 600 - 28 - 50, "on an anchor by the edge: not narrowed");
        compare(Layout.mainRoom(st, 600, 40, 2), 600 - 28 - 100);
    }

    function test_rest_rects_follow_the_anchor() {
        const st = { shape: { topMargin: 4, height: 28 }, minimal: { size: 24, gap: 6 } };
        const middle = Layout.restRects(st, 600, { w: 120, h: 28, r: 14 }, [{ side: 1, w: 24 }]);
        compare(middle[0].x, 240);
        const moved = Layout.restRects(st, 600, { w: 120, h: 28, r: 14 }, [{ side: 1, w: 24 }], 500);
        compare(moved[0].x, 440);
        compare(moved[1].x, 440 + 120 + 6, "the circle keeps its gap to the pill");
        compare(Layout.restRects(st, 600, { w: 120, h: 28, r: 14 }, [], -1)[0].x, 240);
    }

    // ---- the widget's helpers ----------------------------------------------------------------
    function test_widget_anchor() {
        const a = Widget.anchor({ global: { x: 2420.4, y: 3 }, width: 132, height: 28,
                                  screen: { x: 1920, y: 0, width: 2560, height: 1440 },
                                  screenName: "HDMI-A-1", location: 3, thickness: 34, floating: false });
        compare(a, { screen: "HDMI-A-1", screenX: 1920, screenY: 0, screenWidth: 2560, screenHeight: 1440,
                     x: 500, y: 3, width: 132, height: 28, thickness: 34, edge: "top", floating: false });
        compare(Widget.anchor({ global: { x: 0, y: 0 }, width: 10, height: 10, screen: screenA, location: 1 }), null,
                "on the desktop: no anchor");
        compare(Widget.anchor({ global: { x: 0, y: 0 }, width: 0, height: 10, screen: screenA, location: 3 }), null);
        compare(Widget.anchor({ global: { x: 0, y: 0 }, width: 30, height: 200, screen: screenA, location: 5 }).thickness,
                30, "a vertical panel without thickness: the widget's width");
        compare(Widget.edgeOf(4), "bottom");
        compare(Widget.edgeOf(0), "");
        compare(Widget.key(null), "");
        verify(Widget.key(Widget.anchor({ global: { x: 1, y: 0 }, width: 9, height: 9, screen: screenA, location: 3 }))
               !== Widget.key(Widget.anchor({ global: { x: 2, y: 0 }, width: 9, height: 9, screen: screenA, location: 3 })));
    }

    function test_widget_rest_width() {
        compare(Widget.restWidth({ RestWidth: 132 }, 90, 18), 132);
        compare(Widget.restWidth({ RestWidth: { value: 140 } }, 90, 18), 140, "wrapped numbers");
        compare(Widget.restWidth({ RestWidth: 4 }, 90, 18), 18, "at least the minimum");
        compare(Widget.restWidth({ RestWidth: 0 }, 90, 18), 90, "unknown: the fallback");
        compare(Widget.restWidth(null, 90, 18), 90);
        compare(Widget.flag({ Hidden: true }, "Hidden"), true);
        compare(Widget.flag({ Hidden: { value: true } }, "Hidden"), true);
        compare(Widget.flag({}, "Hidden"), false);
    }
}
