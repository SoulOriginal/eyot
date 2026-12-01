// SPDX-License-Identifier: GPL-3.0-or-later
//
// Cost of the activity model per API call (IslandModel: engine, presentation, comparison,
// deadline timer), without the view and without D-Bus. Benchmarks of the QML test runner:
//   qmltestrunner -platform offscreen -input tests/perf/bench_model.qml
// Each benchmark prints the time per call. The model measures text with the fonts of the
// default preset, as the host does.

import QtQuick
import QtTest

import "../../qml/core"
import "../../qml/logic/tokens.mjs" as T

TestCase {
    id: tc
    name: "ModelCost"

    property real fakeNow: 1764000000000
    property int counter: 0
    readonly property string caller: ":1.10"

    Component {
        id: modelComponent
        IslandModel {}
    }

    function make() {
        return createTemporaryObject(modelComponent, tc, {
            clock: function () { return tc.fakeNow; },
            tokens: T.defaultTokens("three-part")
        });
    }

    function benchmark_update_progress() {
        const m = make();
        m.show({ id: "bench.progress", title: "Copying files", subtitle: "12 of 40", icon: "edit-copy",
                 kind: "progress", progress: 0 }, caller);
        const n = 200;
        for (let i = 0; i < n; ++i) {
            tc.fakeNow += 33;
            m.update("bench.progress", { progress: (i % 100) / 100 }, caller);
        }
        compare(m.lastError, "");
    }

    function benchmark_update_text() {
        const m = make();
        m.show({ id: "bench.text", title: "Copying files", subtitle: "File 0", icon: "edit-copy",
                 kind: "progress", progress: 0 }, caller);
        const n = 200;
        for (let i = 0; i < n; ++i) {
            tc.fakeNow += 33;
            m.update("bench.text", { subtitle: "File " + i, progress: (i % 100) / 100 }, caller);
        }
        compare(m.lastError, "");
    }

    function benchmark_show_update_end() {
        const m = make();
        const n = 100;
        for (let i = 0; i < n; ++i) {
            tc.fakeNow += 50;
            const id = "bench.cycle." + (i % 8);
            m.show({ id: id, title: "Item " + i, icon: "document-save", kind: "progress", progress: 0.1 }, caller);
            m.update(id, { progress: 0.5, subtitle: "Step " + i }, caller);
            m.end(id, { dismissAfter: 0 }, caller);
        }
        compare(m.lastError, "");
    }

    function benchmark_update_among_eight() {
        // a busier queue: eight activities, updates to one of them
        const m = make();
        for (let k = 0; k < 8; ++k)
            m.show({ id: "bench.q." + k, title: "Task " + k, icon: "run-build", kind: "progress",
                     progress: k / 8 }, caller);
        const n = 200;
        for (let i = 0; i < n; ++i) {
            tc.fakeNow += 33;
            m.update("bench.q.3", { progress: (i % 100) / 100 }, caller);
        }
        compare(m.lastError, "");
    }
}
