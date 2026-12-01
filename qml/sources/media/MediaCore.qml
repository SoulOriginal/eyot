// SPDX-License-Identifier: GPL-3.0-or-later
//
// Behaviour of the media source (settings sources.media): which MPRIS player is
// current, the activity that shows it, transport buttons, click zones, the wheel (player
// volume), the playback position and the optional real spectrum. The rules live in media.mjs;
// this object keeps the state, reacts to events and talks to the model and to the players.
//
// MediaSource.qml connects it to D-Bus (MprisBus.qml) and to the spectrum and cover-art helpers
// of the host; tests connect it to fakes. Inputs from the bus:
//   playerAppeared(name, owner), playerVanished(name), rootChanged(name, changed),
//   playerChanged(name, changed, invalidated), seeked(name, positionUs)
// Calls into the bus object (`bus`):
//   call(name, method, args, signature, callback(error)), setVolume(name, volume, callback(error)),
//   readProperty(name, property, callback(value)), raise(name)
//
// Nothing runs between events. The only timers: the position tick while the media card is
// open and playing (once per displayed second), a check 2 s after an unconfirmed
// Play/Pause, and the end of the short volume note after a wheel step.

pragma ComponentBehavior: Bound

import QtQuick
import ".."
import "media.mjs" as Media

EyotSource {
    id: core

    sourceId: "media"

    // ---- connections (MediaSource.qml or tests) ------------------------------------------
    property var bus: null
    // {request(url), cancel()}; answers through artReady(url, path) / artFailed(url, reason).
    property var artCache: null
    // function() → Unix ms; null = Date.now(). Tests inject a fake clock.
    property var clock: null

    // ---- state -----------------------------------------------------------------------------
    readonly property var opts: Media.options(core.settings)
    property var mediaState: Media.createState()
    // Desktop ids of the players: the jobs source ignores their LauncherEntry progress.
    environment: ({ mediaApps: Media.mediaApps(core.mediaState) })
    // The activity is on the island (as far as the source knows).
    property bool shown: false
    // Remote art: url → local copy, and URLs that could not be fetched.
    property var remoteArt: ({})
    property var remoteFailed: ({})
    // Art files the island refused; not offered again.
    property var badArt: ({})
    // A short note shown as the subtitle after a wheel step ("Volume 45 %").
    property string volumeNote: ""

    readonly property var currentPlayer: core.mediaState.players[core.mediaState.current] || null
    readonly property bool playing: core.shown && core.currentPlayer !== null
                                    && Media.effectiveStatus(core.currentPlayer) === "Playing"

    // What the island shows of the media activity, from the model's presentation.
    readonly property var presentation: core.model ? core.model.presentation : null
    readonly property bool cardOpen: !!core.presentation && core.presentation.view === "expanded"
                                     && !!core.presentation.card && core.presentation.card.id === Media.ACTIVITY_ID
    readonly property bool pillShown: !!core.presentation
                                      && (core.presentation.view === "compact" || core.presentation.view === "minimal")
                                      && !!core.presentation.primary && core.presentation.primary.id === Media.ACTIVITY_ID
    // The equaliser is on screen and moves: the spectrum analyser may run.
    readonly property bool spectrumWanted: core.opts.spectrum && core.playing && (core.pillShown || core.cardOpen)
    readonly property int eqBars: core.model && core.model.tokens && core.model.tokens.media
                                  ? Number(core.model.tokens.media.eqBars) || 0 : 4
    readonly property bool onBattery: {
        const env = core.model ? core.model.environment : null;
        return !!env && (env.onBattery === true || (!!env.status && env.status.onBattery === true));
    }

    // The wheel asked for a volume change the player cannot make (no Volume, or a read-only one):
    // MediaSource may pass it on to the application's stream or the system volume.
    signal volumeFallback(string playerName, int steps)

    // ---- bus events -----------------------------------------------------------------------
    function playerAppeared(name: string, owner: string) {
        core.mediaState = Media.playerAppeared(core.mediaState, name, owner);
        core.schedule();
    }

    function playerVanished(name: string) {
        core.mediaState = Media.playerVanished(core.mediaState, name);
        core.schedule();
    }

    function rootChanged(name: string, changed: var) {
        core.mediaState = Media.applyRootProperties(core.mediaState, name, changed);
        core.schedule();
    }

    function playerChanged(name: string, changed: var, invalidated: var) {
        const r = Media.applyPlayerProperties(core.mediaState, name, changed, invalidated, core.now());
        core.mediaState = r.state;
        // Some players send a new track's metadata in two bursts (and may invalidate it in
        // between): wait a moment so that the island changes once.
        if ((changed && changed.Metadata !== undefined) || (invalidated && Array.prototype.indexOf.call(invalidated, "Metadata") >= 0))
            core._settleTimer.restart();
        if (r.refetchPosition)
            core.readPosition(name);
        core._armPending();
        core.schedule();
    }

    function seeked(name: string, positionUs: real) {
        core.mediaState = Media.applySeeked(core.mediaState, name, positionUs, core.now());
        core.schedule();
    }

    function positionRead(name: string, positionUs: real) {
        core.mediaState = Media.applyPosition(core.mediaState, name, positionUs, core.now());
        core.schedule();
    }

    // A copy of `map` with key → value, keeping at most `max` entries (the oldest go first).
    function _remember(map: var, key: string, value: var, max: int): var {
        const m = Object.assign({}, map);
        delete m[key];
        const keys = Object.keys(m);
        for (let i = 0; i <= keys.length - max; ++i)
            delete m[keys[i]];
        m[key] = value;
        return m;
    }

    property string _artRequested: ""

    function artReady(url: string, path: string) {
        if (url === core._artRequested)
            core._artRequested = "";
        core.remoteArt = core._remember(core.remoteArt, url, path, 16);
        core.schedule();
    }

    function artFailed(url: string, reason: string) {
        if (url === core._artRequested)
            core._artRequested = "";
        core.remoteFailed = core._remember(core.remoteFailed, url, reason, 64);
    }

    // ---- publishing ------------------------------------------------------------------------
    function now(): real {
        return core.clock ? Number(core.clock()) : Date.now();
    }

    // Coalesces the events of one turn of the event loop into one model call; while new
    // metadata settles, the settle timer publishes instead.
    function schedule() {
        if (!core._settleTimer.running)
            Qt.callLater(core.push);
    }

    function readPosition(name: string) {
        if (!core.bus)
            return;
        core.bus.readProperty(name, "Position", value => {
            if (typeof value === "number")
                core.positionRead(name, value);
        });
    }

    function _art(p: var): string {
        if (!p)
            return "";
        const src = Media.artSource(p.meta.artUrl, core.opts);
        if (src.type === "file")
            return core.badArt[src.path] ? "" : src.path;
        if (src.type === "remote") {
            if (core.remoteArt[src.url])
                return core.remoteArt[src.url];
            if (core.artCache && core.remoteFailed[src.url] === undefined && core._artRequested !== src.url) {
                core._artRequested = src.url;
                core.artCache.request(src.url);
            }
        }
        return "";
    }

    // Everything that decides whether the island must be told: the visible content and the base
    // of the position extrapolation, not the time that passed.
    function _key(props: var, p: var): string {
        const k = Object.assign({}, props);
        delete k.position;
        delete k.progress;
        delete k.timeout;
        k._base = [p.positionMs, p.positionAt, p.rate, p.pausedAt];
        return JSON.stringify(k);
    }

    property string _lastKey: ""
    property string _lastTrack: ""

    function push() {
        if (!core.model)
            return;
        const t = core.now();
        core.mediaState = Media.select(core.mediaState, core.opts, t);
        const p = core.currentPlayer;
        // Refused art is tried again with the next track (a player may write the file late).
        const track = p ? p.name + "\u0002" + Media.trackKey(p.meta) : "";
        if (track !== core._lastTrack) {
            core._lastTrack = track;
            core.badArt = ({});
        }
        const props = Media.activityFor(core.mediaState, core.opts, core._art(p), t);
        if (!props) {
            if (core.shown) {
                core.shown = false;
                core._lastKey = "";
                core.end("", { dismissAfter: 0 });
            }
            core._armPositionTick();
            return;
        }
        delete props.id;
        if (core.volumeNote !== "")
            props.subtitle = core.volumeNote;
        const key = core._key(props, p);
        if (!core.shown || key !== core._lastKey) {
            let ok = core.show("", props) !== "";
            if (!ok && props.image !== undefined) {
                // Art the island cannot use (missing, not PNG/JPEG/SVG, too large): show the
                // track without it and do not offer that file again.
                core.badArt = core._remember(core.badArt, props.image, true, 64);
                delete props.image;
                ok = core.show("", props) !== "";
            }
            if (ok) {
                core.shown = true;
                core._lastKey = key;
            } else {
                console.warn("eyot: media: the island refused the activity: " + core.lastError);
            }
        }
        core._armPositionTick();
    }

    // ---- the island's notifications ---------------------------------------------------------
    onActionInvoked: (id, actionId) => {
        if (id !== Media.ACTIVITY_ID || !core.bus)
            return;
        const p = core.currentPlayer;
        if (!p)
            return;
        const t = core.now();
        if (actionId === "raise") {
            if (p.canRaise)
                core.bus.raise(p.name);
            return;
        }
        const cmd = actionId.indexOf("seek:") === 0
            ? Media.seekCommand(core.mediaState, Number(actionId.substring(5)), t)
            : Media.command(core.mediaState, actionId, t);
        if (!cmd)
            return;
        core.mediaState = cmd.state;
        const name = p.name;
        core.bus.call(name, cmd.method, cmd.args, cmd.signature, error => {
            // A refused call: ask the player what it is doing now.
            if (error)
                core._refreshStatus(name);
        });
        core._armPending();
        core.schedule();
    }

    onClosed: (id, reason) => {
        if (id !== Media.ACTIVITY_ID)
            return;
        core.shown = false;
        core._lastKey = "";
        // Gone without the source ending it (dismissed, expired while paused, evicted): it comes
        // back with the next new event of the player.
        if (reason !== "ended")
            core.mediaState = Media.dismiss(core.mediaState);
        core._armPositionTick();
    }

    onWheel: (id, steps) => {
        const p = core.currentPlayer;
        if (id !== Media.ACTIVITY_ID || !p || !core.bus || !p.canControl)
            return;
        const v = Media.volumeAfter(p.volume, steps, core.opts.wheelStep);
        if (v < 0) {
            core.volumeFallback(p.name, steps);     // no Volume: the application's or the system's
            return;
        }
        core.mediaState = Media.setVolume(core.mediaState, p.name, v);
        core.volumeNote = qsTr("Volume %1 %").arg(Math.round(v * 100));
        const hud = core.settings && core.settings.timeouts ? Number(core.settings.timeouts.hud) : 1.5;
        core._noteTimer.interval = Math.round((hud > 0 ? hud : 1.5) * 1000);
        core._noteTimer.restart();
        const name = p.name;
        core.bus.setVolume(name, v, error => {
            if (!error)
                return;
            core.mediaState = Media.volumeReadOnly(core.mediaState, name);
            core.volumeNote = "";
            core.volumeFallback(name, steps);
            core.schedule();
        });
        core.schedule();
    }

    onCardOpenChanged: {
        // The card shows the position: bring it up to date when it opens.
        if (core.cardOpen && core.shown)
            core._tickPosition();
        core._armPositionTick();
    }
    onOptsChanged: {
        core.remoteFailed = ({});
        core.badArt = ({});
        core.schedule();
    }
    Component.onCompleted: core.schedule()

    function _refreshStatus(name: string) {
        if (!core.bus)
            return;
        core.bus.readProperty(name, "PlaybackStatus", value => {
            core.playerChanged(name, { PlaybackStatus: value }, []);
        });
    }

    // ---- timers -----------------------------------------------------------------------------
    // Media position tick: only while the media card is open and the player plays, once
    // per displayed second; an update with the new position and progress, nothing else.
    function _tickPosition() {
        const p = core.currentPlayer;
        if (!p || !core.shown)
            return;
        const pos = Media.positionMs(p, core.now());
        core.update("", {
            position: pos,
            progress: p.meta.lengthMs > 0 ? Math.min(1, pos / p.meta.lengthMs) : -1
        });
    }

    function _armPositionTick() {
        const p = core.currentPlayer;
        const t = core.now();
        const at = core.cardOpen && core.shown && p ? Media.nextPositionTick(p, t) : 0;
        if (at <= 0) {
            core._positionTimer.stop();
            return;
        }
        core._positionTimer.interval = Math.max(1, Math.min(at - t, 2147483647));
        core._positionTimer.restart();
    }

    property Timer _positionTimer: Timer {
        repeat: false
        onTriggered: {
            core._tickPosition();
            core._armPositionTick();
        }
    }

    // An optimistic Play/Pause that the player has not confirmed in time: ask it.
    function _armPending() {
        const at = Media.pendingDeadline(core.mediaState);
        if (at <= 0) {
            core._pendingTimer.stop();
            return;
        }
        core._pendingTimer.interval = Math.max(1, at - core.now());
        core._pendingTimer.restart();
    }

    property Timer _pendingTimer: Timer {
        repeat: false
        onTriggered: {
            const r = Media.expirePending(core.mediaState, core.now());
            core.mediaState = r.state;
            for (const name of r.names)
                core._refreshStatus(name);
            core._armPending();
            core.schedule();
        }
    }

    // A new track's metadata settles for 150 ms before the island shows it.
    property Timer _settleTimer: Timer {
        interval: 150
        repeat: false
        onTriggered: core.push()
    }

    property Timer _noteTimer: Timer {
        repeat: false
        onTriggered: {
            core.volumeNote = "";
            core.schedule();
        }
    }
}
