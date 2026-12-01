// SPDX-License-Identifier: GPL-3.0-or-later
//
// Visual harness: draws the island view with mock presentations (scenarios.mjs) over an
// invented backdrop, without the host, and saves snapshots. Run it in a graphical session:
//
//   QML_XHR_ALLOW_FILE_READ=1 qml tests/visual/harness.qml -- --out DIR
//       [--presets classic,three-part,glass,clean] [--scenarios idle,minimal,...]
//       [--transitions] [--frames N] [--slow F] [--idle-check] [--locale en_GB] [--interactive]
//       [--style off|simple|smooth|expressive] [--panel THICKNESS]
//
// --out          save <preset>-<scenario>.png for every preset and scenario (settled, factor 0)
// --style        animation style of the island (default expressive)
// --panel        draw an invented top panel of that thickness and place the island in it
// --transitions  also save <preset>-<from>-to-<to>-<k>.png frames during each transition,
//                animated at `--slow` times the normal duration (default 4)
// --idle-check   at the end, settle each preset's idle view and count rendered frames, running
//                animations and timers over 3 s (expected: 0 frames, 0 animations, at most the
//                minute clock timer)
// --interactive  stay open: Left/Right change the scenario with animations, P the preset,
//                S toggles slow motion
//
// Colours of "auto" tokens come from the session's kdeglobals, as the host resolves them.
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtCore
import "../../qml/views"
import "../../qml/views/placement.mjs" as Placement
import "scenarios.mjs" as Scenarios

