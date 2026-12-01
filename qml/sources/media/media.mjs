// SPDX-License-Identifier: GPL-3.0-or-later
//
// Media source logic: the MPRIS players on the bus, which one is current, the
// activity that shows it, the locally extrapolated playback position, cover-art URLs, volume
// steps and transport commands. Pure module: no Qt imports, no clock — every
// function that needs the time takes `now` (Unix ms). The QML wrapper (MediaSource.qml) feeds
// it D-Bus events and turns its results into model calls and D-Bus calls.
//
// State is a plain object and is never mutated: every reducer returns a new state.
//
//   state = {seq, players: {<bus name>: player}, current, dismissed}
//   player = {name, owner, identity, desktopEntry, canRaise, status, rate, volume,
//             canControl, canPlay, canPause, canGoNext, canGoPrevious, canSeek,
//             meta: {trackId, title, artist, album, lengthMs, artUrl, url},
//             positionMs, positionAt, playingSeq, pausedSeq, pausedAt, pending, event}

export const SOURCE = "media";
export const CALLER = "builtin:media";
export const ACTIVITY_ID = "eyot.media";
export const MERGE_KEY = "media";
export const BUS_NAMESPACE = "org.mpris.MediaPlayer2";
export const OBJECT_PATH = "/org/mpris/MediaPlayer2";
export const ROOT_INTERFACE = "org.mpris.MediaPlayer2";
export const PLAYER_INTERFACE = "org.mpris.MediaPlayer2.Player";
export const NO_TRACK = "/org/mpris/MediaPlayer2/TrackList/NoTrack";

export const ACTION = { previous: "previous", playPause: "playPause", next: "next" };

// How long an optimistic Play/Pause waits for the player before the source asks it.
export const PENDING_MS = 2000;

const PRIORITIES = ["critical", "high", "normal", "low"];
const ICON_NAME_RE = /^[A-Za-z0-9._-]{1,128}$/;

function finite(v, fallback) {
    const n = Number(v);
    return typeof v !== "boolean" && v !== null && v !== "" && Number.isFinite(n) ? n : fallback;
}

