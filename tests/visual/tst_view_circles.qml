// SPDX-License-Identifier: GPL-3.0-or-later
//
// Two detached circles in every animation style (queue.maxCircles 2): in the
// styles without the viscous shader the left circle's split used to throw inside the view's
// apply (a local name hid the stretch property), so the rest of that presentation was never
// applied — no shape, mask or circle bookkeeping after it. Every style now ends with the pill
// and both circles in place, the input mask on them and no error.
// Run with qmltestrunner -platform offscreen.
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import "../../qml/views"
import "../../qml/views/layout.mjs" as Layout
import "../../qml/logic/tokens.mjs" as T
import "scenarios.mjs" as Scenarios

TestCase {
    id: tc
    name: "ViewCircles"
    width: 900
    height: 300
    when: windowShown

    readonly property double t0: new Date(2026, 10, 30, 14, 25, 0).getTime()
    readonly property string assets: Qt.resolvedUrl("assets").toString().replace(/^file:\/\//, "")

    Component {
        id: viewComponent
        IslandView {
            width: 600
            height: 300
            animationFactor: 0
            now: tc.t0
            screenWidth: 1920
        }
    }

    function init() {
        failOnWarning(/TypeError|ReferenceError/);
    }

    function test_two_circles_in_every_style_data() {
        const rows = [];
        for (const style of ["off", "simple", "smooth", "expressive"])
            for (const factor of [0, 1])
                rows.push({ tag: style + " factor " + factor, style: style, factor: factor });
        return rows;
    }

    function test_two_circles_in_every_style(data) {
        const view = createTemporaryObject(viewComponent, tc, { preset: T.defaultTokens("classic"), animationStyle: data.style });
        verify(view !== null);
        view.presentation = Scenarios.find("compact-media").presentation(t0, assets);
        tryVerify(() => view.mainW > 0, 1000);
        view.animationFactor = data.factor;
        view.presentation = Scenarios.find("minimal-two").presentation(t0, assets);
        wait(40);
        tryVerify(() => !view.transitioning, 3000);
        wait(30);
        compare(view.shapeRects.length, 3, "the pill and two circles: " + JSON.stringify(view.shapeRects));
        verify(view.c0Present && view.c1Present);
        compare(JSON.stringify(view.maskRects), JSON.stringify(Layout.maskRects(view.restRects, 1)), "the mask is on the rest shapes");
        // and back: both merge without leaving anything
        view.presentation = Scenarios.find("compact-media").presentation(t0, assets);
        wait(40);
        tryVerify(() => !view.transitioning, 3000);
        wait(30);
        compare(view.shapeRects.length, 1);
        compare(view.k0 + view.k1 + view.s0 + view.s1, 0, "no neck or stretch left");
    }
}
