// SPDX-License-Identifier: GPL-3.0-or-later
//
// A clock widget as the island's anchor: a three-part capsule without mirrored sides
// keeps its time on the island's centre (the shape sits off it, `threePart.align` "center") or
// is centred as a whole ("shape"); the time is one shared clock that moves between the resting
// capsule and a compact pill instead of dissolving, so the island never shows two clocks and a
// clock that stays where it is never flickers; with `passThrough` the resting capsule and the
// clock of a compact pill let the clicks through (passRects). Real time where it animates.
// Run with qmltestrunner -platform offscreen.
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import "../../qml/views"
import "../../qml/components"
import "../../qml/views/layout.mjs" as Layout
import "../../qml/logic/tokens.mjs" as T
import "scenarios.mjs" as Scenarios

TestCase {
    id: tc
    name: "ViewClockAnchor"
    width: 900
    height: 300
    when: windowShown

    readonly property double t0: new Date(2026, 10, 30, 14, 25, 0).getTime()
    readonly property string assets: Qt.resolvedUrl("assets").toString().replace(/^file:\/\//, "")

    Component {
        id: viewComponent
        IslandView {
            width: 900
            height: 300
            animationFactor: 0
            now: tc.t0
            screenWidth: 1920
        }
    }

    Component {
        id: clockTextComponent
        ClockText {}
    }

    // a clock capsule as in a panel: date on the left, the time, nothing on the right
    function clockTokens(align) {
        const t = T.defaultTokens("three-part");
        t.threePart.right = "none";
        t.threePart.mirrorWidths = false;
        t.threePart.align = align;
        t.threePart.dateOpacity = 1;
        t.shape.paddingX = 15;
        t.shape.partGap = 10;
        return t;
    }

    function presentation(name) {
        return Scenarios.find(name).presentation(t0, assets);
    }

    function settle(view, viewName) {
        tryVerify(() => view.shownView === viewName && view.mainW > 0, 1000);
        tryVerify(() => !view.transitioning, 3000);
        wait(0);
    }

    function contents(view) {
        const stack = findChild(view, "mainStack");
        verify(stack !== null);
        return [stack.current, stack._leaving].filter(c => c !== null && c !== undefined);
    }

    // clocks the user can see: the contents' own (not hidden, not faded out) and the shared one
    function visibleClocks(view) {
        let n = 0;
        for (const c of contents(view)) {
            if (typeof c.clockElement === "function" && c.clockElement() !== null
                    && !c.clockHidden && c.opacity > 0.02)
                n += 1;
        }
        // (the test window may not show the view: what the flier shows is its flight)
        const flier = findChild(view, "clockFlier");
        if (flier && flier.flight !== null && flier.opacity > 0.02)
            n += 1;
        return n;
    }

    // ---- the resting capsule -------------------------------------------------------------------
    function test_parts_in_one_row_data() {
        return [{ tag: "time on the centre", align: "center" }, { tag: "capsule centred", align: "shape" }];
    }

    function test_parts_in_one_row(data) {
        const view = createTemporaryObject(viewComponent, tc, { preset: clockTokens(data.align) });
        verify(view !== null);
        view.presentation = presentation("idle");
        settle(view, "idle");
        const c = findChild(view, "mainStack").current;
        const e = c.clockElement();
        verify(e !== null, "the idle capsule shows the time");
        // date, gap, time: no overlap, the gap is the preset's
        const left = view.mainX + (view.mainW - c.width) / 2;
        const timeLeft = left + e.x;
        const st = view.st;
        const expected = st.shape.paddingX + c.leftWidth + st.shape.partGap;
        verify(Math.abs(timeLeft - left - expected) <= 1,
               "the time right after the date and the gap: " + (timeLeft - left) + " vs " + expected);
        const timeMid = timeLeft + c.centerWidth / 2;
        if (data.align === "center") {
            verify(Math.abs(timeMid - view.width / 2) <= 1, "the time on the island's centre: " + timeMid);
            verify(view.mainDx < 0, "the capsule sits left of the centre: " + view.mainDx);
            compare(view.restReach, view.mainW + 2 * Math.abs(view.mainDx));
            // the room kept free is symmetric around the time, as a panel clock keeps it
            verify(view.restReach >= view.mainW + c.leftWidth, "room on both sides");
        } else {
            compare(view.mainDx, 0);
            verify(Math.abs(view.mainX + view.mainW / 2 - view.width / 2) <= 1, "the capsule centred");
            compare(view.restReach, view.mainW);
        }
    }

    function test_offset_follows_the_anchor() {
        const view = createTemporaryObject(viewComponent, tc, { preset: clockTokens("center"), anchorX: 600 });
        view.presentation = presentation("idle");
        settle(view, "idle");
        const c = findChild(view, "mainStack").current;
        const e = c.clockElement();
        const timeMid = view.mainX + (view.mainW - c.width) / 2 + e.x + c.centerWidth / 2;
        verify(Math.abs(timeMid - 600) <= 1, "the time on the anchor: " + timeMid);
        const rest = view.restRects[0];
        compare(rest.x, view.mainX, "the rest rectangle is the shape off the centre");
    }

    function test_date_starts_with_a_capital() {
        const t = createTemporaryObject(clockTextComponent, tc, { format: "ddd, d MMMM", localeName: "ru_RU",
                                                                  now: tc.t0, capitalize: true });
        verify(t.formatted.length > 0);
        compare(t.text.charAt(0), t.formatted.charAt(0).toUpperCase(), t.text);
        compare(t.text.slice(1), t.formatted.slice(1));
        const plain = createTemporaryObject(clockTextComponent, tc, { format: "ddd, d MMMM", localeName: "ru_RU",
                                                                      now: tc.t0 });
        compare(plain.text, plain.formatted, "only when asked");
    }

    function test_locale_of_the_clock() {
        verify(T.validateToken("threePart.locale", "").ok, "empty: the system's");
        verify(T.validateToken("threePart.locale", "ru_RU").ok);
        verify(T.validateToken("threePart.locale", "de_DE.UTF-8").ok);
        verify(!T.validateToken("threePart.locale", "../etc").ok);
        verify(!T.validateToken("threePart.locale", 5).ok);
        const t = clockTokens("shape");
        t.threePart.locale = "ru_RU";
        const view = createTemporaryObject(viewComponent, tc, { preset: t });
        view.presentation = presentation("idle");
        settle(view, "idle");
        compare(view.clockLocale, "ru_RU");
        compare(findChild(view, "mainStack").current.localeName, "ru_RU", "the capsule's date and time in Russian");
        view.localeName = "de_DE";
        compare(view.clockLocale, "de_DE", "a preview's language wins");
    }

    // ---- one clock, never two ----------------------------------------------------------------
    function test_one_clock_through_morphs_data() {
        const rows = [];
        for (const style of ["smooth", "simple", "expressive"]) {
            for (const align of ["center", "shape"])
                rows.push({ tag: style + " " + align, style: style, align: align });
        }
        return rows;
    }

    function test_one_clock_through_morphs(data) {
        const view = createTemporaryObject(viewComponent, tc, { preset: clockTokens(data.align),
                                                                animationStyle: data.style });
        verify(view !== null);
        view.presentation = presentation("idle");
        settle(view, "idle");
        view.animationFactor = 1;
        for (const target of ["compact-media", "idle", "compact-media", "idle"]) {
            const counts = [];
            const xs = [];
            const flier = findChild(view, "clockFlier");
            const record = () => {
                counts.push(visibleClocks(view));
                if (flier.flight !== null)
                    xs.push(flier.x);
            };
            view.shapeRectsChanged.connect(record);
            const p = presentation(target);
            view.presentation = p;
            tryVerify(() => view.shownView === p.view, 1000);
            tryVerify(() => !view.transitioning, 3000);
            view.shapeRectsChanged.disconnect(record);
            record();
            verify(counts.length > 5, target + ": sampled " + counts.length);
            for (let i = 0; i < counts.length; ++i)
                compare(counts[i], 1, target + ": exactly one clock at sample " + i + " of " + counts.length);
            verify(flier.flight === null, target + ": the shared clock is gone at rest");
            verify(!findChild(view, "mainStack").current.clockHidden, target + ": the content shows its own clock");
            if (data.align === "center" && xs.length > 1) {
                // the time stays where it is: the shapes grow and shrink around it
                const lo = Math.min.apply(null, xs), hi = Math.max.apply(null, xs);
                verify(hi - lo <= 1, target + ": the clock does not move, " + lo + ".." + hi);
            }
        }
    }

    function test_interrupted_flight_keeps_one_clock() {
        const view = createTemporaryObject(viewComponent, tc, { preset: clockTokens("shape"), animationStyle: "smooth" });
        view.presentation = presentation("idle");
        settle(view, "idle");
        view.animationFactor = 1;
        const counts = [];
        const record = () => counts.push(visibleClocks(view));
        view.shapeRectsChanged.connect(record);
        view.presentation = presentation("compact-media");
        wait(120);
        view.presentation = presentation("idle");
        tryVerify(() => view.shownView === "idle", 1000);
        tryVerify(() => !view.transitioning, 3000);
        view.shapeRectsChanged.disconnect(record);
        record();
        for (let i = 0; i < counts.length; ++i)
            compare(counts[i], 1, "one clock at sample " + i);
        verify(findChild(view, "clockFlier").flight === null);
    }

    function test_card_and_hud_take_the_clock_away() {
        const view = createTemporaryObject(viewComponent, tc, { preset: clockTokens("center"), animationStyle: "smooth" });
        view.presentation = presentation("compact-media");
        settle(view, "compact");
        view.animationFactor = 1;
        for (const target of ["expanded-media", "compact-media", "hud-volume"]) {
            const counts = [];
            const record = () => counts.push(visibleClocks(view));
            view.shapeRectsChanged.connect(record);
            const p = presentation(target);
            view.presentation = p;
            tryVerify(() => view.shownView === p.view, 1000);
            tryVerify(() => !view.transitioning, 3000);
            view.shapeRectsChanged.disconnect(record);
            for (let i = 0; i < counts.length; ++i)
                verify(counts[i] <= 1, target + ": never two clocks, sample " + i);
            verify(findChild(view, "clockFlier").flight === null, target + ": no shared clock left");
        }
    }

    // ---- clicks through to the widget beneath -------------------------------------------------
    function test_pass_rects() {
        const view = createTemporaryObject(viewComponent, tc, { preset: clockTokens("center"), passThrough: true });
        view.presentation = presentation("idle");
        settle(view, "idle");
        compare(view.passRects.length, 1, "the resting capsule passes its clicks");
        compare(JSON.stringify(view.passRects), JSON.stringify(Layout.maskRects([view.restRects[0]], 1)),
                "exactly the capsule, with the mask's slack");

        view.presentation = presentation("compact-media");
        settle(view, "compact");
        compare(view.passRects.length, 1, "the compact clock passes its clicks");
        const hole = view.passRects[0];
        const c = findChild(view, "mainStack").current;
        const e = c.clockElement();
        const clockLeft = view.mainX + (view.mainW - c.width) / 2 + e.x;
        verify(hole.x <= clockLeft && hole.x + hole.width >= clockLeft + c.centerWidth, "the hole covers the clock");
        verify(hole.width <= c.centerWidth + view.st.shape.partGap + 4, "and not the parts beside it: " + hole.width);
        compare(hole.y, view.islandTop - 1);

        view.presentation = presentation("expanded-media");
        settle(view, "expanded");
        compare(view.passRects.length, 0, "a card takes its own clicks");

        view.passThrough = false;
        view.presentation = presentation("idle");
        settle(view, "idle");
        compare(view.passRects.length, 0, "without the anchor's request nothing passes");
    }
}
