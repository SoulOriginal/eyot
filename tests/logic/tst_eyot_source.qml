// SPDX-License-Identifier: GPL-3.0-or-later
//
// EyotSource: the user's priority and timeout overrides reach the model; for a pop-up the
// timeout is its duration within 0.5–10 s, since a transient ignores `timeout`.

import QtQuick
import QtTest

import "../../qml/sources"

TestCase {
    id: test
    name: "EyotSource"

    QtObject {
        id: fakeModel
        property var calls: []
        property string lastError: ""
        function show(props, caller) { calls = calls.concat([{ op: "show", props: props }]); return props.id; }
        function update(id, props, caller) { calls = calls.concat([{ op: "update", props: props }]); return true; }
        function end(id, options, caller) { return true; }
        function flash(props, caller) { calls = calls.concat([{ op: "flash", props: props }]); return "t-1"; }
        function list() { return []; }
    }
    Component {
        id: sourceComponent
        EyotSource { sourceId: "bluetooth" }
    }

    function make(timeout) {
        fakeModel.calls = [];
        const sources = { bluetooth: {} };
        if (timeout !== undefined)
            sources.bluetooth.timeout = timeout;
        return createTemporaryObject(sourceComponent, test, { model: fakeModel, settings: { sources: sources } });
    }

    function test_no_override() {
        const s = make();
        s.flash({ title: "a" });
        s.show("x", { title: "b", timeout: 7 });
        verify(fakeModel.calls[0].props.duration === undefined);
        compare(fakeModel.calls[1].props.timeout, 7);
    }

    function test_timeout_hides_activities() {
        const s = make(30);
        s.show("x", { title: "b", timeout: 7 });
        s.update("x", { title: "c" });
        compare(fakeModel.calls[0].props.timeout, 30);
        compare(fakeModel.calls[1].props.timeout, 30);
    }

    function test_timeout_is_the_duration_of_a_flash_data() {
        return [
            { tag: "inside", timeout: 4, duration: 4 },
            { tag: "short", timeout: 0.2, duration: 0.5 },
            { tag: "long", timeout: 60, duration: 10 },
            { tag: "never hide", timeout: 0, duration: undefined }
        ];
    }

    function test_timeout_is_the_duration_of_a_flash(data) {
        const s = make(data.timeout);
        s.flash({ title: "a", duration: 2 });
        const p = fakeModel.calls[0].props;
        compare(p.duration, data.duration === undefined ? 2 : data.duration);
        verify(p.timeout === undefined);
    }
}
