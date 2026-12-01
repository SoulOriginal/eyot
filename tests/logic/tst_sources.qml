// SPDX-License-Identifier: GPL-3.0-or-later
//
// Built-in source framework (qml/sources, docs/sources.md): manifests, turning sources on and
// off from the settings, publishing as "builtin:<id>" with the user's overrides, environment
// merging and routing of the model's notifications. Uses fixtures in sources-fixture/ and a
// recording fake model. Needs QML_XHR_ALLOW_FILE_READ=1 (run.sh sets it).

import QtQuick
import QtTest

import "../../qml/sources"
import "../../qml/logic/schema.mjs" as Schema

TestCase {
    id: test
    name: "Sources"

    QtObject {
        id: fakeModel
        property var calls: []
        property string lastError: ""
        property var owned: ({})
        function record(c) { calls = calls.concat([c]); }
        function show(props, caller) {
            record({ op: "show", props: props, caller: caller });
            const o = Object.assign({}, owned);
            o[props.id] = caller;
            owned = o;
            return props.id;
        }
        function update(id, props, caller) { record({ op: "update", id: id, props: props, caller: caller }); return true; }
        function end(id, options, caller) { record({ op: "end", id: id, options: options, caller: caller }); return true; }
        function flash(props, caller) { record({ op: "flash", props: props, caller: caller }); return "eyot.t-1"; }
        function list(caller) {
            return Object.keys(owned).filter(id => owned[id] === caller).map(id => ({ id: id }));
        }
    }

    Component {
        id: managerComponent
        SourceManager {
            baseUrl: Qt.resolvedUrl("sources-fixture/")
        }
    }

    function settingsWith(fn) {
        const s = Schema.defaultSettings();
        if (fn)
            fn(s);
        return s;
    }

    function makeManager(settings) {
        fakeModel.calls = [];
        fakeModel.owned = {};
        const m = createTemporaryObject(managerComponent, test, { model: fakeModel, settings: settings || settingsWith() });
        verify(m !== null);
        return m;
    }

    function test_manifests() {
        const m = makeManager();
        // groups in order media, system, activity (missing); invalid and duplicate entries skipped
        compare(m.entries.map(e => e.id).join(","), "other,echo,liar");
        compare(m.entries[0].group, "media");
        verify(m.problems.length >= 4, JSON.stringify(m.problems));
        verify(m.problems.some(p => p.indexOf("duplicate source id other") >= 0));
        verify(m.problems.some(p => p.indexOf("liar: the source calls itself echo") >= 0));
        verify(m.problems.some(p => p.indexOf("Bad id") >= 0));
        verify(m.problems.some(p => p.indexOf("../media/Other.qml") >= 0));
        compare(Object.keys(m.sources).sort().join(","), "echo,other");
    }

    function test_environment_merge() {
        const m = makeManager();
        compare(m.environment.dnd, true);
        compare(m.environment.status.echo, true);
        compare(m.environment.status.other, 1);
        compare(m.environment.privacy.camera, true);
        m.sources.echo.environment = { status: { echo: false } };
        compare(m.environment.status.echo, false);
        compare(m.environment.privacy, undefined);
    }

    function test_publish_with_overrides() {
        const m = makeManager(settingsWith(s => {
            s.priorities.sources.echo = "high";
            s.sources.echo = { enabled: true, timeout: 7 };
        }));
        const echo = m.sources.echo;
        compare(echo.caller, "builtin:echo");
        compare(echo.show("x", { title: "Hello", priority: "low" }), "eyot.echo.x");
        const c = fakeModel.calls[fakeModel.calls.length - 1];
        compare(c.op, "show");
        compare(c.caller, "builtin:echo");
        compare(c.props.id, "eyot.echo.x");
        compare(c.props.priority, "high");          // the user's priority wins
        compare(c.props.timeout, 7);
        compare(c.props.title, "Hello");
        compare(echo.activityId(""), "eyot.echo");
        echo.flash({ title: "Hi" });
        compare(fakeModel.calls[fakeModel.calls.length - 1].op, "flash");
        compare(fakeModel.calls[fakeModel.calls.length - 1].caller, "builtin:echo");
        echo.update("x", { title: "Again" });
        compare(fakeModel.calls[fakeModel.calls.length - 1].id, "eyot.echo.x");
    }

    function test_turn_off_ends_activities() {
        const m = makeManager();
        m.sources.echo.show("a", { title: "A" });
        m.sources.other.show("b", { title: "B" });
        fakeModel.calls = [];
        m.settings = settingsWith(s => { s.sources.echo = { enabled: false }; });
        verify(m.sources.echo === undefined);
        verify(m.sources.other !== undefined);
        const ends = fakeModel.calls.filter(c => c.op === "end");
        compare(ends.length, 1);
        compare(ends[0].id, "eyot.echo.a");
        compare(ends[0].caller, "builtin:echo");
        compare(m.environment.status.echo, undefined);
        // on again: a new instance
        m.settings = settingsWith();
        verify(m.sources.echo !== undefined);
        compare(m.sources.echo.settings, m.settings);
    }

    function test_notifications_routed_by_caller() {
        const m = makeManager();
        const echo = m.sources.echo;
        m.dispatchClosed("eyot.echo.x", "dismissed", "builtin:echo");
        m.dispatchAction("eyot.echo.x", "ok", "builtin:echo");
        m.dispatchWheel("eyot.echo.x", -2, "builtin:echo");
        // other callers never reach a source
        m.dispatchClosed("eyot.echo.x", "dismissed", ":1.42");
        m.dispatchClosed("eyot.echo.x", "dismissed", "builtin:nothing");
        compare(echo.received.join(" "), "closed:eyot.echo.x:dismissed action:eyot.echo.x:ok wheel:eyot.echo.x:-2");
    }

    function test_disabled_source_does_not_publish() {
        const m = makeManager();
        const echo = m.sources.echo;
        echo.settings = settingsWith(s => { s.sources.echo = { enabled: false }; });
        fakeModel.calls = [];
        compare(echo.show("x", { title: "No" }), "");
        compare(echo.flash({ title: "No" }), "");
        compare(fakeModel.calls.length, 0);
    }
}
