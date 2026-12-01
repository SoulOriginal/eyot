// SPDX-License-Identifier: GPL-3.0-or-later
//
// Wires the island together: one model for the whole
// session, one constant-size overlay surface per output that shows the island,
// and in it the view, fed by the model's presentation and the active preset.
// The host (C++) receives the model for the D-Bus API, the model's
// notifications for its targeted signals, and the shapes the view reports for
// the input mask and the blur region of every surface.

pragma ComponentBehavior: Bound

import QtQuick
import QtQml.Models
import Eyot.Host
import "core"
import "sources"
import "views"
import "host/config.mjs" as Config
import "logic/layout.mjs" as Layout
import "logic/schema.mjs" as Schema
import "logic/tokens.mjs" as Tokens
import "views/placement.mjs" as Placement

QtObject {
    id: root

    // ---- configuration -----------------------------------------------------------------
    // Validated settings (schema.mjs; a file that does not validate keeps the last good
    // settings) and the resolved tokens of the active preset ("auto" from Plasma's colour
    // scheme, tokens.mjs). Both are replaced only when they differ.
    property var settings: Schema.defaultSettings()
    property var tokens: Tokens.defaultTokens(Tokens.DEFAULT_PRESET)
    property string presetId: Tokens.DEFAULT_PRESET
    // Width of the screen of the first surface (the model's layout uses it).
    property int screenWidth: 0
    // The surfaces are created only once the settings and the preset are loaded: a view
    // created with the default preset would otherwise morph into the chosen one at every
    // start (a full transition, about 50 frames).
    property bool configured: false

    function reloadSettings() {
        const r = Config.settings(Host.settings, root.settings);
        for (const w of r.warnings)
            Host.report("settings", w);
        if (JSON.stringify(r.value) !== JSON.stringify(root.settings))
            root.settings = r.value;
        root.reloadTokens();
    }

    function reloadTokens() {
        const r = Config.tokens(root.settings, Host.presets, Host.plasmaTheme);
        for (const w of r.warnings)
            Host.report("presets", w);
        root.presetId = r.presetId;
        if (JSON.stringify(r.tokens) !== JSON.stringify(root.tokens))
            root.tokens = r.tokens;
    }

    readonly property Connections hostLink: Connections {
        target: Host

        function onSettingsChanged() {
            root.reloadSettings();
        }
        function onPresetsChanged() {
            root.reloadTokens();
        }
        function onPlasmaThemeChanged() {
            root.reloadTokens();
        }
    }

    // ---- placement -----------------------------------------------
    // The shell's panels are read only while the island should sit in a top panel whose
    // thickness is found automatically; each surface then places itself on its own screen.
    readonly property var placementSettings: Placement.settings(root.settings.placement)
    // what each screen resolved, for the debug snapshot (screen name → placement)
    property var placements: ({})
    readonly property Binding panelProbeLink: Binding {
        target: PanelProbe
        property: "active"
        value: root.placementSettings.mode === "in-top-panel" && root.placementSettings.panelThickness === "auto"
    }

    // ---- the model -----------------------------------------------------------------------
    // The session as the built-in sources see it (dnd, fullscreen, sharing, privacy, status,
    // clock changes, ...) plus the screen width.
    readonly property var environment: Object.assign({}, root.sourceManager.environment,
                                                     { screenWidth: root.screenWidth > 0 ? root.screenWidth : 1920 })

    readonly property IslandModel model: IslandModel {
        settings: root.settings
        tokens: root.tokens
        environment: root.environment
        pathChecker: (path, kind) => Host.checkPath(path, kind)

        // The pause survives a restart.
        onPausedUntilChanged: {
            const saved = Config.plain(Host.savedState) || {};
            if ((Number(saved.pausedUntil) || 0) !== pausedUntil)
                Host.saveState(Object.assign(saved, { pausedUntil: pausedUntil }));
        }
    }

    // Built-in sources (qml/sources, docs/sources.md): they publish through the model as
    // "builtin:<id>" callers and contribute to its environment.
    readonly property SourceManager sourceManager: SourceManager {
        model: root.model
        settings: root.settings
        readText: url => Host.resourceText(url)
    }

    // The model's notifications go to the D-Bus API: closed and actionInvoked
    // arrive once per receiver and are sent to that connection only (built-in
    // sources get theirs from the source manager); stateChanged becomes
    // StateChanged and PropertiesChanged.
    readonly property Connections modelLink: Connections {
        target: root.model

        function onClosed(id: string, reason: string, caller: string) {
            Host.activityClosed(id, reason, caller);
            root.sourceManager.dispatchClosed(id, reason, caller);
        }
        function onActionInvoked(id: string, actionId: string, caller: string) {
            Host.actionInvoked(id, actionId, caller);
            root.sourceManager.dispatchAction(id, actionId, caller);
        }
        function onWheelRequested(id: string, steps: int, caller: string) {
            root.sourceManager.dispatchWheel(id, steps, caller);
        }
        function onStateChanged(state: var) {
            Host.publishState(state);
            PanelAnchors.hidden = state.paused === true;
        }
        function onSettingsRequested() {
            Host.openSettings();
        }
    }

    // ---- the panel widget ---------------------------------------------------
    // Its anchors place the surfaces (above); here: hide/show from its menu and what it reads
    // back (rest size, following). Hidden = the pause without an end (until shown).
    readonly property real hiddenUntil: 8.64e15
    readonly property Connections panelLink: Connections {
        target: PanelAnchors

        function onHideRequested(hidden: bool) {
            root.model.setPaused(hidden ? root.hiddenUntil : 0);
        }
    }

    function updateFollowing() {
        let following = false;
        for (let i = 0; i < surfaces.count; ++i) {
            const s = surfaces.objectAt(i) as IslandSurface;
            if (s && (root.placements[s.screenName] || {}).source === "anchor")
                following = true;
        }
        PanelAnchors.following = following;
    }

    // The island's size at rest, from the anchored surface, else the first one.
    function reportRest() {
        let pick = null;
        for (let i = 0; i < surfaces.count; ++i) {
            const s = surfaces.objectAt(i) as IslandSurface;
            if (!s)
                continue;
            if ((root.placements[s.screenName] || {}).source === "anchor") {
                pick = s;
                break;
            }
            if (!pick)
                pick = s;
        }
        const v = pick && pick.contentItem.children.length > 0 ? pick.contentItem.children[0] as IslandView : null;
        if (!v || v.shownView !== "idle" || v.transitioning)
            return;
        // a capsule off the island's centre needs room on both sides of it
        PanelAnchors.restWidth = Math.round(v.restReach);
        PanelAnchors.restHeight = Math.round(v.mainH);
    }

    // ---- one surface per output ----------------------------------------------------------
    readonly property Instantiator surfaces: Instantiator {
        active: root.configured
        model: Host.screens

        delegate: IslandSurface {
            id: surface

            required property var modelData
            required property int index

            readonly property var presentation: root.model.presentation
            readonly property string view: presentation && presentation.view ? presentation.view : "idle"
            // below the panels, or centred in this screen's top panel with the pill fitted
            // the panel widget's anchor on this screen, if any
            readonly property var anchor: Placement.anchorFor(PanelAnchors.anchors, screenName, screenGeometry)
            readonly property var placement: Placement.resolve(root.settings.placement, PanelProbe.result,
                                                               screenGeometry, anchor)
            // the surface's left margin on an anchor (-1: centred by the compositor)
            readonly property int surfaceLeft: Placement.surfaceLeft(placement.centreX, width, screenGeometry.width)
            // the island at rest is known once an idle view has settled
            readonly property bool restKnown: islandView.shownView === "idle" && !islandView.transitioning
            readonly property var tokens: Placement.fitTokens(root.tokens, placement)
            readonly property bool blurWanted: tokens.blur.enabled === true && blurAvailable
            readonly property var wantedSize: Layout.surfaceSize(tokens, screenGeometry.width)

            // The view reports the input and blur shapes at the start and at the end of a
            // transition; both are applied together once per event-loop pass.
            function applyShapes() {
                setInputShape(islandView.maskRects, islandView.passRects);
                setBlurShape(blurWanted ? islandView.blurRects : []);
            }

            function send(event) {
                root.model.handleUser(Object.assign({ screen: surface.screenName }, event));
            }

            function publishScreenWidth() {
                if (index === 0 && screenGeometry.width > 0)
                    root.screenWidth = screenGeometry.width;
            }

            targetScreen: modelData
            followActiveScreen: Host.followActiveScreen
            surfaceSize: Qt.size(wantedSize.width, wantedSize.height)
            // A new surface size waits until the island is idle or hidden.
            resizeAllowed: (view === "idle" || view === "hidden") && !islandView.transitioning
            // Keyboard focus only while a pinned card or the menu is open.
            keyboardFocus: !!presentation && presentation.keyboard === "onDemand"
            // The view's mask rectangles already carry their one-pixel slack.
            inputSlack: 0

            onActiveChanged: {
                if (!active && keyboardFocus)
                    send({ type: "focusOut" });
            }
            onBlurWantedChanged: applyShapes()
            onRestKnownChanged: root.reportRest()
            onPlacementChanged: {
                root.placements[screenName] = placement;
                root.updateFollowing();
                root.reportRest();
                if (placement.reason !== "")
                    Host.report("placement", screenName + ": " + placement.reason);
            }
            onScreenGeometryChanged: publishScreenWidth()
            Component.onCompleted: {
                publishScreenWidth();
                applyShapes();
                root.placements[screenName] = placement;
                root.updateFollowing();
                if (placement.reason !== "")
                    Host.report("placement", screenName + ": " + placement.reason);
            }

            // exclusive zone -1 over the top panel, 0 below the panels
            PanelOverlap {
                window: surface
                overlap: surface.placement.exclusiveZone < 0
                left: surface.surfaceLeft
            }

            IslandView {
                id: islandView

                anchors.fill: parent
                focus: true
                presentation: surface.presentation
                preset: surface.tokens
                blurAvailable: surface.blurAvailable
                devicePixelRatio: surface.screenScale
                anchorX: surface.placement.centreX >= 0 && surface.surfaceLeft >= 0
                         ? surface.placement.centreX - surface.surfaceLeft : -1
                passThrough: surface.placement.clickThrough === true
                screenWidth: surface.screenGeometry.width > 0 ? surface.screenGeometry.width : width
                animationFactor: Host.animationFactor
                animationsEnabled: Host.animationsEnabled
                overshoot: root.settings.motion.overshoot !== false
                reduceMotion: root.settings.motion.reduce === true
                animationStyle: root.settings.appearance ? String(root.settings.appearance.animationStyle) : "expressive"
                clockEpoch: Number(root.environment.clockEpoch) || 0
                spectrum: root.sourceManager.sources.media ? root.sourceManager.sources.media.spectrum : null
                equaliserTimeout: Math.round((Number(root.settings.sources.media.equaliserTimeout) || 0) * 1000)
                onBattery: root.environment.onBattery === true

                onMaskRectsChanged: Qt.callLater(surface.applyShapes)
                onPassRectsChanged: Qt.callLater(surface.applyShapes)
                onBlurRectsChanged: Qt.callLater(surface.applyShapes)
                onUserEvent: event => surface.send(event)
            }
        }
    }

    // ---- debug interface (EYOT_DEBUG=1) ------------------------------------------
    // What runs in QML, read only when the Debug interface asks: running animations, timers
    // and springs below every surface, whether the model's deadline timer is armed, and which
    // effects exist (layers and shader items: after a transition only static ones may remain).
    function debugSnapshot() {
        const windows = [];
        let animations = 0;
        let running = 0;
        for (let i = 0; i < surfaces.count; ++i) {
            const s = surfaces.objectAt(i) as IslandSurface;
            if (!s)
                continue;
            const list = [];
            root.walkRunning(s.contentItem, list);
            const effects = { layers: [], shaders: [] };
            root.walkEffects(s.contentItem, effects);
            // the view is the only child of the surface's content item
            const v = s.contentItem.children.length > 0 ? s.contentItem.children[0] as IslandView : null;
            animations += v ? v.runningAnimations : 0;
            running += list.length;
            windows.push({
                screen: s.screenName,
                view: v ? v.shownView : "",
                transitioning: v ? v.transitioning : false,
                runningAnimations: v ? v.runningAnimations : 0,
                running: list,
                layers: effects.layers,
                shaders: effects.shaders,
                maskRects: v ? JSON.stringify(v.maskRects) : "",
                passRects: v ? JSON.stringify(v.passRects) : "",
                blurRects: v ? JSON.stringify(v.blurRects) : "",
                placement: JSON.stringify(root.placements[s.screenName] || null),
                anchor: JSON.stringify(Placement.anchorFor(PanelAnchors.anchors, s.screenName, s.screenGeometry) || null)
            });
        }
        return {
            panelAnchors: JSON.stringify(PanelAnchors.anchors),
            runningAnimations: animations,
            runningObjects: running,
            deadlineArmedAt: root.model.armedAt,
            deadlineInMs: root.model.armedAt > 0 ? root.model.armedAt - Date.now() : -1,
            view: root.model.presentation ? root.model.presentation.view : "",
            presetId: root.presetId,
            sources: Object.keys(root.sourceManager.sources).sort(),
            clockEpoch: Number(root.environment.clockEpoch) || 0,
            panelProbe: { active: PanelProbe.active, probes: PanelProbe.probes, result: JSON.stringify(PanelProbe.result) },
            windows: windows
        };
    }

    function debugName(obj: var): string {
        return String(obj).replace(/\(0x[0-9a-f]+\)/, "").replace(/_QMLTYPE_\d+/, "");
    }

    // Items with an enabled layer (an offscreen texture, e.g. the dissolve blur) and visible
    // shader items (the static edge shader, the viscous split while it runs).
    function walkEffects(obj: var, out: var) {
        if (!obj)
            return;
        if (obj.layer !== undefined && obj.layer !== null && obj.layer.enabled === true)
            out.layers.push(root.debugName(obj));
        if (obj.fragmentShader !== undefined && obj.visible === true)
            out.shaders.push(root.debugName(obj));
        const kids = obj.children;
        if (kids) {
            for (let i = 0; i < kids.length; ++i)
                root.walkEffects(kids[i], out);
        }
    }

    function walkRunning(obj: var, out: var) {
        if (!obj)
            return;
        if (obj.running === true)
            out.push(String(obj).replace(/\(0x[0-9a-f]+\)/, "").replace(/_QMLTYPE_\d+/, "")
                     + (typeof obj.interval === "number" ? "[" + obj.interval + "ms]" : ""));
        const kids = obj.data !== undefined ? obj.data : obj.children;
        if (kids) {
            for (let i = 0; i < kids.length; ++i)
                root.walkRunning(kids[i], out);
        }
    }

    Component.onCompleted: {
        root.reloadSettings();
        root.configured = true;
        const saved = Number((Host.savedState || {}).pausedUntil) || 0;
        if (saved > Date.now())
            root.model.setPaused(saved);
        if (Host.debug)
            Host.setDebugProbe(() => root.debugSnapshot());
        if (!Host.attachModel(root.model))
            console.error("eyot: the model does not provide the host contract");
    }
}
