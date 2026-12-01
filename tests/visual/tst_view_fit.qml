// SPDX-License-Identifier: GPL-3.0-or-later
//
// Nothing is ever cut by the edge of the surface: the pill with long text, the gap, the
// detached circles and the shadow stay inside the view's width in every built-in preset —
// on the preset's own surface, on a narrower one (a surface that has not been resized yet
// after a preset change) and on one too narrow for circles, where the pill elides and the
// circles stay in. Run with qmltestrunner -platform offscreen.
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import "../../qml/views"
import "../../qml/views/layout.mjs" as Layout
import "../../qml/logic/layout.mjs" as Surface
import "../../qml/logic/tokens.mjs" as T

TestCase {
    id: tc
    name: "ViewFit"
    width: 900
    height: 300
    when: windowShown

    readonly property double t0: new Date(2026, 10, 30, 14, 25, 0).getTime()
    readonly property string longTitle: "Низкий заряд батареи — подключите зарядное устройство, осталось совсем немного"

    Component {
        id: viewComponent
        IslandView {
            height: 300
            animationFactor: 0
            now: tc.t0
            screenWidth: 1920
        }
    }

    function battery() {
        return { id: "demo.battery", kind: "progress", title: longTitle, subtitle: "12:47", progress: 0.12,
                 priority: "high", accent: "#e06c75" };
    }
    function circle(id, title) {
        return { id: id, kind: "timer", title: title, countdown: t0 + 5 * 60000, priority: "normal" };
    }
    function presentations() {
        return [
            { name: "minimal one", p: { view: "minimal", primary: battery(), secondaries: [circle("c.a", "Camera")] } },
            { name: "minimal two", p: { view: "minimal", primary: battery(),
                                        secondaries: [circle("c.a", "Camera"), circle("c.b", "Mic")] } },
            { name: "compact", p: { view: "compact", primary: battery() } },
            { name: "hud", p: { view: "hud", primary: battery(), secondaries: [circle("c.a", "Camera")],
                                transient: { id: "osd.volume", kind: "volume", title: "Volume", progress: 0.4 } } }
        ];
    }

    function test_shapes_stay_inside_the_surface_data() {
        const rows = [];
        for (const preset of ["classic", "three-part", "glass", "clean"]) {
            const own = Surface.surfaceSize(T.defaultTokens(preset), 1920).width;
            const classic = Surface.surfaceSize(T.defaultTokens("classic"), 1920).width;
            for (const w of [own, Math.min(own, classic), 300, 160])
                rows.push({ tag: preset + " " + w, preset: preset, width: w });
        }
        return rows;
    }

    function test_shapes_stay_inside_the_surface(data) {
        for (const pr of presentations()) {
            const view = createTemporaryObject(viewComponent, tc, { preset: T.defaultTokens(data.preset), width: data.width });
            verify(view !== null);
            view.presentation = pr.p;
            tryVerify(() => view.shownView === pr.p.view && view.mainW > 0, 1000);
            wait(0);
            const shadow = Layout.shadowReach(view.st);
            const rects = view.shapeRects;
            verify(rects.length >= 1, pr.name);
            for (const r of rects) {
                verify(r.x >= shadow - 0.5 && r.x + r.width <= data.width - shadow + 0.5,
                       pr.name + ": shape " + JSON.stringify(r) + " outside 0.." + data.width + " (shadow " + shadow + ")");
            }
            // on the preset's own surface the circles are kept
            if (data.width >= Surface.surfaceSize(T.defaultTokens(data.preset), 1920).width && pr.p.secondaries)
                compare(rects.length, 1 + Math.min(2, pr.p.secondaries.length), pr.name + ": circles kept on the own surface");
        }
    }
}
