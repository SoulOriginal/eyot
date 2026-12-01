// SPDX-License-Identifier: GPL-3.0-or-later
//
// The network source as the host loads it (Network.qml over DBusWatch), with a recording
// fake model and a clock the test can move on (tst_network.cpp).

import QtQuick
import "../../qml/sources/network"

QtObject {
    id: harness

    property var calls: []
    property real offset: 0

    readonly property QtObject fakeModel: QtObject {
        property string lastError: ""
        function show(props, caller) {
            harness.calls = harness.calls.concat([{ op: "show", props: props, caller: caller }]);
            return props.id;
        }
        function update(id, props, caller) {
            harness.calls = harness.calls.concat([{ op: "update", id: id, props: props, caller: caller }]);
            return true;
        }
        function end(id, options, caller) {
            harness.calls = harness.calls.concat([{ op: "end", id: id, options: options, caller: caller }]);
            return true;
        }
        function flash(props, caller) {
            harness.calls = harness.calls.concat([{ op: "flash", props: props, caller: caller }]);
            return "eyot.t-1";
        }
        function list(caller) {
            return [];
        }
    }

    readonly property Network source: Network {
        model: harness.fakeModel
        settings: ({ sources: { network: { enabled: true } } })
        clock: () => Date.now() + harness.offset
    }
}
