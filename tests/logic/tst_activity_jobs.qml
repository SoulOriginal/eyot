// SPDX-License-Identifier: GPL-3.0-or-later
//
// Job progress from launcher entries (qml/sources/activity/jobs.mjs) and the glue that applies
// its operations to a source (ops.mjs) with a recording fake model.

import QtQuick
import QtTest

import "../../qml/sources"
import "../../qml/sources/activity/jobs.mjs" as Jobs
import "../../qml/sources/activity/ops.mjs" as Ops

TestCase {
    id: test
    name: "ActivityJobs"

    function info(uri) {
        return uri === "application://org.example.Browser.desktop" ? { name: "Browser", icon: "web-browser" } : {};
    }
    function upd(state, props, now, sender, uri) {
        return Jobs.update(state, sender || ":1.7", uri || "application://org.example.Browser.desktop", props,
                           { now: now || 0, expiry: 10, info: test.info });
    }

    function test_progress_lifecycle() {
        let r = upd(Jobs.createState(), { "progress-visible": true, progress: 0.25 }, 1000);
        compare(r.ops.length, 1);
        compare(r.ops[0].op, "show");
        compare(r.ops[0].localId, "1");
        compare(r.ops[0].props.kind, "progress");
        compare(r.ops[0].props.title, "Browser");
        compare(r.ops[0].props.icon, "web-browser");
        compare(r.ops[0].props.progress, 0.25);
        compare(r.ops[0].props.timeout, 10);
        compare(r.ops[0].props.subtitle, "25%");
        // tiny steps are not forwarded, larger ones and the 2 s refresh are
        r = upd(r.state, { progress: 0.252 }, 1100);
        compare(r.ops.length, 0);
        r = upd(r.state, { progress: 0.3, count: 3, "count-visible": true }, 1200);
        compare(r.ops[0].op, "update");
        compare(r.ops[0].props.subtitle, "3 items · 30%");
        r = upd(r.state, { progress: 0.301 }, 3300);
        compare(r.ops[0].op, "update");
        // hidden progress ends it as a success
        r = upd(r.state, { "progress-visible": false }, 4000);
        compare(r.ops[0].op, "end");
        compare(r.ops[0].options.status, "success");
        compare(Object.keys(r.state.apps).length, 1);      // count still visible
    }

    // A media player's LauncherEntry progress is its playback position: never a job.
    function test_media_players_are_not_jobs() {
        const uri = "application://org.example.Player.desktop";
        compare(Jobs.desktopId(uri), "org.example.Player");
        const media = { now: 1000, expiry: 10, info: test.info, mediaApps: ["org.example.Player"] };
        let r = Jobs.update(Jobs.createState(), ":1.9", uri, { "progress-visible": true, progress: 0.4 }, media);
        compare(r.ops.length, 0);
        // shown before the player appeared on the bus: it ends
        r = upd(Jobs.createState(), { "progress-visible": true, progress: 0.4 }, 1000, ":1.9", uri);
        compare(r.ops[0].op, "show");
        r = Jobs.update(r.state, ":1.9", uri, { "progress-visible": true, progress: 0.5 }, media);
        compare(r.ops.length, 1);
        compare(r.ops[0].op, "end");
    }

    function test_urgent_and_invalid() {
        let r = upd(Jobs.createState(), { urgent: true }, 0);
        compare(r.ops.length, 1);
        compare(r.ops[0].op, "flash");
        compare(r.ops[0].props.title, "Browser needs attention");
        compare(r.ops[0].props.priority, "high");
        r = upd(r.state, { urgent: true }, 10);
        compare(r.ops.length, 0);                            // only on the rising edge
        r = Jobs.update(r.state, ":1.7", "../../etc/passwd", { "progress-visible": true }, {});
        compare(r.ops.length, 0);
        compare(Jobs.readProperties({ progress: "x", count: -4, urgent: 1 }).count, 0);
        verify(Jobs.readProperties({ urgent: 1 }).urgent === undefined);
        // unknown application: the desktop id is the name
        r = Jobs.update(Jobs.createState(), ":1.8", "application://tool.desktop", { "progress-visible": true, progress: 2 }, {});
        compare(r.ops[0].props.title, "tool");
        compare(r.ops[0].props.progress, 1);
    }

    function test_sender_gone_and_dismissed() {
        let r = upd(Jobs.createState(), { "progress-visible": true, progress: 0.5 }, 0);
        compare(Jobs.senders(r.state), [":1.7"]);
        let g = Jobs.senderGone(r.state, ":1.7");
        compare(g.ops[0].op, "end");
        compare(Jobs.senders(g.state).length, 0);
        // expired → shown again by the next update; dismissed → not until hidden
        let s = Jobs.closed(r.state, "1", "expired").state;
        r = upd(s, { progress: 0.6 }, 100);
        compare(r.ops[0].op, "show");
        s = Jobs.closed(r.state, "1", "dismissed").state;
        r = upd(s, { progress: 0.7 }, 200);
        compare(r.ops.length, 0);
        r = upd(r.state, { "progress-visible": false }, 300);
        r = upd(r.state, { "progress-visible": true }, 400);
        compare(r.ops[0].op, "show");
    }

    QtObject {
        id: fakeModel
        property var calls: []
        property string lastError: ""
        function show(props, caller) { calls = calls.concat([{ op: "show", id: props.id, props: props, caller: caller }]); return props.id; }
        function update(id, props, caller) { calls = calls.concat([{ op: "update", id: id, props: props, caller: caller }]); return true; }
        function end(id, options, caller) { calls = calls.concat([{ op: "end", id: id, options: options, caller: caller }]); return true; }
        function flash(props, caller) { calls = calls.concat([{ op: "flash", props: props, caller: caller }]); return "eyot.t-1"; }
        function list() { return []; }
    }
    Component {
        id: sourceComponent
        EyotSource { sourceId: "jobs" }
    }

    function test_ops_apply() {
        fakeModel.calls = [];
        const s = createTemporaryObject(sourceComponent, test, { model: fakeModel, settings: { priorities: { sources: { jobs: "high" } } } });
        const r = upd(Jobs.createState(), { "progress-visible": true, progress: 0.5, urgent: true }, 0);
        Ops.apply(s, r.ops);
        compare(fakeModel.calls.length, 2);
        compare(fakeModel.calls[0].op, "flash");
        compare(fakeModel.calls[1].id, "eyot.jobs.1");
        compare(fakeModel.calls[1].caller, "builtin:jobs");
        compare(fakeModel.calls[1].props.priority, "high");          // the user's priority wins
        compare(Ops.localIdOf("jobs", "eyot.jobs.12"), "12");
        compare(Ops.localIdOf("jobs", "eyot.privacy.capture"), "");
    }
}
