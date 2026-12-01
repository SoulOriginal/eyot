# SPDX-License-Identifier: GPL-3.0-or-later
"""Contract tests of io.github.eyotisland.Eyot1 (docs/api.md).

Run through tests/api/run.sh, against the real host or the contract mock.
Each test class covers one part of the contract described in api.md.
"""

import json
import math
import os
import subprocess
import tempfile
import time
import unittest

from gi.repository import Gio, GLib

from eyottest import (DEBUG_IFACE, IFACE, NAME, PATH, XML_PATH, Client, IslandTestCase, aasv,
                      actions, asv, b, d, has_debug_interface, host_command, i32, now_ms, pump,
                      s, slot, strings, token, u32, wait_until, write_png, write_svg, x)

VIEWS = {"idle", "compact", "minimal", "expanded", "hud", "hidden"}
REASONS = {"ended", "dismissed", "expired", "evicted", "disconnected", "replaced", "rejected"}
KINDS = {"generic", "media", "timer", "progress", "call", "recording", "privacy", "navigation",
         "notification", "status"}
CONTENT_TYPES = {"text", "icon", "image", "progress", "ring", "countdown", "glyph", "none"}


class Introspection(IslandTestCase):
    """The exported interface is exactly the XML contract."""

    @staticmethod
    def describe(info):
        methods = {m.name: ("".join(a.signature for a in m.in_args),
                            "".join(a.signature for a in m.out_args)) for m in info.methods}
        signals = {sg.name: "".join(a.signature for a in sg.args) for sg in info.signals}
        props = {p.name: (p.signature, int(p.flags)) for p in info.properties}
        return methods, signals, props

    def test_interface_matches_xml(self):
        with open(XML_PATH, encoding="utf-8") as f:
            expected = Gio.DBusNodeInfo.new_for_xml(f.read()).lookup_interface(IFACE)
        xml = self.observer.call("Introspect", None, iface="org.freedesktop.DBus.Introspectable")[0]
        live = Gio.DBusNodeInfo.new_for_xml(xml)
        actual = live.lookup_interface(IFACE)
        self.assertIsNotNone(actual, "the object does not export %s" % IFACE)
        self.assertEqual(self.describe(actual), self.describe(expected))
        names = {i.name for i in live.interfaces}
        for standard in ("org.freedesktop.DBus.Properties", "org.freedesktop.DBus.Introspectable",
                         "org.freedesktop.DBus.Peer"):
            self.assertIn(standard, names)

    def test_peer_ping(self):
        self.observer.call("Ping", None, iface="org.freedesktop.DBus.Peer")


class StateAndCapabilities(IslandTestCase):
    """GetState, GetCapabilities and the properties."""

    def test_capabilities(self):
        caps = self.observer.call_variant("GetCapabilities").get_child_value(0)
        types = {caps.get_child_value(i).get_child_value(0).get_string():
                 caps.get_child_value(i).get_child_value(1).get_variant().get_type_string()
                 for i in range(caps.n_children())}
        self.assertEqual(types["apiVersion"], "u")
        self.assertEqual(types["maxPayloadBytes"], "u")
        self.assertEqual(types["maxActions"], "u")
        self.assertEqual(types["kinds"], "as")
        self.assertEqual(types["contentTypes"], "as")
        self.assertEqual(types["features"], "as")
        values = self.observer.caps()
        self.assertGreaterEqual(values["apiVersion"], 1)
        self.assertEqual(values["maxPayloadBytes"], 16384)
        self.assertEqual(values["maxActions"], 3)
        self.assertTrue(KINDS <= set(values["kinds"]), values["kinds"])
        self.assertTrue(CONTENT_TYPES <= set(values["contentTypes"]), values["contentTypes"])

    def test_state_keys_and_types(self):
        st = self.observer.call_variant("GetState").get_child_value(0)
        types = {st.get_child_value(i).get_child_value(0).get_string():
                 st.get_child_value(i).get_child_value(1).get_variant().get_type_string()
                 for i in range(st.n_children())}
        self.assertEqual(types, {**types, "view": "s", "primary": "s", "secondary": "as",
                                 "expanded": "b", "pinned": "b", "paused": "b", "count": "u"})
        self.assertIn(self.observer.state()["view"], VIEWS)

    def test_properties(self):
        props = self.observer.call("GetAll", GLib.Variant("(s)", (IFACE,)),
                                   iface="org.freedesktop.DBus.Properties")[0]
        for key in ("Version", "View", "PrimaryActivity", "ActivityCount", "Paused"):
            self.assertIn(key, props)
        raw = self.observer.call_variant("GetAll", GLib.Variant("(s)", (IFACE,)),
                                         iface="org.freedesktop.DBus.Properties").get_child_value(0)
        types = {raw.get_child_value(i).get_child_value(0).get_string():
                 raw.get_child_value(i).get_child_value(1).get_variant().get_type_string()
                 for i in range(raw.n_children())}
        self.assertEqual(types["Version"], "u")
        self.assertEqual(types["View"], "s")
        self.assertEqual(types["PrimaryActivity"], "s")
        self.assertEqual(types["ActivityCount"], "u")
        self.assertEqual(types["Paused"], "b")
        st = self.observer.state()
        self.assertEqual(props["Version"], self.observer.caps()["apiVersion"])
        self.assertEqual(props["View"], st["view"])
        self.assertEqual(props["PrimaryActivity"], st["primary"])
        self.assertEqual(props["ActivityCount"], st["count"])
        self.assertEqual(props["Paused"], st["paused"])

    def test_state_follows_activities_and_is_broadcast(self):
        a = self.client()
        before = self.observer.state()["count"]
        ident = a.show("t.state.one", {"title": s("One"), "priority": s("high")})
        self.assertTrue(wait_until(lambda: self.observer.signals("StateChanged")),
                        "no StateChanged broadcast")
        self.assertTrue(wait_until(lambda: any(
            args[0] == IFACE and "ActivityCount" in args[1]
            for m, args, _ in self.observer.events if m == "PropertiesChanged")),
            "no PropertiesChanged with ActivityCount")
        st = self.observer.state()
        self.assertEqual(st["count"], before + 1)
        self.assertEqual(self.observer.prop("ActivityCount"), before + 1)
        # StateChanged describes the island, never content.
        last = self.observer.signals("StateChanged")[-1][0]
        self.assertNotIn("One", repr(last))
        if before == 0:
            self.assertEqual(st["primary"], ident)
            self.assertEqual(st["view"], "compact")
            a.show("t.state.two", {"title": s("Two")})
            wait_until(lambda: self.observer.state()["view"] == "minimal")
            st = self.observer.state()
            self.assertEqual(st["view"], "minimal")
            self.assertEqual(st["primary"], ident)
            self.assertEqual(st["secondary"], ["t.state.two"])


