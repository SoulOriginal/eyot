// SPDX-License-Identifier: GPL-3.0-or-later
//
// Pointer input on the island view fed by the real model, as the host wires it (every
// userEvent goes to IslandModel.handleUser): a click on a button of the open card invokes
// that action and leaves the card open; a click on the card's background
// still collapses a pinned card. Real mouse events through the window, in every
// built-in preset. Run with qmltestrunner -platform offscreen.
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import "../../qml/core"
import "../../qml/views"
import "../../qml/logic/tokens.mjs" as T

TestCase {
    id: tc
    name: "ViewInput"
    width: 900
    height: 400
    when: windowShown
    visible: true           // real pointer events reach only visible items

    readonly property double t0: new Date(2026, 10, 30, 14, 25, 0).getTime()
    property double fakeNow: t0

    Component {
        id: pair
        Item {
            id: host
            width: 900
            height: 400
            property string presetId: "classic"
            readonly property alias model: model
            readonly property alias view: view
            property var invoked: []
            property var events: []
            IslandModel {
                id: model
                clock: () => tc.fakeNow
                tokens: T.defaultTokens(host.presetId)
                environment: ({ screenWidth: 1920 })
                onActionInvoked: (id, actionId, caller) => host.invoked.push({ id: id, actionId: actionId, caller: caller })
            }
            IslandView {
                id: view
                anchors.fill: parent
                presentation: model.presentation
                preset: model.tokens
                animationFactor: 0
                now: tc.t0
                screenWidth: 1920
                onUserEvent: event => {
                    host.events.push(event.type);
                    model.handleUser(event);
                }
            }
        }
    }

    // the visible ActionButtons under `item` (duck-typed: label + buttonStyle + activated)
    function buttons(item, out) {
        out = out || [];
        if (!item)
            return out;
        if (item.visible && item.buttonStyle !== undefined && item.label !== undefined && item.activated !== undefined)
            out.push(item);
        for (let i = 0; i < item.children.length; i++)
            buttons(item.children[i], out);
        return out;
    }

    // the pointer moves in steps from the top of the card to `p` (hover events on the way)
    function glide(v, p) {
        const r = v.restRects[0];
        const x0 = r.x + r.width / 2, y0 = r.y + 6;
        for (let k = 0; k <= 6; k++) {
            mouseMove(v, x0 + (p.x - x0) * k / 6, y0 + (p.y - y0) * k / 6);
            wait(0);
        }
    }

    function openCard(h) {
        const m = h.model, v = h.view;
        tryCompare(v, "shownView", "idle", 1000);
        const ok = m.show({ id: "copy.job", title: "Copying files", subtitle: "3 of 10", progress: 0.3,
                            actions: [{ id: "pause", label: "Pause" }, { id: "cancel", label: "Cancel", style: "destructive" }] },
                          ":1.42");
        verify(ok !== "", "show accepted: " + m.lastError);
        tryCompare(v, "shownView", "compact", 1000);
        wait(0);
        // a real click on the pill opens the card
        const r = v.restRects[0];
        mouseMove(v, r.x + r.width / 2, r.y + r.height / 2);
        wait(0);
        verify(h.events.indexOf("hover") >= 0, "the pill content does not hide the pointer: " + h.events);
        mouseClick(v, r.x + r.width / 2, r.y + r.height / 2);
        tryCompare(v, "shownView", "expanded", 1000);
        tryVerify(() => !v.transitioning, 2000);
        wait(0);
    }

    function test_card_button_invokes_action_data() {
        return ["classic", "three-part", "glass", "clean"].map(id => ({ tag: id, preset: id }));
    }

    function test_card_button_invokes_action(data) {
        const h = createTemporaryObject(pair, tc, { presetId: data.preset });
        const m = h.model, v = h.view;
        openCard(h);
        const bs = buttons(v).filter(b => b.label === "Cancel");
        compare(bs.length, 1, "one Cancel button in the card");
        const b = bs[0];
        const p = b.mapToItem(v, b.width / 2, b.height / 2);
        glide(v, p);
        verify(h.events.indexOf("leave") < 0, "no leave over the card's own button: " + h.events);
        mouseClick(v, p.x, p.y);
        wait(0);
        compare(h.invoked.length, 1, "ActionInvoked once: " + JSON.stringify(h.invoked));
        compare(h.invoked[0].id, "copy.job");
        compare(h.invoked[0].actionId, "cancel");
        compare(h.invoked[0].caller, ":1.42");
        wait(50);
        compare(m.presentation.view, "expanded", "the card stays open");
        compare(v.shownView, "expanded");
    }

    // A card opened by hovering (peek) stays open while the pointer goes to its button,
    // and the button works
    function test_peek_card_button() {
        const h = createTemporaryObject(pair, tc, { presetId: "glass" });
        const m = h.model, v = h.view;
        tryCompare(v, "shownView", "idle", 1000);
        m.show({ id: "copy.job", title: "Copying files", progress: 0.3, actions: [{ id: "pause", label: "Pause" }] }, ":1.42");
        tryCompare(v, "shownView", "compact", 1000);
        wait(0);
        const r = v.restRects[0];
        mouseMove(v, r.x + r.width / 2, r.y + r.height / 2);
        wait(0);
        tc.fakeNow += 500;              // past the hover delay
        m.advance();
        tryCompare(v, "shownView", "expanded", 1000);
        tryVerify(() => !v.transitioning, 2000);
        wait(0);
        const b = buttons(v).filter(x => x.label === "Pause")[0];
        verify(b !== undefined, "a Pause button");
        const p = b.mapToItem(v, b.width / 2, b.height / 2);
        glide(v, p);
        tc.fakeNow += 1000;             // well past the leave grace
        m.advance();
        wait(0);
        compare(m.presentation.view, "expanded", "the peek stays open over its button");
        mouseClick(v, p.x, p.y);
        wait(0);
        compare(h.invoked.length, 1, "ActionInvoked: " + JSON.stringify(h.invoked));
        compare(h.invoked[0].actionId, "pause");
    }

    // The card's own background (no button there) still collapses a pinned card
    function test_card_background_collapses() {
        const h = createTemporaryObject(pair, tc, { presetId: "classic" });
        const m = h.model, v = h.view;
        openCard(h);
        const r = v.restRects[0];
        mouseClick(v, r.x + r.width / 2, r.y + 6);
        tryCompare(v, "shownView", "compact", 1000);
        compare(h.invoked.length, 0, "no action from the background");
    }
}