Window {
    id: win

    width: 900
    height: 250
    visible: true
    color: "#0b0c0d"
    title: "Eyot visual harness"

    property int frames: 0
    property var frameTimes: []
    property double frameT0: 0
    onFrameSwapped: {
        frames += 1;
        if (frameTimes.length < 20)
            frameTimes.push(Date.now() - frameT0);
    }

    // ---- arguments -------------------------------------------------------------------------
    readonly property var args: Qt.application.arguments
    function arg(name, fallback) {
        const i = args.indexOf(name);
        return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback;
    }
    function flag(name) {
        return args.indexOf(name) >= 0;
    }
    readonly property string outDir: arg("--out", "")
    readonly property var presetIds: arg("--presets", "classic,three-part,glass,clean").split(",")
    readonly property int panelThickness: Number(arg("--panel", "0"))
    readonly property var placement: panelThickness > 0
        ? Placement.resolve({ mode: "in-top-panel", panelThickness: panelThickness }, null, null) : null
    readonly property var scenarioNames: {
        const s = arg("--scenarios", "");
        return s === "" ? Scenarios.SCENARIOS.map(x => x.name) : s.split(",");
    }
    readonly property real slow: Number(arg("--slow", "4"))
    readonly property int transitionFrames: Number(arg("--frames", "10"))
    readonly property string assets: Qt.resolvedUrl("assets").toString().replace(/^file:\/\//, "")
    // a fixed afternoon time so every snapshot shows the same clock
    readonly property double fixedNow: new Date(2026, 10, 30, 14, 25, 0).getTime()

    // ---- presets and theme -----------------------------------------------------------------
    function readFile(url) {
        const xhr = new XMLHttpRequest();
        xhr.open("GET", url, false);
        xhr.send();
        return xhr.status === 200 || xhr.status === 0 ? xhr.responseText : "";
    }
    function loadPreset(id) {
        const text = readFile(Qt.resolvedUrl("../../presets/" + id + ".json"));
        try {
            return JSON.parse(text);
        } catch (e) {
            console.warn("harness: cannot read preset", id, e);
            return null;
        }
    }
    // kdeglobals colours as "#rrggbb" (the host does this with KConfig)
    function loadTheme() {
        const base = StandardPaths.writableLocation(StandardPaths.GenericConfigLocation);
        const text = readFile(base + "/kdeglobals");
        if (text === "")
            return null;
        const groups = {};
        let group = "";
        for (const raw of text.split("\n")) {
            const line = raw.trim();
            if (line.startsWith("[")) {
                group = line.substring(1, line.length - 1);
                groups[group] = groups[group] || {};
            } else if (group !== "" && line.indexOf("=") > 0) {
                const i = line.indexOf("=");
                groups[group][line.substring(0, i)] = line.substring(i + 1);
            }
        }
        const rgb = v => {
            if (!v)
                return "";
            const p = v.split(",").map(Number);
            if (p.length < 3 || p.some(n => !Number.isFinite(n)))
                return "";
            return "#" + p.slice(0, 3).map(n => (n < 16 ? "0" : "") + n.toString(16)).join("");
        };
        const get = (g, k) => groups[g] ? rgb(groups[g][k]) : "";
        const header = "Colors:Header", window = "Colors:Window";
        const font = groups.General && groups.General.font ? groups.General.font.split(",")[0] : "";
        return {
            background: get(header, "BackgroundNormal") || get(window, "BackgroundNormal"),
            foreground: get(header, "ForegroundNormal") || get(window, "ForegroundNormal"),
            accent: (groups.General && rgb(groups.General.AccentColor)) || get("Colors:Selection", "BackgroundNormal"),
            positive: get(window, "ForegroundPositive"),
            negative: get(window, "ForegroundNegative"),
            warning: get(window, "ForegroundNeutral"),
            fontFamily: font
        };
    }

    property var presets: ({})
    property string presetId: presetIds[0]
    property int scenarioIndex: 0

    // ---- backdrop: an invented wallpaper with soft teal waves ------------------------------
    Item {
        id: shot
        anchors.fill: parent

        Item {
            id: desk
            anchors.fill: parent
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0; color: "#121416" }
                    GradientStop { position: 1; color: "#08090a" }
                }
            }
            Repeater {
                model: [
                    { x: 520, y: -260, w: 520, h: 420, c: "#1d3a35" },
                    { x: 610, y: -190, w: 420, h: 330, c: "#2a524b" },
                    { x: -160, y: 120, w: 420, h: 300, c: "#1a302c" },
                    { x: 330, y: 150, w: 220, h: 160, c: "#3d6f66" }
                ]
                Rectangle {
                    required property var modelData
                    x: modelData.x
                    y: modelData.y
                    width: modelData.w
                    height: modelData.h
                    radius: Math.min(width, height) / 2
                    rotation: -18
                    color: modelData.c
                    border.width: 1
                    border.color: "#6094e2d5"
                }
            }
        }

        // an invented top panel (--panel): launcher and tray dots at the sides, nothing in the middle
        Rectangle {
            visible: win.panelThickness > 0
            width: parent.width
            height: win.panelThickness
            color: "#ee101112"
            Row {
                x: 12
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12
                Repeater {
                    model: 4
                    Rectangle { width: 14; height: 14; radius: 4; color: "#55eff0f1" }
                }
            }
            Row {
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                spacing: 10
                Repeater {
                    model: 6
                    Rectangle { width: 12; height: 12; radius: 6; color: "#55eff0f1" }
                }
            }
        }

        // what KWin's blur behind would show under a blurred preset (preview only)
        Item {
            id: shapeMask
            anchors.fill: parent
            visible: false
            layer.enabled: true
            Repeater {
                model: island.shapeRects
                Rectangle {
                    required property var modelData
                    x: modelData.x
                    y: modelData.y
                    width: modelData.width
                    height: modelData.height
                    radius: modelData.radius
                    color: "white"
                }
            }
        }
        MultiEffect {
            anchors.fill: desk
            source: desk
            visible: island.st.blur.active
            blurEnabled: true
            blur: 1
            blurMax: 48
            saturation: 0.4
            autoPaddingEnabled: false
            maskEnabled: true
            maskSource: shapeMask
        }

        IslandView {
            id: island
            anchors.fill: parent
            preset: win.presets[win.presetId] || null
            theme: win.theme
            blurAvailable: true
            now: win.fixedNow
            localeName: win.arg("--locale", "")
            devicePixelRatio: win.screen ? win.screen.devicePixelRatio : 1
            animationStyle: win.arg("--style", "expressive")
            onUserEvent: event => console.log("event", JSON.stringify(event))
        }

        // centre guide (interactive mode only)
        Rectangle {
            visible: win.flag("--interactive") && win.flag("--guide")
            x: Math.round(parent.width / 2)
            width: 1
            height: parent.height
            color: "#80ff0000"
        }
    }

    property var theme: null

    function scenarioPresentation(name) {
        const s = Scenarios.find(name);
        return s ? s.presentation(fixedNow, assets) : { view: "idle" };
    }
    function show(presetId, name, factor) {
        const s = Scenarios.find(name);
        island.animationFactor = factor;
        win.presetId = presetId;
        const doc = Scenarios.withTokens(presets[presetId], s ? s.tokens : null);
        if (placement && doc && doc.tokens)
            doc.tokens = Placement.fitTokens(doc.tokens, placement);
        island.preset = doc;
        island.presentation = scenarioPresentation(name);
    }

    // ---- jobs --------------------------------------------------------------------------------
    property var jobs: []
    function enqueue(job) {
        jobs.push(job);
    }
    function nextJob() {
        if (jobs.length === 0) {
            if (!flag("--interactive")) {
                console.log("harness: done");
                Qt.quit();
            }
            return;
        }
        const job = jobs.shift();
        job.run();
    }
    Timer {
        id: wait
        property var then: null
        repeat: false
        onTriggered: {
            const f = then;
            then = null;
            if (f)
                f();
        }
    }
    function after(ms, f) {
        wait.interval = ms;
        wait.then = f;
        wait.restart();
    }
    function save(name, done) {
        shot.grabToImage(result => {
            const path = outDir + "/" + name + ".png";
            if (!result.saveToFile(path))
                console.warn("harness: cannot save", path);
            done();
        });
    }

    function snapshotJob(presetId, name) {
        return { run: () => {
            show(presetId, name, 0);
            after(250, () => save(presetId + "-" + name, nextJob));
        } };
    }
    function transitionJob(presetId, from, to) {
        return { run: () => {
            show(presetId, from, 0);
            after(300, () => {
                show(presetId, to, slow);
                let k = 0;
                const step = () => {
                    if (k >= transitionFrames) {
                        after(Math.max(0, 900 * slow - k * 90 * slow / 1.0), nextJob);
                        return;
                    }
                    const name = presetId + "-" + from + "-to-" + to + "-" + (k < 10 ? "0" : "") + k;
                    k += 1;
                    save(name, () => after(Math.round(70 * slow), step));
                };
                after(10, step);
            });
        } };
    }
    function idleCheckJob(presetId) {
        return { run: () => {
            show(presetId, "compact-media", 1);
            after(400, () => {
                show(presetId, "idle", 1);
                island.now = null;      // live clocks: the minute timer is the only one allowed
                after(3000, () => {
                    frames = 0;
                    frameTimes = [];
                    frameT0 = Date.now();
                    after(3000, () => {
                        const running = [];
                        walk(island, running);
                        console.log("IDLE-CHECK preset=" + presetId + " frames=" + frames
                                    + " at=" + JSON.stringify(frameTimes)
                                    + " viewAnimations=" + island.runningAnimations
                                    + " transitioning=" + island.transitioning
                                    + " running=" + JSON.stringify(running));
                        island.now = win.fixedNow;
                        nextJob();
                    });
                });
            });
        } };
    }
    // objects with running === true below `obj` (animations, timers, springs)
    function walk(obj, out) {
        if (!obj)
            return;
        if (obj.running === true)
            out.push(String(obj).replace(/\(0x[0-9a-f]+\)/, "").replace(/_QMLTYPE_\d+/, "")
                     + (typeof obj.interval === "number" ? "[" + obj.interval + "ms]" : ""));
        const kids = obj.data !== undefined ? obj.data : obj.children;
        if (kids) {
            for (let i = 0; i < kids.length; ++i)
                walk(kids[i], out);
        }
    }

    Component.onCompleted: {
        theme = loadTheme();
        const p = {};
        for (const id of ["classic", "three-part", "glass", "clean"])
            p[id] = loadPreset(id);
        presets = p;
        if (outDir !== "") {
            for (const id of presetIds) {
                for (const name of scenarioNames)
                    enqueue(snapshotJob(id, name));
            }
            if (flag("--transitions")) {
                for (const id of presetIds) {
                    for (const t of Scenarios.TRANSITIONS) {
                        if (scenarioNames.indexOf(t[0]) >= 0 && scenarioNames.indexOf(t[1]) >= 0)
                            enqueue(transitionJob(id, t[0], t[1]));
                    }
                }
            }
        }
        if (flag("--idle-check")) {
            for (const id of presetIds)
                enqueue(idleCheckJob(id));
        }
        if (flag("--interactive"))
            show(presetId, scenarioNames[0], 1);
        after(300, nextJob);
    }

    // ---- interactive -------------------------------------------------------------------------
    Item {
        focus: true
        Keys.onPressed: event => {
            const n = win.scenarioNames.length;
            if (event.key === Qt.Key_Right || event.key === Qt.Key_Left) {
                win.scenarioIndex = (win.scenarioIndex + (event.key === Qt.Key_Right ? 1 : n - 1)) % n;
            } else if (event.key === Qt.Key_P) {
                const i = win.presetIds.indexOf(win.presetId);
                win.presetId = win.presetIds[(i + 1) % win.presetIds.length];
            } else if (event.key === Qt.Key_S) {
                island.animationFactor = island.animationFactor === 1 ? win.slow : 1;
            } else {
                return;
            }
            win.show(win.presetId, win.scenarioNames[win.scenarioIndex], island.animationFactor);
            console.log("scenario", win.presetId, win.scenarioNames[win.scenarioIndex]);
        }
    }
}