class ShowAndList(IslandTestCase):
    """Show, the normalised List output and ids."""

    def test_show_returns_id_and_list_has_it(self):
        a = self.client()
        before = now_ms()
        self.assertEqual(a.show("t.show.basic", {"title": s("Hello"), "kind": s("progress")}), "t.show.basic")
        entry = a.listed("t.show.basic")
        self.assertIsNotNone(entry)
        self.assertEqual(entry["title"], "Hello")
        self.assertEqual(entry["kind"], "progress")
        self.assertEqual(entry["state"], "active")
        self.assertGreaterEqual(entry["created"], before - 1000)
        self.assertLessEqual(entry["created"], now_ms() + 1000)
        self.assertNotIn("token", entry)

    def test_list_types(self):
        a = self.client()
        a.show("t.show.types", {"title": s("T"), "progress": d(0.5), "token": s(token())})
        lst = a.list_variant()
        found = False
        for i in range(lst.n_children()):
            entry = lst.get_child_value(i)
            types = {entry.get_child_value(j).get_child_value(0).get_string():
                     entry.get_child_value(j).get_child_value(1).get_variant().get_type_string()
                     for j in range(entry.n_children())}
            if entry.lookup_value("id", GLib.VariantType("s")).get_string() != "t.show.types":
                continue
            found = True
            self.assertEqual(types["id"], "s")
            self.assertEqual(types["state"], "s")
            self.assertEqual(types["created"], "x")
            self.assertEqual(types["updated"], "x")
            self.assertEqual(types["title"], "s")
            self.assertEqual(types["progress"], "d")
            self.assertNotIn("token", types)
        self.assertTrue(found)

    def test_generated_id(self):
        a = self.client()
        ident = a.show("", {"title": s("Generated")})
        self.assertRegex(ident, r"^a-[0-9]+$")
        self.assertIsNotNone(a.listed(ident))

    def test_list_only_own(self):
        a, b_ = self.client(), self.client()
        a.show("t.show.mine", {"title": s("A")})
        self.assertIsNone(b_.listed("t.show.mine"))
        self.assertIsNotNone(a.listed("t.show.mine"))

    def test_replace_resets_absent_keys_and_keeps_created(self):
        # A second Show replaces completely; created is kept; no ActivityClosed.
        a = self.client()
        a.show("t.show.replace", {"title": s("One"), "subtitle": s("sub"), "progress": d(0.3)})
        first = a.listed("t.show.replace")
        time.sleep(0.02)
        a.show("t.show.replace", {"title": s("Two")})
        second = a.listed("t.show.replace")
        self.assertEqual(second["title"], "Two")
        self.assertEqual(second.get("subtitle", ""), "")
        self.assertLess(second.get("progress", -1), 0)
        self.assertEqual(second["created"], first["created"])
        self.assertGreaterEqual(second["updated"], first["updated"])
        pump(0.2)
        self.assertEqual(a.closed("t.show.replace"), [])

    def test_merge_key(self):
        a = self.client()
        first = a.show("", {"mergeKey": s("t.merge"), "title": s("one")})
        second = a.show("", {"mergeKey": s("t.merge"), "title": s("two")})
        self.assertEqual(first, second)
        matching = [e for e in a.list() if e["id"] == first]
        self.assertEqual(len(matching), 1)
        self.assertEqual(matching[0]["title"], "two")

    def test_show_on_ended_replaces(self):
        a = self.client()
        a.show("t.show.again", {"title": s("Old")})
        a.end("t.show.again", {"dismissAfter": d(5)})
        self.assertEqual(a.listed("t.show.again")["state"], "ended")
        a.show("t.show.again", {"title": s("New")})
        self.assertEqual(self.waitClosed(a, "t.show.again"), "replaced")
        entry = a.listed("t.show.again")
        self.assertEqual(entry["state"], "active")
        self.assertEqual(entry["title"], "New")

    def test_unknown_keys_ignored_and_unknown_kind_generic(self):
        a = self.client()
        a.show("t.show.unknown", {"title": s("U"), "someFutureKey": s("x"), "another": x(5),
                                  "kind": s("hologram")})
        entry = a.listed("t.show.unknown")
        self.assertEqual(entry["kind"], "generic")
        self.assertNotIn("someFutureKey", entry)

    def test_numeric_conversion(self):
        # Numeric keys accept any D-Bus numeric type.
        a = self.client()
        target = now_ms() + 60000
        a.show("t.show.numbers", {"progress": GLib.Variant("y", 1), "relevance": GLib.Variant("q", 3),
                                  "countdown": GLib.Variant("t", target), "timeout": i32(600)})
        entry = a.listed("t.show.numbers")
        self.assertEqual(entry["progress"], 1.0)
        self.assertEqual(entry["relevance"], 3.0)
        self.assertEqual(entry["countdown"], target)
        a.show("t.show.numbers2", {"progress": i32(0), "countup": i32(5)})
        entry = a.listed("t.show.numbers2")
        self.assertEqual(entry["progress"], 0.0)
        self.assertEqual(entry["countup"], 5)


