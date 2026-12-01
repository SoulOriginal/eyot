// SPDX-License-Identifier: GPL-3.0-or-later
//
// Job progress from launcher entries: com.canonical.Unity.LauncherEntry
// Update(s appUri, a{sv} properties) broadcasts, one ongoing `progress` activity per
// application. Pure reducer; time is an argument.
//
// state = {apps: {appUri: App}, seq}
// App = {local, sender, progress, progressVisible, count, countVisible, urgent, shown,
//        suppressed, lastSent, sent}
// Every function returns {state, ops}; ops are applied by the source:
//   {op: "show"|"update", localId, props}   {op: "end", localId, options}   {op: "flash", props}

export const FORWARD_INTERVAL_MS = 2000;     // refresh at least this often while updates arrive
export const MIN_STEP = 0.005;               // smaller progress steps are not forwarded

export function createState() {
    return { apps: {}, seq: 0 };
}

function copy(state) {
    const apps = {};
    const keys = Object.keys(state.apps);
    for (let i = 0; i < keys.length; i++) apps[keys[i]] = Object.assign({}, state.apps[keys[i]]);
    return { apps: apps, seq: state.seq };
}

function num(v) {
    const n = Number(v);
    return isFinite(n) ? n : NaN;
}

// Reads the known keys of an Update; unknown keys and bad types are ignored.
export function readProperties(props) {
    const out = {};
    if (!props || typeof props !== "object") return out;
    if (props.progress !== undefined) {
        const p = num(props.progress);
        if (!isNaN(p)) out.progress = Math.max(0, Math.min(1, p));
    }
    if (typeof props["progress-visible"] === "boolean") out.progressVisible = props["progress-visible"];
    if (props.count !== undefined) {
        const c = num(props.count);
        if (!isNaN(c)) out.count = Math.max(0, Math.min(1e9, Math.floor(c)));
    }
    if (typeof props["count-visible"] === "boolean") out.countVisible = props["count-visible"];
    if (typeof props.urgent === "boolean") out.urgent = props.urgent;
    return out;
}

// A plausible application URI: "application://<desktop id>" or a bare desktop id.
export function validUri(uri) {
    return typeof uri === "string" && uri.length > 0 && uri.length <= 200 &&
           /^(application:\/\/)?[A-Za-z0-9][A-Za-z0-9._+-]*$/.test(uri);
}

function subtitleOf(app) {
    const parts = [];
    if (app.countVisible && app.count > 0) parts.push(app.count === 1 ? qsTr("1 item") : qsTr("%n items", "", app.count));
    parts.push(Math.round(app.progress * 100) + "%");
    return parts.join(" · ");
}

function activityOf(app, info, expiry) {
    const a = {
        kind: "progress",
        mergeKey: "jobs:" + app.local,
        title: info.name,
        subtitle: subtitleOf(app),
        progress: app.progress,
        timeout: expiry
    };
    if (info.icon) a.icon = info.icon;          // none: the kind's own glyph
    return a;
}

// opts: {now, expiry (s), info: function(appUri) → {name, icon}}
// The desktop id of an application URI ("application://org.kde.elisa.desktop" → "org.kde.elisa").
export function desktopId(appUri) {
    return String(appUri).replace(/^application:\/\//, "").replace(/\.desktop$/, "");
}

export function update(state, sender, appUri, properties, opts) {
    const o = opts || {};
    const now = Number(o.now) || 0;
    const expiry = Number(o.expiry) > 0 ? Number(o.expiry) : 10;
    if (!validUri(appUri)) return { state: state, ops: [] };
    // A media player's progress is its playback position (the media source shows it): never a job.
    if (Array.isArray(o.mediaApps) && o.mediaApps.indexOf(desktopId(appUri)) >= 0)
        properties = { "progress-visible": false, "count-visible": false };
    const s = copy(state);
    const ops = [];
    const p = readProperties(properties);
    let app = s.apps[appUri];
    if (!app) {
        s.seq += 1;
        app = { local: String(s.seq), sender: "", progress: 0, progressVisible: false, count: 0,
                countVisible: false, urgent: false, shown: false, suppressed: false, lastSent: 0, sent: null };
    }
    const wasUrgent = app.urgent;
    if (sender) app.sender = String(sender);
    Object.assign(app, p);
    s.apps[appUri] = app;
    const info = o.info ? o.info(appUri) || {} : {};
    const name = typeof info.name === "string" && info.name !== "" ? info.name : appUri.replace(/^application:\/\//, "").replace(/\.desktop$/, "");
    const display = { name: name, icon: typeof info.icon === "string" ? info.icon : "" };

    if (app.urgent && !wasUrgent) {
        ops.push({ op: "flash", props: { kind: "status", priority: "high", title: qsTr("%1 needs attention").arg(display.name),
                                         icon: display.icon, mergeKey: "jobs-urgent:" + app.local } });
    }

    if (!app.progressVisible) {
        app.suppressed = false;
        if (app.shown) {
            app.shown = false;
            app.sent = null;
            ops.push({ op: "end", localId: app.local, options: { status: "success" } });
        }
    } else if (!app.suppressed) {
        const props = activityOf(app, display, expiry);
        if (!app.shown) {
            app.shown = true;
            app.sent = props;
            app.lastSent = now;
            ops.push({ op: "show", localId: app.local, props: props });
        } else {
            const prev = app.sent || {};
            const changed = prev.title !== props.title || prev.subtitle !== props.subtitle ||
                            prev.icon !== props.icon || prev.timeout !== props.timeout ||
                            Math.abs((prev.progress || 0) - props.progress) >= MIN_STEP ||
                            (props.progress === 1 && prev.progress !== 1);
            if (changed || now - app.lastSent >= FORWARD_INTERVAL_MS) {
                app.sent = props;
                app.lastSent = now;
                ops.push({ op: "update", localId: app.local, props: props });
            }
        }
    }
    // Nothing to remember for an application that shows nothing.
    if (!app.shown && !app.progressVisible && !app.urgent && !app.countVisible) delete s.apps[appUri];
    return { state: s, ops: ops };
}

// The sender left the bus: its activities end.
export function senderGone(state, sender) {
    const s = copy(state);
    const ops = [];
    const keys = Object.keys(s.apps);
    for (let i = 0; i < keys.length; i++) {
        const app = s.apps[keys[i]];
        if (app.sender !== sender) continue;
        if (app.shown) ops.push({ op: "end", localId: app.local, options: { dismissAfter: 0 } });
        delete s.apps[keys[i]];
    }
    return { state: s, ops: ops };
}

// The model closed one of the activities (expired, dismissed by the user, evicted ...).
// A dismissed job stays hidden until the application hides its progress again.
export function closed(state, localId, reason) {
    const s = copy(state);
    const keys = Object.keys(s.apps);
    for (let i = 0; i < keys.length; i++) {
        const app = s.apps[keys[i]];
        if (app.local !== localId) continue;
        app.shown = false;
        app.sent = null;
        if (reason === "dismissed") app.suppressed = true;
    }
    return { state: s, ops: [] };
}

// Unique names of the senders with something shown or pending.
export function senders(state) {
    const out = [];
    const keys = Object.keys(state.apps);
    for (let i = 0; i < keys.length; i++) {
        const snd = state.apps[keys[i]].sender;
        if (snd && out.indexOf(snd) < 0) out.push(snd);
    }
    return out.sort();
}
