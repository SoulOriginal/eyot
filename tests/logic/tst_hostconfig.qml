// SPDX-License-Identifier: GPL-3.0-or-later
//
// Host configuration helpers of Main.qml (qml/host/config.mjs): settings validation with the
// last good fallback, preset resolution with Plasma's colour scheme for "auto",
// and the shipped preset files against the built-in token tables.
// Needs QML_XHR_ALLOW_FILE_READ=1 (run.sh sets it). Colour schemes are invented fixtures.

import QtQuick
import QtTest

import "../../qml/host/config.mjs" as Config
import "../../qml/logic/schema.mjs" as Schema
import "../../qml/logic/tokens.mjs" as T

TestCase {
    name: "HostConfig"

    // What PlasmaGlobals hands over (colours already "#rrggbb").
    readonly property var theme: ({
        colors: {
            Header: { BackgroundNormal: "#202224", ForegroundNormal: "#f0f1f2" },
            Window: { BackgroundNormal: "#2a2c2e", ForegroundNormal: "#e0e1e2", ForegroundPositive: "#27ae60",
                      ForegroundNegative: "#da4453", ForegroundNeutral: "#f67400" },
            Selection: { BackgroundNormal: "#3daee9" }
        },
        accentColor: "#94e2d5",
        font: { family: "Example Sans", pointSize: 10 },
        colorScheme: "Example"
    })

    function presetFile(id) {
        const xhr = new XMLHttpRequest();
        xhr.open("GET", Qt.resolvedUrl("../../presets/" + id + ".json"), false);
        xhr.send();
        return JSON.parse(xhr.responseText);
    }

    function test_plain_copies_array_likes() {
        // a Qt sequence: index keys and a length that is not an enumerable key
        const seq = { 0: "a", 1: { x: [1, 2] } };
        Object.defineProperty(seq, "length", { value: 2, enumerable: false });
        const p = Config.plain({ list: seq, n: 3, s: "x", nested: { a: null } });
        verify(Array.isArray(p.list));
        compare(p.list.length, 2);
        compare(p.list[0], "a");
        verify(Array.isArray(p.list[1].x));
        compare(p.n, 3);
        compare(p.nested.a, null);
        // an object that merely has a "length" key stays an object
        const o = Config.plain({ length: 5, other: 1 });
        verify(!Array.isArray(o));
        compare(o.other, 1);
    }

    function test_scheme_groups() {
        const s = Config.scheme(theme);
        compare(s["Colors:Header"].BackgroundNormal, "#202224");
        compare(s["Colors:Window"].ForegroundNegative, "#da4453");
        compare(s["Colors:Selection"].BackgroundNormal, "#3daee9");
        compare(s.General.AccentColor, "#94e2d5");
        compare(s.General.font, "Example Sans");
        // nothing known: empty groups, no exception
        compare(Object.keys(Config.scheme(null)).join(","), "General");
    }

    function test_auto_tokens_follow_the_theme() {
        const r = Config.tokens(Schema.defaultSettings(), {}, theme);
        compare(r.presetId, "three-part");
        // three-part background: header background with its alpha (0xb8)
        compare(r.tokens.color.background, "#b8202224");
        compare(r.tokens.color.foreground, "#fff0f1f2");
        compare(r.tokens.color.accent, "#ff94e2d5");
        compare(r.tokens.font.family, "Example Sans");
        // the pill radius is resolved for the view
        compare(r.tokens.shape.radius, r.tokens.shape.height / 2);
    }

    function test_unknown_preset_falls_back() {
        const s = Schema.defaultSettings();
        s.preset = "no-such-preset";
        const r = Config.tokens(s, {}, theme);
        compare(r.presetId, T.DEFAULT_PRESET);
        verify(r.warnings.length > 0);
    }

    function test_user_presets_and_builtins() {
        // Host.presets carries built-in files too (builtin: true); they are not user presets.
        const all = {
            "three-part": { id: "three-part", builtin: true, tokens: { shape: { height: 99 } } },
            "mine": { schemaVersion: 1, id: "mine", builtin: false, "extends": "glass",
                      tokens: { shape: { height: 40 } } }
        };
        const u = Config.userPresets(all);
        compare(Object.keys(u).join(","), "mine");
        verify(u.mine.builtin === undefined);
        const s = Schema.defaultSettings();
        s.preset = "mine";
        const r = Config.tokens(s, all, theme);
        compare(r.presetId, "mine");
        compare(r.tokens.shape.height, 40);
        compare(r.tokens.blur.enabled, true);          // inherited from glass
        // the built-in table wins over a file that claims a built-in id
        s.preset = "three-part";
        compare(Config.tokens(s, all, theme).tokens.shape.height, 34);
    }

    function test_settings_keep_last_good() {
        const good = Config.settings({ schemaVersion: 1, preset: "glass" }, null);
        compare(good.value.preset, "glass");
        const bad = Config.settings({ schemaVersion: 999 }, good.value);
        compare(bad.value.preset, "glass");
        verify(bad.warnings.length > 0);
        // no settings file: the defaults, quietly
        const none = Config.settings({}, good.value);
        compare(none.value.preset, T.DEFAULT_PRESET);
        compare(none.warnings.length, 0);
    }

    // The preset files in presets/ are the built-in presets as documents: validated, they give
    // exactly the built-in token tables.
    function test_preset_files_match_builtins() {
        for (const id of T.BUILTIN_IDS) {
            const doc = presetFile(id);
            compare(doc.id, id);
            const flat = T.flatten(doc.tokens, []);
            const builtin = T.builtinFlat(id);
            const keys = Object.keys(builtin);
            for (const k of keys) {
                const r = T.validateToken(k, flat[k], Object.keys(builtin["motion.springs"] || T.DEFAULT_SPRINGS));
                verify(r.ok, id + " " + k + " is valid");
                compare(JSON.stringify(r.value), JSON.stringify(builtin[k]), id + " " + k);
            }
            compare(Object.keys(flat).length, keys.length, id + ": no extra tokens");
        }
    }
}