class Validation(IslandTestCase):
    """InvalidArgument for every class of bad input."""

    def setUp(self):
        super().setUp()
        self.a = self.client()
        self.tmp = tempfile.TemporaryDirectory()

    def tearDown(self):
        self.tmp.cleanup()
        super().tearDown()

    def bad_show(self, activity, ident="t.val.x"):
        e = self.assertFails("InvalidArgument", self.a.show, ident, activity)
        self.assertIsNone(self.a.listed(ident), "a rejected call changed something")
        return e

    def test_bad_ids(self):
        for ident in ("has space", "x" * 65, "eyot.clock", "a/b", "é", "semi;colon"):
            with self.subTest(ident=ident):
                self.bad_show({"title": s("x")}, ident)

    def test_hud_kind_only_in_flash(self):
        self.bad_show({"kind": s("hud")})

    def test_bad_enums(self):
        self.bad_show({"priority": s("urgent")})
        self.bad_show({"actions": actions(("a", "A", "loud"))})
        self.bad_show({"leading": slot("video", "x")})
        self.bad_show({"minimal": slot("glyph", "smile")})

    def test_wrong_types(self):
        for activity in ({"title": i32(5)}, {"sticky": i32(1)}, {"progress": s("0.5")},
                         {"countdown": s("123")}, {"bound": s("true")}, {"leading": s("x")},
                         {"actions": strings(["a"])}):
            with self.subTest(activity=list(activity)):
                self.bad_show(activity)

    def test_non_finite_and_negative(self):
        self.bad_show({"progress": d(float("nan"))})
        self.bad_show({"relevance": d(float("inf"))})
        self.bad_show({"timeout": d(-1)})
        self.bad_show({"staleAfter": d(-0.5)})
        self.bad_show({"dismissAfterEnd": d(-2)})

    def test_countdown_with_countup(self):
        self.bad_show({"countdown": x(now_ms() + 1000), "countup": x(now_ms())})

    def test_actions(self):
        self.bad_show({"actions": actions(("a", "A"), ("b", "B"), ("c", "C"), ("d", "D"))})
        self.bad_show({"actions": aasv([{"label": s("no id")}])})
        self.bad_show({"actions": actions(("same", "A"), ("same", "B"))})
        self.bad_show({"actions": actions(("x" * 33, "Long"))})
        self.bad_show({"defaultAction": s("not valid!")})

    def test_slots_and_colours(self):
        self.bad_show({"accent": s("#12345")})
        self.bad_show({"accent": s("red")})
        self.bad_show({"trailing": slot("text", "x", color="blue")})
        five = aasv([{"type": s("text"), "value": s(str(n))} for n in range(5)])
        self.bad_show({"expanded": asv({"leading": five})})

    def test_token_and_merge_key_syntax(self):
        self.bad_show({"token": s("short")})
        self.bad_show({"mergeKey": s("has space")})

    def test_icons(self):
        self.bad_show({"icon": s("bad name!")})
        self.bad_show({"icon": s("x" * 129)})
        self.bad_show({"icon": s("icons/relative.png")})

    def test_images(self):
        text = os.path.join(self.tmp.name, "notes.txt")
        with open(text, "w") as f:
            f.write("not an image\n")
        big = os.path.join(self.tmp.name, "big.png")
        write_png(big)
        with open(big, "r+b") as f:
            f.truncate(4 * 1024 * 1024 + 1)
        link = os.path.join(self.tmp.name, "link.png")
        os.symlink("/proc/self/status", link)
        for path in ("relative.png", os.path.join(self.tmp.name, "missing.png"), self.tmp.name,
                     "/proc/self/status", "/dev/null", link, text, big):
            with self.subTest(path=path):
                self.bad_show({"image": s(path)})
        self.bad_show({"icon": s(text)})

    def test_valid_images_accepted(self):
        png = write_png(os.path.join(self.tmp.name, "cover.png"))
        svg = write_svg(os.path.join(self.tmp.name, "icon.svg"))
        self.a.show("t.val.png", {"image": s(png), "icon": s(svg),
                                  "leading": slot("image", png), "trailing": slot("icon", "audio-volume-high")})
        entry = self.a.listed("t.val.png")
        self.assertEqual(entry["image"], png)

    def test_end_and_flash_options(self):
        self.a.show("t.val.end", {"title": s("E")})
        self.assertFails("InvalidArgument", self.a.end, "t.val.end", {"status": s("done")})
        self.assertFails("InvalidArgument", self.a.end, "t.val.end", {"dismissAfter": d(-1)})
        self.assertEqual(self.a.listed("t.val.end")["state"], "active")
        self.assertFails("InvalidArgument", self.a.flash, {"duration": d(-1)})
        self.assertFails("InvalidArgument", self.a.flash, {"priority": s("urgent")})


