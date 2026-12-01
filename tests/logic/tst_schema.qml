// SPDX-License-Identifier: GPL-3.0-or-later
//
// settings.json and preset files: validation, migration, refusal of newer versions, size limits,
// import.

import QtQuick
import QtTest

import "../../qml/logic/schema.mjs" as S
import "../../qml/logic/tokens.mjs" as T

TestCase {
    name: "Schema"

    // Invented migrations for the step-by-step test: v1 → v2 renames a key, v2 → v3 adds one.
    readonly property var fakeMigrations: ({
        settings: {
            0: function (d) { d.preset = d.theme || "classic"; delete d.theme; return d; },
            1: function (d) { d.mouse = d.mouse || {}; d.mouse.hoverDelay = 250; return d; }
        },
        preset: {
            0: function (d) { d.tokens = d.values || {}; delete d.values; return d; }
        }
    })

    function test_defaults() {
        const d = S.defaultSettings();
        compare(d.schemaVersion, 1);
        compare(d.preset, "three-part");
        compare(d.mouse.hoverDelay, 400);
        compare(d.mouse.leaveGrace, 160);
        compare(d.queue.maxCircles, 1);
        compare(d.timeouts.hud, 1.5);
        compare(d.timeouts.flash, 2.5);
        compare(d.timeouts.alert, 4);
        compare(d.timeouts.transientWait, 10);
        compare(d.fullscreen.showOver.join(","), "critical,call,timerFinished");
        compare(d.api.enabled, true);
        compare(d.sources.notifications.enabled, false);       // Off by default
        compare(d.sources.osd.mode, "mirror");
        compare(d.sources.timer.quick.join(","), "5,15,25");
        compare(d.screens.mode, "primary");
        compare(JSON.stringify(d.tokenOverrides), "{}");
    }

    function test_valid_settings() {
        const r = S.validateSettings({ schemaVersion: 1, preset: "glass", mouse: { hoverDelay: 250, wheel: "cycle" },
                                       queue: { maxCircles: 2 }, tokenOverrides: { color: { accent: "#ff00ff00" } },
                                       priorities: { media: "high", kindOrder: ["media", ["call", "timer"]] } });
        verify(r.ok);
        compare(r.warnings.length, 0);
        compare(r.value.preset, "glass");
        compare(r.value.mouse.hoverDelay, 250);
        compare(r.value.mouse.leaveGrace, 160);                // default kept
        compare(r.value.queue.maxCircles, 2);
        compare(r.value.priorities.sources.media, "high");
        compare(r.value.priorities.kindOrder[1].join(","), "call,timer");
        compare(r.value.tokenOverrides.color.accent, "#ff00ff00");
    }

    // Invalid values fall back to the default with a warning; unknown keys are reported.
    function test_soft_problems_are_warnings() {
        const r = S.validateSettings({ schemaVersion: 1, mouse: { hoverDelay: -5, extra: true }, queue: { maxCircles: 3 },
                                       timeouts: { hud: "fast" }, colour: "blue", api: 7,
                                       priorities: { media: "urgent", "bad key": "low" },
                                       priorities2: {}, tokenOverrides: { shape: { height: "tall" }, what: 1 },
                                       sources: { media: { futureOption: 1 } } });
        verify(r.ok);
        compare(r.value.mouse.hoverDelay, 400);
        compare(r.value.queue.maxCircles, 1);
        compare(r.value.timeouts.hud, 1.5);
        compare(r.value.api.enabled, true);
        const w = r.warnings.join("\n");
        verify(w.indexOf("mouse.hoverDelay") >= 0);
        verify(w.indexOf("unknown setting mouse.extra") >= 0);
        verify(w.indexOf("unknown setting colour") >= 0);
        verify(w.indexOf("invalid value for api") >= 0);
        verify(w.indexOf("priorities.media") >= 0);
        verify(w.indexOf("tokenOverrides: invalid value for shape.height") >= 0);
        verify(w.indexOf("tokenOverrides: unknown token what") >= 0);
        // Unknown options of a known source are kept for newer source versions.
        compare(r.value.sources.media.futureOption, 1);
        verify(!r.value.priorities.sources["bad key"]);
        verify(S.validateSettings({ schemaVersion: 1, priorities: { kindOrder: ["media", "media"] } }).warnings.length > 0);
    }

    // Source keys added with the built-in sources.
    function test_source_keys_phase3() {
        const d = S.validateSettings({ schemaVersion: 1 }).value;
        compare(d.sources.osd.keysOnly, true);
        compare(d.sources.media.trustedArtHosts.join(","), "i.scdn.co");
        let r = S.validateSettings({ schemaVersion: 1, sources: { osd: { keysOnly: false },
                                     media: { trustedArtHosts: ["I.Example.org", "i.example.org", "cdn-2.example.net"] } } });
        verify(r.ok);
        compare(r.value.sources.osd.keysOnly, false);
        compare(r.value.sources.media.trustedArtHosts.join(","), "i.example.org,cdn-2.example.net");
        compare(S.validateSettings({ schemaVersion: 1, sources: { media: { trustedArtHosts: [] } } })
                .value.sources.media.trustedArtHosts.length, 0);
        const tooMany = [];
        for (let i = 0; i < 17; i++) tooMany.push("h" + i + ".example.org");
        const bad = [["https://x.org"], ["a b"], ["-x.org"], [5], tooMany, "i.scdn.co"];
        for (let i = 0; i < bad.length; i++) {
            r = S.validateSettings({ schemaVersion: 1, sources: { media: { trustedArtHosts: bad[i] } } });
            compare(r.value.sources.media.trustedArtHosts.join(","), "i.scdn.co", JSON.stringify(bad[i]));
            verify(r.warnings.join("\n").indexOf("sources.media.trustedArtHosts") >= 0);
        }
        r = S.validateSettings({ schemaVersion: 1, sources: { osd: { keysOnly: "yes" } } });
        compare(r.value.sources.osd.keysOnly, true);
    }

    // Hard errors keep the last good file.
    // Keys of the extras sources: health is the only one off by default.
    function test_source_keys_extras() {
        const d = S.validateSettings({ schemaVersion: 1 }).value;
        compare(d.sources.kdeconnect.enabled, true);
        compare(d.sources.kdeconnect.missedCallFor, 600);
        compare(d.sources.kdeconnect.lowBattery, 15);
        compare(d.sources.nightlight.transitions, true);
        compare(d.sources.health.enabled, false);
        compare(d.sources.health.diskPercent, 5);
        compare(d.sources.health.diskGiB, 5);
        compare(d.sources.health.tempLimit, 95);
        compare(d.sources.vault.enabled, true);
        compare(d.sources.vault.flash, true);
        let r = S.validateSettings({ schemaVersion: 1, sources: { health: { enabled: true, diskGiB: 0.5, tempLimit: 70 },
                                     kdeconnect: { missedCallFor: 0 } } });
        verify(r.ok);
        compare(r.value.sources.health.enabled, true);
        compare(r.value.sources.health.diskGiB, 0.5);
        compare(r.value.sources.health.tempLimit, 70);
        compare(r.value.sources.kdeconnect.missedCallFor, 0);
        r = S.validateSettings({ schemaVersion: 1, sources: { health: { tempLimit: 200, diskPercent: 0 },
                                 kdeconnect: { lowBattery: 2 } } });
        compare(r.value.sources.health.tempLimit, 95);
        compare(r.value.sources.health.diskPercent, 5);
        compare(r.value.sources.kdeconnect.lowBattery, 15);
        verify(r.warnings.join("\n").indexOf("sources.health.tempLimit") >= 0);
    }

    function test_hard_errors() {
        verify(!S.validateSettings("{ not json").ok);
        verify(S.validateSettings("{ not json").error.indexOf("JSON") >= 0);
        verify(!S.validateSettings("[]").ok);
        verify(!S.validateSettings({}).ok);                                  // schemaVersion required
        verify(!S.validateSettings({ schemaVersion: "1" }).ok);
        verify(!S.validateSettings({ schemaVersion: 1.5 }).ok);
        const newer = S.validateSettings({ schemaVersion: 2 });
        verify(!newer.ok);
        verify(newer.error.indexOf("newer") >= 0);
        verify(S.validateSettings({ schemaVersion: 1, preset: "Bad Id" }).warnings.length > 0);
        verify(S.validateSettings('{"schemaVersion": 1}').ok);
    }

    // Files over 64 KiB are refused before parsing.
    function test_S14_size_limit() {
        const pad = "x".repeat(65536);
        const big = '{"schemaVersion": 1, "pad": "' + pad + '"}';
        compare(S.validateSettings(big).ok, false);
        verify(S.validateSettings(big).error.indexOf("64 KiB") >= 0);
        compare(S.utf8Length("aé€😀"), 1 + 2 + 3 + 4);
        const nearly = '{"schemaVersion": 1, "pad": "' + "x".repeat(65000) + '"}';
        verify(S.validateSettings(nearly).ok);
        verify(!S.validatePreset('{"schemaVersion":1,"id":"p","pad":"' + pad + '"}').ok);
    }

    // Older versions are migrated step by step; a missing step is an error.
    function test_migration_steps() {
        const r = S.migrate({ schemaVersion: 0, theme: "glass" }, "settings", fakeMigrations, 2);
        verify(r.ok);
        compare(r.from, 0);
        compare(r.value.schemaVersion, 2);
        compare(r.value.preset, "glass");
        compare(r.value.mouse.hoverDelay, 250);
        verify(r.value.theme === undefined);
        const gap = S.migrate({ schemaVersion: 0 }, "preset", fakeMigrations, 2);
        verify(!gap.ok);
        verify(gap.error.indexOf("no migration from schemaVersion 1") >= 0);
        const broken = S.migrate({ schemaVersion: 0 }, "settings",
                                 { settings: { 0: function () { throw new Error("boom"); } } }, 1);
        verify(!broken.ok);
        verify(broken.error.indexOf("boom") >= 0);
        // The real table: version 1 is current, version 0 cannot be migrated.
        verify(!S.validateSettings({ schemaVersion: 0 }).ok);
        // Through validateSettings with injected migrations to the current version.
        const v = S.validateSettings({ schemaVersion: 0, theme: "glass" }, { settings: { 0: fakeMigrations.settings[0] } });
        verify(v.ok);
        compare(v.migratedFrom, 0);
        compare(v.value.preset, "glass");
        // The input is not modified.
        const input = { schemaVersion: 0, theme: "glass" };
        S.migrate(input, "settings", fakeMigrations, 2);
        compare(input.theme, "glass");
    }

    // Preset files.
    function test_preset_validation() {
        const r = S.validatePreset({ schemaVersion: 1, id: "my-glass", name: "My glass", description: "Warmer.",
                                     "extends": "glass", tokens: { color: { accent: "#ffffb86c" }, expanded: { radius: 32 } } });
        verify(r.ok);
        compare(r.warnings.length, 0);
        compare(r.value.tokens.color.accent, "#ffffb86c");
        compare(r.value["extends"], "glass");
        const d = S.validatePreset({ schemaVersion: 1, id: "p" });
        compare(d.value["extends"], "classic");                 // default parent
        compare(d.value.name, "p");
        verify(!S.validatePreset({ schemaVersion: 1, id: "Has Caps" }).ok);
        verify(!S.validatePreset({ schemaVersion: 1, id: "x".repeat(41) }).ok);
        verify(!S.validatePreset({ schemaVersion: 1, id: "p", "extends": 5 }).ok);
        verify(!S.validatePreset({ schemaVersion: 1, id: "p", "extends": "p" }).ok);
        verify(!S.validatePreset({ schemaVersion: 1, id: "p", tokens: [] }).ok);
        verify(!S.validatePreset({ schemaVersion: 9, id: "p" }).ok);
        const w = S.validatePreset({ schemaVersion: 1, id: "p", name: "n".repeat(100), what: 1,
                                     tokens: { shape: { height: "x" }, nope: { a: 1 } } });
        verify(w.ok);
        compare(w.value.name.length, 64);
        verify(w.value.tokens.shape === undefined);              // invalid token dropped → inherited
        compare(w.warnings.length, 3);
        compare(S.validatePreset({ schemaVersion: 1, id: "p", "extends": null }).value["extends"], null);
    }

    // Import renames built-in and taken ids.
    function test_import_renames() {
        let r = S.importPreset({ schemaVersion: 1, id: "glass", tokens: {} }, []);
        verify(r.ok);
        compare(r.value.id, "glass-2");
        r = S.importPreset({ schemaVersion: 1, id: "mine" }, ["mine", "mine-2"]);
        compare(r.value.id, "mine-3");
        r = S.importPreset({ schemaVersion: 1, id: "fresh" }, ["mine"]);
        compare(r.value.id, "fresh");
        const long = "a".repeat(40);
        r = S.importPreset({ schemaVersion: 1, id: long }, [long]);
        verify(/^[a-z0-9-]{1,40}$/.test(r.value.id));
        verify(!S.importPreset({ schemaVersion: 3, id: "x" }, []).ok);
        const m = S.importPreset({ schemaVersion: 0, id: "old", values: { shape: { height: 40 } } }, [],
                                 { preset: { 0: fakeMigrations.preset[0] } });
        verify(m.ok);
        compare(m.value.tokens.shape.height, 40);
    }

    // A set of user presets: invalid ones and those whose chain breaks are dropped with reasons.
    function test_preset_set() {
        const r = S.validatePresetSet({
            "a.json": { schemaVersion: 1, id: "a", "extends": "glass" },
            "b.json": { schemaVersion: 1, id: "b", "extends": "a" },
            "c.json": { schemaVersion: 1, id: "c", "extends": "missing" },
            "d.json": { schemaVersion: 1, id: "d", "extends": "c" },
            "e.json": { schemaVersion: 7, id: "e" },
            "f.json": { schemaVersion: 1, id: "classic" },
            "g.json": { schemaVersion: 1, id: "g", "extends": "h" },
            "h.json": { schemaVersion: 1, id: "h", "extends": "g" }
        });
        compare(Object.keys(r.presets).sort().join(","), "a,b");
        verify(r.errors.c.indexOf("unknown preset") >= 0);
        verify(r.errors.d !== undefined);
        verify(r.errors["e.json"].indexOf("newer") >= 0);
        verify(r.errors["f.json"].indexOf("reserved") >= 0);
        verify(r.errors.g.indexOf("cycle") >= 0);
        const t = T.resolveTokens("b", r.presets, null, null);
        verify(t.ok);
        compare(t.tokens.blur.enabled, true);
    }
}
