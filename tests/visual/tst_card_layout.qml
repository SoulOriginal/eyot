// SPDX-License-Identifier: GPL-3.0-or-later
//
// The card's corner insets never feed back into the text they make room for: whether the
// subtitle wraps depends on the width the insets leave, so insets taken from the wrapped header
// chased each other for ever (a second line moved the ring away from the corner, the titles
// got wider, the subtitle fitted one line again ...) and froze the host at 100 % CPU in the
// scene graph's polish loop. The insets now come from the one-line layout: the same with a
// wrapped subtitle as without, and every subtitle length settles.
// Run with qmltestrunner -platform offscreen.
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import "../../qml/views"
import "../../qml/core"
import "../../qml/logic/tokens.mjs" as T

TestCase {
    id: tc
    name: "CardLayout"
    width: 900
    height: 400
    when: windowShown

    readonly property double t0: new Date(2026, 10, 30, 14, 25, 0).getTime()
    readonly property string longSubtitle: "Осталось примерно двенадцать минут до конца копирования всех файлов"

    // the real model makes the card's content (slots, ring, actions) as the host does
    Component {
        id: modelComponent
        IslandModel {
            clock: () => tc.t0
        }
    }
    Component {
        id: viewComponent
        IslandView {
            width: 900
            height: 400
            animationFactor: 0
            now: tc.t0
            screenWidth: 1920
        }
    }

    function make(preset) {
        const model = createTemporaryObject(modelComponent, tc, { tokens: T.defaultTokens(preset) });
        // under the window's root: a TestCase is itself invisible, and invisible items do not count
        // in the card's layout
        const view = createTemporaryObject(viewComponent, tc.parent, { preset: T.defaultTokens(preset) });
        view.presentation = Qt.binding(() => model.presentation);
        view.userEvent.connect(e => model.handleUser(e));
        return { model: model, view: view };
    }

    // the activity with this subtitle, its card open
    function card(m, subtitle) {
        m.model.show({ id: "qa.ru", kind: "progress", title: "Копирование фотографий из отпуска",
                       subtitle: subtitle, progress: 0.42, body: "Копируются 1 248 файлов в папку «Архив/2026».",
                       actions: [{ id: "open", label: "Show" }, { id: "stop", label: "Stop", style: "destructive" }] },
                     ":1.7");
        if (m.model.presentation.view !== "expanded")
            m.model.handleUser({ type: "click", button: "left", target: "pill", id: "qa.ru" });
        compare(m.model.presentation.view, "expanded");
    }

    // the window's guard against a layout that chases itself warns: that is the failure
    function init() {
        failOnWarning(/polish\(\) loop|polish\(\) inside updatePolish/);
    }

    function settle(view) {
        // a layout that chases itself never lets the event loop rest: the polish loop guard of
        // the window or this timeout ends the test instead of freezing the runner
        tryVerify(() => !view.transitioning, 2000);
        wait(30);
    }

    function test_insets_do_not_depend_on_the_wrap_data() {
        return ["classic", "three-part", "glass", "clean"].map(p => ({ tag: p, preset: p }));
    }

    function test_insets_do_not_depend_on_the_wrap(data) {
        const m = make(data.preset);
        const view = m.view;
        card(m, "3 of 12");
        settle(view);
        const header = findChild(view, "cardHeader");
        const sub = findChild(view, "cardSubtitle");
        verify(header !== null && sub !== null);
        compare(sub.lineCount, 1, "a short subtitle is one line");
        const one = { lead: header.leadX, trail: header.trailInset, h: header.height };
        card(m, longSubtitle);
        settle(view);
        const header2 = findChild(view, "cardHeader");
        const sub2 = findChild(view, "cardSubtitle");
        compare(sub2.lineCount, 2, "a long subtitle wraps");
        verify(header2.height > one.h, "the wrapped header is taller");
        compare(header2.leadX, one.lead, "leading inset");
        compare(header2.trailInset, one.trail, "trailing inset");
    }

    // every length of the subtitle, one word more at a time, comes to rest
    function test_every_subtitle_length_settles_data() {
        return ["classic", "glass"].map(p => ({ tag: p, preset: p }));
    }

    function test_every_subtitle_length_settles(data) {
        const m = make(data.preset);
        const view = m.view;
        const words = longSubtitle.split(" ");
        for (let n = 1; n <= words.length; ++n) {
            card(m, words.slice(0, n).join(" "));
            settle(view);
            const header = findChild(view, "cardHeader");
            const before = header.height + "|" + header.trailInset + "|" + view.mainH;
            wait(50);
            compare(header.height + "|" + header.trailInset + "|" + view.mainH, before, "still at " + n + " words");
        }
    }
}
