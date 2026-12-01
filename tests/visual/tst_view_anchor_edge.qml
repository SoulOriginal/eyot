// SPDX-License-Identifier: GPL-3.0-or-later
//
// The island on a panel widget near a screen edge: the pill keeps the width it
// has in the middle (it used to be narrowed to twice its distance from the surface edge, its
// parts drawn over each other), the island moves towards the middle just enough for the shape,
// its shadow and its circles to stay on the surface, and the hover cue grows the island from
// the pill's own centre (it grew from the surface's middle and pushed the pill over the edge).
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
    name: "ViewAnchorEdge"
    width: 900
    height: 300
    when: windowShown

    readonly property double t0: new Date(2026, 10, 30, 14, 25, 0).getTime()
    readonly property string assets: Qt.resolvedUrl("assets").toString().replace(/^file:\/\//, "")

    Component {
        id: viewComponent
        IslandView {
            width: 560
            height: 300
            animationFactor: 0
            now: tc.t0
            screenWidth: 1920
        }
    }

    function show(view, name) {
        view.presentation = Scenarios.find(name).presentation(t0, assets);
        wait(40);
        tryVerify(() => !view.transitioning, 3000);
        wait(30);
    }

    function inside(view, label) {
        const reach = Layout.shadowReach(view.st);
        for (const r of view.shapeRects) {
            verify(r.x - reach >= -0.01 && r.x + r.width + reach <= view.width + 0.01,
                   label + ": " + JSON.stringify(r) + " with its shadow " + reach + " in " + view.width);
        }
    }

    function test_edge_anchor_data() {
        const rows = [];
        for (const preset of ["classic", "three-part", "glass", "clean"])
            for (const a of [20, 540])
                rows.push({ tag: preset + " at " + a, preset: preset, anchorX: a });
        return rows;
    }

    function test_edge_anchor(data) {
        const middle = createTemporaryObject(viewComponent, tc, { preset: T.defaultTokens(data.preset) });
        show(middle, "compact-media");
        const view = createTemporaryObject(viewComponent, tc, { preset: T.defaultTokens(data.preset), anchorX: data.anchorX });
        show(view, "compact-media");
        compare(view.mainW, middle.mainW, "the pill keeps its width by the edge");
        inside(view, "pill");
        for (const name of ["minimal", "minimal-two", "hud-volume", "expanded-media", "compact-media"]) {
            show(view, name);
            inside(view, name);
            // the input mask and the blur region are taken from the same place
            compare(view.restRects[0].x, view.mainX, name + ": rest shape where the shape is");
            compare(JSON.stringify(view.maskRects), JSON.stringify(Layout.maskRects(view.restRects, 1)), name + ": mask");
        }
    }

    function test_cue_grows_from_the_pill() {
        const view = createTemporaryObject(viewComponent, tc, { preset: T.defaultTokens("classic"), anchorX: 20 });
        show(view, "compact-media");
        const island = findChild(view, "island");
        verify(island !== null && island.transform.length === 1);
        fuzzyCompare(island.transform[0].origin.x, view.mainX + view.mainW / 2, 0.01);
        compare(island.transform[0].origin.y, view.islandTop);
        // the room the cue takes is kept free beside the pill
        const grow = Math.ceil(view.mainW * view.st.motion.hoverGrow / 2);
        verify(view.mainX >= grow, "room for the cue at the edge: x " + view.mainX + ", growth " + grow);
    }

    // the shared clock of a pill with the time in its middle moves with the island while circles
    // push it away from the edge (it stayed behind and the title ran under it)
    function test_clock_moves_with_the_island() {
        // under the window's root: a TestCase is invisible, and so would be the clock in flight
        const view = createTemporaryObject(viewComponent, tc.parent, { preset: T.defaultTokens("three-part"), anchorX: 20 });
        show(view, "idle");
        view.animationFactor = 1;
        const flier = findChild(view, "clockFlier");
        verify(flier !== null);
        const off = [];
        const check = () => {
            const content = findChild(view, "mainStack").current;
            if (!flier.visible || view.clockProgress < 0.999 || !content || typeof content.clockElement !== "function")
                return;
            const c = content.clockElement();
            if (!c)
                return;
            // where the pill's own clock is (hidden meanwhile): the flier must be on it (the
            // shape's last bounce may still move the pill's clock by a pixel or two)
            const d = flier.x - (view.mainX + content.x + c.x);
            if (Math.abs(d) > 2.5)
                off.push(d.toFixed(1));
        };
        view.shapeRectsChanged.connect(check);
        // the time flies from the capsule into the pill while both circles come out
        view.presentation = Scenarios.find("minimal-two").presentation(t0, assets);
        wait(40);
        tryVerify(() => !view.transitioning, 4000);
        view.shapeRectsChanged.disconnect(check);
        compare(off.length, 0, "the clock left the pill's clock by " + off.slice(0, 5).join(", "));
    }
}
