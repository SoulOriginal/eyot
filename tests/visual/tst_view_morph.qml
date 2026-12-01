// SPDX-License-Identifier: GPL-3.0-or-later
//
// The pill opening into a card and closing again, in every
// built-in preset: width, height and radius move on one spring, the radius moves one way only
// and leaves the capsule on the way, and content never shows outside the rounded shape — while
// it is larger than the shape the mask layer cuts it, at rest no layer exists. Real time.
// Run with qmltestrunner -platform offscreen.
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import "../../qml/views"
import "../../qml/views/morph.mjs" as Morph
import "../../qml/logic/tokens.mjs" as T
import "scenarios.mjs" as Scenarios

TestCase {
    id: tc
    name: "ViewMorph"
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

    function presentation(name) {
        return Scenarios.find(name).presentation(t0, assets);
    }

    // ---- the morph math ----------------------------------------------------------------------
    function test_radius_lags_and_is_monotonic() {
        for (const pair of [[18.5, 42], [42, 18.5], [17, 28], [14, 22]]) {
            let last = pair[0];
            for (let i = 0; i <= 20; ++i) {
                const q = i / 20;
                const r = Morph.radiusAt(pair[0], pair[1], q);
                const lin = pair[0] + (pair[1] - pair[0]) * q;
                verify(pair[1] > pair[0] ? r >= last - 1e-9 : r <= last + 1e-9, "monotonic " + pair + " at " + q);
                verify(pair[1] > pair[0] ? r <= lin + 1e-9 : r <= lin + 1e-9, "never ahead of the blend " + pair);
                last = r;
            }
            compare(Morph.radiusAt(pair[0], pair[1], 0), pair[0]);
            compare(Morph.radiusAt(pair[0], pair[1], 1), pair[1]);
            compare(Morph.radiusAt(pair[0], pair[1], 1.2), pair[1], "holds while the size overshoots");
        }
    }

    function test_retarget_keeps_the_shape_and_its_velocity() {
        const m = { from: { w: 320, h: 37, r: 18.5 }, to: { w: 408, h: 156, r: 42 }, p0: 0, p1: 1 };
        const p = 0.4;
        const cur = Morph.shapeAt(m, Morph.progress(m, p));
        // back to the pill: starts where the shape is, and the velocity keeps its direction
        const back = Morph.retarget(m, p, true, cur, m.from);
        verify(!back.restart);
        compare(back.morph.p0, p);
        const at = Morph.shapeAt(back.morph, Morph.progress(back.morph, p));
        fuzzyCompare(at.w, cur.w, 1e-9);
        fuzzyCompare(at.h, cur.h, 1e-9);
        const slopeOld = (m.to.h - m.from.h) / (m.p1 - m.p0);
        const slopeNew = (back.morph.to.h - back.morph.from.h) / (back.morph.p1 - back.morph.p0);
        fuzzyCompare(slopeNew, slopeOld, 1e-6);
        // from rest: a fresh morph from the shape shown now
        const fresh = Morph.retarget(m, 1, false, m.to, m.from);
        verify(fresh.restart);
        compare(fresh.p - fresh.morph.p0, 1);
    }

    // ---- the view, frame by frame ---------------------------------------------------------------
    function sampleTransition(view, target, samples) {
        const stack = findChild(view, "mainStack");
        verify(stack !== null);
        const record = () => {
            const shape = { w: view.mainW, h: view.mainH, r: view.mainR };
            for (const item of [stack.current, stack._leaving]) {
                if (!item || item.opacity <= 0.01)
                    continue;
                // content scales about its top centre: what it covers of the shape's box
                const w = item.width * item.scale, h = item.height * item.scale;
                const outside = w > shape.w + 0.5 || h > shape.h + 0.5;
                samples.push({ shape: shape, outside: outside, masked: view.contentMasked,
                               incoming: item === stack.current, opacity: item.opacity, h: h });
            }
            samples.push({ shape: shape, outside: false, masked: view.contentMasked });
        };
        const conn = view.shapeRectsChanged.connect(record);
        view.presentation = presentation(target);
        tryVerify(() => view.shownView === presentation(target).view, 1000);
        tryVerify(() => !view.transitioning, 3000);
        view.shapeRectsChanged.disconnect(record);
        record();
    }

    function test_open_and_close_card_data() {
        return [
            { tag: "classic media", preset: "classic", pill: "compact-media", card: "expanded-media" },
            { tag: "classic timer", preset: "classic", pill: "compact-timer", card: "expanded-timer" },
            { tag: "three-part media", preset: "three-part", pill: "compact-media", card: "expanded-media" },
            { tag: "three-part timer", preset: "three-part", pill: "compact-timer", card: "expanded-timer" },
            { tag: "glass media", preset: "glass", pill: "compact-media", card: "expanded-media" },
            { tag: "clean timer", preset: "clean", pill: "compact-timer", card: "expanded-timer" }
        ];
    }

    function test_open_and_close_card(data) {
        const view = createTemporaryObject(viewComponent, tc, { preset: T.defaultTokens(data.preset) });
        verify(view !== null);
        view.presentation = presentation(data.pill);
        tryVerify(() => view.shownView === "compact" && view.mainW > 0, 1000);
        wait(50);
        view.animationFactor = 1;
        for (const dir of ["open", "close"]) {
            const samples = [];
            const from = { w: view.mainW, h: view.mainH, r: view.mainR };
            sampleTransition(view, dir === "open" ? data.card : data.pill, samples);
            verify(samples.length > 10, dir + ": sampled " + samples.length);
            const to = samples[samples.length - 1].shape;
            const grows = to.r > from.r;
            let last = from.r, capsuleGap = 0;
            for (const s of samples) {
                const sh = s.shape;
                verify(sh.r <= Math.min(sh.w, sh.h) / 2 + 0.01, dir + ": radius within the shape");
                // one way only (a bounce of the size below the target may clamp it by < 1 px)
                verify(grows ? sh.r >= last - 0.75 : sh.r <= last + 0.75,
                       dir + ": radius monotonic " + last.toFixed(2) + " -> " + sh.r.toFixed(2));
                last = grows ? Math.max(last, sh.r) : Math.min(last, sh.r);
                capsuleGap = Math.max(capsuleGap, Math.min(sh.w, sh.h) / 2 - sh.r);
                // content larger than the shape shows only through the rounded mask
                verify(!s.outside || s.masked, dir + ": content outside the shape without the mask, shape "
                       + JSON.stringify(sh));
                // the incoming card content shows only once the shape has grown towards it
                if (dir === "open" && s.incoming && s.opacity > 0.05)
                    verify(sh.h >= Math.min(to.h, s.h) * 0.6, dir + ": content before the shape has room, h="
                           + sh.h.toFixed(1) + " opacity " + s.opacity.toFixed(2));
            }
            verify(capsuleGap > 2, dir + ": the shape leaves the capsule on the way (" + capsuleGap.toFixed(2) + ")");
            // at rest: the target radius of the preset, no mask layer
            verify(!view.contentMasked, dir + ": no mask at rest");
            verify(!findChild(view, "mainContent").layer.enabled, dir + ": no layer at rest");
            if (dir === "open")
                fuzzyCompare(view.mainR, Math.min(view.st.expanded.radius, view.mainH / 2), 0.01);
            else
                fuzzyCompare(view.mainR, view.mainH / 2, 0.01);
        }
    }

    // ---- circles merged into a card leave nothing behind --------------------------------------
    function test_no_bump_after_merge_data() {
        return [
            { tag: "minimal to card", style: "expressive", steps: [["minimal", 0], ["expanded-media", 0]] },
            { tag: "hud to card, interrupted split", style: "expressive", steps: [["compact-media", 0], ["hud-volume", 90], ["expanded-media", 0]] },
            { tag: "minimal to card, smooth", style: "smooth", steps: [["minimal", 0], ["expanded-media", 0]] },
            { tag: "two circles, back and forth", style: "expressive", steps: [["minimal-two", 0], ["expanded-media", 120], ["minimal", 120], ["expanded-media", 0]] }
        ];
    }

    function test_no_bump_after_merge(data) {
        const view = createTemporaryObject(viewComponent, tc, { preset: T.defaultTokens("classic"), animationStyle: data.style });
        verify(view !== null);
        view.presentation = presentation(data.steps[0][0]);
        tryVerify(() => view.mainW > 0, 1000);
        wait(50);
        view.animationFactor = 1;
        for (let i = 1; i < data.steps.length; ++i) {
            view.presentation = presentation(data.steps[i][0]);
            if (data.steps[i][1] > 0)
                wait(data.steps[i][1]);
        }
        tryVerify(() => view.shownView === "expanded" && !view.transitioning, 4000);
        wait(50);
        verify(!view.c0Present && !view.c1Present, "no circle at rest");
        compare(view.c0W, 0, "satellite width 0");
        compare(view.c1W, 0, "satellite width 0");
        verify(!view.gooVisible, "viscous shape inactive");
        compare(view.shapeRects.length, 1, "only the card: " + JSON.stringify(view.shapeRects));
        compare(view.k0 + view.k1 + view.s0 + view.s1, 0, "no neck left");
    }
}
