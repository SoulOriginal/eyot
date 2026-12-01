// SPDX-License-Identifier: GPL-3.0-or-later
//
// The settings window's model (qml/settings/settingsmodel.mjs): loading, edits, user copies of built-in presets, Apply plans, import, export,
// duplicate, rename, delete rules, factory reset. Fixtures are invented.

import QtQuick
import QtTest

import "../../qml/settings/settingsmodel.mjs" as M
import "../../qml/logic/schema.mjs" as S
import "../../qml/logic/tokens.mjs" as T

TestCase {
    name: "SettingsModel"

    function preset(id, ext, tokens, name) {
        return JSON.stringify({ schemaVersion: 1, id: id, name: name || id, description: "", "extends": ext,
                                tokens: tokens || {} });
    }

    function makeState(settings, files, builtins) {
        return M.createState({ settingsText: settings === undefined ? null : settings,
                               builtinTexts: builtins || [], presetFiles: files || [] });
    }

    // ---- loading -------------------------------------------------------------------------------

    function test_load_without_files() {
        const s = makeState();
        compare(s.settingsError, "");
        compare(JSON.stringify(s.doc), "{\"schemaVersion\":1}");
        compare(s.builtinOrder.join(","), "classic,three-part,glass,clean");
        compare(M.activePresetId(s), "three-part");
        const list = M.presetList(s);
        compare(list.length, 4);
        verify(list[1].active);
        verify(list[0].builtin);
        verify(!M.isDirty(s));
    }

    function test_load_keeps_unknown_keys() {
        const text = JSON.stringify({ schemaVersion: 1, preset: "glass", future: { thing: 1 },
                                      sources: { media: { enabled: false, newOption: "x" } } });
        let s = makeState(text);
        compare(M.activePresetId(s), "glass");
        s = M.setSetting(s, "mouse.hoverDelay", 250);
        const out = JSON.parse(M.planSave(s).settingsText);
        compare(out.future.thing, 1);
        compare(out.sources.media.newOption, "x");
        compare(out.sources.media.enabled, false);
        compare(out.mouse.hoverDelay, 250);
        compare(Object.keys(out)[0], "schemaVersion");
    }

    function test_load_errors() {
        let s = makeState("{ not json");
        verify(s.settingsError.indexOf("not valid JSON") === 0);
        compare(M.activePresetId(s), "three-part");
        verify(M.isDirty(M.setSetting(s, "mouse.wheel", "none")));
        s = makeState(JSON.stringify({ schemaVersion: 99, preset: "glass" }));
        verify(s.settingsError.indexOf("newer") > 0);
        // Apply replaces the file even without edits by the user (it could not be used anyway).
        verify(M.planSave(s).settingsText !== null);
        let big = "{\"schemaVersion\":1,\"x\":\"";
        while (big.length < 70000)
            big += "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        s = makeState(big + "\"}");
        verify(s.settingsError.indexOf("64 KiB") > 0);
    }

    function test_load_preset_files() {
        const files = [
            { file: "warm.json", text: preset("warm", "glass", { color: { accent: "#ffffb86c" } }, "Warm") },
            { file: "broken.json", text: "{" },
            { file: "glass.json", text: preset("glass", null) },
            { file: "loop-a.json", text: preset("loop-a", "loop-b") },
            { file: "loop-b.json", text: preset("loop-b", "loop-a") },
            { file: "unreadable.json", error: "cannot be read" }
        ];
        const s = makeState(null, files);
        verify(s.user.warm);
        compare(s.user.warm.file, "warm.json");
        const errs = s.presetErrors.map(e => e.file).sort().join(",");
        compare(errs, "broken.json,glass.json,loop-a.json,loop-b.json,unreadable.json");
        const list = M.presetList(s);
        compare(list[list.length - 1].id, "warm");          // user presets after built-ins
        verify(list.some(p => p.id === "loop-a"));           // still listed so it can be deleted
    }

    // ---- settings values ------------------------------------------------------------------------

    function test_set_setting_and_defaults() {
        let s = makeState();
        s = M.setSetting(s, "mouse.hoverDelay", 600);
        compare(s.doc.mouse.hoverDelay, 600);
        verify(M.isDirty(s));
        s = M.setSetting(s, "mouse.hoverDelay", 400);           // the default removes the key
        compare(s.doc.mouse, undefined);
        verify(!M.isDirty(s));
        s = M.setSetting(s, "priorities.media", "high");
        compare(M.settingValue(M.effectiveSettings(s).value, "priorities.media"), "high");
        s = M.setSetting(s, "priorities.media", "");
        compare(s.doc.priorities, undefined);
        compare(M.settingValue(M.effectiveSettings(s).value, "priorities.media"), "");
        s = M.setSetting(s, "sources.media.timeout", 30);
        compare(M.settingValue(M.effectiveSettings(s).value, "sources.media.timeout"), 30);
        s = M.setSetting(s, "sources.media.timeout", null);
        compare(s.doc.sources, undefined);
        s = M.resetSettings(M.setSetting(s, "api.enabled", false), ["api.enabled"]);
        compare(s.doc.api, undefined);
    }

    function test_placement_and_animation_style() {
        let s = makeState();
        let e = M.effectiveSettings(s);
        compare(M.settingValue(e.value, "placement.mode"), "screen-top");
        compare(M.settingValue(e.value, "placement.panelThickness"), "auto");
        compare(M.settingValue(e.value, "placement.panelInset"), 2);
        compare(M.settingValue(e.value, "appearance.animationStyle"), "expressive");
        compare(M.settingDefault("appearance.animationStyle"), "expressive");
        s = M.setSetting(s, "placement.mode", "in-top-panel");
        s = M.setSetting(s, "placement.panelThickness", 32);
        s = M.setSetting(s, "appearance.animationStyle", "simple");
        e = M.effectiveSettings(s);
        compare(M.settingValue(e.value, "placement.mode"), "in-top-panel");
        compare(M.settingValue(e.value, "placement.panelThickness"), 32);
        compare(M.settingValue(e.value, "appearance.animationStyle"), "simple");
        compare(e.warnings.length, 0);
        s = M.setSetting(s, "placement.panelThickness", "auto");
        compare(s.doc.placement.panelThickness, undefined);   // the default is not stored
        s = makeState(JSON.stringify({ schemaVersion: 1, placement: { mode: "sideways", panelThickness: 400 } }));
        e = M.effectiveSettings(s);
        compare(M.settingValue(e.value, "placement.mode"), "screen-top");
        compare(M.settingValue(e.value, "placement.panelThickness"), "auto");
        verify(e.warnings.some(w => w.indexOf("placement.mode") >= 0));
        // the panel widget's anchor: on by default, a boolean
        compare(M.settingValue(M.effectiveSettings(makeState()).value, "placement.followAnchor"), true);
        s = M.setSetting(makeState(), "placement.followAnchor", false);
        compare(M.settingValue(M.effectiveSettings(s).value, "placement.followAnchor"), false);
        s = makeState(JSON.stringify({ schemaVersion: 1, placement: { followAnchor: "yes" } }));
        compare(M.settingValue(M.effectiveSettings(s).value, "placement.followAnchor"), true);
    }

    // ---- tokens --------------------------------------------------------------------------------

    function test_edit_builtin_makes_a_copy() {
        let s = makeState();
        s = M.setToken(s, "color.accent", "#ff112233");
        compare(M.activePresetId(s), "three-part-custom");
        const copy = s.user["three-part-custom"].doc;
        compare(copy["extends"], "three-part");
        compare(copy.name, "Three parts (custom)".replace("Three parts", s.builtins["three-part"].name));
        compare(JSON.stringify(copy.tokens), JSON.stringify({ color: { accent: "#ff112233" } }));
        const tv = M.tokenValues(s);
        compare(tv.flat["color.accent"], "#ff112233");
        compare(tv.parent["color.accent"], "auto");
        verify(!M.isTokenDefault(s, tv, "color.accent"));
        const plan = M.planSave(s);
        compare(plan.writes.length, 1);
        compare(plan.writes[0].file, "three-part-custom.json");
        verify(S.validatePreset(plan.writes[0].text).ok);
        compare(JSON.parse(plan.settingsText).preset, "three-part-custom");
        // a second edit stays in the same copy
        s = M.setToken(s, "shape.height", 40);
        compare(Object.keys(s.user).length, 1);
    }

    function test_unchanged_copy_is_dropped() {
        let s = makeState();
        s = M.setToken(s, "shape.height", 40);
        s = M.setToken(s, "shape.height", 34);          // back to the built-in value
        compare(JSON.stringify(s.user["three-part-custom"].doc.tokens), "{}");
        verify(!M.isDirty(s));
        const plan = M.planSave(s);
        compare(plan.writes.length, 0);
        compare(plan.settingsText, null);
        compare(Object.keys(plan.state.user).length, 0);
        // no-op edits of a built-in do not create a copy
        s = M.setToken(makeState(), "shape.height", 34);
        compare(Object.keys(s.user).length, 0);
    }

    function test_edit_user_preset_and_reset() {
        const files = [{ file: "warm.json", text: preset("warm", "glass", { color: { accent: "#ffffb86c" } }) }];
        let s = makeState(JSON.stringify({ schemaVersion: 1, preset: "warm" }), files);
        s = M.setToken(s, "expanded.radius", 12);
        compare(s.user.warm.doc.tokens.expanded.radius, 12);
        compare(s.user.warm.doc.tokens.color.accent, "#ffffb86c");
        s = M.setToken(s, "color.accent", "#ff94e2d5");     // equals the parent (glass): inherited again
        compare(s.user.warm.doc.tokens.color, undefined);
        s = M.resetTokens(s, ["expanded.radius"]);
        compare(JSON.stringify(s.user.warm.doc.tokens), "{}");
        const plan = M.planSave(s);
        compare(plan.writes.length, 1);
        compare(plan.writes[0].file, "warm.json");
    }

    function test_invalid_token_is_refused() {
        const s0 = makeState();
        const s = M.setToken(s0, "shape.height", 5000);
        verify(s.lastError !== "");
        compare(Object.keys(s.user).length, 0);
        compare(M.setToken(s0, "motion.grow", "nonexistent").lastError !== "", true);
    }

    function test_token_overrides_are_edited_in_place() {
        let s = makeState(JSON.stringify({ schemaVersion: 1, preset: "glass", tokenOverrides: { shape: { height: 44 } } }));
        let tv = M.tokenValues(s);
        compare(tv.flat["shape.height"], 44);
        compare(tv.overridden.join(","), "shape.height");
        s = M.setToken(s, "shape.height", 46);
        compare(s.doc.tokenOverrides.shape.height, 46);
        compare(Object.keys(s.user).length, 0);           // no copy: the override is the value shown
        s = M.setToken(s, "shape.height", 36);             // equals the preset: override dropped
        compare(s.doc.tokenOverrides.shape, undefined);
        s = M.clearOverrides(M.setToken(makeState(JSON.stringify({ schemaVersion: 1, tokenOverrides: { shape: { height: 44 } } })),
                                        "shape.height", 50));
        compare(s.doc.tokenOverrides, undefined);
    }

    function test_unknown_shipped_preset() {
        // A shipped preset that tokens.mjs does not know yet resolves through its document.
        const tint = preset("tint", null, { shape: { height: 26 }, color: { background: "#ff000000" } }, "Tint");
        let s = makeState(JSON.stringify({ schemaVersion: 1, preset: "tint" }), [], [tint]);
        compare(s.builtinOrder.join(","), "classic,three-part,glass,clean,tint");
        compare(M.activePresetId(s), "tint");
        compare(M.tokenValues(s).flat["shape.height"], 26);
        verify(M.hostPresets(s).tint.builtin);
        s = M.setToken(s, "shape.height", 28);
        compare(M.activePresetId(s), "tint-custom");
        compare(s.user["tint-custom"].doc["extends"], "tint");
        compare(M.tokenValues(s).flat["shape.height"], 28);
    }

    // ---- apply ---------------------------------------------------------------------------------

    function test_plan_save_and_commit() {
        const files = [{ file: "old.json", text: preset("old", "classic") }];
        let s = makeState(null, files);
        s = M.setSetting(s, "startup.autostart", false);
        s = M.selectPreset(s, "glass");
        let plan = M.planSave(s);
        compare(JSON.parse(plan.settingsText).preset, "glass");
        compare(plan.startup.autostart, false);
        compare(plan.startup.dbusActivation, undefined);
        s = plan.state;
        verify(!M.isDirty(s));
        compare(M.planSave(s).settingsText, null);
        s = M.revert(M.setSetting(s, "mouse.wheel", "none"));
        verify(!M.isDirty(s));
        compare(M.selectPreset(s, "missing").lastError, "unknown preset missing");
    }

    function test_factory_reset() {
        const files = [{ file: "a.json", text: preset("a", "glass") }];
        let s = makeState(JSON.stringify({ schemaVersion: 1, preset: "a", startup: { autostart: false } }), files);
        let r = M.factoryReset(s, false);
        compare(r.settingsText, "{\n  \"schemaVersion\": 1\n}\n");
        compare(r.removes.length, 0);
        compare(r.startup.autostart, true);
        verify(r.state.user.a);
        compare(M.activePresetId(r.state), "three-part");
        r = M.factoryReset(s, true);
        compare(r.removes.join(","), "a.json");
        compare(Object.keys(r.state.user).length, 0);
    }

    // ---- preset files --------------------------------------------------------------------------

    function test_import() {
        const s = makeState(null, [{ file: "warm.json", text: preset("warm", "glass") }]);
        let r = M.importPreset(s, preset("warm", "classic", { shape: { height: 30 } }, "Warm too"));
        verify(r.ok);
        compare(r.id, "warm-2");                           // id taken: renamed
        compare(r.file, "warm-2.json");
        verify(r.warnings.indexOf("renamed to warm-2") >= 0);
        r = M.importPreset(s, preset("glass", null));
        compare(r.id, "glass-2");                          // built-in id: renamed
        r = M.importPreset(s, preset("x", "nowhere"));
        verify(!r.ok);
        r = M.importPreset(s, JSON.stringify({ schemaVersion: 7, id: "x", tokens: {} }));
        verify(!r.ok && r.error.indexOf("newer") > 0);
        r = M.importPreset(s, "[1, 2");
        verify(!r.ok);
        r = M.importPreset(s, preset("ok", "glass", { shape: { height: 9999 }, nonsense: { a: 1 } }));
        verify(r.ok);
        verify(r.warnings.length >= 2);                    // invalid and unknown tokens dropped
        compare(JSON.parse(r.text).tokens.shape, undefined);
        const s2 = M.presetWritten(s, r.id, r.file, r.doc);
        verify(s2.user.ok && s2.savedUser.ok);
        verify(!M.isDirty(s2));
    }

    function test_duplicate() {
        let s = makeState(null, [{ file: "warm.json", text: preset("warm", "glass", { shape: { height: 30 } }, "Warm") }]);
        let r = M.duplicatePreset(s, "glass");
        compare(r.id, "glass-copy");
        compare(r.doc["extends"], "glass");
        compare(r.doc.name, s.builtins.glass.name + " (copy)");
        r = M.duplicatePreset(s, "warm");
        compare(r.doc["extends"], "glass");
        compare(r.doc.tokens.shape.height, 30);
        s = M.presetWritten(s, r.id, r.file, r.doc);
        compare(M.duplicatePreset(s, "warm-copy").id, "warm-copy-2");
        verify(!M.duplicatePreset(s, "none").ok);
    }

    function test_rename_and_delete_rules() {
        const files = [{ file: "a.json", text: preset("a", "glass", {}, "A") },
                       { file: "b.json", text: preset("b", "a", {}, "B") }];
        let s = makeState(JSON.stringify({ schemaVersion: 1, preset: "b" }), files);
        let r = M.renamePreset(s, "a", "  Nice\u0007 name ");
        verify(r.ok);
        compare(r.name, "Nice name");
        compare(JSON.parse(r.text).name, "Nice name");
        s = M.presetWritten(s, "a", r.file, r.doc);
        compare(s.user.a.doc.name, "Nice name");
        verify(!M.renamePreset(s, "glass", "x").ok);
        verify(!M.renamePreset(s, "a", "   ").ok);
        compare(M.canDeletePreset(s, "glass").reason, "builtin");
        compare(M.canDeletePreset(s, "b").reason, "active");
        compare(M.canDeletePreset(s, "a").reason, "parent");
        s = M.planSave(M.selectPreset(s, "classic")).state;
        verify(M.canDeletePreset(s, "b").ok);
        s = M.presetRemoved(s, "b");
        verify(M.canDeletePreset(s, "a").ok);
        verify(!M.isDirty(s));
    }

    function test_export() {
        const s = makeState(JSON.stringify({ schemaVersion: 1, tokenOverrides: { shape: { height: 50 } } }),
                        [{ file: "warm.json", text: preset("warm", "glass", { color: { accent: "#ffffb86c" } }, "Warm") }]);
        let r = M.exportPreset(s, "warm", false);
        verify(r.ok);
        compare(r.fileName, "warm.json");
        const d = JSON.parse(r.text);
        compare(d["extends"], null);
        compare(d.name, "Warm");
        compare(d.tokens.color.accent, "#ffffb86c");
        compare(d.tokens.shape.height, 36);                // full set, inherited from glass
        compare(Object.keys(T.flatten(d.tokens)).length, T.tokenNames().length);
        verify(S.validatePreset(r.text).ok);
        r = M.exportPreset(s, "three-part", true);
        const d2 = JSON.parse(r.text);
        compare(d2.tokens.color.background, "auto");        // auto kept
        compare(d2.tokens.shape.height, 50);                 // overrides baked in
        // a round trip through import gives the same look
        const imp = M.importPreset(s, r.text);
        verify(imp.ok);
        const s2 = M.presetWritten(s, imp.id, imp.file, imp.doc);
        compare(JSON.stringify(M.presetFlat(s2, imp.id).flat),
                JSON.stringify(T.applyTokens(M.presetFlat(s, "three-part").flat, { shape: { height: 50 } }, [])));
    }

    // ---- helpers ---------------------------------------------------------------------------------

    function test_value_helpers() {
        compare(JSON.stringify(M.parseNumbers("5, 15 25", 1, 600, 6)), JSON.stringify({ ok: true, value: [5, 15, 25] }));
        verify(!M.parseNumbers("", 1, 600, 6).ok);
        verify(!M.parseNumbers("5, 900", 1, 600, 6).ok);
        verify(!M.parseNumbers("1,2,3,4", 1, 99, 3).ok);
        compare(M.formatNumbers([20, 10, 5]), "20, 10, 5");
        compare(M.parseLines(" a\n\nb\na \n", 64).join("|"), "a|b");
        const order = ["call", ["recording", "privacy"], "timer"];
        compare(JSON.stringify(M.moveKindOrder(order, 2, -1)), JSON.stringify(["call", "timer", ["recording", "privacy"]]));
        compare(JSON.stringify(M.moveKindOrder(order, 0, -1)), JSON.stringify(order));
        compare(JSON.stringify(M.toggleKindGroup(order, 1)), JSON.stringify(["call", "recording", "privacy", "timer"]));
        compare(JSON.stringify(M.toggleKindGroup(order, 0)), JSON.stringify([["call", "recording", "privacy"], "timer"]));
        const sp = M.withSpring(T.DEFAULT_SPRINGS, "bouncy", "bounce", 0.2);
        compare(sp.bouncy.bounce, 0.2);
        compare(T.DEFAULT_SPRINGS.bouncy.bounce, 0.3);        // not changed in place
        compare(M.serialize({ b: 1, schemaVersion: 1 }), "{\n  \"schemaVersion\": 1,\n  \"b\": 1\n}\n");
    }
}
