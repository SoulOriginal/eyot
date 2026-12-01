// SPDX-License-Identifier: GPL-3.0-or-later
//
// Media source rules: options, players and the current player,
// duplicates, position extrapolation, cover-art URLs, the activity, volume steps, transport
// commands with optimistic state, seeking. Pure functions of qml/sources/media/media.mjs with
// an injected clock; invented players and tracks only.

import QtQuick
import QtTest

import "../../qml/sources/media/media.mjs" as M
import "../../qml/logic/schema.mjs" as Schema

TestCase {
    name: "MediaLogic"

    readonly property real t0: 1764000000000
    readonly property string alpha: "org.mpris.MediaPlayer2.alpha"
    readonly property string beta: "org.mpris.MediaPlayer2.beta"

    function at(dt) {
        return t0 + (dt || 0);
    }

    function meta(title, artist, lengthS, extra) {
        return Object.assign({
            "mpris:trackid": "/org/example/track/" + title.replace(/\W/g, ""),
            "xesam:title": title,
            "xesam:artist": [artist],
            "mpris:length": lengthS * 1000000
        }, extra || {});
    }

    function caps() {
        return { CanControl: true, CanPlay: true, CanPause: true, CanGoNext: true, CanGoPrevious: true,
                 CanSeek: true, Rate: 1, Volume: 0.5 };
    }

    // A player that appeared and reported its properties.
    function withPlayer(s, name, status, m, now) {
        s = M.playerAppeared(s, name, ":1." + name.length);
        const props = Object.assign(caps(), { PlaybackStatus: status, Metadata: m, Position: 0 });
        return M.applyPlayerProperties(s, name, props, [], now).state;
    }

    function opts(patch) {
        const s = Schema.defaultSettings();
        Object.assign(s.sources.media, patch || {});
        return M.options(s);
    }

    function test_options_defaults_and_clamps() {
        const o = M.options(Schema.defaultSettings());
        compare(o.enabled, true);
        compare(o.hideWhenPausedAfter, 120000);
        compare(o.wheelStep, 5);
        compare(o.fetchRemoteArt, false);
        compare(o.equaliserTimeout, 30000);
        compare(o.spectrum, false);
        const c = M.options({ sources: { media: { hideWhenPausedAfter: -4, wheelStep: 99, equaliserTimeout: "x" } } });
        compare(c.hideWhenPausedAfter, 0);
        compare(c.wheelStep, 25);
        compare(c.equaliserTimeout, 30000);
        compare(M.options(null).wheelStep, 5);
    }

    function test_player_names() {
        verify(M.isPlayerName("org.mpris.MediaPlayer2.elisa"));
        verify(M.isPlayerName("org.mpris.MediaPlayer2.firefox.instance_1_42"));
        verify(!M.isPlayerName("org.mpris.MediaPlayer2"));
        verify(!M.isPlayerName("org.mpris.MediaPlayer2."));
        verify(!M.isPlayerName("org.example.Other"));
        let s = M.playerAppeared(M.createState(), "org.example.Other", ":1.5");
        compare(Object.keys(s.players).length, 0);
    }

    function test_metadata_normalised() {
        const m = M.normalizeMetadata({
            "mpris:trackid": "/t/1", "xesam:title": "  Song  ", "xesam:artist": ["A", " ", "B "],
            "xesam:album": "Album", "mpris:length": 215500000, "mpris:artUrl": "file:///tmp/a.png",
            "xesam:url": "file:///music/a.flac"
        });
        compare(m.title, "Song");
        compare(m.artist, "A, B");
        compare(m.lengthMs, 215500);
        compare(m.album, "Album");
        compare(M.normalizeMetadata({ "xesam:artist": "Solo" }).artist, "Solo");
        compare(M.normalizeMetadata(null).title, "");
        compare(M.normalizeMetadata({ "mpris:length": -5 }).lengthMs, 0);
    }

    // The player that most recently entered Playing is current.
    function test_most_recently_playing_wins() {
        let s = withPlayer(M.createState(), alpha, "Playing", meta("One", "A", 200), at(0));
        s = withPlayer(s, beta, "Paused", meta("Two", "B", 100), at(10));
        compare(M.choose(s, opts(), at(20)), alpha);
        s = M.applyPlayerProperties(s, beta, { PlaybackStatus: "Playing" }, [], at(30)).state;
        compare(M.choose(s, opts(), at(40)), beta);
        // alpha pauses and plays again: it entered Playing last
        s = M.applyPlayerProperties(s, alpha, { PlaybackStatus: "Paused" }, [], at(50)).state;
        compare(M.choose(s, opts(), at(60)), beta);
        s = M.applyPlayerProperties(s, alpha, { PlaybackStatus: "Playing" }, [], at(70)).state;
        compare(M.choose(s, opts(), at(80)), alpha);
    }

    // With none playing, the most recently paused one, within hideWhenPausedAfter.
    function test_paused_fallback_and_window() {
        let s = withPlayer(M.createState(), alpha, "Playing", meta("One", "A", 200), at(0));
        s = withPlayer(s, beta, "Playing", meta("Two", "B", 200), at(0));
        s = M.applyPlayerProperties(s, beta, { PlaybackStatus: "Paused" }, [], at(1000)).state;
        s = M.applyPlayerProperties(s, alpha, { PlaybackStatus: "Paused" }, [], at(2000)).state;
        compare(M.choose(s, opts(), at(3000)), alpha);
        compare(M.choose(s, opts(), at(1000 + 120000 - 1)), alpha);
        compare(M.choose(s, opts(), at(2000 + 120000)), "");             // both windows over
        compare(M.choose(s, opts({ hideWhenPausedAfter: 0 }), at(3000)), "");  // 0 = hide at once
        // Stopped players are never shown.
        s = M.applyPlayerProperties(s, alpha, { PlaybackStatus: "Stopped" }, [], at(4000)).state;
        compare(M.choose(s, opts(), at(5000)), beta);
    }

    // The same track under two bus names is shown once — the current one stays.
    function test_duplicates_do_not_take_over() {
        let s = withPlayer(M.createState(), alpha, "Playing", meta("Song", "Band", 180), at(0));
        s = M.select(s, opts(), at(1));
        compare(s.current, alpha);
        s = withPlayer(s, beta, "Playing", meta("Song", "Band", 180.5), at(2));   // the bridge
        compare(M.choose(s, opts(), at(3)), alpha);
        verify(M.isDuplicate(s.players[alpha], s.players[beta]));
        // A different track on beta does take over.
        s = M.applyPlayerProperties(s, beta, { Metadata: meta("Other", "Band", 99) }, [], at(4)).state;
        s = M.applyPlayerProperties(s, beta, { PlaybackStatus: "Paused" }, [], at(5)).state;
        s = M.applyPlayerProperties(s, beta, { PlaybackStatus: "Playing" }, [], at(6)).state;
        compare(M.choose(s, opts(), at(7)), beta);
        verify(!M.isDuplicate(s.players[alpha], s.players[alpha]));
    }

    function test_vanished_player() {
        let s = withPlayer(M.createState(), alpha, "Playing", meta("One", "A", 200), at(0));
        s = M.select(s, opts(), at(0));
        s = M.playerVanished(s, alpha);
        compare(s.current, "");
        compare(M.playerVanished(s, alpha), s);
        // A new owner of the same name starts from scratch.
        s = withPlayer(s, beta, "Playing", meta("Two", "B", 200), at(0));
        const again = M.playerAppeared(s, beta, ":1.99");
        compare(again.players[beta].status, "Stopped");
        compare(M.playerAppeared(again, beta, ":1.99"), again);
    }

    // Position: extrapolated locally from Position, Rate and the time since (no polling).
    function test_position_extrapolation() {
        let s = withPlayer(M.createState(), alpha, "Playing", meta("One", "A", 200), at(0));
        let r = M.applyPlayerProperties(s, alpha, { Position: 10000000 }, [], at(0));
        s = r.state;
        compare(M.positionMs(s.players[alpha], at(2500)), 12500);
        s = M.applyPlayerProperties(s, alpha, { Rate: 2 }, [], at(4000)).state;      // settles at 14 s
        compare(M.positionMs(s.players[alpha], at(5000)), 16000);
        r = M.applyPlayerProperties(s, alpha, { PlaybackStatus: "Paused" }, [], at(6000));
        verify(r.refetchPosition);
        s = r.state;
        compare(M.positionMs(s.players[alpha], at(60000)), 18000);                   // frozen
        // Seeked moves it and counts as a media event.
        const ev = s.players[alpha].event;
        s = M.applySeeked(s, alpha, 100000000, at(61000));
        compare(M.positionMs(s.players[alpha], at(70000)), 100000);
        compare(s.players[alpha].event, ev + 1);
        // Clamped to the length.
        s = M.applyPosition(s, alpha, 500000000, at(71000));
        compare(M.positionMs(s.players[alpha], at(71000)), 200000);
        // A new track starts at 0 and asks for the position.
        s = M.applyPlayerProperties(s, alpha, { PlaybackStatus: "Playing" }, [], at(72000)).state;
        r = M.applyPlayerProperties(s, alpha, { Metadata: meta("Two", "A", 100) }, [], at(73000));
        verify(r.refetchPosition);
        compare(M.positionMs(r.state.players[alpha], at(74000)), 2000);         // at rate 2
        // The same metadata again is no track change.
        r = M.applyPlayerProperties(r.state, alpha, { Metadata: meta("Two", "A", 100) }, [], at(75000));
        verify(!r.refetchPosition);
    }

    function test_next_position_tick() {
        let s = withPlayer(M.createState(), alpha, "Playing", meta("One", "A", 200), at(0));
        s = M.applyPosition(s, alpha, 10250000, at(0));
        compare(M.nextPositionTick(s.players[alpha], at(0)), at(750));
        s = M.applyPlayerProperties(s, alpha, { Rate: 2 }, [], at(0)).state;
        compare(M.nextPositionTick(s.players[alpha], at(0)), at(375));
        s = M.applyPlayerProperties(s, alpha, { PlaybackStatus: "Paused" }, [], at(0)).state;
        compare(M.nextPositionTick(s.players[alpha], at(0)), 0);
        compare(M.nextPositionTick(null, at(0)), 0);
    }

    function test_art_sources() {
        const off = opts();
        const on = opts({ fetchRemoteArt: true });
        compare(M.artSource("file:///tmp/cover%20art.png", off), { type: "file", path: "/tmp/cover art.png" });
        compare(M.artSource("file://localhost/srv/a.jpg", off), { type: "file", path: "/srv/a.jpg" });
        compare(M.artSource("file://otherhost/a.jpg", off).type, "none");
        compare(M.artSource("file:///a%00b.png", off).type, "none");
        compare(M.artSource("file:///bad%zzname.png", off).type, "none");
        compare(M.artSource("file:///music/a.png?x=1#y", off).path, "/music/a.png");
        // Remote art only when the user turned it on (default off).
        compare(M.artSource("https://img.example.org/c.jpg", off).type, "none");
        compare(M.artSource("https://img.example.org/c.jpg", on), { type: "remote", url: "https://img.example.org/c.jpg" });
        compare(M.artSource("http://img.example.org/c.jpg", on).type, "remote");
        compare(M.artSource("data:image/png;base64,AAAA", on).type, "none");
        compare(M.artSource("image://cover/1", on).type, "none");
        compare(M.artSource("", on).type, "none");
        compare(M.artSource(42, on).type, "none");
    }

    function test_activity() {
        let s = withPlayer(M.createState(), alpha, "Playing", meta("Song", "Band", 200), at(0));
        s = M.applyRootProperties(s, alpha, { Identity: "Alpha Player", DesktopEntry: "org.example.alpha", CanRaise: true });
        s = M.applyPosition(s, alpha, 50000000, at(0));
        s = M.select(s, opts(), at(0));
        const a = M.activityFor(s, opts(), "/tmp/art.png", at(0));
        compare(a.id, M.ACTIVITY_ID);
        compare(a.kind, "media");
        compare(a.priority, "normal");
        compare(a.mergeKey, "media");
        compare(a.title, "Song");
        compare(a.subtitle, "Band");
        compare(a.image, "/tmp/art.png");
        compare(a.icon, "org.example.alpha");
        compare(a.playing, true);
        compare(a.position, 50000);
        compare(a.length, 200000);
        compare(a.progress, 0.25);
        compare(a.timeout, 0);
        compare(a.expanded.layout, "media");
        compare(a.actions.map(x => x.id), ["previous", "playPause", "next"]);
        compare(a.actions[1].icon, "media-playback-pause");
        // Paused: Play button and a lease for the rest of the hide-when-paused window.
        s = M.applyPlayerProperties(s, alpha, { PlaybackStatus: "Paused" }, [], at(1000)).state;
        const b = M.activityFor(s, opts(), "", at(31000));
        compare(b.playing, false);
        compare(b.actions[1].label, "Play");
        compare(b.timeout, 90);
        verify(b.image === undefined);
        // Stopped: nothing.
        s = M.applyPlayerProperties(s, alpha, { PlaybackStatus: "Stopped" }, [], at(2000)).state;
        compare(M.activityFor(s, opts(), "", at(2000)), null);
    }

    function test_activity_fallback_texts() {
        let s = withPlayer(M.createState(), alpha, "Playing",
                           { "xesam:url": "file:///music/My%20Track.ogg", "mpris:length": 0 }, at(0));
        s = M.applyRootProperties(s, alpha, { Identity: "Alpha", DesktopEntry: "bad name!" });
        s = M.select(s, opts(), at(0));
        const a = M.activityFor(s, opts(), "", at(0));
        compare(a.title, "My Track");
        compare(a.subtitle, "Alpha");
        compare(a.progress, -1);
        verify(a.icon === undefined);
        s = M.applyPlayerProperties(s, alpha, { Metadata: { "xesam:title": "T", "xesam:album": "Alb" } }, [], at(1)).state;
        compare(M.activityFor(s, opts(), "", at(1)).subtitle, "Alb");
    }

    // Capabilities decide the buttons; CanControl false = no buttons, no commands.
    function test_actions_follow_capabilities() {
        let s = withPlayer(M.createState(), alpha, "Playing", meta("Song", "Band", 200), at(0));
        s = M.applyPlayerProperties(s, alpha, { CanGoPrevious: false, CanPause: false }, [], at(0)).state;
        s = M.select(s, opts(), at(0));
        compare(M.actionsFor(s.players[alpha]).map(x => x.id), ["next"]);
        compare(M.command(s, "playPause", at(0)), null);
        s = M.applyPlayerProperties(s, alpha, { CanControl: false }, [], at(0)).state;
        compare(M.actionsFor(s.players[alpha]), []);
        compare(M.command(s, "next", at(0)), null);
    }

    // Buttons update optimistically and follow the player's confirmation.
    function test_optimistic_play_pause() {
        let s = withPlayer(M.createState(), alpha, "Playing", meta("Song", "Band", 200), at(0));
        s = M.select(s, opts(), at(0));
        const c = M.command(s, "playPause", at(1000));
        compare(c.method, "Pause");
        s = c.state;
        compare(M.effectiveStatus(s.players[alpha]), "Paused");
        compare(M.positionMs(s.players[alpha], at(5000)), 1000);                 // frozen
        compare(M.pendingDeadline(s), at(1000 + M.PENDING_MS));
        compare(M.activityFor(s, opts(), "", at(1100)).playing, false);
        // The player confirms: the pending state goes.
        s = M.applyPlayerProperties(s, alpha, { PlaybackStatus: "Paused" }, [], at(1200)).state;
        compare(s.players[alpha].pending, null);
        compare(M.pendingDeadline(s), 0);
        // Play, never confirmed: expires and the wrapper asks the player.
        const p = M.command(s, "playPause", at(2000));
        compare(p.method, "Play");
        s = p.state;
        compare(M.expirePending(s, at(2000 + M.PENDING_MS - 1)).names, []);
        const r = M.expirePending(s, at(2000 + M.PENDING_MS));
        compare(r.names, [alpha]);
        compare(M.effectiveStatus(r.state.players[alpha]), "Paused");
        compare(M.command(s, "next", at(3000)).method, "Next");
        compare(M.command(s, "previous", at(3000)).method, "Previous");
        compare(M.command(s, "bogus", at(3000)), null);
    }

    function test_seek_command() {
        let s = withPlayer(M.createState(), alpha, "Playing", meta("Song", "Band", 200), at(0));
        s = M.select(s, opts(), at(0));
        const c = M.seekCommand(s, 0.5, at(10));
        compare(c.method, "SetPosition");
        compare(c.signature, "ox");
        compare(c.args, ["/org/example/track/Song", 100000000]);
        compare(M.positionMs(c.state.players[alpha], at(10)), 100000);
        compare(M.seekCommand(s, 7, at(10)).args[1], 200000000);
        s = M.applyPlayerProperties(s, alpha, { CanSeek: false }, [], at(0)).state;
        compare(M.seekCommand(s, 0.5, at(10)), null);
        s = M.applyPlayerProperties(s, alpha, { CanSeek: true, Metadata: meta("X", "Y", 0) }, [], at(0)).state;
        compare(M.seekCommand(s, 0.5, at(10)), null);                           // no length
        s = M.applyPlayerProperties(s, alpha, { Metadata: { "xesam:title": "Z", "mpris:length": 9000000,
                                                             "mpris:trackid": M.NO_TRACK } }, [], at(0)).state;
        compare(M.seekCommand(s, 0.5, at(10)).method, "Seek");                 // no track id: relative
    }

    // The wheel changes the player's Volume by the step; no Volume → nothing.
    function test_volume_steps() {
        compare(M.volumeAfter(0.5, 1, 5), 0.55);
        compare(M.volumeAfter(0.5, -2, 5), 0.4);
        compare(M.volumeAfter(0.98, 1, 5), 1);
        compare(M.volumeAfter(0.02, -1, 5), 0);
        compare(M.volumeAfter(1.4, 1, 5), 1.4);            // above 100 %: only down
        compare(M.volumeAfter(1.4, -1, 5), 1.35);
        compare(M.volumeAfter(-1, 1, 5), -1);
        compare(M.volumeAfter(0.5, 1, 99), 0.75);           // step clamped to 25 %
        let s = withPlayer(M.createState(), alpha, "Playing", meta("Song", "Band", 200), at(0));
        s = M.setVolume(s, alpha, 0.8);
        compare(s.players[alpha].volume, 0.8);
        compare(M.setVolume(s, beta, 0.8), s);
    }

    // A dismissed activity stays away until something new happens to the player.
    function test_dismiss_until_next_event() {
        let s = withPlayer(M.createState(), alpha, "Playing", meta("Song", "Band", 200), at(0));
        s = M.select(s, opts(), at(0));
        s = M.dismiss(s);
        verify(M.isDismissed(s));
        compare(M.activityFor(s, opts(), "", at(1)), null);
        // Volume or position changes do not bring it back.
        s = M.applyPlayerProperties(s, alpha, { Volume: 0.2 }, [], at(2)).state;
        verify(M.isDismissed(s));
        // A new track does.
        s = M.applyPlayerProperties(s, alpha, { Metadata: meta("Next", "Band", 100) }, [], at(3)).state;
        verify(!M.isDismissed(s));
        // So does a new Play.
        s = M.dismiss(s);
        s = M.applyPlayerProperties(s, alpha, { PlaybackStatus: "Paused" }, [], at(4)).state;
        verify(M.isDismissed(s));
        s = M.applyPlayerProperties(s, alpha, { PlaybackStatus: "Playing" }, [], at(5)).state;
        verify(!M.isDismissed(s));
    }

    // Reducers never mutate their input.
    function test_state_is_immutable() {
        const s0 = withPlayer(M.createState(), alpha, "Playing", meta("Song", "Band", 200), at(0));
        const snapshot = JSON.stringify(s0);
        M.applyPlayerProperties(s0, alpha, { PlaybackStatus: "Paused", Volume: 0.1, Rate: 3 }, [], at(5));
        M.applySeeked(s0, alpha, 5, at(6));
        M.command(M.select(s0, opts(), at(0)), "playPause", at(7));
        M.applyRootProperties(s0, alpha, { Identity: "X" });
        M.playerVanished(s0, alpha);
        compare(JSON.stringify(s0), snapshot);
    }

    function test_unknown_player_events_are_ignored() {
        const s = M.createState();
        compare(M.applyPlayerProperties(s, alpha, { PlaybackStatus: "Playing" }, [], at(0)).state, s);
        compare(M.applyRootProperties(s, alpha, { Identity: "X" }), s);
        compare(M.applyPosition(s, alpha, 5, at(0)), s);
        compare(M.applySeeked(s, alpha, 5, at(0)), s);
        compare(M.command(s, "next", at(0)), null);
        compare(M.seekCommand(s, 0.5, at(0)), null);
        compare(M.activityFor(s, opts(), "", at(0)), null);
    }

    // Covers of a music service: its CDN is trusted for https by default.
    function test_trusted_art_hosts() {
        const o = opts();
        compare(o.trustedArtHosts, ["i.scdn.co"]);
        compare(M.artSource("https://i.scdn.co/image/ab67", o), { type: "remote", url: "https://i.scdn.co/image/ab67" });
        compare(M.artSource("https://open.spotify.com/image/ab67", o).url, "https://i.scdn.co/image/ab67");
        compare(M.canonicalArtUrl("https://open.spotify.com/image/../x"), "https://open.spotify.com/image/../x");
        compare(M.artSource("http://i.scdn.co/image/ab67", o).type, "none");          // https only
        compare(M.artSource("https://i.scdn.co.evil.example/image/ab67", o).type, "none");
        compare(M.artSource("https://i.scdn.co/image/ab67", opts({ trustedArtHosts: [] })).type, "none");
        compare(opts({ trustedArtHosts: ["Bad Host", "img.example.org", 3] }).trustedArtHosts, ["img.example.org"]);
    }

    function test_seek_with_string_track_id() {
        let s = withPlayer(M.createState(), alpha, "Playing",
                           meta("Song", "Band", 200, { "mpris:trackid": "spotify:track:abc" }), at(0));
        s = M.select(s, opts(), at(0));
        s = M.applyPosition(s, alpha, 20000000, at(0));
        const c = M.seekCommand(s, 0.25, at(10000));
        compare(c.method, "Seek");
        compare(c.args, [(50000 - 30000) * 1000]);
        compare(M.positionMs(c.state.players[alpha], at(10000)), 50000);
    }

    function test_volume_read_only() {
        let s = withPlayer(M.createState(), alpha, "Playing", meta("Song", "Band", 200), at(0));
        s = M.volumeReadOnly(s, alpha);
        compare(s.players[alpha].volume, -1);
        compare(M.volumeReadOnly(s, alpha), s);
        s = M.applyPlayerProperties(s, alpha, { Volume: 0.4 }, [], at(1)).state;
        s = M.applyPlayerProperties(s, alpha, {}, ["Volume"], at(2)).state;
        compare(s.players[alpha].volume, -1);
    }

    function test_media_apps_environment() {
        const st = { players: { "org.mpris.MediaPlayer2.b": { desktopEntry: "org.example.Player" },
                                "org.mpris.MediaPlayer2.a": { desktopEntry: "" },
                                "org.mpris.MediaPlayer2.c": { desktopEntry: "org.example.Player" } } };
        compare(M.mediaApps(st), ["org.example.Player"]);
        compare(M.mediaApps(M.createState()).length, 0);
    }
}
