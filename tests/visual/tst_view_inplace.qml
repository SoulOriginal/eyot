// SPDX-License-Identifier: GPL-3.0-or-later
//
// A pill that widens or narrows in place (a longer title, a HUD shown in its trailing part):
// its content follows the shape. The leading part stays at the left edge,
// the trailing part at the right edge, and the text is cut where the trailing part begins,
// instead of the content being laid out at the new width at once and cut by both edges until the
// shape catches up. A HUD shown in place is measured before the first frame (no frame with the
// HUD drawn over the text), and a picture flying from the card into the pill lands where the
// pill's content is when it arrives, even when the pill was given a new width meanwhile.
// Run with qmltestrunner -platform offscreen.
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import "../../qml/views"
import "../../qml/core"
import "../../qml/logic/tokens.mjs" as T

TestCase {
    id: tc
    name: "ViewInPlace"
    width: 900
    height: 400
    when: windowShown

    readonly property double t0: new Date(2026, 10, 30, 14, 25, 0).getTime()

    Component {
        id: modelComponent
        IslandModel {
            clock: () => tc.t0
            environment: ({ screenWidth: 1920 })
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

    // the view applies a new presentation on the next turn of the event loop
    function settle(view) {
        wait(40);
        tryVerify(() => !view.transitioning, 3000);
        wait(30);
    }

    function test_parts_follow_the_edges_data() {
        return ["classic", "three-part", "glass", "clean"].map(p => ({ tag: p, preset: p }));
    }

    function test_parts_follow_the_edges(data) {
        const m = make(data.preset);
        const view = m.view;
        m.model.show({ id: "qa.copy", kind: "progress", title: "Copying", progress: 0.4 }, ":1.7");
        settle(view);
        view.animationFactor = 1;
        const bad = [];
        let frames = 0;
        const record = () => {
            const content = findChild(view, "mainStack").current;
            if (!content || view.mainW < 1)
                return;
            ++frames;
            const lead = findChild(content, "compactLead");
            const text = findChild(content, "compactText");
            const left = lead.mapToItem(view, 0, 0).x - view.mainX;
            if (Math.abs(left - view.st.shape.paddingX) > 0.01)
                bad.push("lead " + left.toFixed(2) + " from the left edge at width " + view.mainW);
            const textEnd = text.mapToItem(view, text.width, 0).x;
            if (textEnd > view.mainX + view.mainW - view.st.shape.paddingX + 0.01)
                bad.push("text to " + textEnd.toFixed(1) + " past the right part at width " + view.mainW);
        };
        view.shapeRectsChanged.connect(record);
        m.model.update("qa.copy", { title: "Copying holiday photos to the archive" }, ":1.7");
        settle(view);
        m.model.update("qa.copy", { title: "Copying" }, ":1.7");
        settle(view);
        view.shapeRectsChanged.disconnect(record);
        verify(frames > 10, "sampled " + frames);
        compare(bad.length, 0, bad.slice(0, 3).join("; "));
    }

    // a HUD in place is part of the first layout: the shape heads for its final width at once
    function test_hud_in_place_measured_at_once() {
        const m = make("classic");
        const view = m.view;
        m.model.show({ id: "qa.call", kind: "call", priority: "critical", title: "Incoming call" }, ":1.7");
        settle(view);
        view.animationFactor = 1;
        const before = view.mainW;
        m.model.flash({ kind: "hud", mergeKey: "eyot.osd.volume", icon: "audio-volume-medium", progress: 0.3, title: "30" },
                      "builtin:osd");
        // the first application of the new presentation, before any frame is drawn
        view.apply();
        const first = view._morph.to.w;
        settle(view);
        verify(view.mainW > before, "the pill made room for the HUD");
        compare(first, view.mainW, "the first layout already has the HUD's width");
    }

    // the picture of the card lands on the pill's content even when a HUD widens the pill meanwhile
    function test_shared_picture_lands_on_the_content() {
        const m = make("classic");
        const view = m.view;
        m.model.show({ id: "qa.call", kind: "call", priority: "critical", title: "Incoming call",
                       actions: [{ id: "answer", label: "Answer" }] }, ":1.7");
        m.model.handleUser({ type: "click", button: "left", target: "pill", id: "qa.call" });
        settle(view);
        compare(view.shownView, "expanded");
        view.animationFactor = 1;
        const misses = [];
        let reached = 0;
        const check = () => {
            const flier = findChild(view, "sharedFlier");
            const content = findChild(view, "mainStack").current;
            if (!flier || !flier.visible || !content)
                return;
            reached = Math.max(reached, view.sharedProgress);
            if (view.sharedProgress < 0.999)
                return;
            const lead = findChild(content, "compactLead");
            if (!lead)
                return;
            // the content may still finish its dissolve (scale about its top centre)
            const p = lead.mapToItem(view, 0, 0);
            if (Math.abs(flier.x - p.x) > 1.5 || Math.abs(flier.y - p.y) > 1.5)
                misses.push("flier " + flier.x + "," + flier.y + " lead " + p.x + "," + p.y);
        };
        view.shapeRectsChanged.connect(check);
        m.model.handleUser({ type: "click", button: "left", target: "card", id: "qa.call" });
        wait(120);
        m.model.flash({ kind: "hud", mergeKey: "eyot.osd.volume", icon: "audio-volume-medium", progress: 0.3, title: "30" },
                      "builtin:osd");
        settle(view);
        view.shapeRectsChanged.disconnect(check);
        compare(view.shownView, "compact");
        // a new target in flight used to stop the shape's spring for a moment, which ended the
        // flight there and let the picture jump to the pill
        verify(reached >= 0.999, "the flight reached the pill (" + reached.toFixed(3) + ")");
        compare(misses.length, 0, misses.slice(0, 2).join("; "));
    }
}