class Sanitising(IslandTestCase):
    """Text limits and sanitising, clamping."""

    def test_truncation(self):
        a = self.client()
        a.show("t.san.long", {"title": s("T" * 200), "subtitle": s("S" * 300), "body": s("B" * 1500),
                              "trailing": slot("text", "x" * 50),
                              "actions": actions(("go", "L" * 40))})
        entry = a.listed("t.san.long")
        self.assertLessEqual(len(entry["title"]), 120)
        self.assertTrue(entry["title"].endswith("…"))
        self.assertLessEqual(len(entry["subtitle"]), 240)
        self.assertLessEqual(len(entry["body"]), 1000)
        self.assertLessEqual(len(entry["trailing"]["value"]), 40)
        self.assertLessEqual(len(entry["actions"][0]["label"]), 32)

    def test_control_and_bidi_characters(self):
        a = self.client()
        a.show("t.san.ctl", {"title": s("a\x07b\x1bc\nd\u202ee\u2066f\tg"), "body": s("line1\r\nline2\x01\tend")})
        entry = a.listed("t.san.ctl")
        # line breaks and tabs become spaces in one-line text, line breaks stay in the body
        self.assertEqual(entry["title"], "abc def g")
        self.assertEqual(entry["body"], "line1\nline2 end")

    def test_nfc(self):
        a = self.client()
        a.show("t.san.nfc", {"title": s("Cafe\u0301")})
        self.assertEqual(a.listed("t.san.nfc")["title"], "Caf\u00e9")

    def test_clamping(self):
        a = self.client()
        a.show("t.san.clamp", {"relevance": d(5e6), "progress": d(1.5), "ttl": d(99999),
                               "dismissAfterEnd": d(5000)})
        entry = a.listed("t.san.clamp")
        self.assertEqual(entry["relevance"], 1e6)
        self.assertEqual(entry["progress"], 1.0)
        self.assertEqual(entry["ttl"], 28800)
        self.assertEqual(entry["dismissAfterEnd"], 3600)
        a.show("t.san.neg", {"relevance": d(-5e6), "progress": d(-0.2)})
        entry = a.listed("t.san.neg")
        self.assertEqual(entry["relevance"], -1e6)
        self.assertLess(entry["progress"], 0)


class Update(IslandTestCase):
    """Update."""

    def test_merge_only_given_keys(self):
        a = self.client()
        a.show("t.upd.merge", {"title": s("T"), "subtitle": s("S"), "progress": d(0.1)})
        a.update("t.upd.merge", {"progress": d(0.6)})
        entry = a.listed("t.upd.merge")
        self.assertEqual(entry["title"], "T")
        self.assertEqual(entry["subtitle"], "S")
        self.assertAlmostEqual(entry["progress"], 0.6)

    def test_empty_values_reset(self):
        a = self.client()
        a.show("t.upd.reset", {"title": s("T"), "subtitle": s("S"), "progress": d(0.5),
                               "actions": actions(("x", "X")), "trailing": slot("text", "3 left")})
        a.update("t.upd.reset", {"subtitle": s(""), "progress": d(-1), "actions": aasv([]),
                                 "trailing": asv({})})
        entry = a.listed("t.upd.reset")
        self.assertEqual(entry.get("subtitle", ""), "")
        self.assertLess(entry.get("progress", -1), 0)
        self.assertEqual(entry.get("actions", []), [])
        self.assertFalse(entry.get("trailing", {}))

    def test_unknown_and_ended(self):
        a = self.client()
        self.assertFails("UnknownActivity", a.update, "t.upd.none", {"title": s("x")})
        a.show("t.upd.ended", {"title": s("x")})
        a.end("t.upd.ended", {"dismissAfter": d(5)})
        self.assertFails("UnknownActivity", a.update, "t.upd.ended", {"title": s("y")})

    def test_update_validates_first(self):
        a = self.client()
        a.show("t.upd.val", {"title": s("keep")})
        self.assertFails("InvalidArgument", a.update, "t.upd.val", {"title": s("new"), "priority": s("bogus")})
        self.assertEqual(a.listed("t.upd.val")["title"], "keep")


