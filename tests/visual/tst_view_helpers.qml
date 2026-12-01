// SPDX-License-Identifier: GPL-3.0-or-later
//
// Pure helpers of the island view: layout, slots and style resolution. Run with qmltestrunner -platform offscreen.
import QtQuick
import QtTest
import "../../qml/views/layout.mjs" as Layout
import "../../qml/views/slots.mjs" as Slots
import "../../qml/views/style.mjs" as Style

TestCase {
    name: "ViewHelpers"

    function presetFile(id) {
        const xhr = new XMLHttpRequest();
        xhr.open("GET", Qt.resolvedUrl("../../presets/" + id + ".json"), false);
        xhr.send();
        return JSON.parse(xhr.responseText);
    }

    // ---- layout ---------------------------------------------------------------------------
    function test_even_and_centre() {
        compare(Layout.even(127.2), 128);
        compare(Layout.even(128), 128);
        compare(Layout.quantise(121, 8), 128);
        // An even width on an even surface is centred to the pixel
        compare(Layout.centreX(900, 128), 386);
        compare(386 + 128 / 2, 900 / 2);
        compare(Layout.concentric(42, 14), 28);
        compare(Layout.clampRadius(42, 300, 37), 18.5);
    }

    function test_compact_width() {
        const st = Style.resolve(presetFile("classic"), {});
        // parts below the minimum widen to partMinWidth (52); trailing "none" is left out
        const a = Layout.compactWidth(st, 30, 0, 0);
        compare(a.width, Layout.quantise(2 * 12 + 52, 8));
        const b = Layout.compactWidth(st, 120, 40, 0);
        compare(b.width % 8, 0);
        verify(b.width >= 2 * 12 + 120 + 8 + 52);
        // capped at compact.maxWidth; the leading part shrinks so the title elides
        const c = Layout.compactWidth(st, 900, 30, 0);
        compare(c.width, 360);
        compare(c.leading + c.trailing + 2 * 12 + 8, 360);
        // a centre clock keeps both parts equal (time at the exact centre)
        const tp = Style.resolve(presetFile("three-part"), {});
        const d = Layout.compactWidth(tp, 150, 30, 44);
        compare(d.leading, d.trailing);
        compare(d.width % 2, 0);
        verify(d.width <= 440);
        const e = Layout.compactWidth(tp, 600, 30, 44);
        compare(e.width, 440);
        compare(2 * e.leading + 2 * 16 + 2 * 12 + 44 <= 440, true);
    }

    function test_three_part_mirrors_sides() {
        const tp = Style.resolve(presetFile("three-part"), {});
        const r = Layout.threePartWidth(tp, 110, 44, 30);
        compare(r.side, 110);
        compare(r.width, Layout.even(2 * 16 + 2 * 110 + 44 + 2 * 12));
    }

    function test_circle_and_card() {
        const st = Style.resolve(presetFile("classic"), {});
        compare(Layout.circleWidth(st, 10), 37);            // a circle
        compare(Layout.circleWidth(st, 200), 45);          // oval up to maxWidth
        compare(Layout.cardWidth(st, 1920), 408);
        compare(Layout.cardWidth(st, 400), 378);           // screen - 2 * 11
        compare(Layout.cardHeight(st, 10), 84);
        compare(Layout.cardHeight(st, 500), 160);
        compare(Layout.cardHeight(st, 90), 90 + 28);
    }

    function test_rest_rects_mask_and_blur() {
        const st = Style.resolve(presetFile("classic"), {});
        const rest = Layout.restRects(st, 900, { w: 200, h: 37, r: 18.5 }, [{ w: 38, side: 1 }]);
        compare(rest.length, 2);
        compare(rest[0].x, 350);
        compare(rest[1].x, 450 + 100 + 6);
        compare(rest[1].width, 38);
        const from = Layout.restRects(st, 900, { w: 120, h: 37, r: 18.5 }, []);
        compare(Layout.unionRects(from, rest).length, 3);
        const blur = Layout.intersectRects(from, rest);
        compare(blur.length, 1);
        compare(blur[0].width, 120);
        const mask = Layout.maskRects(rest, 1);
        compare(mask[0].x, 349);
        compare(mask[0].width, 202);
        verify(Layout.sameRects(mask, Layout.maskRects(rest, 1)));
        verify(!Layout.sameRects(mask, Layout.maskRects(from, 1)));
        compare(Layout.restRects(st, 900, { w: 0, h: 37, r: 18.5 }, []).length, 0, "hidden: no shape");
    }

    // ---- slots ----------------------------------------------------------------------------
    function test_slot_derivation() {
        compare(Slots.leadingSlot({ kind: "timer", image: "/a.png", icon: "x" }).type, "image");
        compare(Slots.leadingSlot({ kind: "timer", icon: "x" }).type, "icon");
        compare(Slots.leadingSlot({ kind: "timer" }).value, "timer");
        compare(Slots.trailingSlot({ countdown: 5000, progress: 0.3 }).type, "countdown");
        compare(Slots.trailingSlot({ progress: 0.3 }).type, "ring");
        compare(Slots.trailingSlot({ indeterminate: true }).type, "spinner");
        compare(Slots.trailingSlot({ title: "x" }).type, "none");
        compare(Slots.trailingSlot({ kind: "media", progress: 0.3 }).type, "equalizer");
        compare(Slots.trailingSlot({ kind: "media", trailing: { type: "text", value: "LIVE" } }).type, "text");
        compare(Slots.minimalSlot({ kind: "timer", countdown: 9000, icon: "x" }).type, "countdown");
        compare(Slots.minimalSlot({ kind: "media", image: "/a.png" }).type, "image");
        // The status glyph of an ended activity
        const ended = Slots.trailingSlot({ state: "ended", status: "error", progress: 0.5 });
        compare(ended.value, "cross");
        compare(ended.color, "negative");
        compare(Slots.compactParts({ title: "T", subtitle: "S", private: true }, {}).subtitle, "");
    }

    function test_card_model() {
        const raw = Slots.cardModel({ id: "a", kind: "progress", title: "T", body: "B", progress: 0.4,
                                      actions: [{ id: "x", label: "X" }, { label: "no id" }, { id: "y" }, { id: "z" }, { id: "w" }] });
        compare(raw.layout, "standard");
        compare(raw.trailing.type, "ring");
        compare(raw.actions.length, 3);
        // the presenter's card: layout and regions; role-tagged text is drawn as title/body
        const card = Slots.cardModel({ id: "b", title: "T", subtitle: "S", body: "B", layout: "list", cardMasked: true,
                                       regions: { center: [{ type: "text", value: "T", role: "title" },
                                                           { type: "text", value: "one" }, { type: "text", value: "two" }] } });
        compare(card.layout, "list");
        compare(card.center.length, 2);
        compare(card.subtitle, "", "masked while sharing");
        compare(Slots.cardModel({ kind: "media", title: "M" }).layout, "media");
    }

    function test_content_keys() {
        const a = { id: "a", title: "T", progress: 0.2 };
        const b = { id: "a", title: "T", progress: 0.7 };
        compare(Slots.contentKey("compact", a), Slots.contentKey("compact", b), "value change in place");
        verify(Slots.contentKey("compact", a) !== Slots.contentKey("compact", { id: "a", title: "T", countdown: 5 }));
        verify(Slots.contentKey("compact", a) !== Slots.contentKey("compact", { id: "c", title: "T", progress: 0.2 }));
        // Transients of one merge key replace in place
        compare(Slots.contentKey("hud", { id: "t-1", mergeKey: "hud.volume", progress: 0.2 }),
                Slots.contentKey("hud", { id: "t-2", mergeKey: "hud.volume", progress: 0.8 }));
    }

    function test_time_formats() {
        const now = 1000000;
        compare(Slots.formatCountdown(now + 272000, now, false), "4:32");
        compare(Slots.formatCountdown(now + 3723000, now, false), "1:02:03");
        compare(Slots.formatCountdown(now + 272000, now, true), "5m");
        compare(Slots.formatCountdown(now + 45000, now, true), "45s");
        compare(Slots.formatCountdown(now - 5000, now, false), "0:00");
        compare(Slots.formatCountup(now - 65000, now, false), "1:05");
        compare(Slots.nextTick("countdown", now + 272400, now, false), 400);
        compare(Slots.nextTick("countdown", now + 272400, now, true), 32400);
        compare(Slots.nextTick("countdown", now - 1, now, false), -1);
        compare(Slots.glyphForIcon("audio-volume-high"), "volume");
        compare(Slots.glyphForIcon("audio-volume-muted"), "volume-muted");
        compare(Slots.glyphForIcon("org.example.app"), "");
        compare(Slots.toArray({ length: 2, 0: "a", 1: "b" }).join(), "a,b");
    }

    // ---- style ------------------------------------------------------------------------------
    function test_style_tokens() {
        const classic = Style.resolve(presetFile("classic"), {});
        compare(classic.shape.height, 37);
        compare(classic.shape.radius, 18.5);
        compare(classic.color.background, "#ff000000");
        compare(classic.idle.mode, "hidden");
        compare(classic.expanded.radius, 42);
        // flat tokens work as well
        const flat = Style.resolve({ "shape.height": 40, "color.background": "#112233" }, {});
        compare(flat.shape.height, 40);
        compare(flat.color.background, "#ff112233");
    }

    function test_auto_from_theme() {
        const theme = { background: "#202326", foreground: "#fcfcfc", accent: "#3daee9", fontFamily: "Noto Sans" };
        const tp = Style.resolve(presetFile("three-part"), { theme: theme });
        compare(tp.color.background, "#b8202326");
        compare(tp.color.foreground, "#fffcfcfc");
        compare(tp.color.foregroundDim, "#bffcfcfc");
        compare(tp.color.accent, "#ff3daee9");
        compare(tp.edge.color, "#1afcfcfc");
        compare(tp.font.family, "Noto Sans");
        // without a theme the fallbacks of apply
        compare(Style.resolve(presetFile("three-part"), {}).color.background, "#b80c0c0c");
    }

    function test_glass_blur_and_gradient() {
        const withBlur = Style.resolve(presetFile("glass"), { blurAvailable: true });
        compare(withBlur.color.background, "#a3181a1a");
        compare(withBlur.edge.gradient.stops.length, 4);
        compare(withBlur.edge.gradient.angle, 155);
        compare(withBlur.shadow.blur, 30);
        // no blur: the denser fallback and a flat edge
        const noBlur = Style.resolve(presetFile("glass"), { blurAvailable: false });
        compare(noBlur.color.background, "#cc1a1c1c");
        compare(noBlur.edge.gradient, null);
        compare(Style.withAlpha("#123456", 0.5), "#80123456");
        compare(Style.parseColor("nonsense"), null);
    }

    // A click on the media progress bar seeks to a fraction with four digits.
    function test_seek_action() {
        compare(Slots.seekAction(50, 200), "seek:0.2500");
        compare(Slots.seekAction(-5, 200), "seek:0.0000");
        compare(Slots.seekAction(500, 200), "seek:1.0000");
        compare(Slots.seekAction(10, 0), "seek:0.0000");
        compare(Slots.seekAction(1, 3), "seek:0.3333");
    }

    // A built-in HUD over 100 % (progress 1.25 of maximum 1.5) is drawn as a warning.
    function test_hud_over_hundred() {
        const over = Slots.hudModel({ progress: 1.25, maximum: 1.5, title: "125" });
        compare(over.value.toFixed(4), (1.25 / 1.5).toFixed(4));
        verify(over.over);
        const normal = Slots.hudModel({ progress: 0.5, maximum: 1.5, title: "50" });
        verify(!normal.over);
        compare(Slots.hudModel({ progress: 0.5, title: "50" }).value, 0.5);
    }

    // the clean preset: a plain black capsule of 28 px, no edge, the three-part layout
    function test_clean_preset() {
        const st = Style.resolve(presetFile("clean"), {});
        compare(st.shape.height, 28);
        compare(st.shape.radius, 14);
        compare(st.color.background, "#ff000000");
        compare(st.color.foreground, "#ffffffff");
        compare(st.edge.width, 0);
        compare(st.edge.highlightTop, "", "no highlight");
        compare(st.shadow.color, "", "no shadow");
        compare(st.blur.enabled, false);
        compare(st.idle.mode, "threePart");
        compare(st.compact.center, "clock", "the clock stays while something happens");
        verify(!st.compact.showSubtitle, "only the title in the pill");
        // the user's capsule: 12 px padding, 10 px gaps, the time at the exact centre and an
        // empty status part as wide as the date (about 207 px for a 67 px date and a 26 px time)
        const tp = Layout.threePartWidth(st, 67, 26, 0);
        compare(tp.side, 67);
        compare(tp.width, 2 * 12 + 2 * 67 + 26 + 2 * 10);
    }

    // the shared element needs the same picture on both sides
    function test_same_slot() {
        verify(Slots.sameSlot({ type: "image", value: "/a.png" }, { type: "image", value: "/a.png", color: "auto" }));
        verify(!Slots.sameSlot({ type: "image", value: "/a.png" }, { type: "image", value: "/b.png" }));
        verify(!Slots.sameSlot({ type: "icon", value: "x" }, { type: "glyph", value: "x" }));
        verify(!Slots.sameSlot(null, { type: "icon", value: "x" }));
    }

    // A volume above 100 % is drawn in the warning colour (value above the maximum, or
    // the source's `over` flag when the value is a fraction of a larger maximum)
    function test_hud_over_amplification() {
        verify(!Slots.hudModel({ progress: 0.8 }).over);
        verify(Slots.hudModel({ progress: 1.2 }).over);
        const flagged = Slots.hudModel({ progress: 0.8, over: true, title: "120" });
        verify(flagged.over);
        compare(flagged.value, 0.8);
        compare(Slots.hudModel({ progress: 0.75, maximum: 1.5 }).value, 0.5);
    }

    // Corner elements of a card keep the card's padding from its rounded outline
    function test_card_corner_inset() {
        // classic card held at 84 px: a 44 px round tile centred in it needs no more than the padding
        compare(Layout.cornerInset(42, 84, 14, 22, 20, 64), 14);
        // a square text box at the same height moves in, but less than the radius
        const t = Layout.cornerInset(42, 84, 14, 0, 28, 56);
        verify(t > 14 && t < 42, "text inset " + t);
        // beside the straight part of a tall card's side: just the padding
        compare(Layout.cornerInset(42, 160, 14, 0, 60, 100), 14);
        // a small radius never adds anything
        compare(Layout.cornerInset(8, 84, 14, 0, 14, 40), 14);
        // the distance from the outline is at least the margin on the diagonal
        const r = 17, top = 100 - 14 - 34, x = Layout.cornerInset(42, 100, 14, r, top, top + 34);
        const cx = x + r, cy = top + 34 - r;           // bottom-left corner centre of the element
        const d = Math.hypot(42 - cx, cy - (100 - 42)) + r;
        verify(42 - d >= 14 - 1e-6, "gap " + (42 - d));
        // the diagonal inset of a corner element
        compare(Layout.cornerDiagonal(28, 28), 0);
        fuzzyCompare(Layout.cornerDiagonal(28, 14), 14 * (1 - Math.SQRT1_2), 1e-9);
    }
}
