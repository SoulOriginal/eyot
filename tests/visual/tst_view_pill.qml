// SPDX-License-Identifier: GPL-3.0-or-later
//
// The pill-only mode in the view: an activity that asks for an answer
// shows its buttons inside the pill and a click on one sends its action; the other activities
// are a count whose click shows the next one; nothing leaves the pill (no circle beside a HUD or
// a flash, no card); a HUD's text in the trailing part stays inside it. The shapes rest on whole
// pixels and centred like every pill. Run with qmltestrunner -platform offscreen.
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import "../../qml/views"
import "../../qml/core"
import "../../qml/logic/schema.mjs" as Schema
import "../../qml/logic/tokens.mjs" as T

TestCase {
    id: tc
    name: "ViewPill"
    width: 900
    height: 400
    when: windowShown

    readonly property double t0: new Date(2026, 10, 30, 14, 25, 0).getTime()

    function pillSettings() {
        const s = Schema.defaultSettings();
        s.presentation.mode = "pill";
        return s;
    }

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
        const model = createTemporaryObject(modelComponent, tc, { tokens: T.defaultTokens(preset), settings: pillSettings() });
        // under the window's root: a TestCase is invisible and so would be everything in it
        const view = createTemporaryObject(viewComponent, tc.parent, { preset: T.defaultTokens(preset) });
        view.presentation = Qt.binding(() => model.presentation);
        const events = [];
        view.userEvent.connect(e => { events.push(e); model.handleUser(e); });
        return { model: model, view: view, events: events };
    }

    function settle(view) {
        wait(40);
        tryVerify(() => !view.transitioning, 3000);
        wait(30);
    }

    function question() {
        return { id: "qa.usb", kind: "notification", priority: "high", title: "New USB device", subtitle: "Allow it?",
                 actions: [{ id: "allow", label: "Allow" }, { id: "block", label: "Block", style: "destructive" }] };
    }

    function test_buttons_inside_the_pill_data() {
        return ["classic", "three-part", "glass", "clean"].map(p => ({ tag: p, preset: p }));
    }

    function test_buttons_inside_the_pill(data) {
        const m = make(data.preset);
        m.model.show(question(), ":1.7");
        settle(m.view);
        compare(m.view.shownView, "compact");
        const row = findChild(m.view, "inlineActions");
        verify(row !== null && row.visible, "the buttons are in the pill");
        compare(row.children.filter(c => c.visible && c.width > 0).length, 2);
        // inside the shape, after the text
        const p = row.mapToItem(m.view, 0, 0);
        verify(p.x >= m.view.mainX && p.x + row.width <= m.view.mainX + m.view.mainW - m.view.st.shape.paddingX + 0.01,
               "row " + p.x + "+" + row.width + " in " + m.view.mainX + "+" + m.view.mainW);
        const text = findChild(m.view, "compactText");
        verify(text.mapToItem(m.view, text.width, 0).x <= p.x, "the text ends before the buttons");
        // a click on "Block" sends that action
        const block = row.children.filter(c => c.visible && c.width > 0)[1];
        mouseClick(block);
        const actions = m.events.filter(e => e.type === "action");
        compare(actions.length, 1);
        compare(actions[0].actionId, "block");
        compare(actions[0].id, "qa.usb");
        // centred on whole pixels like every pill
        compare(m.view.mainX + m.view.mainW / 2, m.view.width / 2);
        compare(m.view.mainW % 2, 0);
    }

    function test_count_shows_the_next_activity() {
        const m = make("classic");
        m.model.show({ id: "a", kind: "progress", title: "Copying", progress: 0.3 }, ":1.7");
        m.model.show({ id: "b", kind: "progress", title: "Downloading", progress: 0.6 }, ":1.8");
        m.model.show({ id: "c", kind: "generic", title: "Third" }, ":1.9");
        settle(m.view);
        compare(m.view.shownView, "compact", "never minimal");
        compare(m.view.shapeRects.length, 1, "no circle");
        const chip = findChild(m.view, "queueCount");
        verify(chip !== null && chip.visible);
        const before = m.model.state().primary;
        mouseClick(chip);
        settle(m.view);
        verify(m.model.state().primary !== before, "the next activity is in the pill");
        compare(m.view.shapeRects.length, 1);
    }

    function test_nothing_leaves_the_pill() {
        const m = make("glass");
        m.model.show({ id: "a", kind: "progress", title: "Copying", progress: 0.3 }, ":1.7");
        settle(m.view);
        // a flash takes the pill, without a circle for the activity
        m.model.flash({ title: "Copied", icon: "edit-copy" }, ":1.8");
        settle(m.view);
        compare(m.view.shownView, "hud");
        compare(m.view.shapeRects.length, 1);
        // a click on the pill opens nothing
        m.model.handleUser({ type: "click", button: "left", target: "pill", id: "a" });
        settle(m.view);
        verify(m.view.shownView !== "expanded");
    }

    function test_hud_text_stays_in_its_part_data() {
        return ["three-part", "classic"].map(p => ({ tag: p, preset: p }));
    }

    function test_hud_text_stays_in_its_part(data) {
        const m = make(data.preset);
        // a critical activity keeps HUDs in its trailing part in every mode, a long text included
        m.model.show({ id: "call", kind: "call", priority: "critical", title: "Incoming call from the office reception",
                       actions: [{ id: "answer", label: "Answer" }] }, ":1.7");
        m.model.show({ id: "b", kind: "progress", title: "Downloading", progress: 0.6 }, ":1.8");
        m.model.flash({ kind: "hud", mergeKey: "eyot.osd.layout", icon: "keyboard-layout",
                        title: "English (US, international with dead keys)" }, "builtin:osd");
        settle(m.view);
        const hud = findChild(m.view, "compactHud");
        verify(hud !== null && hud.visible, "the HUD is in the pill");
        const h = hud.mapToItem(m.view, 0, 0);
        verify(h.x + hud.width <= m.view.mainX + m.view.mainW - m.view.st.shape.paddingX + 1, "inside the right edge");
        const text = findChild(m.view, "compactText");
        verify(text.mapToItem(m.view, text.width, 0).x <= h.x + 0.5, "the title ends before the HUD");
        const chip = findChild(m.view, "queueCount");
        if (chip && chip.visible)
            verify(chip.mapToItem(m.view, chip.width, 0).x <= h.x + 0.5, "the count ends before the HUD");
    }
}
