// SPDX-License-Identifier: GPL-3.0-or-later
//
// Plasma Vault: VaultCore and vault.mjs without the bus.

import QtQuick
import QtTest

import "../../qml/sources/extras"
import "../../qml/sources/extras/vault.mjs" as V
import "../../qml/logic/schema.mjs" as Schema

TestCase {
    id: test
    name: "ExtrasVault"

    function info(name, status, mount) {
        return [name, "/srv/demo/.local/share/plasma-vault/" + name + ".enc", mount === undefined ? "/srv/demo/Vaults/" + name : mount,
                status, "", [], false];
    }

    QtObject {
        id: fakeModel
        property var calls: []
        property string lastError: ""
        function record(c) { calls = calls.concat([c]); }
        function show(props, caller) { record({ op: "show", props: props, caller: caller }); return props.id; }
        function update(id, props, caller) { record({ op: "update", id: id, props: props, caller: caller }); return true; }
        function end(id, options, caller) { record({ op: "end", id: id, options: options, caller: caller }); return true; }
        function flash(props, caller) { record({ op: "flash", props: props, caller: caller }); return "eyot.t-1"; }
        function list(caller) { return []; }
    }

    Component { id: coreComponent; VaultCore {} }

    function make(vaultSettings) {
        fakeModel.calls = [];
        const s = Schema.defaultSettings();
        if (vaultSettings) {
            s.sources = s.sources || {};
            s.sources.vault = vaultSettings;
        }
        const o = createTemporaryObject(coreComponent, test, { model: fakeModel, settings: s });
        verify(o !== null);
        return o;
    }

    function ops(op) { return fakeModel.calls.filter(c => c.op === op); }

    function test_read_info() {
        const v = V.readInfo(info("secrets", 1));
        compare(v.name, "secrets");
        compare(v.open, true);
        compare(V.readInfo(["", "/x/notes.enc/", "", 2, "", [], false]).name, "notes");
        compare(V.readInfo(["a", "", "", 1]), null);
        compare(V.readInfo(null), null);
        compare(V.readInfo("x"), null);
        compare(V.readInfo([42, 7, null, "1"]), null);       // device must be a string
        compare(V.transition(null, V.readInfo(info("a", 1))), "opened");
        compare(V.transition(V.readInfo(info("a", 1)), V.readInfo(info("a", 5))), "closed");
        compare(V.transition(V.readInfo(info("a", 2)), V.readInfo(info("a", 4))), "");
        const many = [];
        for (let i = 0; i < 100; i++)
            many.push(info("v" + i, 2));
        compare(Object.keys(V.readAll(many)).length, V.MAX_VAULTS);
        // Signal arguments reach QML as array-like sequences, not arrays.
        const seq = r => { const o = { length: r.length }; r.forEach((x, i) => o[i] = x); return o; };
        const v2 = V.readInfo(seq(info("work", 1)));
        compare(v2.name, "work");
        compare(v2.open, true);
        compare(Object.keys(V.readAll(seq([seq(info("a", 1)), info("b", 2)]))).length, 2);
    }

    function test_start_state_is_silent_but_shown() {
        const o = make();
        o.reset([info("secrets", 1), info("work", 2)]);
        compare(ops("flash").length, 0);
        compare(ops("show").length, 1);
        const p = ops("show")[0].props;
        compare(p.priority, "high");
        compare(p.sticky, true);
        compare(p.kind, "status");
        compare(p.title, "secrets");
        compare(p.actions.map(a => a.id), ["close", "folder"]);
        verify(p.body.indexOf("/srv/demo/Vaults/secrets") >= 0);
        // nothing open at start: nothing at all
        const q = make();
        q.reset([info("work", 2)]);
        compare(fakeModel.calls.length, 0);
    }

    function test_signals_before_list_are_ignored() {
        const o = make();
        compare(o.changed(info("a", 1)), "");
        compare(fakeModel.calls.length, 0);
    }

    function test_open_close_flashes_and_card() {
        const o = make();
        o.reset([info("work", 2)]);
        o.changed(info("work", 4));                         // opening: no news
        compare(fakeModel.calls.length, 0);
        o.changed(info("work", 1));
        compare(ops("flash").length, 1);
        compare(ops("flash")[0].props.title, "Vault opened");
        compare(ops("flash")[0].props.subtitle, "work");
        compare(ops("show").length, 1);
        o.changed(info("work", 1));                         // same again: nothing
        compare(ops("flash").length, 1);
        compare(ops("update").length, 0);
        o.changed(info("work", 5));                         // closing
        compare(ops("flash").length, 2);
        compare(ops("flash")[1].props.title, "Vault closed");
        compare(ops("end").length, 1);
    }

    function test_several_vaults() {
        const o = make();
        o.reset([info("b", 1), info("a", 1), info("c", 1)]);
        const p = ops("show")[0].props;
        compare(p.title, "3 vaults open");
        compare(p.subtitle, "a, b, c");
        compare(p.actions.map(a => a.id), ["closeAll", "folder:0", "folder:1"]);
        let folder = "", all = 0;
        o.folderRequested.connect(d => folder = d);
        o.closeAllRequested.connect(() => all++);
        o.actionInvoked(o.activityId("open"), "folder:1");
        verify(folder.endsWith("/b.enc"));
        o.actionInvoked(o.activityId("open"), "closeAll");
        compare(all, 1);
        o.removed("/srv/demo/.local/share/plasma-vault/c.enc");
        compare(ops("update").length, 1);
        compare(ops("update")[0].props.title, "2 vaults open");
        compare(ops("flash").length, 1);                     // removed while open = closed
    }

    function test_close_action_and_failure() {
        const o = make();
        o.reset([info("secrets", 1)]);
        let closed = "";
        o.closeRequested.connect(d => closed = d);
        o.actionInvoked(o.activityId("open"), "close");
        verify(closed.endsWith("/secrets.enc"));
        o.actionInvoked("eyot.other", "close");             // not ours
        o.closeFailed(closed, "Device busy");
        compare(ops("flash")[0].props.title, "Could not close secrets");
    }

    function test_dismiss_and_expiry() {
        const o = make();
        o.reset([info("a", 1)]);
        o.closed(o.activityId("open"), "dismissed");
        o.changed(info("a", 1));
        compare(ops("show").length, 1);                       // no news: stays away
        o.changed(info("b", 1));                              // another vault opens: back
        compare(ops("show").length, 2);
        o.closed(o.activityId("open"), "expired");
        wait(0);
        compare(ops("show").length, 3);                       // ttl ran out, still open: shown again
    }

    function test_flash_setting_and_lost() {
        const o = make({ enabled: true, flash: false });
        o.reset([]);
        o.changed(info("a", 1));
        compare(ops("flash").length, 0);
        compare(ops("show").length, 1);
        o.lost();
        compare(ops("end").length, 1);
        compare(o.known, false);
    }
}
