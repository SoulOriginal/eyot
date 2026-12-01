// SPDX-License-Identifier: GPL-3.0-or-later
//
// Whole pixels: while the main shape morphs, its width is an even number of pixels and
// its centre never leaves the island's centre, so both edges move together (a fractional width
// with a rounded x moved the right edge back by a pixel each time x stepped: a one-sided
// shimmer while a spring settled); at rest every text and icon of the pill, the HUD and the
// three-part capsule starts on a whole pixel (text between pixels is drawn blurred); and a
// circle that is absorbed and at rest has no spring running under the pill.
// Run with qmltestrunner -platform offscreen.
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import "../../qml/views"
import "../../qml/core"
import "../../qml/logic/tokens.mjs" as T

TestCase {
    id: tc
    name: "ViewPixels"
    width: 900
    height: 400
    when: windowShown

    readonly property double t0: new Date(2026, 10, 30, 14, 25, 0).getTime()
    property double now: t0

    Component {
        id: modelComponent
        IslandModel {
            clock: () => tc.now
            environment: ({ screenWidth: 1920, status: { layout: "us", layoutCount: 2 } })
        }
    }
    Component {
        id: viewComponent
        IslandView {
            width: 560
            height: 400
            animationFactor: 0
            now: tc.t0
            screenWidth: 1920
        }
    }

    function make(preset) {
        const model = createTemporaryObject(modelComponent, tc, { tokens: T.defaultTokens(preset) });
        // under the window's root: a TestCase is invisible and so would be everything in it
        const view = createTemporaryObject(viewComponent, tc.parent, { preset: T.defaultTokens(preset) });
        view.presentation = Qt.binding(() => model.presentation);
        view.userEvent.connect(e => model.handleUser(e));
        return { model: model, view: view };
    }

    function media() {
        return { id: "qa.media", kind: "media", title: "Night Drive", subtitle: "Synthetic Waves", playing: false,
                 progress: 0.38, position: 83000, length: 218000, expanded: { layout: "media" },
                 actions: [{ id: "previous", label: "Previous", icon: "media-skip-backward" },
                           { id: "playpause", label: "Play", icon: "media-playback-start" },
                           { id: "next", label: "Next", icon: "media-skip-forward" }] };
    }

    function texts(item, out) {
        if (!item || !item.visible)
            return out;
        if (typeof item.text === "string" && item.font !== undefined && item.text !== "" && item.width > 0
                && item.opacity > 0)
            out.push(item);
        for (let i = 0; i < item.children.length; ++i)
            texts(item.children[i], out);
        return out;
    }

    function settle(view) {
        tryVerify(() => !view.transitioning, 3000);
        wait(30);
    }

    // ---- the morph: even widths, the centre held --------------------------------------------
    function test_edges_move_together_data() {
        return ["classic", "three-part", "glass", "clean"].map(p => ({ tag: p, preset: p }));
    }

    function test_edges_move_together(data) {
        const m = make(data.preset);
        const view = m.view;
        m.model.show({ id: "qa.copy", kind: "progress", title: "Copying", subtitle: "3 of 12", progress: 0.4 }, ":1.7");
        settle(view);
        view.animationFactor = 1;
        const bad = [];
        const record = () => {
            const w = view.mainW;
            if (w < 1)
                return;
            const centre = view.mainX + w / 2;
            if (Math.abs(w / 2 - Math.round(w / 2)) > 1e-9 || Math.abs(centre - view.width / 2) > 1e-9)
                bad.push("w " + w.toFixed(3) + " centre " + centre.toFixed(3));
        };
        view.shapeRectsChanged.connect(record);
        // a longer title widens the pill, the card opens and closes, the pill narrows again
        m.model.update("qa.copy", { title: "Copying holiday photos to the archive" }, ":1.7");
        settle(view);
        m.model.handleUser({ type: "click", button: "left", target: "pill", id: "qa.copy" });
        settle(view);
        m.model.handleUser({ type: "click", button: "left", target: "card", id: "qa.copy" });
        settle(view);
        m.model.update("qa.copy", { title: "Copying" }, ":1.7");
        settle(view);
        view.shapeRectsChanged.disconnect(record);
        compare(bad.length, 0, "frames off the centre or with an odd width: " + bad.slice(0, 3).join("; "));
    }

    // ---- at rest: text on whole pixels ------------------------------------------------------
    function test_text_on_whole_pixels_at_rest_data() {
        const rows = [];
        for (const p of ["classic", "three-part", "glass", "clean"]) {
            rows.push({ tag: p + " pill", preset: p, step: "pill" });
            rows.push({ tag: p + " hud", preset: p, step: "hud" });
            rows.push({ tag: p + " card", preset: p, step: "card" });
            if (T.defaultTokens(p).idle.mode !== "hidden")
                rows.push({ tag: p + " idle", preset: p, step: "idle" });
        }
        return rows;
    }

    function test_text_on_whole_pixels_at_rest(data) {
        const m = make(data.preset);
        const view = m.view;
        if (data.step !== "idle")
            m.model.show(media(), ":1.7");
        if (data.step === "hud")
            m.model.flash({ kind: "hud", mergeKey: "eyot.osd.layout", icon: "keyboard-layout",
                            title: "English (US)", subtitle: "Typing" }, "builtin:osd");
        if (data.step === "card")
            m.model.handleUser({ type: "click", button: "left", target: "pill", id: "qa.media" });
        settle(view);
        const list = texts(view, []);
        verify(list.length > 0, "some text is shown");
        for (const t of list) {
            const p = t.mapToItem(view, 0, 0);
            verify(Math.abs(p.x - Math.round(p.x)) < 1e-6 && Math.abs(p.y - Math.round(p.y)) < 1e-6,
                   "“" + t.text + "” at " + p.x + ", " + p.y);
        }
    }

    // ---- no spring under the pill for an absorbed circle --------------------------------------
    function test_absorbed_circles_stay_still() {
        const m = make("classic");
        const view = m.view;
        m.model.show({ id: "qa.copy", kind: "progress", title: "Copying", progress: 0.4 }, ":1.7");
        settle(view);
        view.animationFactor = 1;
        // a value changes in place: no shape moves, nothing may run
        m.model.update("qa.copy", { progress: 0.6 }, ":1.7");
        wait(40);
        compare(view.c0W, 0, "circle 0 has no width");
        compare(view.c1W, 0, "circle 1 has no width");
        verify(!view.geometryRunning, "no geometry spring runs for an update in place");
    }
}
