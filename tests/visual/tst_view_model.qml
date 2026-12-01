// SPDX-License-Identifier: GPL-3.0-or-later
//
// The island view fed by the real model (qml/core/IslandModel): what the model presents is
// drawn — HUD transients and flashes (hud), the candidates card, the
// HUD in a card header — in every built-in preset and animation style. Run with
// qmltestrunner -platform offscreen.
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import "../../qml/core"
import "../../qml/views"
import "../../qml/logic/tokens.mjs" as T

TestCase {
    id: tc
    name: "ViewModel"
    width: 900
    height: 300
    when: windowShown

    readonly property double t0: new Date(2026, 10, 30, 14, 25, 0).getTime()
    property double fakeNow: t0

    Component {
        id: pair
        Item {
            id: host
            width: 900
            height: 300
            property string presetId: "classic"
            property string style: "expressive"
            readonly property alias model: model
            readonly property alias view: view
            IslandModel {
                id: model
                clock: () => tc.fakeNow
                tokens: T.defaultTokens(host.presetId)
                environment: ({ screenWidth: 1920 })
            }
            IslandView {
                id: view
                anchors.fill: parent
                presentation: model.presentation
                preset: model.tokens
                animationFactor: 0              // settle at once: the test looks at rest geometry
                animationStyle: host.style
                now: tc.t0
                screenWidth: 1920
            }
        }
    }

    function make(presetId, style) {
        return createTemporaryObject(pair, tc, { presetId: presetId, style: style || "expressive" });
    }

    // the main shape at rest, after the view applied the presentation (Qt.callLater)
    function mainRect(v) {
        return v.restRects.length > 0 ? v.restRects[0] : null;
    }

    function settle(v, view) {
        tryCompare(v, "shownView", view, 1000);
        wait(0);
    }

    function test_flash_and_hud_are_drawn_data() {
        const rows = [];
        for (const id of ["classic", "three-part", "glass", "clean"]) {
            for (const style of ["off", "simple", "smooth", "expressive"])
                rows.push({ tag: id + "/" + style, preset: id, style: style });
        }
        return rows;
    }

    function test_flash_and_hud_are_drawn(data) {
        const h = make(data.preset, data.style);
        const m = h.model, v = h.view;
        settle(v, "idle");
        // a built-in volume HUD (as the OSD source sends it): icon, bar, value as the title
        const hud = m.flash({ kind: "hud", mergeKey: "hud.volume", icon: "audio-volume-high", progress: 0.65,
                              title: "65" }, "builtin:osd");
        verify(hud !== "", "flash accepted: " + m.lastError);
        settle(v, "hud");
        let r = mainRect(v);
        verify(r !== null, "a HUD pill is drawn");
        verify(r.width >= 2 * r.height, "HUD width " + (r ? r.width : 0));
        verify(v.maskRects.length > 0, "the HUD takes input");
        // an external flash without a kind (a short text in the pill)
        m.end(hud, {}, "builtin:osd");
        const fl = m.flash({ title: "Copied to clipboard", icon: "edit-copy" }, ":1.42");
        verify(fl !== "", "flash accepted: " + m.lastError);
        settle(v, "hud");
        r = mainRect(v);
        verify(r !== null && r.width > r.height, "the flash pill is drawn");
    }

    // the same with animations running: the HUD pill grows in and stays drawn
    function test_flash_drawn_with_animations_data() {
        return [{ tag: "expressive", style: "expressive" }, { tag: "simple", style: "simple" }];
    }
    function test_flash_drawn_with_animations(data) {
        const h = make("classic", data.style);
        const m = h.model, v = h.view;
        v.animationFactor = 1;
        settle(v, "idle");
        m.flash({ kind: "hud", mergeKey: "hud.volume", icon: "audio-volume-high", progress: 0.65, title: "65" },
                "builtin:osd");
        settle(v, "hud");
        tryVerify(() => !v.transitioning, 3000);
        const shapes = v.shapeRects;
        verify(shapes.length > 0 && shapes[0].width >= 2 * shapes[0].height,
               "drawn: " + JSON.stringify(shapes));
    }

    // "+N more" opens the candidates card; a row chooses the activity
    function test_candidates_card() {
        const h = make("three-part");
        const m = h.model, v = h.view;
        m.show({ id: "a.one", title: "One", progress: 0.2 }, ":1.42");
        m.show({ id: "a.two", title: "Two", progress: 0.4 }, ":1.42");
        m.show({ id: "a.three", title: "Three", progress: 0.6 }, ":1.42");
        settle(v, "minimal");
        m.handleUser({ type: "click", button: "left", target: "pill", id: m.presentation.primary.id });
        settle(v, "expanded");
        m.handleUser({ type: "click", button: "left", target: "card", id: "", zone: "overflow" });
        tryVerify(() => m.presentation.listCard !== null && m.presentation.listCard !== undefined, 1000);
        wait(0);
        compare(m.presentation.listCard.length, 3);
        const r = mainRect(v);
        verify(r.height >= 3 * 30, "three rows fit: " + r.height);
        // choosing a row (what a click on it sends) makes it the primary and opens its card
        m.handleUser({ type: "select", id: "a.three" });
        tryCompare(m.presentation.primary, "id", "a.three", 1000);
        compare(m.presentation.view, "expanded");
    }

    // A HUD while a card is open is drawn in the card header, without a shape change
    function test_hud_in_card_header() {
        const h = make("glass");
        const m = h.model, v = h.view;
        m.show({ id: "a.one", title: "One", progress: 0.2 }, ":1.42");
        settle(v, "compact");
        m.handleUser({ type: "click", button: "left", target: "pill", id: "a.one" });
        settle(v, "expanded");
        const before = JSON.stringify(mainRect(v));
        m.flash({ kind: "hud", mergeKey: "hud.volume", icon: "audio-volume-high", progress: 0.4, title: "40" },
                "builtin:osd");
        tryVerify(() => !!m.presentation.hudInPlace, 1000);
        wait(0);
        compare(v.shownView, "expanded");
        compare(JSON.stringify(mainRect(v)), before, "the card keeps its shape");
    }
}
