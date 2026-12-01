// SPDX-License-Identifier: GPL-3.0-or-later
//
// Design tokens: built-in presets, value validation, inheritance and "auto". Colour schemes are invented fixtures.

import QtQuick
import QtTest

import "../../qml/logic/tokens.mjs" as T

TestCase {
    name: "Tokens"

    // An invented light scheme in kdeglobals notation.
    readonly property var lightScheme: ({
        "Colors:Header": { BackgroundNormal: "222,224,226", ForegroundNormal: "20,22,24" },
        "Colors:Window": { BackgroundNormal: "239,240,241", ForegroundNormal: "35,38,41",
                           ForegroundPositive: "39,174,96", ForegroundNegative: "218,68,83",
                           ForegroundNeutral: "246,116,0" },
        "Colors:Selection": { BackgroundNormal: "61,174,233" },
        "General": { font: "Example Sans,10,-1,5,400,0,0,0,0,0,0,0,0,0,0,1" }
    })

    // Spot checks of the three built-in presets.
    function test_builtin_values() {
        const c = T.builtinFlat("classic");
        const t = T.builtinFlat("three-part");
        const g = T.builtinFlat("glass");
        compare(c["shape.height"], 37);
        compare(t["shape.height"], 34);
        compare(g["shape.height"], 36);
        compare(c["idle.mode"], "hidden");
        compare(t["idle.mode"], "threePart");
        compare(g["idle.mode"], "clock");
        compare(c["expanded.radius"], 42);
        compare(t["expanded.radius"], 28);
        compare(g["expanded.radius"], 30);
        compare(t["compact.center"], "clock");
        compare(t["compact.maxWidth"], 440);
        compare(c["color.background"], "#ff000000");
        compare(t["color.background"], "auto");
        compare(g["color.accent"], "#ff94e2d5");
        compare(g["blur.enabled"], true);
        compare(g["edge.gradient"].angle, 155);
        compare(g["edge.gradient"].stops.length, 4);
        compare(c["edge.gradient"], null);
        compare(c["edge.keyline"], "activity");
        compare(t["edge.highlightTop"], "#0fffffff");
        compare(g["media.eqBars"], 8);
        compare(c["motion.springs"].bouncy.bounce, 0.3);
        compare(c["motion.springs"].snappy.duration, 0.3);
        compare(c["motion.grow"], "bouncy");
        compare(c["motion.gooRadius"], 16);
        compare(c["threePart.statusItems"].join(","), "privacy,dnd,battery,layout");
        compare(T.tokenNames().length, Object.keys(c).length);
        compare(T.DEFAULT_PRESET, "three-part");
    }

    function test_flatten_unflatten() {
        const unknown = [];
        const flat = T.flatten({ shape: { height: 40, bogus: 1 }, color: { accent: "#ff112233" }, nope: 2 }, unknown);
        compare(flat["shape.height"], 40);
        compare(flat["color.accent"], "#ff112233");
        compare(unknown.sort().join(","), "nope,shape.bogus");
        const nested = T.unflatten({ "shape.height": 3, "motion.springs": { a: { duration: 1, bounce: 0 } } });
        compare(nested.shape.height, 3);
        compare(nested.motion.springs.a.duration, 1);
    }

    function test_validate_token_types() {
        verify(T.validateToken("shape.height", 40).ok);
        verify(!T.validateToken("shape.height", -1).ok);
        verify(!T.validateToken("shape.height", "40").ok);
        compare(T.validateToken("shape.height", 40.4).value, 40);
        compare(T.validateToken("shape.radius", "pill").value, "pill");
        compare(T.validateToken("color.accent", "#ABCDEF").value, "#ffabcdef");
        verify(!T.validateToken("color.accent", "teal").ok);
        verify(T.validateToken("color.accent", "auto").ok);
        verify(!T.validateToken("color.micDot", "auto").ok);       // only scheme-backed colours can be auto
        compare(T.validateToken("shadow.color", "none").value, null);
        verify(!T.validateToken("color.background", "none").ok);
        verify(T.validateToken("idle.mode", "pill").ok);
        verify(!T.validateToken("idle.mode", "big").ok);
        verify(T.validateToken("motion.contentScale", 0.8).ok);
        verify(!T.validateToken("motion.contentScale", 0.2).ok);
        verify(!T.validateToken("motion.gooRadius", 30).ok);
        compare(T.validateToken("threePart.statusItems", ["dnd", "dnd", "layout"]).value.join(","), "dnd,layout");
        verify(!T.validateToken("threePart.statusItems", ["weather"]).ok);
        verify(T.validateToken("edge.gradient", { angle: 90, stops: [[0, "#ffffffff"], [1, "#00ffffff"]] }).ok);
        verify(!T.validateToken("edge.gradient", { stops: [[0.5, "#ffffffff"], [0.2, "#00ffffff"]] }).ok);
        verify(!T.validateToken("edge.gradient", { stops: [[0, "#fff"]] }).ok);
        compare(T.validateToken("edge.gradient", { angle: -45, stops: [[0, "#ffffff"], [1, "#000000"]] }).value.angle, 315);
        verify(!T.validateToken("unknown.token", 1).ok);
    }

    function test_springs_and_profiles() {
        const r = T.validateToken("motion.springs", { gentle: { duration: 0.8, bounce: 0.1 } });
        verify(r.ok);
        verify(r.value.gentle && r.value.smooth && r.value.bouncy && r.value.snappy);
        verify(!T.validateToken("motion.springs", { bad: { duration: 0, bounce: 0 } }).ok);
        verify(!T.validateToken("motion.springs", { bad: { duration: 0.5, bounce: 1 } }).ok);
        verify(!T.validateToken("motion.grow", "gentle").ok);
        verify(T.validateToken("motion.grow", "gentle", ["gentle"]).ok);
        const w = [];
        const flat = T.applyTokens(T.builtinFlat("classic"),
                                   { motion: { springs: { gentle: { duration: 0.8 } }, grow: "gentle", hover: "missing" } }, w);
        compare(flat["motion.grow"], "gentle");
        compare(flat["motion.hover"], "snappy");                 // invalid → inherited
        compare(w.length, 1);
    }

    // Missing tokens come from the parent; invalid values fall back with a warning.
    function test_extends_chain() {
        const presets = {
            "warm-glass": { id: "warm-glass", "extends": "glass", tokens: { color: { accent: "#ffffb86c" } } },
            "warmer": { id: "warmer", "extends": "warm-glass", tokens: { expanded: { radius: 32 }, shape: { height: "tall" } } }
        };
        const r = T.resolveChain("warmer", presets);
        verify(r.ok);
        compare(r.chain.join(","), "warmer,warm-glass,glass");
        compare(r.flat["color.accent"], "#ffffb86c");
        compare(r.flat["expanded.radius"], 32);
        compare(r.flat["shape.height"], 36);                     // invalid → inherited from glass
        compare(r.warnings.length, 1);
        compare(r.flat["blur.enabled"], true);
        // Default parent is classic; "extends": null starts from classic too.
        compare(T.resolveChain("x", { x: { id: "x", tokens: {} } }).flat["idle.mode"], "hidden");
        compare(T.resolveChain("y", { y: { id: "y", "extends": null, tokens: {} } }).chain.join(","), "y");
    }

    function test_extends_cycles_depth_unknown() {
        const cyc = { a: { id: "a", "extends": "b" }, b: { id: "b", "extends": "a" } };
        verify(T.resolveChain("a", cyc).error.indexOf("cycle") >= 0);
        const deep = {
            p1: { id: "p1", "extends": "p2" }, p2: { id: "p2", "extends": "p3" }, p3: { id: "p3", "extends": "p4" },
            p4: { id: "p4", "extends": "p5" }, p5: { id: "p5", "extends": "classic" }
        };
        verify(T.resolveChain("p2", deep).ok);                   // 4 hops: p2 → p3 → p4 → p5 → classic
        verify(T.resolveChain("p1", deep).error.indexOf("deeper") >= 0);
        verify(!T.resolveChain("nope", {}).ok);
        verify(!T.resolveChain("a", { a: { id: "a", "extends": "missing" } }).ok);
        // Built-in ids always resolve to the built-in preset.
        compare(T.resolveChain("classic", { classic: { id: "classic", tokens: { shape: { height: 99 } } } }).flat["shape.height"], 37);
    }

    // "auto" from the colour scheme, with the preset alphas and fallbacks.
    function test_auto_resolution() {
        const r = T.resolveTokens("three-part", {}, null, lightScheme);
        verify(r.ok);
        const c = r.tokens.color;
        compare(c.background, "#b8dee0e2");                       // Header background, alpha 0xb8
        compare(c.blurFallback, "#e6dee0e2");
        compare(c.foreground, "#ff141618");                       // Header foreground
        compare(c.foregroundDim, "#bf141618");                    // 75 %
        compare(c.accent, "#ff3daee9");                           // Selection (no AccentColor)
        compare(c.positive, "#ff27ae60");
        compare(c.negative, "#ffda4453");
        compare(c.warning, "#fff67400");
        compare(r.tokens.edge.color, "#1a141618");                // foreground at 10 %
        compare(r.tokens.font.family, "Example Sans");
        verify(r.auto.indexOf("color.background") >= 0);
        // AccentColor wins over the selection colour; Window is the fallback for Header.
        const s2 = { "Colors:Window": { BackgroundNormal: "10,20,30", ForegroundNormal: "#fafafa" },
                     "General": { AccentColor: "200,100,50" } };
        const r2 = T.resolveTokens("three-part", {}, null, s2).tokens.color;
        compare(r2.background, "#b80a141e");
        compare(r2.foreground, "#fffafafa");
        compare(r2.accent, "#ffc86432");
    }

    function test_auto_fallbacks_without_scheme() {
        const t = T.resolveTokens("three-part", {}, null, null).tokens;
        compare(t.color.background, "#b80c0c0c");
        compare(t.color.foreground, "#ffeff0f1");
        compare(t.color.blurFallback, "#e60c0c0c");
        compare(t.edge.color, "#1affffff");
        compare(t.font.family, "");
        // Broken values in the scheme are ignored.
        const bad = { "Colors:Header": { BackgroundNormal: "300,0,0" }, "Colors:Window": { BackgroundNormal: "x" } };
        compare(T.resolveTokens("three-part", {}, null, bad).tokens.color.background, "#b80c0c0c");
        compare(T.parseSchemeColor("1,2,3,4").b, 3);
        compare(T.parseSchemeColor("1,2"), null);
        compare(T.fontFamily("Noto Sans,10"), "Noto Sans");
    }

    // Classic keeps its literal black and white.
    function test_classic_is_literal() {
        const t = T.resolveTokens("classic", {}, null, lightScheme).tokens;
        compare(t.color.background, "#ff000000");
        compare(t.color.foreground, "#ffffffff");
        compare(t.color.accent, "#ff3daee9");                     // classic accent is auto
    }

    function test_overrides_on_top() {
        const r = T.resolveTokens("glass", {}, { color: { accent: "#ff00ff00" }, shape: { height: 1000 } }, null);
        verify(r.ok);
        compare(r.tokens.color.accent, "#ff00ff00");
        compare(r.tokens.shape.height, 36);
        compare(r.warnings.length, 1);
        compare(T.resolveTokens("", {}, null, null).presetId, "three-part");
    }

    // Export writes the fully resolved set with auto kept and "extends": null.
    function test_export() {
        const presets = { mine: { id: "mine", "extends": "three-part", tokens: { expanded: { radius: 20 } } } };
        const e = T.exportPreset("mine", "Mine", "Test", presets, 1);
        verify(e.ok);
        compare(e.document["extends"], null);
        compare(e.document.schemaVersion, 1);
        compare(e.document.tokens.expanded.radius, 20);
        compare(e.document.tokens.color.background, "auto");
        compare(e.document.tokens.shape.height, 34);
        // The export re-imports to the same tokens.
        const again = T.resolveChain("mine", { mine: { id: "mine", "extends": null, tokens: e.document.tokens } });
        compare(JSON.stringify(again.flat), JSON.stringify(T.resolveChain("mine", presets).flat));
    }

    function test_finalize_consistency() {
        const t = T.finalize(Object.assign(T.builtinFlat("classic"), { "minimal.maxWidth": 20, "expanded.maxHeight": 50 }));
        compare(t.minimal.maxWidth, 37);
        compare(t.expanded.maxHeight, 84);
    }
}
