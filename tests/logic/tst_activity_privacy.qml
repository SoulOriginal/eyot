// SPDX-License-Identifier: GPL-3.0-or-later
//
// Microphone, camera and screen capture classification (qml/sources/activity/privacy.mjs) on
// invented PipeWire graphs.

import QtQuick
import QtTest

import "../../qml/sources/activity/privacy.mjs" as Privacy

TestCase {
    name: "ActivityPrivacy"

    readonly property var mic: ({ id: 51, mediaClass: "Audio/Source", state: "running", nodeName: "alsa_input.analog" })
    readonly property var sink: ({ id: 50, mediaClass: "Audio/Sink", state: "running" })
    readonly property var cam: ({ id: 60, mediaClass: "Video/Source", state: "running", deviceApi: "v4l2" })
    readonly property var cast: ({ id: 70, mediaClass: "Video/Source", state: "running", nodeName: "screencast" })

    function stream(id, cls, extra) {
        return Object.assign({ id: id, mediaClass: cls, state: "running", appName: "Recorder " + id, pid: 4000 + id }, extra || {});
    }
    function link(id, output, input) { return { id: id, output: output, input: input }; }

    function test_microphone_running_only() {
        const rec = stream(80, "Stream/Input/Audio");
        let u = Privacy.classify([mic, rec], [link(1, 51, 80)], {});
        compare(u.microphone, ["Recorder 80"]);
        rec.state = "idle";
        u = Privacy.classify([mic, rec], [link(1, 51, 80)], {});
        compare(u.microphone.length, 0);
    }

    function test_monitor_and_meters_ignored() {
        const fromSink = stream(81, "Stream/Input/Audio");                       // records a sink monitor
        const meter = stream(82, "Stream/Input/Audio", { monitor: true });       // peak meter
        const mixer = stream(83, "Stream/Input/Audio", { appId: "org.PulseAudio.pavucontrol" });
        const shell = stream(84, "Stream/Input/Audio", { binary: "plasmashell" });
        const own = stream(85, "Stream/Input/Audio");
        const u = Privacy.classify([mic, sink, fromSink, meter, mixer, shell, own],
                                   [link(1, 50, 81), link(2, 51, 82), link(3, 51, 83), link(4, 51, 84), link(5, 51, 85)],
                                   { ownPid: 4085 });
        compare(u.microphone.length, 0, JSON.stringify(u));
    }

    function test_camera_and_screen() {
        const call = stream(90, "Stream/Input/Video", { appName: "", portalAppId: "org.example.Call" });
        const share = stream(91, "Stream/Input/Video", { appName: "Browser" });
        const preview = stream(92, "Stream/Input/Video", { binary: "plasmashell" });
        const u = Privacy.classify([cam, cast, call, share, preview],
                                   [link(1, 60, 90), link(2, 70, 91), link(3, 70, 92)], {});
        compare(u.camera, ["org.example.Call"]);
        compare(u.screen, ["Browser"]);
    }

    function test_unknown_nodes_and_names() {
        const u = Privacy.classify([stream(93, "Stream/Input/Audio", { appName: "", binary: "", description: "" })],
                                   [link(1, 999, 93)], {});
        compare(u.microphone.length, 0);
        compare(Privacy.appName({ nodeName: "n" }), "n");
        compare(Privacy.appName({}), "Unknown application");
    }

    function test_plan_and_diff() {
        const usage = { microphone: ["A", "B"], camera: ["B"], screen: [] };
        const p = Privacy.plan(usage);
        compare(p.environment.privacy.microphone, true);
        compare(p.environment.privacy.camera, true);
        compare(p.environment.sharing, false);
        compare(p.shown.capture.title, "Camera and microphone in use");
        compare(p.shown.capture.subtitle, "B, A");
        compare(p.shown.capture.priority, "low");
        compare(p.shown.screen, null);
        let ops = Privacy.diff({ capture: null, screen: null }, p.shown);
        compare(ops.length, 1);
        compare(ops[0].op, "show");
        compare(ops[0].localId, "capture");
        ops = Privacy.diff(p.shown, p.shown);
        compare(ops.length, 0);
        const p2 = Privacy.plan({ microphone: [], camera: [], screen: ["Recorder"] });
        ops = Privacy.diff(p.shown, p2.shown);
        compare(ops.map(o => o.op + ":" + o.localId).join(","), "end:capture,show:screen");
        compare(p2.shown.screen.kind, "recording");
        compare(p2.environment.sharing, true);
    }

    function test_switches() {
        const f = Privacy.filtered({ microphone: ["A"], camera: ["B"], screen: ["C"] }, { camera: false, screen: false });
        compare(f.microphone, ["A"]);
        compare(f.camera.length, 0);
        compare(f.screen.length, 0);
        compare(Privacy.captureActivity(Privacy.filtered({ microphone: ["A", "B", "C", "D", "E"], camera: [], screen: [] }, {})).subtitle,
                "A, B, C +2");
    }

    function test_status_item_fallback() {
        compare(Privacy.parseItem(":1.48/StatusNotifierItem").service, ":1.48");
        compare(Privacy.parseItem("org.kde.StatusNotifierItem-12-3/StatusNotifierItem").path, "/StatusNotifierItem");
        compare(Privacy.parseItem("bad name/x"), null);
        verify(Privacy.isScreencastProgram("xdg-desktop-portal-kde"));
        verify(!Privacy.isScreencastProgram("pamac-tray"));
    }
}
