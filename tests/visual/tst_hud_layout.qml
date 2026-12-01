// SPDX-License-Identifier: GPL-3.0-or-later
//
// HUD layout: the value text and the bar never overlap, in every built-in
// preset, whether the title is a short value ("80 %") or a whole OSD sentence. Run with
// qmltestrunner -platform offscreen.
import QtQuick
import QtTest
import "../../qml/views"
import "../../qml/views/style.mjs" as Style

TestCase {
    id: tc
    name: "HudLayout"
    when: windowShown
    visible: true           // the items report their own visibility
    width: 400
    height: 80

    Component {
        id: hudComp
        HudContent {}
    }

    function presetFile(id) {
        const xhr = new XMLHttpRequest();
        xhr.open("GET", Qt.resolvedUrl("../../presets/" + id + ".json"), false);
        xhr.send();
        return JSON.parse(xhr.responseText);
    }

    function test_value_never_overlaps_bar_data() {
        const rows = [];
        for (const p of ["classic", "three-part", "glass", "clean"])
            for (const t of ["Громкость 80 %", "Volume 80 %", "80 %", ""])
                rows.push({ tag: p + ":" + t, preset: p, title: t });
        return rows;
    }

    function test_value_never_overlaps_bar(data) {
        const st = Style.resolve(presetFile(data.preset), {});
        const hud = createTemporaryObject(hudComp, tc, {
            st: st,
            activity: { id: "osd", kind: "volume", title: data.title, progress: 0.8,
                        icon: "audio-volume-high" }
        });
        verify(hud);
        hud.width = hud.implicitWidth;
        hud.height = hud.implicitHeight;
        waitForRendering(hud);
        const value = findChild(hud, "hudValue");
        const bar = findChild(hud, "hudBar");
        verify(value && bar, "value text and bar exist");
        // drawn text (paintedWidth, right-aligned) stays inside its slot and right of the bar
        const textLeft = value.x + value.width - Math.min(value.paintedWidth, value.width);
        verify(bar.x + bar.width <= textLeft, "bar ends " + (bar.x + bar.width) + " before text " + textLeft);
        verify(value.paintedWidth <= value.width + 0.5, "text fits its slot");
        verify(bar.width >= 40, "bar keeps a usable length: " + bar.width);
        if (data.title === "80 %")
            compare(value.text, "80 %");
        else
            compare(value.text, "80");
    }

    // A flash in the pill draws the compact composition (hud): title, " · subtitle" and
    // the trailing slot, all inside the pill and without overlap; the subtitle elides first.
    function test_flash_subtitle_and_trailing_data() {
        const rows = [];
        for (const p of ["classic", "three-part", "glass", "clean"]) {
            rows.push({ tag: p + ":short", preset: p, subtitle: "2 h left" });
            rows.push({ tag: p + ":long", preset: p,
                        subtitle: "a very long subtitle that cannot fit into the pill at all, not even close" });
        }
        return rows;
    }

    function test_flash_subtitle_and_trailing(data) {
        const st = Style.resolve(presetFile(data.preset), {});
        const hud = createTemporaryObject(hudComp, tc, {
            st: st,
            activity: { id: "f", kind: "status", title: "Aurora Buds connected", subtitle: data.subtitle,
                        icon: "audio-headphones", trailing: { type: "ring", value: 0.8 } }
        });
        verify(hud);
        hud.width = hud.implicitWidth;
        hud.height = hud.implicitHeight;
        waitForRendering(hud);
        const label = findChild(hud, "hudLabel"), sub = findChild(hud, "hudSubtitle");
        const trail = findChild(hud, "hudTrailing"), bar = findChild(hud, "hudBar");
        verify(!bar.visible, "no bar without a value");
        verify(trail.visible && trail.implicitWidth > 0, "the trailing ring is drawn");
        verify(hud.width <= Math.max(st.compact.maxWidth, label.implicitWidth + 200), "width " + hud.width);
        compare(label.text, "Aurora Buds connected");
        verify(label.paintedWidth <= label.width + 0.5, "the title is not cut by the cap");
        if (!st.compact.showSubtitle) {
            verify(!sub.visible, "compact.showSubtitle off: no subtitle");
            return;
        }
        verify(sub.visible, "the subtitle is drawn");
        verify(sub.text.indexOf(data.subtitle.substr(0, 8)) > 0, sub.text);
        verify(sub.x >= label.x + label.width - 0.5, "subtitle after the title");
        verify(sub.x + sub.width <= trail.x + 0.5, "subtitle " + (sub.x + sub.width) + " before the ring " + trail.x);
        verify(trail.x + trail.implicitWidth <= hud.width + 0.5, "the ring inside the pill");
        if (data.subtitle.length > 40)
            verify(sub.width < sub.implicitWidth, "a long subtitle elides");
    }

    // the private flag and compact.showSubtitle hide the subtitle; a HUD with a value keeps its bar
    function test_flash_subtitle_hidden_and_hud_unchanged() {
        const st = Style.resolve(presetFile("classic"), {});
        let hud = createTemporaryObject(hudComp, tc, {
            st: st, activity: { id: "p", title: "Secret", subtitle: "detail", private: true }
        });
        hud.width = hud.implicitWidth;
        verify(!findChild(hud, "hudSubtitle").visible, "private: no subtitle");
        verify(!findChild(hud, "hudTrailing").visible, "no trailing slot");
        hud = createTemporaryObject(hudComp, tc, {
            st: st, activity: { id: "osd", kind: "volume", title: "80 %", subtitle: "Speakers", progress: 0.8 }
        });
        hud.width = hud.implicitWidth;
        verify(findChild(hud, "hudBar").visible, "the HUD bar");
        verify(!findChild(hud, "hudSubtitle").visible && !findChild(hud, "hudTrailing").visible,
               "the HUD bar layout stays: no subtitle, no ring");
        compare(hud.implicitWidth, st.hud.width);
    }
}