class Ownership(IslandTestCase):
    """Owners, tokens, claims and targeted signals."""

    def test_other_connection_needs_token(self):
        a, other = self.client(), self.client()
        tok = token()
        a.show("t.own.tok", {"title": s("A"), "token": s(tok)})
        self.assertFails("NotOwner", other.update, "t.own.tok", {"title": s("B")})
        self.assertFails("NotOwner", other.update, "t.own.tok", {"title": s("B"), "token": s(token())})
        self.assertFails("NotOwner", other.end, "t.own.tok", {})
        self.assertFails("NotOwner", other.show, "t.own.tok", {"title": s("B")})
        self.assertEqual(a.listed("t.own.tok")["title"], "A")
        other.update("t.own.tok", {"title": s("B"), "token": s(tok)})
        self.assertEqual(a.listed("t.own.tok")["title"], "B")

    def test_without_token_only_creator(self):
        a, other = self.client(), self.client()
        a.show("t.own.notok", {"title": s("A")})
        self.assertFails("NotOwner", other.update, "t.own.notok", {"title": s("B")})
        self.assertFails("NotOwner", other.update, "t.own.notok", {"title": s("B"), "token": s(token())})

    def test_claim_changes_nothing_and_lists(self):
        a, other = self.client(), self.client()
        tok = token()
        a.show("t.own.claim", {"title": s("A"), "token": s(tok)})
        before = a.listed("t.own.claim")
        time.sleep(0.02)
        self.assertIsNone(other.listed("t.own.claim"))
        other.update("t.own.claim", {"token": s(tok)})
        after = a.listed("t.own.claim")
        self.assertEqual(after["updated"], before["updated"])
        self.assertEqual(after["title"], "A")
        self.assertIsNotNone(other.listed("t.own.claim"))

    def test_signals_go_to_creator_and_all_token_holders(self):
        a, claimer, updater, stranger = self.client(), self.client(), self.client(), self.client()
        tok = token()
        a.show("t.own.sig", {"title": s("A"), "token": s(tok)})
        claimer.update("t.own.sig", {"token": s(tok)})
        updater.update("t.own.sig", {"progress": d(0.5), "token": s(tok)})
        a.end("t.own.sig", {"dismissAfter": d(0)})
        for c in (a, claimer, updater):
            self.assertEqual(self.waitClosed(c, "t.own.sig"), "ended")
        pump(0.3)
        for c in (a, claimer, updater):
            self.assertEqual(c.closed("t.own.sig"), ["ended"], "ActivityClosed must come exactly once")
        self.assertEqual(stranger.closed("t.own.sig"), [], "a stranger received a targeted signal")
        self.assertEqual(self.observer.closed("t.own.sig"), [])

    def test_listener_that_leaves_is_dropped(self):
        a, claimer = self.client(), self.client()
        tok = token()
        a.show("t.own.leave", {"title": s("A"), "token": s(tok)})
        claimer.update("t.own.leave", {"token": s(tok)})
        claimer.close()
        pump(0.1)
        a.end("t.own.leave", {})
        self.assertEqual(self.waitClosed(a, "t.own.leave"), "ended")

    def test_bound_follows_creator(self):
        a, claimer = self.client(), self.client()
        tok = token()
        a.show("t.own.bound", {"title": s("A"), "token": s(tok), "bound": b(True)})
        claimer.update("t.own.bound", {"token": s(tok)})
        a.close()
        self.assertEqual(self.waitClosed(claimer, "t.own.bound"), "disconnected")
        self.assertIsNone(claimer.listed("t.own.bound"))

    def test_not_bound_survives_creator(self):
        a, later = self.client(), self.client()
        tok = token()
        a.show("t.own.stay", {"title": s("A"), "token": s(tok)})
        a.close()
        pump(0.3)
        later.update("t.own.stay", {"token": s(tok)})
        self.assertIsNotNone(later.listed("t.own.stay"))
        later.end("t.own.stay", {"token": s(tok)})
        self.assertEqual(self.waitClosed(later, "t.own.stay"), "ended")


