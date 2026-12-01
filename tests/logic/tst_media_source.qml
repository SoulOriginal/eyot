// SPDX-License-Identifier: GPL-3.0-or-later
//
// The media source end to end without D-Bus: MediaCore.qml fed by
// a fake MPRIS bus, publishing into the real IslandModel with a fake clock. Covers the activity
// on the island, transport buttons and click zones (action ids), the wheel (player volume and
// the short volume note), the hide-when-paused lease, dismissal, vanished players, the
// position tick only while the card is open and playing, refused and remote art, and when the
// spectrum may run. Invented players and tracks only.

import QtQuick
import QtTest

import "../../qml/core"
import "../../qml/sources/media"
import "../../qml/sources/media/media.mjs" as M
import "../../qml/logic/schema.mjs" as Schema
import "fixtures.mjs" as F

TestCase {
    id: tc
    name: "MediaSource"

    property real fakeNow: F.T0
    readonly property string alpha: "org.mpris.MediaPlayer2.alpha"
    readonly property string beta: "org.mpris.MediaPlayer2.beta"

    // The MPRIS side as MediaCore expects it; records what the source asks for.
    QtObject {
        id: fakeBus
        property var calls: []
        property var answers: ({})          // property → value for readProperty
        property var failNext: null         // error object for the next call
        function record(c) { calls = calls.concat([c]); }
        function call(name, method, args, signature, callback) {
            record({ op: "call", name: name, method: method, args: args, signature: signature });
            const e = failNext;
            failNext = null;
            if (callback)
                callback(e);
        }
        property bool volumeReadOnly: false
        function setVolume(name, volume, callback) {
            record({ op: "volume", name: name, value: volume });
            if (callback)
                callback(volumeReadOnly ? { name: "org.freedesktop.DBus.Error.PropertyReadOnly", message: "read-only" } : null);
        }
        function readProperty(name, property, callback) {
            record({ op: "read", name: name, property: property });
            if (answers[property] !== undefined)
                callback(answers[property]);
        }
        function raise(name) { record({ op: "raise", name: name }); }
        function last(op) {
            for (let i = calls.length - 1; i >= 0; --i)
                if (calls[i].op === op)
                    return calls[i];
            return null;
        }
    }

    QtObject {
        id: fakeArt
        property var requests: []
        function request(url) { requests = requests.concat([url]); }
        function cancel() {}
    }

    Component {
        id: modelComponent
        IslandModel {}
    }

    Component {
        id: coreComponent
        MediaCore {}
    }

    // The source manager's routing of the model's notifications, for one source.
    Component {
        id: routerComponent
        Connections {
            property var core: null
            function onClosed(id, reason, caller) { if (caller === core.caller) core.closed(id, reason); }
            function onActionInvoked(id, actionId, caller) { if (caller === core.caller) core.actionInvoked(id, actionId); }
            function onWheelRequested(id, steps, caller) { if (caller === core.caller) core.wheel(id, steps); }
        }
    }

    function settingsWith(patch) {
        const s = Schema.defaultSettings();
        if (patch)
            patch(s);
        return s;
    }

    property var model: null
    property var core: null

    function init() {
        fakeNow = F.T0;
        fakeBus.calls = [];
        fakeBus.answers = {};
        fakeBus.failNext = null;
        fakeBus.volumeReadOnly = false;
        fakeArt.requests = [];
    }

    function make(settings) {
        const s = settings || settingsWith();
        model = createTemporaryObject(modelComponent, tc, {
            clock: function () { return tc.fakeNow; }, measure: F.measure, settings: s,
            environment: { screenWidth: 1920 }
        });
        core = createTemporaryObject(coreComponent, tc, {
            model: model, settings: s, bus: fakeBus, artCache: fakeArt,
            clock: function () { return tc.fakeNow; }
        });
        createTemporaryObject(routerComponent, tc, { target: model, core: core });
        return core;
    }

    function meta(title, artist, lengthS, extra) {
        return Object.assign({
            "mpris:trackid": "/org/example/track/" + title.replace(/\W/g, ""),
            "xesam:title": title, "xesam:artist": [artist], "mpris:length": lengthS * 1000000
        }, extra || {});
    }

    function addPlayer(name, status, m) {
        core.playerAppeared(name, ":1.7" + name.length);
        core.rootChanged(name, { Identity: "Player " + name.substr(-5), DesktopEntry: "org.example.player", CanRaise: true });
        core.playerChanged(name, {
            PlaybackStatus: status, Metadata: m, Position: 0, Rate: 1, Volume: 0.5,
            CanControl: true, CanPlay: true, CanPause: true, CanGoNext: true, CanGoPrevious: true, CanSeek: true
        }, []);
    }

    // Lets Qt.callLater and the metadata settle timer run.
    function settle() {
        wait(0);
        while (core && core._settleTimer.running)
            wait(20);
        wait(0);
    }

    function activity() {
        const l = model.list("builtin:media");
        return l.length > 0 ? l[0] : null;
    }

    function moveClock(ms) {
        fakeNow += ms;
        model.advance();
        settle();
    }

    function test_playing_player_appears_on_the_island() {
        make();
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        settle();
        const a = activity();
        verify(a !== null);
        compare(a.id, M.ACTIVITY_ID);
        compare(a.kind, "media");
        compare(a.title, "Song");
        compare(a.subtitle, "Band");
        compare(a.icon, "org.example.player");
        compare(a.actions.length, 3);
        compare(model.presentation.view, "compact");
        compare(model.presentation.primary.id, M.ACTIVITY_ID);
        compare(model.presentation.primary.playing, true);
        verify(core.shown);
        verify(core.pillShown);
        // Position was asked for once after the status change; no other reads.
        compare(fakeBus.calls.filter(c => c.op === "read" && c.property === "Position").length, 1);
    }

    function test_events_of_one_turn_are_one_model_call() {
        make();
        compare(model.list("builtin:media").length, 0);
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        core.playerChanged(alpha, { Volume: 0.6 }, []);
        core.playerChanged(alpha, { Volume: 0.7 }, []);
        verify(!core.shown);            // nothing until the event loop turns
        settle();
        verify(core.shown);
        compare(model.list("builtin:media").length, 1);
    }

    function test_transport_buttons() {
        make();
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        settle();
        model.handleUser({ type: "action", id: M.ACTIVITY_ID, actionId: "next" });
        compare(fakeBus.last("call").method, "Next");
        compare(fakeBus.last("call").name, alpha);
        model.handleUser({ type: "action", id: M.ACTIVITY_ID, actionId: "previous" });
        compare(fakeBus.last("call").method, "Previous");
        // Play/Pause updates optimistically, then follows the player.
        model.handleUser({ type: "action", id: M.ACTIVITY_ID, actionId: "playPause" });
        compare(fakeBus.last("call").method, "Pause");
        settle();
        compare(activity().actions[1].label, "Play");
        compare(model.presentation.primary.playing, false);
        core.playerChanged(alpha, { PlaybackStatus: "Paused" }, []);
        settle();
        compare(activity().actions[1].label, "Play");
        model.handleUser({ type: "action", id: M.ACTIVITY_ID, actionId: "playPause" });
        compare(fakeBus.last("call").method, "Play");
        settle();
        compare(model.presentation.primary.playing, true);
    }

    // A refused call: the source asks the player for its real status.
    function test_refused_call_reads_the_status() {
        make();
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        settle();
        fakeBus.answers = { PlaybackStatus: "Playing" };
        fakeBus.failNext = { name: "org.example.Error", message: "no" };
        model.handleUser({ type: "action", id: M.ACTIVITY_ID, actionId: "playPause" });
        compare(fakeBus.last("read").property, "PlaybackStatus");
        settle();
        compare(model.presentation.primary.playing, true);
        compare(activity().actions[1].label, "Pause");
    }

    // An unconfirmed Play/Pause is checked with the player after 2 s.
    function test_unconfirmed_play_pause_is_checked() {
        make();
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        settle();
        model.handleUser({ type: "action", id: M.ACTIVITY_ID, actionId: "playPause" });
        verify(core._pendingTimer.running);
        compare(core._pendingTimer.interval, M.PENDING_MS);
        fakeBus.answers = { PlaybackStatus: "Playing" };
        fakeNow += M.PENDING_MS;
        core._pendingTimer.triggered();
        compare(fakeBus.last("read").property, "PlaybackStatus");
        settle();
        compare(model.presentation.primary.playing, true);
        verify(!core._pendingTimer.running);
    }

    // Click zones and card extras arrive as action ids of the built-in activity.
    function test_raise_and_seek() {
        make();
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        settle();
        core.actionInvoked(M.ACTIVITY_ID, "raise");
        compare(fakeBus.last("raise").name, alpha);
        core.actionInvoked(M.ACTIVITY_ID, "seek:0.25");
        const c = fakeBus.last("call");
        compare(c.method, "SetPosition");
        compare(c.signature, "ox");
        compare(c.args, ["/org/example/track/Song", 50000000]);
        // Other activities' actions are not the source's business.
        const n = fakeBus.calls.length;
        core.actionInvoked("eyot.media.other", "next");
        compare(fakeBus.calls.length, n);
        core.rootChanged(alpha, { CanRaise: false });
        core.actionInvoked(M.ACTIVITY_ID, "raise");
        compare(fakeBus.calls.length, n);
    }

    // The wheel over the pill changes the player's volume by the step and notes it briefly.
    function test_wheel_changes_player_volume() {
        make(settingsWith(s => { s.timeouts.hud = 0.5; }));
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        settle();
        model.handleUser({ type: "wheel", target: "pill", angleDelta: { x: 0, y: 120 }, pixelDelta: { x: 0, y: 0 } });
        const v = fakeBus.last("volume");
        compare(v.name, alpha);
        compare(v.value, 0.55);
        settle();
        compare(activity().subtitle, "Volume 55 %");
        verify(core._noteTimer.running);
        compare(core._noteTimer.interval, 500);
        model.handleUser({ type: "wheel", target: "pill", angleDelta: { x: 0, y: -240 }, pixelDelta: { x: 0, y: 0 } });
        compare(fakeBus.last("volume").value, 0.45);
        tryCompare(core, "volumeNote", "", 2000);
        settle();
        compare(activity().subtitle, "Band");
        // A player without Volume: nothing.
        core.playerChanged(alpha, { Volume: -1 }, []);
        const n = fakeBus.calls.length;
        core.wheel(M.ACTIVITY_ID, 1);
        compare(fakeBus.calls.length, n);
    }

    function test_wheel_step_setting() {
        make(settingsWith(s => { s.sources.media.wheelStep = 10; }));
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        settle();
        core.wheel(M.ACTIVITY_ID, 1);
        compare(fakeBus.last("volume").value, 0.6);
    }

    // A paused player stays for hideWhenPausedAfter (the model's lease), then goes and
    // does not come back by itself; Play brings it back.
    function test_hide_when_paused() {
        make();
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        settle();
        core.playerChanged(alpha, { PlaybackStatus: "Paused" }, []);
        settle();
        verify(activity() !== null);
        compare(model.presentation.primary.playing, false);
        moveClock(119000);
        verify(activity() !== null);
        moveClock(1000);
        compare(activity(), null);
        verify(!core.shown);
        core.playerChanged(alpha, { Volume: 0.3 }, []);
        settle();
        compare(activity(), null);
        core.playerChanged(alpha, { PlaybackStatus: "Playing" }, []);
        settle();
        verify(activity() !== null);
    }

    function test_hide_at_once_when_paused() {
        make(settingsWith(s => { s.sources.media.hideWhenPausedAfter = 0; }));
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        settle();
        verify(activity() !== null);
        core.playerChanged(alpha, { PlaybackStatus: "Paused" }, []);
        settle();
        compare(activity(), null);
    }

    // Dismissed by the user → hidden until the next track or Play.
    function test_dismissed_until_next_track() {
        make();
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        settle();
        model.handleUser({ type: "dismiss", id: M.ACTIVITY_ID });
        settle();
        compare(activity(), null);
        core.seeked(alpha, 30000000);
        core.playerChanged(alpha, { Volume: 0.9 }, []);
        settle();
        compare(activity(), null);
        core.playerChanged(alpha, { Metadata: meta("Next", "Band", 120) }, []);
        settle();
        compare(activity().title, "Next");
    }

    function test_player_switch_and_vanish() {
        make();
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        addPlayer(beta, "Paused", meta("Other", "Duo", 100));
        settle();
        compare(activity().title, "Song");
        core.playerChanged(beta, { PlaybackStatus: "Playing" }, []);
        settle();
        compare(activity().title, "Other");
        core.playerVanished(beta);
        settle();
        compare(activity().title, "Song");
        core.playerVanished(alpha);
        settle();
        compare(activity(), null);
        verify(!core.shown);
    }

    // The position ticks once per displayed second only while the media card is open
    // and the player plays.
    function test_position_tick_only_while_card_open_and_playing() {
        make();
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        core.positionRead(alpha, 10400000);
        settle();
        verify(!core._positionTimer.running);
        model.handleUser({ type: "click", button: "left", target: "pill", id: M.ACTIVITY_ID });
        compare(model.presentation.view, "expanded");
        verify(core.cardOpen);
        verify(core._positionTimer.running);
        compare(core._positionTimer.interval, 600);
        fakeNow += 600;
        core._positionTimer.triggered();
        verify(core._positionTimer.running);
        compare(core._positionTimer.interval, 1000);
        core.playerChanged(alpha, { PlaybackStatus: "Paused" }, []);
        settle();
        verify(!core._positionTimer.running);
        core.playerChanged(alpha, { PlaybackStatus: "Playing" }, []);
        settle();
        verify(core._positionTimer.running);
        model.handleUser({ type: "key", key: "Escape" });
        verify(!core.cardOpen);
        verify(!core._positionTimer.running);
    }

    // Art the island refuses is dropped for that track; the track still shows.
    function test_refused_art_falls_back() {
        make();
        model.pathChecker = (path, kind) => path === "/covers/good.png" ? path : "";
        addPlayer(alpha, "Playing", meta("Song", "Band", 200, { "mpris:artUrl": "file:///covers/bad.webp" }));
        settle();
        verify(activity() !== null);
        compare(activity().image || "", "");
        verify(core.badArt["/covers/bad.webp"]);
        core.playerChanged(alpha, { Metadata: meta("Two", "Band", 200, { "mpris:artUrl": "file:///covers/good.png" }) }, []);
        settle();
        compare(activity().image, "/covers/good.png");
    }

    // Remote art: never fetched unless turned on; then the cached copy is shown when ready.
    function test_remote_art() {
        make();
        addPlayer(alpha, "Playing", meta("Song", "Band", 200, { "mpris:artUrl": "https://img.example.org/a.jpg" }));
        settle();
        compare(fakeArt.requests, []);
        core.settings = settingsWith(s => { s.sources.media.fetchRemoteArt = true; });
        settle();
        compare(fakeArt.requests, ["https://img.example.org/a.jpg"]);
        compare(activity().image || "", "");
        core.artReady("https://img.example.org/a.jpg", "/cache/a.img");
        settle();
        compare(activity().image, "/cache/a.img");
        // A failed URL is not asked for again.
        core.playerChanged(alpha, { Metadata: meta("Two", "Band", 200, { "mpris:artUrl": "https://img.example.org/b.jpg" }) }, []);
        settle();
        core.artFailed("https://img.example.org/b.jpg", "HTTP status 404");
        core.playerChanged(alpha, { Volume: 0.1 }, []);
        settle();
        compare(fakeArt.requests.filter(u => u.indexOf("b.jpg") >= 0).length, 1);
    }

    // The analyser may run only with the switch on, while playing and while the equaliser shows.
    function test_spectrum_wanted() {
        make();
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        settle();
        verify(!core.spectrumWanted);                // off by default
        core.settings = settingsWith(s => { s.sources.media.spectrum = true; });
        settle();
        verify(core.spectrumWanted);
        compare(core.eqBars, model.tokens.media.eqBars);
        core.playerChanged(alpha, { PlaybackStatus: "Paused" }, []);
        settle();
        verify(!core.spectrumWanted);
        core.playerChanged(alpha, { PlaybackStatus: "Playing" }, []);
        settle();
        verify(core.spectrumWanted);
        // Hidden island: no analyser.
        model.setPaused(fakeNow + 3600000);
        verify(!core.spectrumWanted);
    }

    function test_turned_off_source_ends_its_activity() {
        make();
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        settle();
        verify(activity() !== null);
        core.endAll();
        compare(activity(), null);
        verify(!core.shown);
    }

    // A new track's metadata in two bursts: the island changes once, with both parts.
    function test_metadata_bursts_settle() {
        make();
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        settle();
        core.playerChanged(alpha, { Metadata: { "mpris:trackid": "spotify:track:abc", "xesam:title": "New" } }, []);
        wait(0);
        compare(activity().title, "Song");                 // not the half-filled metadata
        verify(core._settleTimer.running);
        core.playerChanged(alpha, { Metadata: meta("New", "Other Band", 180) }, []);
        settle();
        compare(activity().title, "New");
        compare(activity().subtitle, "Other Band");
    }

    // A read-only Volume (or none): the wheel goes to the fallback.
    function test_volume_fallback() {
        make();
        addPlayer(alpha, "Playing", meta("Song", "Band", 200));
        settle();
        const steps = [];
        core.volumeFallback.connect((name, n) => steps.push([name, n]));
        fakeBus.volumeReadOnly = true;
        core.wheel(M.ACTIVITY_ID, 1);
        compare(steps, [[alpha, 1]]);
        compare(core.currentPlayer.volume, -1);
        compare(core.volumeNote, "");
        const n = fakeBus.calls.length;
        core.wheel(M.ACTIVITY_ID, -2);                     // no second Set: straight to the fallback
        compare(fakeBus.calls.length, n);
        compare(steps, [[alpha, 1], [alpha, -2]]);
    }

    // A music service's client: string track ids, https covers on its image CDN (old clients
    // send another host), no usable Position. Covers work without fetchRemoteArt.
    function test_streaming_client() {
        make();
        const spotify = "org.mpris.MediaPlayer2.spotify";
        core.playerAppeared(spotify, ":1.88");
        core.rootChanged(spotify, { Identity: "Spotify", DesktopEntry: "spotify", CanRaise: true });
        core.playerChanged(spotify, {
            PlaybackStatus: "Playing", Position: 0, Rate: 1, Volume: 1, CanControl: true, CanPlay: true,
            CanPause: true, CanGoNext: true, CanGoPrevious: true, CanSeek: true,
            Metadata: { "mpris:trackid": "spotify:track:4uLU6hMCjMI75M1A2tKUQC", "xesam:title": "Track",
                        "xesam:artist": ["Artist"], "mpris:length": 210000000,
                        "mpris:artUrl": "https://open.spotify.com/image/ab67616d0000b273aaaa" }
        }, []);
        settle();
        compare(activity().title, "Track");
        compare(activity().icon, "spotify");
        compare(fakeArt.requests, ["https://i.scdn.co/image/ab67616d0000b273aaaa"]);
        core.artReady("https://i.scdn.co/image/ab67616d0000b273aaaa", "/cache/covers/x.img");
        settle();
        compare(activity().image, "/cache/covers/x.img");
        // Position stays 0 on the bus: extrapolated from the track start.
        fakeNow += 30000;
        compare(Math.round(M.positionMs(core.currentPlayer, fakeNow) / 1000), 30);
        // Seek without an object-path track id: relative Seek.
        core.actionInvoked(M.ACTIVITY_ID, "seek:0.5");
        const c = fakeBus.last("call");
        compare(c.method, "Seek");
        compare(c.signature, "x");
        compare(c.args, [(105000 - 30000) * 1000]);
    }
}