function clamp(v, lo, hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

function isObject(v) {
    return v !== null && typeof v === "object" && !Array.isArray(v);
}

// Lists that crossed the QML/C++ boundary may be array-like objects.
function toArray(v) {
    if (Array.isArray(v)) return v;
    if (v !== null && typeof v === "object" && typeof v.length === "number")
        return Array.prototype.slice.call(v);
    return null;
}

function str(v) {
    return typeof v === "string" ? v : "";
}

// ---------------------------------------------------------------------------------------------
// Settings

// The options of the source from validated settings (sources.media.*, priorities.media).
// Durations are returned in milliseconds.
export function options(settings) {
    const s = settings && isObject(settings.sources) && isObject(settings.sources.media) ? settings.sources.media : {};
    const pr = settings && isObject(settings.priorities) && isObject(settings.priorities.sources)
        ? settings.priorities.sources.media : undefined;
    return {
        enabled: s.enabled !== false,
        hideWhenPausedAfter: Math.round(clamp(finite(s.hideWhenPausedAfter, 120), 0, 3600) * 1000),
        wheelStep: Math.round(clamp(finite(s.wheelStep, 5), 1, 25)),
        fetchRemoteArt: s.fetchRemoteArt === true,
        equaliserTimeout: Math.round(clamp(finite(s.equaliserTimeout, 30), 0, 3600) * 1000),
        spectrum: s.spectrum === true,
        // Hosts whose https covers are fetched even with fetchRemoteArt off (a music service's
        // image CDN); [] turns that off.
        trustedArtHosts: trustedHosts(s.trustedArtHosts),
        priority: PRIORITIES.indexOf(pr) >= 0 ? pr : "normal"
    };
}

export const DEFAULT_TRUSTED_ART_HOSTS = ["i.scdn.co"];

function trustedHosts(v) {
    const list = toArray(v);
    if (!list) return DEFAULT_TRUSTED_ART_HOSTS.slice();
    return list.filter(h => typeof h === "string" && /^[a-z0-9.-]{1,253}$/.test(h) && h.indexOf(".") > 0)
               .slice(0, 16);
}

// ---------------------------------------------------------------------------------------------
// Players

export function createState() {
    return { seq: 0, players: {}, current: "", dismissed: null };
}

export function isPlayerName(name) {
    return typeof name === "string" && name.indexOf(BUS_NAMESPACE + ".") === 0
        && name.length > BUS_NAMESPACE.length + 1;
}

function newPlayer(name, owner) {
    return {
        name: name, owner: owner || "",
        identity: "", desktopEntry: "", canRaise: false,
        status: "Stopped", rate: 1, volume: -1,
        canControl: true, canPlay: false, canPause: false, canGoNext: false, canGoPrevious: false,
        canSeek: false,
        meta: emptyMeta(),
        positionMs: 0, positionAt: 0,
        playingSeq: 0, pausedSeq: 0, pausedAt: 0,
        pending: null,          // {status, until}: an optimistic Play/Pause not yet confirmed
        event: 0                // bumps on play, track change and seek (equaliser restart)
    };
}

function emptyMeta() {
    return { trackId: "", title: "", artist: "", album: "", lengthMs: 0, artUrl: "", url: "" };
}

function withPlayer(state, player, seq) {
    const players = Object.assign({}, state.players);
    players[player.name] = player;
    return { seq: seq === undefined ? state.seq : seq, players: players, current: state.current,
             dismissed: state.dismissed };
}

function copyPlayer(p) {
    return Object.assign({}, p, { meta: Object.assign({}, p.meta), pending: p.pending ? Object.assign({}, p.pending) : null });
}

// A name of the namespace got an owner (initial ListNames or NameOwnerChanged).
export function playerAppeared(state, name, owner) {
    if (!isPlayerName(name)) return state;
    const old = state.players[name];
    if (old && old.owner === owner) return state;
    // A new owner is a new player process: start over.
    return withPlayer(state, newPlayer(name, owner));
}

export function playerVanished(state, name) {
    if (!state.players[name]) return state;
    const players = Object.assign({}, state.players);
    delete players[name];
    return { seq: state.seq, players: players, current: state.current === name ? "" : state.current,
             dismissed: state.dismissed };
}

// Desktop ids of the players on the bus (environment `mediaApps`): their LauncherEntry progress
// is the playback position, which the jobs source must not show as a job.
export function mediaApps(state) {
    const out = [];
    const names = Object.keys(state.players).sort();
    for (let i = 0; i < names.length; i++) {
        const e = state.players[names[i]].desktopEntry;
        if (e && out.indexOf(e) < 0) out.push(e);
    }
    return out;
}

// org.mpris.MediaPlayer2 properties (Identity, DesktopEntry, CanRaise).
export function applyRootProperties(state, name, changed) {
    const old = state.players[name];
    if (!old || !isObject(changed)) return state;
    const p = copyPlayer(old);
    if ("Identity" in changed) p.identity = str(changed.Identity);
    if ("DesktopEntry" in changed) p.desktopEntry = str(changed.DesktopEntry);
    if ("CanRaise" in changed) p.canRaise = changed.CanRaise === true;
    return withPlayer(state, p);
}

// Metadata a{sv} → the fields we use. Lengths are µs on the bus.
export function normalizeMetadata(m) {
    const out = emptyMeta();
    if (!isObject(m)) return out;
    out.trackId = str(m["mpris:trackid"]);
    out.title = str(m["xesam:title"]).trim();
    const artists = toArray(m["xesam:artist"]);
    if (artists) out.artist = artists.filter(a => typeof a === "string" && a.trim() !== "").map(a => a.trim()).join(", ");
    else out.artist = str(m["xesam:artist"]).trim();
    out.album = str(m["xesam:album"]).trim();
    const len = finite(m["mpris:length"], 0);
    out.lengthMs = len > 0 ? Math.round(len / 1000) : 0;
    out.artUrl = str(m["mpris:artUrl"]).trim();
    out.url = str(m["xesam:url"]).trim();
    return out;
}

// Identifies a track for change detection and duplicate detection. Some players reuse one
// track id for every track, so the visible fields take part too.
export function trackKey(meta) {
    if (!meta) return "";
    const id = meta.trackId === NO_TRACK ? "" : meta.trackId;
    return [id, meta.title, meta.artist, meta.url].join("\u0001");
}

// The extrapolated playback position (ms) at `now`: the last reported position plus the time
// since, times the rate, while playing; clamped to the track length when it is known.
export function positionMs(p, now) {
    if (!p) return 0;
    let pos = p.positionMs;
    if (effectiveStatus(p) === "Playing" && p.status === "Playing" && p.positionAt > 0 && now > p.positionAt)
        pos += (now - p.positionAt) * p.rate;
    pos = Math.max(0, pos);
    if (p.meta.lengthMs > 0) pos = Math.min(pos, p.meta.lengthMs);
    return Math.round(pos);
}

// Fixes the extrapolated position at `now`, so that a status or rate change continues from it.
function settle(p, now) {
    p.positionMs = positionMs(p, now);
    p.positionAt = now;
}

// The status the island shows: an unconfirmed optimistic Play/Pause wins.
export function effectiveStatus(p) {
    return p && p.pending ? p.pending.status : (p ? p.status : "Stopped");
}

function normStatus(v) {
    return v === "Playing" || v === "Paused" ? v : "Stopped";
}

// org.mpris.MediaPlayer2.Player properties from GetAll or PropertiesChanged. Returns
// {state, refetchPosition}: Position is not announced by PropertiesChanged, so the wrapper
// asks for it once after a change that may have moved it (status, track, rate).
export function applyPlayerProperties(state, name, changed, invalidated, now) {
    const old = state.players[name];
    if (!old) return { state: state, refetchPosition: false };
    const p = copyPlayer(old);
    const c = isObject(changed) ? changed : {};
    let seq = state.seq;
    let refetch = false;
    const inval = toArray(invalidated) || [];
    if ("Position" in c) {
        p.positionMs = Math.max(0, finite(c.Position, 0) / 1000);
        p.positionAt = now;
    }
    if ("Rate" in c) {
        settle(p, now);
        const r = finite(c.Rate, 1);
        p.rate = r !== 0 ? r : 1;
        refetch = true;
    }
    if ("Metadata" in c) {
        const meta = normalizeMetadata(c.Metadata);
        if (trackKey(meta) !== trackKey(p.meta)) {
            // MPRIS: the position starts again with a new track; the player is asked anyway.
            p.positionMs = 0;
            p.positionAt = now;
            p.event += 1;
            refetch = true;
        }
        p.meta = meta;
    } else if (inval.indexOf("Metadata") >= 0) {
        refetch = true;
    }
    if ("PlaybackStatus" in c) {
        const status = normStatus(c.PlaybackStatus);
        if (status !== p.status) {
            settle(p, now);
            if (status === "Playing") {
                seq += 1;
                p.playingSeq = seq;
                p.event += 1;
            } else if (status === "Paused") {
                seq += 1;
                p.pausedSeq = seq;
                p.pausedAt = now;
            }
            p.status = status;
            refetch = true;
        }
        p.pending = null;                    // the player confirmed (or contradicted) it
    }
    if ("Volume" in c) {
        const v = finite(c.Volume, -1);
        p.volume = v >= 0 ? v : -1;
    } else if (inval.indexOf("Volume") >= 0) {
        p.volume = -1;
    }
    if ("CanControl" in c) p.canControl = c.CanControl !== false;
    if ("CanPlay" in c) p.canPlay = c.CanPlay === true;
    if ("CanPause" in c) p.canPause = c.CanPause === true;
    if ("CanGoNext" in c) p.canGoNext = c.CanGoNext === true;
    if ("CanGoPrevious" in c) p.canGoPrevious = c.CanGoPrevious === true;
    if ("CanSeek" in c) p.canSeek = c.CanSeek === true;
    return { state: withPlayer(state, p, seq), refetchPosition: refetch && p.status !== "Stopped" };
}

// A Position value read with Properties.Get (µs).
export function applyPosition(state, name, positionUs, now) {
    const old = state.players[name];
    if (!old) return state;
    const p = copyPlayer(old);
    p.positionMs = Math.max(0, finite(positionUs, 0) / 1000);
    p.positionAt = now;
    return withPlayer(state, p);
}

// The Seeked(x) signal: the player jumped (µs).
export function applySeeked(state, name, positionUs, now) {
    const s = applyPosition(state, name, positionUs, now);
    if (s === state) return state;
    const p = copyPlayer(s.players[name]);
    p.event += 1;
    return withPlayer(s, p);
}

// Same track shown by two bus names (a browser and its integration bridge).
export function isDuplicate(a, b) {
    if (!a || !b || a === b || a.meta.title === "") return false;
    if (a.meta.title !== b.meta.title || a.meta.artist !== b.meta.artist) return false;
    const la = a.meta.lengthMs;
    const lb = b.meta.lengthMs;
    return la <= 0 || lb <= 0 || Math.abs(la - lb) <= 1500;
}

function pausedVisible(p, opts, now) {
    const win = opts ? opts.hideWhenPausedAfter : 120000;
    return effectiveStatus(p) === "Paused" && win > 0 && p.pausedAt > 0 && now - p.pausedAt < win;
}

// The current player: the one that most recently entered Playing; if none plays, the
// most recently paused one while its hide-when-paused window lasts. A duplicate of the current
// player (same track under another bus name) never takes over from it. Returns a name or "".
export function choose(state, opts, now) {
    const list = Object.keys(state.players).map(k => state.players[k]);
    const cur = state.players[state.current] || null;
    const playing = list.filter(p => effectiveStatus(p) === "Playing")
                        .sort((a, b) => b.playingSeq - a.playingSeq || (a.name < b.name ? -1 : 1));
    if (playing.length > 0) {
        if (cur && effectiveStatus(cur) === "Playing" && isDuplicate(cur, playing[0])) return cur.name;
        return playing[0].name;
    }
    const paused = list.filter(p => pausedVisible(p, opts, now))
                       .sort((a, b) => b.pausedSeq - a.pausedSeq || (a.name < b.name ? -1 : 1));
    if (paused.length > 0) {
        if (cur && pausedVisible(cur, opts, now) && isDuplicate(cur, paused[0])) return cur.name;
        return paused[0].name;
    }
    return "";
}

// Sets state.current from choose().
export function select(state, opts, now) {
    const name = choose(state, opts, now);
    if (name === state.current) return state;
    return { seq: state.seq, players: state.players, current: name, dismissed: state.dismissed };
}

// The volume the source just asked the player for (shown before the player confirms it).
export function setVolume(state, name, volume) {
    const old = state.players[name];
    if (!old || !(volume >= 0)) return state;
    const p = copyPlayer(old);
    p.volume = volume;
    return withPlayer(state, p);
}

// The player refused to change its Volume (read-only, as some clients have it): from now on the
// wheel goes to the fallback (the application's or the system's volume).
export function volumeReadOnly(state, name) {
    const old = state.players[name];
    if (!old || old.volume < 0) return state;
    const p = copyPlayer(old);
    p.volume = -1;
    return withPlayer(state, p);
}

// The activity left without the source ending it (the user dismissed it; its paused
// lease expired; it was evicted): keep it hidden until something new happens to the player —
// another player, another track or a new Play.
export function dismiss(state) {
    const p = state.players[state.current];
    if (!p) return state;
    return { seq: state.seq, players: state.players, current: state.current,
             dismissed: { name: p.name, track: trackKey(p.meta), playingSeq: p.playingSeq } };
}

export function isDismissed(state) {
    const d = state.dismissed;
    const p = state.players[state.current];
    if (!d || !p) return false;
    return d.name === p.name && d.track === trackKey(p.meta) && d.playingSeq === p.playingSeq;
}

// ---------------------------------------------------------------------------------------------
// Cover art

// Decodes a file:// URL to an absolute local path, or "" (other hosts, relative or malformed).
export function fileUrlToPath(url) {
    if (typeof url !== "string") return "";
    const m = /^file:\/\/([^/]*)(\/[^?#]*)/i.exec(url);
    if (!m) return "";
    const host = m[1].toLowerCase();
    if (host !== "" && host !== "localhost") return "";
    let path;
    try {
        path = decodeURIComponent(m[2]);
    } catch (e) {
        return "";
    }
    if (path.indexOf("\u0000") >= 0 || path.charAt(0) !== "/") return "";
    return path;
}

// Older clients of a music service send covers as open.spotify.com/image/<id>; the image
// itself lives on its CDN under the same id.
export function canonicalArtUrl(url) {
    const m = /^https?:\/\/open\.spotify\.com\/image\/([A-Za-z0-9]+)$/.exec(str(url));
    return m ? "https://i.scdn.co/image/" + m[1] : str(url);
}

function hostOf(url) {
    const m = /^https?:\/\/([^/:?#]+)/i.exec(url);
    return m ? m[1].toLowerCase() : "";
}

// Where the art of a track comes from: {type: "file", path} for file:// URLs, {type: "remote",
// url} for http(s) when remote art is turned on or the URL is https on a trusted host,
// else {type: "none"}. Other schemes (data:, image:, …) are never used.
export function artSource(url, opts) {
    const u = canonicalArtUrl(str(url).trim());
    if (/^file:\/\//i.test(u)) {
        const path = fileUrlToPath(u);
        return path !== "" ? { type: "file", path: path } : { type: "none" };
    }
    if (/^https?:\/\/[^\s]+$/i.test(u) && u.length <= 2048) {
        const trusted = /^https:/i.test(u) && opts && (opts.trustedArtHosts || []).indexOf(hostOf(u)) >= 0;
        return opts && (opts.fetchRemoteArt || trusted) ? { type: "remote", url: u } : { type: "none" };
    }
    return { type: "none" };
}

// ---------------------------------------------------------------------------------------------
// The activity

function baseName(url) {
    const path = fileUrlToPath(url);
    const s = path !== "" ? path : str(url).replace(/[?#].*$/, "");
    const i = s.lastIndexOf("/");
    const b = i >= 0 ? s.substr(i + 1) : s;
    let name = b;
    if (path === "") {
        try {
            name = decodeURIComponent(b);
        } catch (e) {
            name = b;
        }
    }
    return name.replace(/\.[A-Za-z0-9]{1,5}$/, "");
}

function playerIcon(p) {
    const e = p.desktopEntry;
    return ICON_NAME_RE.test(e) ? e : "";
}

// The buttons of the card, as the player's capabilities allow.
export function actionsFor(p) {
    if (!p || !p.canControl) return [];
    const playing = effectiveStatus(p) === "Playing";
    const out = [];
    if (p.canGoPrevious)
        out.push({ id: ACTION.previous, label: qsTr("Previous"), icon: "media-skip-backward" });
    if (playing ? p.canPause : p.canPlay)
        out.push({ id: ACTION.playPause, label: playing ? qsTr("Pause") : qsTr("Play"),
                   icon: playing ? "media-playback-pause" : "media-playback-start" });
    if (p.canGoNext)
        out.push({ id: ACTION.next, label: qsTr("Next"), icon: "media-skip-forward" });
    return out;
}

// The activity for the current player, or null when nothing is to be shown.
//   art: the local image path to use ("" = none; the wrapper resolves file and remote art).
// Keys `position` and `length` (ms) feed the card's elapsed and remaining times.
export function activityFor(state, opts, art, now) {
    const p = state.players[state.current];
    if (!p || isDismissed(state)) return null;
    const status = effectiveStatus(p);
    if (status === "Stopped") return null;
    const playing = status === "Playing";
    const meta = p.meta;
    const title = meta.title || baseName(meta.url) || p.identity || qsTr("Media");
    const subtitle = meta.artist || (meta.title ? meta.album : "") || (title !== p.identity ? p.identity : "");
    const pos = positionMs(p, now);
    const o = opts || options(null);
    const props = {
        id: ACTIVITY_ID,
        kind: "media",
        priority: o.priority,
        mergeKey: MERGE_KEY,
        title: title,
        subtitle: subtitle,
        playing: playing,
        progress: meta.lengthMs > 0 ? clamp(pos / meta.lengthMs, 0, 1) : -1,
        position: pos,
        length: meta.lengthMs,
        expanded: { layout: "media" },
        actions: actionsFor(p),
        // A paused player stays for hideWhenPausedAfter, then the activity ends (the
        // model's lease expires it; the source does not keep a timer of its own).
        timeout: playing ? 0 : Math.max(0.5, (p.pausedAt + o.hideWhenPausedAfter - now) / 1000)
    };
    if (art) props.image = art;
    const icon = playerIcon(p);
    if (icon) props.icon = icon;
    return props;
}

// The next time the card's elapsed-seconds text changes, or 0 (not playing). Used only while
// the media card is expanded.
export function nextPositionTick(p, now) {
    if (!p || effectiveStatus(p) !== "Playing" || p.status !== "Playing" || !(p.rate > 0)) return 0;
    const pos = positionMs(p, now);
    if (p.meta.lengthMs > 0 && pos >= p.meta.lengthMs) return 0;
    const next = (Math.floor(pos / 1000) + 1) * 1000;
    return now + Math.max(1, Math.ceil((next - pos) / p.rate));
}

// ---------------------------------------------------------------------------------------------
// Commands

// The player's volume after `steps` wheel steps of `stepPercent`, or -1 when the player
// does not expose Volume. Volumes above 1 (some players allow them) can only go down.
export function volumeAfter(volume, steps, stepPercent) {
    if (!(volume >= 0)) return -1;
    const step = clamp(finite(stepPercent, 5), 1, 25) / 100;
    const hi = Math.max(1, volume);
    const v = Math.round((volume + steps * step) * 1000) / 1000;
    return clamp(v, 0, hi);
}

// A card button or a click zone → the MPRIS call and the optimistic state.
// Returns {method, args, signature, state} or null.
export function command(state, actionId, now) {
    const p = state.players[state.current];
    if (!p || !p.canControl) return null;
    if (actionId === ACTION.next && p.canGoNext)
        return { method: "Next", args: [], signature: "", state: bump(state, p) };
    if (actionId === ACTION.previous && p.canGoPrevious)
        return { method: "Previous", args: [], signature: "", state: bump(state, p) };
    if (actionId === ACTION.playPause) {
        const playing = effectiveStatus(p) === "Playing";
        if (playing ? !p.canPause : !p.canPlay) return null;
        const q = copyPlayer(p);
        settle(q, now);
        q.pending = { status: playing ? "Paused" : "Playing", until: now + PENDING_MS };
        // The order of choose() and the paused window count from the click.
        const seq = state.seq + 1;
        if (playing) {
            q.pausedSeq = seq;
            q.pausedAt = now;
        } else {
            q.playingSeq = seq;
            q.event += 1;
        }
        return { method: playing ? "Pause" : "Play", args: [], signature: "", state: withPlayer(state, q, seq) };
    }
    return null;
}

function bump(state, p) {
    const q = copyPlayer(p);
    q.event += 1;
    return withPlayer(state, q);
}

// The earliest time an optimistic status must be checked with the player, or 0.
export function pendingDeadline(state) {
    let at = 0;
    for (const k of Object.keys(state.players)) {
        const pe = state.players[k].pending;
        if (pe && (at === 0 || pe.until < at)) at = pe.until;
    }
    return at;
}

// Drops optimistic states whose time is up; the wrapper then asks the players for their status.
// Returns {state, names}: the players to ask.
export function expirePending(state, now) {
    let s = state;
    const names = [];
    for (const k of Object.keys(state.players)) {
        const p = state.players[k];
        if (p.pending && p.pending.until <= now) {
            const q = copyPlayer(p);
            q.pending = null;
            s = withPlayer(s, q);
            names.push(k);
        }
    }
    return { state: s, names: names };
}

// A click on the progress bar (fraction 0..1) → SetPosition, or null when the player cannot
// seek or the track has no length. Without a usable track object path (none, NoTrack, or a
// string id such as "spotify:track:…") the relative Seek(offset) is used instead.
export function seekCommand(state, fraction, now) {
    const p = state.players[state.current];
    if (!p || !p.canControl || !p.canSeek || p.meta.lengthMs <= 0) return null;
    const id = p.meta.trackId;
    const ms = Math.round(clamp(finite(fraction, 0), 0, 1) * p.meta.lengthMs);
    const from = positionMs(p, now);
    const q = copyPlayer(p);
    q.positionMs = ms;
    q.positionAt = now;
    q.event += 1;
    if (!id || id === NO_TRACK || !/^\/[A-Za-z0-9_/]*$/.test(id))
        return { method: "Seek", args: [(ms - from) * 1000], signature: "x", state: withPlayer(state, q) };
    return { method: "SetPosition", args: [id, ms * 1000], signature: "ox", state: withPlayer(state, q) };
}