class EndAndLifetimes(IslandTestCase):
    """End, dismiss windows, timeout, ttl, staleAfter, sticky."""

    def test_end_now(self):
        a = self.client()
        a.show("t.end.now", {"title": s("x")})
        a.end("t.end.now", {"status": s("success"), "dismissAfter": d(0)})
        self.assertEqual(self.waitClosed(a, "t.end.now", 1.5), "ended")
        self.assertIsNone(a.listed("t.end.now"))

    def test_end_window_final_and_idempotent(self):
        a = self.client()
        a.show("t.end.win", {"title": s("Working")})
        start = time.monotonic()
        a.end("t.end.win", {"status": s("error"), "dismissAfter": d(0.6), "final": asv({"title": s("Failed")})})
        entry = a.listed("t.end.win")
        self.assertEqual(entry["state"], "ended")
        self.assertEqual(entry["title"], "Failed")
        a.end("t.end.win", {})  # idempotent
        self.assertFails("UnknownActivity", a.update, "t.end.win", {"title": s("x")})
        self.assertEqual(self.waitClosed(a, "t.end.win", 3), "ended")
        self.assertGreaterEqual(time.monotonic() - start, 0.45)

    def test_dismiss_after_end_default(self):
        a = self.client()
        a.show("t.end.default", {"dismissAfterEnd": d(0.5)})
        a.end("t.end.default", {"status": s("cancelled")})
        self.assertEqual(a.listed("t.end.default")["state"], "ended")
        self.assertEqual(self.waitClosed(a, "t.end.default", 3), "ended")

    def test_end_unknown(self):
        a = self.client()
        self.assertFails("UnknownActivity", a.end, "t.end.none", {})

    def test_timeout_and_restart(self):
        a = self.client()
        a.show("t.life.timeout", {"timeout": d(0.8)})
        time.sleep(0.5)
        a.update("t.life.timeout", {"progress": d(0.5)})  # restarts the lease
        pump(0.5)
        self.assertEqual(a.closed("t.life.timeout"), [], "timeout was not restarted by Update")
        self.assertEqual(self.waitClosed(a, "t.life.timeout", 3), "expired")

    def test_sticky_ignores_timeout(self):
        a = self.client()
        a.show("t.life.sticky", {"timeout": d(0.3), "sticky": b(True)})
        pump(0.8)
        self.assertEqual(a.closed("t.life.sticky"), [])
        self.assertIsNotNone(a.listed("t.life.sticky"))

    def test_ttl(self):
        a = self.client()
        start = time.monotonic()
        a.show("t.life.ttl", {"ttl": d(1), "sticky": b(True)})
        time.sleep(0.5)
        a.update("t.life.ttl", {"title": s("still")})  # never extends ttl
        self.assertEqual(self.waitClosed(a, "t.life.ttl", 3), "expired")
        self.assertLess(time.monotonic() - start, 2.5)

    def test_stale_and_fresh(self):
        a = self.client()
        a.show("t.life.stale", {"staleAfter": d(0.3)})
        self.assertTrue(wait_until(lambda: a.listed("t.life.stale")["state"] == "stale", 3, interval=0.06))
        a.update("t.life.stale", {"progress": d(0.2)})
        self.assertEqual(a.listed("t.life.stale")["state"], "active")


class Transients(IslandTestCase):
    """Flash and the transient queue."""

    def test_flash_expires(self):
        a = self.client()
        start = time.monotonic()
        ident = a.flash({"title": s("Copied"), "duration": d(0.5)})
        self.assertTrue(ident)
        self.assertEqual(self.waitClosed(a, ident, 4), "expired")
        self.assertGreaterEqual(time.monotonic() - start, 0.4)

    def test_duration_clamped_to_half_a_second(self):
        a = self.client()
        start = time.monotonic()
        ident = a.flash({"title": s("Quick"), "duration": d(0.05)})
        self.assertEqual(self.waitClosed(a, ident, 4), "expired")
        self.assertGreaterEqual(time.monotonic() - start, 0.4)

    def test_view_is_hud_while_shown(self):
        a = self.client()
        ident = a.flash({"title": s("HUD"), "duration": d(3)})
        self.assertTrue(wait_until(lambda: self.observer.state()["view"] == "hud", 2))
        a.end(ident, {})
        self.assertEqual(self.waitClosed(a, ident), "ended")

    def test_listed_for_owner_only(self):
        a, other = self.client(), self.client()
        ident = a.flash({"title": s("Mine"), "duration": d(3)})
        self.assertIn(ident, [e["id"] for e in a.list()])
        self.assertNotIn(ident, [e["id"] for e in other.list()])
        self.assertFails("NotOwner", other.update, ident, {"title": s("x")})
        self.assertFails("NotOwner", other.end, ident, {})
        a.update(ident, {"title": s("Changed")})

    def test_merge_key_keeps_id(self):
        a = self.client()
        first = a.flash({"title": s("50%"), "mergeKey": s("t.vol"), "duration": d(3)})
        second = a.flash({"title": s("55%"), "mergeKey": s("t.vol"), "duration": d(3)})
        self.assertEqual(first, second)
        pump(0.2)
        self.assertEqual(a.closed(first), [])

    def test_same_kind_replaces(self):
        a = self.client()
        first = a.flash({"title": s("one"), "duration": d(5)})
        second = a.flash({"title": s("two"), "duration": d(5)})
        self.assertNotEqual(first, second)
        self.assertEqual(self.waitClosed(a, first), "replaced")

    def test_other_kind_waits(self):
        a = self.client()
        first = a.flash({"title": s("hud"), "duration": d(0.6)})
        second = a.flash({"title": s("generic"), "kind": s("generic"), "duration": d(0.6)})
        pump(0.3)
        self.assertEqual(a.closed(second), [], "the waiting transient left early")
        self.assertEqual(self.waitClosed(a, first, 3), "expired")
        pump(0.3)
        self.assertEqual(a.closed(second), [], "the second transient was not shown for its duration")
        self.assertEqual(self.waitClosed(a, second, 3), "expired")

    def test_ignored_keys_accepted(self):
        a = self.client()
        a.flash({"title": s("x"), "actions": actions(("ok", "OK")), "token": s(token()),
                 "timeout": d(1), "sticky": b(True), "duration": d(0.5)})

    def test_waiting_queue_limit(self):
        a = self.client()
        a.flash({"title": s("front"), "duration": d(10)})
        waiting = [a.flash({"title": s("w%d" % n), "kind": s("generic"), "duration": d(1)}) for n in range(16)]
        newest = a.flash({"title": s("w16"), "kind": s("generic"), "duration": d(1)})
        self.assertEqual(self.waitClosed(a, waiting[0]), "evicted")
        self.assertEqual(a.closed(newest), [])
        self.assertFails("LimitReached", a.flash, {"title": s("low"), "kind": s("generic"),
                                                   "priority": s("low"), "duration": d(1)})
        time.sleep(1.2)  # let the rate limit bucket refill for the clean-up

    def test_critical_interrupts_transient(self):
        # A critical primary interrupts a non-HUD transient, which comes back.
        a = self.client()
        ident = a.flash({"title": s("note"), "kind": s("generic"), "duration": d(4)})
        self.assertTrue(wait_until(lambda: self.observer.state()["view"] == "hud", 2))
        a.show("t.tr.critical", {"title": s("Call"), "kind": s("call"), "priority": s("critical")})
        self.assertTrue(wait_until(lambda: self.observer.state()["view"] != "hud", 2),
                        "the transient stayed over a critical activity")
        self.assertEqual(a.closed(ident), [])
        a.end("t.tr.critical", {"dismissAfter": d(0)})
        self.assertTrue(wait_until(lambda: self.observer.state()["view"] == "hud", 3),
                        "the interrupted transient did not come back")
        a.end(ident, {})


