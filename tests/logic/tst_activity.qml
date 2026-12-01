// SPDX-License-Identifier: GPL-3.0-or-later
//
// Activity model: keys, validation and sanitising.

import QtQuick
import QtTest

import "../../qml/logic/activity.mjs" as A

TestCase {
    name: "Activity"

    function norm(input, mode, options) {
        const o = Object.assign({ mode: mode || "show" }, options || {});
        return A.normalizeActivity(input, o);
    }

    function invalid(input, mode, options) {
        const r = norm(input, mode, options);
        compare(r.ok, false, JSON.stringify(input) + " should be refused");
        compare(r.error, "InvalidArgument");
        return r.message;
    }

    // Defaults
    function test_defaults() {
        const r = norm({});
        verify(r.ok);
        compare(r.fields.kind, "generic");
        compare(r.fields.priority, "normal");
        compare(r.fields.relevance, 0);
        compare(r.fields.progress, -1);
        compare(r.fields.accent, "auto");
        compare(r.fields.ttl, 28800);
        compare(r.fields.timeout, 0);
        compare(r.fields.dismissAfterEnd, 0);
        compare(r.fields.actions.length, 0);
        compare(r.fields.leading, null);
        compare(r.fields.sticky, false);
        compare(r.alert, false);
    }

    // Kind: unknown → generic (forward compatibility); hud only through Flash.
    function test_kind_rules() {
        compare(norm({ kind: "media" }).fields.kind, "media");
        const r = norm({ kind: "hologram" });
        verify(r.ok);
        compare(r.fields.kind, "generic");
        verify(r.ignored.indexOf("kind=hologram") >= 0);
        invalid({ kind: "hud" });
        invalid({ kind: "hud" }, "update");
        compare(norm({ kind: "hud" }, "flash").fields.kind, "hud");
        compare(norm({}, "flash").fields.kind, "hud");
        compare(norm({ kind: "status" }, "flash").fields.kind, "status");
    }

    function test_priority_enum() {
        for (const p of ["critical", "high", "normal", "low"]) compare(norm({ priority: p }).fields.priority, p);
        invalid({ priority: "urgent" });
        invalid({ priority: 3 });
        compare(norm({ priority: "" }, "update").fields.priority, "normal");      // Reset
    }

    // Any numeric D-Bus type is converted; strings never become numbers, numbers never booleans.
    function test_M3_numbers_and_booleans() {
        compare(norm({ progress: 1 }).fields.progress, 1);
        compare(norm({ relevance: 7 }).fields.relevance, 7);
        invalid({ progress: "0.5" });
        invalid({ timeout: "10" });
        invalid({ sticky: 1 });
        invalid({ bound: "true" });
        invalid({ progress: NaN });
        invalid({ relevance: Infinity });
        invalid({ timeout: -1 });                 // negative duration
        invalid({ countdown: -5 });
    }

    function test_numeric_clamping() {
        compare(norm({ progress: 1.7 }).fields.progress, 1);
        compare(norm({ progress: -0.2 }).fields.progress, -1);
        compare(norm({ progress: 0 }).fields.progress, 0);
        compare(norm({ relevance: 5e9 }).fields.relevance, 1e6);
        compare(norm({ relevance: -5e9 }).fields.relevance, -1e6);
        compare(norm({ ttl: 99999 }).fields.ttl, 28800);
        compare(norm({ ttl: 0 }).fields.ttl, 1);
        compare(norm({ dismissAfterEnd: 7200 }).fields.dismissAfterEnd, 3600);
        compare(norm({ duration: 30 }, "flash").fields.duration, 10);
        compare(norm({ duration: 0.1 }, "flash").fields.duration, 0.5);
        compare(norm({ countdown: 1764000000123.4 }).fields.countdown, 1764000000123);
    }

    function test_countdown_excludes_countup() {
        const m = invalid({ countdown: 1000, countup: 500 });
        verify(m.indexOf("countup") >= 0);
        verify(norm({ countdown: 1000, countup: 0 }).ok);
    }

    // Text limits, truncation with an ellipsis, counted in code points.
    function test_text_limits() {
        const long = "x".repeat(500);
        const r = norm({ title: long, subtitle: long, body: long + long + long });
        compare(A.codePointLength(r.fields.title), 120);
        verify(r.fields.title.endsWith("\u2026"));
        compare(A.codePointLength(r.fields.subtitle), 240);
        compare(A.codePointLength(r.fields.body), 1000);
        compare(norm({ title: "x".repeat(120) }).fields.title, "x".repeat(120));
        invalid({ title: 5 });
    }

    // C0/C1 controls removed, line feeds kept only in body, bidi controls removed, NFC.
    function test_S3_sanitising() {
        compare(A.sanitizeText("a\u0000b\u0007c\u009bd", 100, false), "abcd");
        compare(A.sanitizeText("line1\nline2", 100, false), "line1 line2");
        compare(A.sanitizeText("line1\r\nline2\rline3", 100, true), "line1\nline2\nline3");
        compare(A.sanitizeText("tab\there", 100, false), "tab here");
        compare(A.sanitizeText("a\u202eb\u2066c\u2069d\u202ae", 100, false), "abcde");
        compare(A.sanitizeText("e\u0301", 100, false), "\u00e9");                // NFC
        compare(A.sanitizeText("a\u200dkeep", 100, false), "a\u200dkeep");         // ZWJ is not a control
        compare(norm({ body: "a\nb" }).fields.body, "a\nb");
        compare(norm({ title: "a\nb" }).fields.title, "a b");
        // A lone surrogate becomes U+FFFD.
        compare(A.sanitizeText("x\uD800y", 10, false), "x\uFFFDy");
    }

    // Truncation never splits a grapheme (surrogate pairs, combining marks, ZWJ, flags).
    function test_S3_grapheme_truncation() {
        const family = "\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67";   // 5 code points
        const t1 = A.truncateText("ab" + family + "cdef", 6);
        compare(t1, "ab\u2026");
        const flag = "\uD83C\uDDE9\uD83C\uDDEA";            // two regional indicators
        compare(A.truncateText("a" + flag + flag + "b", 4), "a" + flag + "\u2026");
        compare(A.truncateText("abe\u0301\u0302xyz", 5), "ab\u2026");
        compare(A.truncateText("abcdef", 4), "abc\u2026");
        compare(A.truncateText("ab   cdef", 6), "ab\u2026");     // trailing spaces before the ellipsis go
        compare(A.truncateText("short", 10), "short");
        compare(A.graphemes("a" + flag + "e\u0301").length, 3);
    }

    // Id syntax; identifiers are never truncated.
    function test_ids() {
        verify(A.isValidId("myapp.build:1-2_x"));
        verify(!A.isValidId(""));
        verify(!A.isValidId("has space"));
        verify(!A.isValidId("x".repeat(65)));
        verify(A.isValidId("x".repeat(64)));
        verify(!A.isValidId("ünï"));
        invalid({ mergeKey: "bad key" });
        invalid({ defaultAction: "x".repeat(33) });
        compare(norm({ mergeKey: "" }).fields.mergeKey, "");
    }

    // Token: 16–128 printable ASCII.
    function test_token_syntax() {
        compare(norm({ token: "0123456789abcdef" }).fields.token, "0123456789abcdef");
        invalid({ token: "short" });
        invalid({ token: "x".repeat(129) });
        invalid({ token: "0123456789abcdefé" });
        compare(norm({ token: "" }).fields.token, "");
    }

    function test_colors() {
        compare(norm({ accent: "#FF8800" }).fields.accent, "#ff8800");
        compare(norm({ accent: "#80ff8800" }).fields.accent, "#80ff8800");
        compare(norm({ accent: "auto" }).fields.accent, "auto");
        compare(norm({ accent: "" }, "update").fields.accent, "auto");
        invalid({ accent: "red" });
        invalid({ accent: "#ff88" });
    }

    // Icon names, absolute paths only, no URLs, nothing under /proc, /sys, /dev.
    function test_S4_icons_and_images() {
        compare(norm({ icon: "io.github.example.App" }).fields.icon, "io.github.example.App");
        compare(norm({ icon: "media-playback-start" }).fields.icon, "media-playback-start");
        compare(norm({ icon: "/opt/icons/./a/../b.svg" }).fields.icon, "/opt/icons/b.svg");
        compare(norm({ image: "/tmp/art.png" }).fields.image, "/tmp/art.png");
        invalid({ icon: "x".repeat(129) });
        invalid({ icon: "file:///tmp/a.png" });
        invalid({ icon: "https://example.org/a.png" });
        invalid({ image: "relative/art.png" });
        invalid({ image: "file:///tmp/art.png" });
        invalid({ image: "/proc/self/environ" });
        invalid({ image: "/tmp/../sys/kernel" });
        invalid({ image: "/dev/zero" });
        invalid({ image: "/" });
    }

    function test_S4_path_checker() {
        const seen = [];
        const checker = function (path, what) {
            seen.push(what + ":" + path);
            return path === "/var/tmp/x/link.png" ? "/srv/real.png" : "";
        };
        const r = norm({ image: "/var/tmp/x/link.png" }, "show", { pathChecker: checker });
        verify(r.ok);
        compare(r.fields.image, "/srv/real.png");
        invalid({ image: "/var/tmp/x/missing.png" }, "show", { pathChecker: checker });
        compare(seen[0], "image:/var/tmp/x/link.png");
        const thrower = function () { throw new Error("io"); };
        invalid({ icon: "/a.svg" }, "show", { pathChecker: thrower });
    }

    // Slots
    function test_slots() {
        const r = norm({
            leading: { type: "icon", value: "camera-web" },
            trailing: { type: "ring", value: 1.5, color: "#00ff00" },
            minimal: { type: "glyph", value: "moon" }
        });
        verify(r.ok);
        compare(r.fields.leading.type, "icon");
        compare(r.fields.trailing.value, 1);
        compare(r.fields.trailing.color, "#00ff00");
        compare(r.fields.minimal.value, "moon");
        compare(norm({ leading: {} }).fields.leading, null);       // empty map: derived
        compare(norm({ leading: { type: "text", value: "x".repeat(60) } }).fields.leading.value.length, 40);
        compare(norm({ trailing: { type: "countdown", value: 1764000000000 } }).fields.trailing.value, 1764000000000);
        invalid({ leading: { type: "video", value: "x" } });
        invalid({ leading: { type: "glyph", value: "rocket" } });
        invalid({ leading: { type: "icon" } });
        invalid({ leading: { type: "image", value: "rel.png" } });
        invalid({ leading: "icon" });
        invalid({ trailing: { type: "countdown" } });
        const ig = norm({ leading: { type: "none", extra: 1 } });
        verify(ig.ignored.indexOf("leading.extra") >= 0);
    }

    // Expanded: layouts, regions of up to 4 slots (6 lines in list).
    function test_expanded() {
        const four = [{ type: "text", value: "a" }, { type: "text", value: "b" },
                      { type: "text", value: "c" }, { type: "text", value: "d" }];
        const r = norm({ expanded: { layout: "media", leading: { type: "image", value: "/tmp/a.png" }, bottom: four } });
        verify(r.ok);
        compare(r.fields.expanded.layout, "media");
        compare(r.fields.expanded.leading.length, 1);
        compare(r.fields.expanded.bottom.length, 4);
        invalid({ expanded: { bottom: four.concat([{ type: "text", value: "e" }]) } });
        const six = four.concat([{ type: "text", value: "e" }, { type: "text", value: "f" }]);
        verify(norm({ expanded: { layout: "list", center: six } }).ok);
        invalid({ expanded: { layout: "list", center: six.concat([{ type: "text", value: "g" }]) } });
        compare(norm({ expanded: { layout: "custom" } }).fields.expanded.layout, "standard");
        compare(norm({ expanded: { layout: "future" } }).fields.expanded.layout, "standard");
        compare(norm({ expanded: {} }).fields.expanded, null);
    }

    // Actions: at most 3, id syntax, unique, label ≤ 32, style enum.
    function test_actions() {
        const r = norm({ actions: [{ id: "allow", label: "Allow" },
                                   { id: "deny", label: "x".repeat(40), style: "destructive" },
                                   { id: "mute", style: "toggle", toggled: true }] });
        verify(r.ok);
        compare(r.fields.actions.length, 3);
        compare(r.fields.actions[0].style, "default");
        compare(A.codePointLength(r.fields.actions[1].label), 32);
        compare(r.fields.actions[2].toggled, true);
        invalid({ actions: [{ id: "a" }, { id: "b" }, { id: "c" }, { id: "d" }] });
        invalid({ actions: [{ id: "a" }, { id: "a" }] });
        invalid({ actions: [{ label: "no id" }] });
        invalid({ actions: [{ id: "x".repeat(33) }] });
        invalid({ actions: [{ id: "a", style: "loud" }] });
        invalid({ actions: [{ id: "a", toggled: 1 }] });
        invalid({ actions: { id: "a" } });
    }

    // Unknown keys are ignored and reported; read-only keys are ignored silently.
    function test_M4_unknown_keys() {
        const r = norm({ title: "x", colour: "#fff", futureKey: 1, created: 5, updated: 6, state: "ended", id: "x" });
        verify(r.ok);
        compare(r.ignored.sort().join(","), "colour,futureKey");
        verify(r.fields.created === undefined);
        verify(r.fields.state === undefined);
    }

    // Built-in-only keys are unknown for clients.
    function test_builtin_only_keys() {
        const client = norm({ kind: "media", playing: true });
        verify(client.ignored.indexOf("playing") >= 0);
        compare(client.fields.playing, false);
        const builtin = norm({ kind: "media", playing: true }, "show", { builtin: true });
        compare(builtin.fields.playing, true);
    }

    // Built-in media position/length (ms) and the HUD maximum.
    function test_builtin_position_length_maximum() {
        const client = norm({ kind: "media", position: 1000, length: 5000, maximum: 1.5 });
        verify(client.ignored.indexOf("position") >= 0 && client.ignored.indexOf("maximum") >= 0);
        compare(client.fields.position, 0);
        const b = norm({ kind: "media", position: 1000, length: 5000 }, "show", { builtin: true });
        verify(b.ok);
        compare(b.fields.position, 1000);
        compare(b.fields.length, 5000);
        compare(norm({ kind: "media" }, "show", { builtin: true }).fields.length, 0);
        compare(norm({ position: -1 }, "show", { builtin: true }).error, "InvalidArgument");
        compare(norm({ length: Infinity }, "show", { builtin: true }).error, "InvalidArgument");
        compare(norm({ length: "5" }, "show", { builtin: true }).error, "InvalidArgument");
        compare(norm({ maximum: 0 }, "flash", { builtin: true }).error, "InvalidArgument");
        compare(norm({ maximum: -1 }, "flash", { builtin: true }).error, "InvalidArgument");
        // A built-in progress may exceed 1 (clamped later to the maximum); a client's is clamped.
        const hud = norm({ progress: 1.25, maximum: 1.5 }, "flash", { builtin: true });
        compare(hud.fields.progress, 1.25);
        compare(hud.fields.maximum, 1.5);
        compare(norm({ progress: 1.25 }, "flash").fields.progress, 1);
    }

    // Flash ignores card and interaction keys; built-ins keep the card keys.
    function test_flash_ignored_keys() {
        const input = { title: "Copied", actions: [{ id: "x" }], timeout: 9, sticky: true, alert: true,
                        token: "0123456789abcdef", expanded: { layout: "list" }, duration: 4 };
        const r = norm(input, "flash");
        verify(r.ok);
        compare(r.fields.actions.length, 0);
        compare(r.fields.timeout, 0);
        compare(r.fields.sticky, false);
        compare(r.alert, false);
        compare(r.fields.duration, 4);
        verify(r.ignored.indexOf("actions") >= 0 && r.ignored.indexOf("token") >= 0);
        const b = norm(input, "flash", { builtin: true });
        compare(b.fields.actions.length, 1);
        verify(b.fields.expanded !== null);
        // A flash with invalid ignored keys is still accepted (they are not looked at).
        verify(norm({ actions: "nonsense" }, "flash").ok);
        // duration is not a Show key.
        verify(norm({ duration: 3 }).ignored.indexOf("duration") >= 0);
    }

    // Update returns only the given keys, with empty values meaning the default.
    function test_M2_update_partial_and_reset() {
        const r = norm({ title: "", progress: -1, countdown: 0, leading: {}, expanded: {}, actions: [] }, "update");
        verify(r.ok);
        compare(Object.keys(r.fields).sort().join(","), "actions,countdown,expanded,leading,progress,title");
        compare(r.fields.title, "");
        compare(r.fields.leading, null);
        compare(r.fields.actions.length, 0);
        const merged = A.applyFields(Object.assign(A.defaultActivity(), { title: "Old", subtitle: "Keep" }), { title: "New" });
        compare(merged.title, "New");
        compare(merged.subtitle, "Keep");
    }

    // alert is an event flag of the call, never stored.
    function test_alert_flag() {
        const r = norm({ alert: true });
        compare(r.alert, true);
        verify(r.fields.alert === undefined);
        invalid({ alert: "yes" });
    }

    // End options.
    function test_end_options() {
        const r = A.normalizeEndOptions({ status: "success", dismissAfter: 9000, final: { title: "Done" } });
        verify(r.ok);
        compare(r.status, "success");
        compare(r.dismissAfter, 3600);
        compare(r.final.title, "Done");
        compare(A.normalizeEndOptions({ status: "maybe" }).error, "InvalidArgument");
        compare(A.normalizeEndOptions({ dismissAfter: -1 }).error, "InvalidArgument");
        compare(A.normalizeEndOptions({ final: { progress: "x" } }).error, "InvalidArgument");
        verify(A.normalizeEndOptions(undefined).ok);
        verify(A.normalizeEndOptions({ token: "0123456789abcdef" }).ok);
    }

    // Token comparison.
    function test_S8_token_compare() {
        verify(A.tokensEqual("0123456789abcdef", "0123456789abcdef"));
        verify(!A.tokensEqual("0123456789abcdef", "0123456789abcdeF"));
        verify(!A.tokensEqual("0123456789abcdef", "0123456789abcde"));
        verify(!A.tokensEqual("", ""));
        verify(!A.tokensEqual(undefined, "x"));
    }

    // Kind ranks and a user-defined order.
    function test_kind_rank_table() {
        const t = A.kindRankTable();
        compare(t.call, 8);
        compare(t.recording, 7);
        compare(t.privacy, 7);
        compare(t.timer, 6);
        compare(t.generic, 0);
        compare(t.hud, -1);
        const u = A.kindRankTable(["media", "call"]);
        verify(u.media > u.call);
        verify(u.call > u.timer);         // unlisted kinds rank below listed ones
    }

    // List output never contains the token.
    function test_public_record() {
        const rec = Object.assign(A.defaultActivity(), { id: "x", token: "secret-secret-secret", state: "active",
                                                         created: 1, updated: 2 });
        const p = A.publicRecord(rec);
        verify(p.token === undefined);
        compare(p.id, "x");
        compare(p.state, "active");
        verify(p.leading === undefined);
        verify(p.playing === undefined);
    }

    function test_not_a_dictionary() {
        compare(A.normalizeActivity(null, { mode: "show" }).error, "InvalidArgument");
        compare(A.normalizeActivity([1, 2], { mode: "show" }).error, "InvalidArgument");
        compare(A.normalizeActivity("x", { mode: "update" }).error, "InvalidArgument");
    }
}
