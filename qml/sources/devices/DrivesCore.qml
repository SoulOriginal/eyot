// SPDX-License-Identifier: GPL-3.0-or-later
//
// Removable drives (settings sources.drives): one ongoing `status` activity per
// drive while it is news — connected, mounted (by anyone), unmounted — with "Open" (mounts first
// if needed) and "Eject" (unmount everything, lock encrypted volumes, power the drive off).
// While ejecting the activity stays (sticky); it ends with "Safe to remove", or tells why not
// ("in use", not allowed, failed). The rules are in drives.mjs; Drives.qml feeds `reset` and
// `touch` from the bus and provides `readObjects` and `busCall`.
//
// Changes are settled for `settleMs` (a plugged stick announces its drive, block devices and
// file systems one by one), then the drives are compared with what was known before.

import QtQuick
import ".."
import "drives.mjs" as D

EyotSource {
    id: drives

    sourceId: "drives"

    // function() → UDisks2's objects {path: {interface: properties}}.
    property var readObjects: null
    // function(path, interfaceName, method, args, signature, callback(error, values)).
    property var busCall: null
    // function(url): opens a folder in the file manager.
    property var openUrl: url => Qt.openUrlExternally(url)
    property int settleMs: 300

    property bool known: false
    // {drivePath: summary} as last compared (drives.mjs summarize).
    property var summaries: ({})
    // Drives with an activity: {drivePath: {localId, drive, busy: ""|"eject"|"mount", message, detail}}.
    property var shown: ({})

    // The whole set (start-up, UDisks2 restarted or gone): a silent baseline. Activities of
    // drives that are no longer there end.
    function reset(objects) {
        settle.stop();
        const now = D.summarize(objects);
        for (const p of Object.keys(drives.shown))
            if (!now[p] && drives.shown[p].busy !== "eject")
                drives._end(p);
        drives.summaries = now;
        drives.known = true;
    }

    // Something changed: compare after the burst settles.
    function touch() {
        if (drives.known)
            settle.restart();
    }

    function flush() {
        settle.stop();
        if (!drives.known)
            return [];
        const now = D.summarize(drives.readObjects ? drives.readObjects() : ({}));
        const events = D.diff(drives.summaries, now);
        drives.summaries = now;
        for (const e of events)
            drives._apply(e);
        return events;
    }

    readonly property Timer settleTimer: Timer {
        id: settle
        interval: drives.settleMs
        onTriggered: drives.flush()
    }

    // ---- activities --------------------------------------------------------------------------

    function _name(d) {
        if (d.label !== "")
            return d.label;
        const vm = (d.vendor + " " + d.model).trim();
        if (vm !== "")
            return vm;
        if (d.optical)
            return qsTr("Disc");
        if (d.bus === "sdio" || d.icon === "media-flash-sd-mmc")
            return qsTr("Memory card");
        if (d.bus === "usb")
            return qsTr("USB drive");
        return qsTr("Removable drive");
    }

    readonly property var _units: ({ B: qsTr("B"), kB: qsTr("kB"), MB: qsTr("MB"), GB: qsTr("GB"), TB: qsTr("TB"),
                                     PB: qsTr("PB") })

    function _size(d) {
        if (d.size <= 0)
            return "";
        const s = D.sizeParts(d.size);
        const value = Number(s.value).toLocaleString(Qt.locale(), "f", s.value.indexOf(".") >= 0 ? 1 : 0);
        return qsTr("%1 %2", "size and unit").arg(value).arg(drives._units[s.unit] || s.unit);
    }

    function _props(d, st) {
        const busy = st.busy || "";
        let state;
        if (busy === "eject")
            state = qsTr("Ejecting…");
        else if (busy === "mount")
            state = qsTr("Opening…");
        else if (st.message)
            state = st.message;
        else if (d.mountPoints.length > 0)
            state = qsTr("Mounted");
        else if (D.mountTarget(d) !== "")
            state = qsTr("Not mounted");
        else if (d.encrypted.some(e => !e.unlocked))
            state = qsTr("Encrypted");
        else
            state = "";
        const actions = [];
        if (busy === "") {
            if (d.mountPoints.length > 0 || D.mountTarget(d) !== "")
                actions.push({ id: "open", label: qsTr("Open"), icon: "document-open-folder" });
            actions.push({ id: "eject", label: qsTr("Eject"), icon: "media-eject" });
        }
        return {
            kind: "status",
            icon: d.icon,
            title: drives._name(d),
            subtitle: [state, drives._size(d)].filter(x => x !== "").join(" · "),
            body: st.detail ? st.detail : d.mountPoints.join("\n"),
            actions: actions,
            indeterminate: busy !== "",
            sticky: busy !== "",
            timeout: D.SHOW_FOR
        };
    }

    function _setShown(path, entry) {
        const s = Object.assign({}, drives.shown);
        if (entry)
            s[path] = entry;
        else
            delete s[path];
        drives.shown = s;
    }

    // Shows or refreshes the activity of a drive; `fresh` = show even if it is not on screen;
    // `alert` = open the card for a moment.
    function _publish(path, d, fresh, extra, alert) {
        const old = drives.shown[path];
        if (!old && !fresh)
            return;
        const st = Object.assign({ localId: D.localIdOf(path), busy: "", message: "", detail: "" }, old || {},
                                 { drive: d }, extra || {});
        drives._setShown(path, st);
        const props = drives._props(d, st);
        if (alert)
            props.alert = true;
        if (old && drives.update(st.localId, props))
            return;
        if (drives.show(st.localId, props) === "")
            drives._setShown(path, null);
    }

    function _end(path) {
        const st = drives.shown[path];
        if (!st)
            return;
        drives._setShown(path, null);
        drives.end(st.localId, { dismissAfter: 0 });
    }

    function _apply(e) {
        switch (e.type) {
        case "connected":
            drives._publish(e.drive.path, e.drive, true, { message: "", detail: "" });
            break;
        case "mounted":
            drives._publish(e.drive.path, e.drive, true, { message: "", detail: "" });
            break;
        case "unmounted":
        case "changed": {
            const st = drives.shown[e.drive.path];
            if (st && st.busy === "")
                drives._publish(e.drive.path, e.drive, false, { message: "", detail: "" });
            else if (st)
                drives._setShown(e.drive.path, Object.assign({}, st, { drive: e.drive }));
            break;
        }
        case "removed": {
            const st = drives.shown[e.path];
            // An ejection ends with its own reply (the drive goes away when powered off).
            if (st && st.busy !== "eject")
                drives._end(e.path);
            break;
        }
        }
    }

    function _pathOf(id) {
        for (const p of Object.keys(drives.shown))
            if (drives.activityId(drives.shown[p].localId) === id)
                return p;
        return "";
    }

    onActionInvoked: (id, actionId) => {
        const path = drives._pathOf(id);
        if (path === "")
            return;
        if (actionId === "eject")
            drives.eject(path);
        else if (actionId === "open")
            drives.open(path);
    }

    onClosed: (id, reason) => {
        // "replaced": the same drive came back while its "Safe to remove" was still on screen;
        // the new activity has the same id.
        const path = reason === "replaced" ? "" : drives._pathOf(id);
        if (path !== "")
            drives._setShown(path, null);
    }

    // ---- Eject -------------------------------------------------------------------------------

    function _call(step, callback) {
        if (!drives.busCall) {
            callback({ name: "org.freedesktop.DBus.Error.ServiceUnknown", message: "no bus" }, []);
            return;
        }
        drives.busCall(step.path, step.interface, step.method, [{}], "a{sv}", callback);
    }

    function eject(path) {
        const st = drives.shown[path];
        const d = drives.summaries[path] || (st ? st.drive : null);
        if (!d || (st && st.busy !== ""))
            return false;
        drives._publish(path, d, true, { busy: "eject", message: "", detail: "" });
        drives._step(path, d, D.ejectPlan(d), 0);
        return true;
    }

    function _step(path, d, steps, i) {
        if (i >= steps.length) {
            drives._ejected(path, d);
            return;
        }
        const step = steps[i];
        drives._call(step, (error, values) => {
            if (!error || D.harmless(step, error)) {
                drives._step(path, d, steps, i + 1);
                return;
            }
            const kind = D.errorKind(error);
            // Unmounted and locked is safe already: a drive that cannot be powered off is fine.
            if ((step.method === "PowerOff" || step.method === "Eject") && kind !== "busy" && kind !== "cancelled") {
                drives._ejected(path, d);
                return;
            }
            drives._failed(path, d, kind, error, qsTr("Could not eject"));
        });
    }

    function _ejected(path, d) {
        const st = drives.shown[path];
        drives._setShown(path, null);
        if (!st)
            return;         // dismissed meanwhile: nothing to tell
        drives.end(st.localId, {
            status: "success",
            dismissAfter: 5,
            final: { title: qsTr("%1 · safe to remove").arg(drives._name(d)), subtitle: drives._size(d), body: "",
                     actions: [], indeterminate: false }
        });
    }

    function _failed(path, d, kind, error, what) {
        if (kind === "gone") {
            drives._end(path);
            return;
        }
        let message = "";
        if (kind === "busy")
            message = qsTr("In use — close what uses it and try again");
        else if (kind === "denied")
            message = qsTr("Not allowed");
        else if (kind === "failed")
            message = what;
        const current = drives.summaries[path] || d;
        drives._publish(path, current, true, {
            busy: "", message: message,
            detail: kind === "failed" && error && error.message ? String(error.message) : ""
        }, kind !== "cancelled");
    }

    // ---- Open --------------------------------------------------------------------------------

    function open(path) {
        const st = drives.shown[path];
        const d = drives.summaries[path];
        if (!d || (st && st.busy !== ""))
            return false;
        if (d.mountPoints.length > 0) {
            drives.openUrl(D.fileUrl(d.mountPoints[0]));
            return true;
        }
        const target = D.mountTarget(d);
        if (target === "")
            return false;
        drives._publish(path, d, true, { busy: "mount", message: "", detail: "" });
        drives._call({ path: target, interface: D.FILESYSTEM, method: "Mount" }, (error, values) => {
            if (error) {
                drives._failed(path, d, D.errorKind(error), error, qsTr("Could not open"));
                return;
            }
            const where = values && values.length > 0 ? String(values[0]) : "";
            if (where !== "")
                drives.openUrl(D.fileUrl(where));
            const now = drives.summaries[path] || d;
            if (drives.shown[path])
                drives._publish(path, now, false, { busy: "", message: "", detail: "" });
        });
        return true;
    }
}