class Limits(IslandTestCase):
    """Payload, structure, counts and eviction."""

    def test_payload_size(self):
        a = self.client()
        self.assertFails("PayloadTooLarge", a.show, "t.lim.big", {"futureKey": s("x" * 17000)})
        self.assertFails("PayloadTooLarge", a.flash, {"futureKey": s("x" * 17000)})
        a.show("t.lim.ok", {"title": s("x" * 120), "body": s("y" * 1000)})

    def test_nesting_and_entries(self):
        a = self.client()
        nested = asv({"leaf": s("x")})
        for _ in range(7):
            nested = asv({"n": nested})
        self.assertFails("PayloadTooLarge", a.show, "t.lim.deep", {"futureKey": nested})
        self.assertFails("PayloadTooLarge", a.show, "t.lim.wide", {"futureKey": strings(["e"] * 300)})
        self.assertIsNone(a.listed("t.lim.deep"))

    def test_per_owner_limit(self):
        if self.free_slots() < 9:
            self.skipTest("the island is too full")
        a = self.client()
        for n in range(8):
            a.show("t.lim.own%d" % n, {"title": s(str(n))})
        self.assertFails("LimitReached", a.show, "t.lim.own8", {"title": s("8")})
        other = self.client()
        other.show("t.lim.other", {"title": s("other owner")})

    def fill(self, count, **extra):
        made = []
        while len(made) < count:
            c = self.client()
            for _ in range(min(8, count - len(made))):
                ident = "t.lim.fill%d" % len(made)
                c.show(ident, {"title": s(ident), **extra})
                made.append((c, ident))
        return made

    def test_total_limit_evicts_lowest(self):
        free = self.free_slots()
        if free < 2 or self.base["count"] > 0:
            self.skipTest("needs an empty island")
        low_owner = self.client()
        low_owner.show("t.lim.low", {"title": s("low"), "priority": s("low")})
        self.fill(free - 1)
        self.assertEqual(self.observer.state()["count"], 32)
        newcomer = self.client()
        newcomer.show("t.lim.new", {"title": s("new")})
        self.assertEqual(self.waitClosed(low_owner, "t.lim.low"), "evicted")
        self.assertEqual(self.observer.state()["count"], 32)
        # The newcomer would itself be the lowest-ranked: refused.
        self.assertFails("LimitReached", self.client().show, "t.lim.lower",
                         {"title": s("lower"), "priority": s("low")})

    def test_sticky_never_evicted(self):
        if self.base["count"] > 0:
            self.skipTest("needs an empty island")
        self.fill(32, sticky=b(True))
        self.assertFails("LimitReached", self.client().show, "t.lim.extra",
                         {"title": s("extra"), "priority": s("high")})


class RateLimit(IslandTestCase):
    """Token bucket per connection: 20/s, burst 40."""

    def burst(self, client, method, params, count):
        results = []
        for _ in range(count):
            client.call_async(method, params, results)
        self.assertTrue(wait_until(lambda: len(results) == count, 10))
        return results

    def test_burst_is_limited_and_refills(self):
        a = self.client()
        results = self.burst(a, "List", None, 70)
        limited = [r for ok, r in results if not ok]
        self.assertTrue(limited, "70 calls at once were all accepted")
        self.assertTrue(all(r.short == "RateLimited" for r in limited), limited[:3])
        self.assertGreaterEqual(sum(1 for ok, _ in results if ok), 30)
        time.sleep(1.2)
        a.call("List")  # refilled: no retry here

    def test_free_calls_are_not_counted(self):
        a = self.client()
        results = self.burst(a, "GetState", None, 80)
        self.assertTrue(all(ok for ok, _ in results), "GetState was rate limited")
        results = self.burst(a, "GetCapabilities", None, 80)
        self.assertTrue(all(ok for ok, _ in results), "GetCapabilities was rate limited")

    def test_limited_calls_have_no_effect(self):
        a = self.client()
        a.show("t.rate.one", {"title": s("start")})
        results = []
        for n in range(70):
            a.call_async("Update", GLib.Variant("(sa{sv})", ("t.rate.one", {"title": s(str(n))})), results)
        self.assertTrue(wait_until(lambda: len(results) == 70, 10))
        time.sleep(1.2)
        accepted = [n for n, (ok, _) in enumerate(results) if ok]
        self.assertLess(len(accepted), 70)
        self.assertEqual(a.listed("t.rate.one")["title"], str(max(accepted)))

    def test_buckets_are_per_connection(self):
        a, other = self.client(), self.client()
        self.burst(a, "List", None, 60)
        other.call("List")


@unittest.skipUnless(has_debug_interface(), "the host exports no %s (EYOT_DEBUG=1)" % DEBUG_IFACE)
class UserEvents(IslandTestCase):
    """ActionInvoked and user dismissal through the Debug hook."""

    def test_action_is_targeted(self):
        a, claimer, stranger = self.client(), self.client(), self.client()
        tok = token()
        a.show("t.user.act", {"title": s("Deploy?"), "token": s(tok), "actions": actions(("deploy", "Deploy"))})
        claimer.update("t.user.act", {"token": s(tok)})
        self.observer.user_event(type="action", id="t.user.act", action="deploy")
        for c in (a, claimer):
            self.assertTrue(wait_until(lambda c=c: c.actions("t.user.act")), "no ActionInvoked")
            self.assertEqual(c.actions("t.user.act"), ["deploy"])
        pump(0.2)
        self.assertEqual(stranger.actions("t.user.act"), [])

    def test_default_action_on_click(self):
        a = self.client()
        a.show("t.user.click", {"title": s("Open"), "defaultAction": s("open")})
        self.observer.user_event(type="click", id="t.user.click")
        self.assertTrue(wait_until(lambda: a.actions("t.user.click")))
        self.assertEqual(a.actions("t.user.click"), ["open"])

    def test_dismiss(self):
        a = self.client()
        a.show("t.user.dismiss", {"title": s("x")})
        self.observer.user_event(type="dismiss", id="t.user.dismiss")
        self.assertEqual(self.waitClosed(a, "t.user.dismiss"), "dismissed")

    def test_click_dismisses_transient(self):
        a = self.client()
        ident = a.flash({"title": s("x"), "duration": d(5)})
        self.observer.user_event(type="click", id=ident)
        self.assertEqual(self.waitClosed(a, ident), "dismissed")


@unittest.skipUnless(host_command(), "EYOT_TEST_HOST_CMD is not set")
class SingleInstance(IslandTestCase):
    """A second host exits with status 0 and the first keeps the name."""

    def test_second_instance_exits(self):
        bus = Gio.DBusConnection.new_for_address_sync(os.environ["DBUS_SESSION_BUS_ADDRESS"],
                                                      Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT
                                                      | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION,
                                                      None, None)
        get_owner = lambda: bus.call_sync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                          "GetNameOwner", GLib.Variant("(s)", (NAME,)), None,
                                          Gio.DBusCallFlags.NONE, 5000, None).unpack()[0]
        owner = get_owner()
        proc = subprocess.run(host_command(), capture_output=True, text=True, timeout=20)
        self.assertEqual(proc.returncode, 0, proc.stderr[-2000:])
        self.assertEqual(get_owner(), owner)
        bus.close_sync(None)



@unittest.skipUnless(has_debug_interface(), "the host exports no %s (EYOT_DEBUG=1)" % DEBUG_IFACE)
class PillOnlyMode(IslandTestCase):
    """presentation.mode "pill": the feature is advertised, a click opens no
    card, and the actions are still delivered."""

    def setUp(self):
        super().setUp()
        self.settings = os.path.join(os.environ["XDG_CONFIG_HOME"], "eyot", "settings.json")
        try:
            with open(self.settings, encoding="utf-8") as f:
                self.saved = f.read()
        except FileNotFoundError:
            self.saved = None

    def tearDown(self):
        if self.saved is None:
            if os.path.exists(self.settings):
                os.remove(self.settings)
        else:
            with open(self.settings, "w", encoding="utf-8") as f:
                f.write(self.saved)
        wait_until(lambda: "pill-only" not in self.observer.caps()["features"], timeout=3.0)
        super().tearDown()

    def set_mode(self, mode):
        os.makedirs(os.path.dirname(self.settings), exist_ok=True)
        tmp = self.settings + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump({"schemaVersion": 1, "presentation": {"mode": mode}}, f)
        os.replace(tmp, self.settings)

    def test_pill_only(self):
        self.assertNotIn("pill-only", self.observer.caps()["features"])
        self.set_mode("pill")
        self.assertTrue(wait_until(lambda: "pill-only" in self.observer.caps()["features"], timeout=3.0),
                        "the feature appears once the settings are read")
        a = self.client()
        a.show("t.pill.ask", {"title": s("New device"), "priority": s("high"),
                              "actions": actions(("allow", "Allow"), ("block", "Block"))})
        self.observer.user_event(type="click", id="t.pill.ask")
        pump(0.3)
        state = self.observer.state()
        self.assertFalse(state["expanded"], state)
        self.assertNotEqual(state["view"], "expanded")
        self.observer.user_event(type="action", id="t.pill.ask", action="allow")
        self.assertTrue(wait_until(lambda: a.actions("t.pill.ask")), "no ActionInvoked")
        self.assertEqual(a.actions("t.pill.ask"), ["allow"])
        self.set_mode("full")
        self.assertTrue(wait_until(lambda: "pill-only" not in self.observer.caps()["features"], timeout=3.0))


if __name__ == "__main__":
    unittest.main()
