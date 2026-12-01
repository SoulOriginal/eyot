// SPDX-License-Identifier: GPL-3.0-or-later
//
// KDE Connect (settings sources.kdeconnect): calls, phone battery, "Find phone" and
// received files from the paired devices the KDE Connect daemon reaches. KdeConnect.qml feeds
// what the daemon says; requests that need the bus or the desktop (ring, mute, open) leave as
// signals. Parsing and the battery rules are in kdeconnect.mjs.
//
//   incoming call  → ongoing `call`, high, alert, "Mute" once the daemon's call notification is
//                    known (its button is the only way to silence the phone); ends when that
//                    notification closes (answered or hung up), else after 60 s
//   missed call    → ongoing `notification` for `missedCallFor` seconds, "Find phone"
//   battery        → flash at the low level (with "Find phone") and when fully charged
//   received file  → ongoing `notification` for 30 s with "Open" and "Show in folder"

import QtQuick
import ".."
import "kdeconnect.mjs" as K

EyotSource {
    id: kdc

    sourceId: "kdeconnect"

    // function() → Unix ms; tests inject a fake clock.
    property var clock: null
    // function(urlOrPath) → {ok, path, name, folder, icon, openable} (LocalFiles.inspect).
    property var inspectFile: null

    // id → {name, type, icon, reachable, paired, plugins, battery, n}
    property var devices: ({})
    // The call on screen: {device, event: "ringing"|"missed", who, notification, muteKey, muted} or null.
    property var call: null
    // A call notification seen before its call signal: {id, key, summary, at}.
    property var _pendingNotification: null
    // The received-file activity: {device, count, info} or null.
    property var file: null
    // Flash id → device id, for "Find phone" on battery flashes.
    property var _flashDevices: ({})
    property int _nextIndex: 1

    readonly property bool callsOn: kdc.sourceSettings.calls !== false
    readonly property bool muteOn: kdc.callsOn && kdc.sourceSettings.muteButton !== false
    readonly property bool batteryOn: kdc.sourceSettings.battery !== false
    readonly property bool filesOn: kdc.sourceSettings.files !== false
    readonly property bool findOn: kdc.sourceSettings.findPhone !== false
    readonly property real missedCallFor: typeof kdc.sourceSettings.missedCallFor === "number"
                                          ? kdc.sourceSettings.missedCallFor : 600
    readonly property int lowLevel: typeof kdc.sourceSettings.lowBattery === "number"
                                    ? kdc.sourceSettings.lowBattery : 15
    // The notification tap is needed only while a reachable device can ring.
    readonly property bool tapWanted: {
        if (!kdc.enabled || !kdc.muteOn)
            return false;
        for (const id of Object.keys(kdc.devices)) {
            const d = kdc.devices[id];
            if (d.reachable && d.plugins.telephony)
                return true;
        }
        return false;
    }

    signal ringRequested(string deviceId)
    signal muteRequested(int notificationId, string key)
    signal openRequested(string path)
    signal showRequested(string path)

    function _now() {
        return kdc.clock ? Number(kdc.clock()) : Date.now();
    }

    function _device(id) {
        return kdc.devices[id] || null;
    }

    function _name(id) {
        const d = kdc._device(id);
        return d && d.name !== "" ? d.name : qsTr("Phone");
    }

    function _setDevice(id, d) {
        const all = Object.assign({}, kdc.devices);
        all[id] = d;
        kdc.devices = all;
    }

    function _findAction(id) {
        const d = kdc._device(id);
        if (!kdc.findOn || !d || !d.reachable || !d.plugins.findmyphone)
            return [];
        return [{ id: "find", label: qsTr("Find phone"), icon: "smartphone" }];
    }

    // ---- devices ----------------------------------------------------------------------------

    // props: org.kde.kdeconnect.device properties; plugins: loadedPlugins() (undefined = keep).
    function deviceUpdated(id, props, plugins) {
        if (!K.validDeviceId(id))
            return;
        const old = kdc._device(id);
        const info = K.readDevice(props);
        const d = {
            name: info.name,
            type: info.type,
            icon: info.icon,
            reachable: info.reachable && info.paired,
            paired: info.paired,
            plugins: plugins !== undefined ? K.readPlugins(plugins)
                                           : (old ? old.plugins : K.readPlugins([])),
            battery: old ? old.battery : K.initialBattery(),
            n: old ? old.n : kdc._nextIndex++
        };
        kdc._setDevice(id, d);
    }

    // Unreachable, unpaired or removed. The battery memory stays for the session, so a phone that
    // comes and goes is not reported low again and again.
    function deviceGone(id) {
        const d = kdc._device(id);
        if (!d)
            return;
        kdc._setDevice(id, Object.assign({}, d, { reachable: false }));
    }

    // The daemon left the bus: nothing is reachable; a ringing call cannot be followed any more.
    function serviceLost() {
        for (const id of Object.keys(kdc.devices))
            kdc.deviceGone(id);
        if (kdc.call && kdc.call.event === "ringing")
            kdc._endCall();
        kdc._pendingNotification = null;
    }

    // ---- calls ------------------------------------------------------------------------------

    function _muteAction() {
        if (!kdc.call || kdc.call.event !== "ringing" || kdc.call.muteKey === "")
            return [];
        return kdc.call.muted
               ? [{ id: "mute", label: qsTr("Muted"), icon: "audio-volume-muted", style: "toggle", toggled: true }]
               : [{ id: "mute", label: qsTr("Mute"), icon: "audio-volume-muted" }];
    }

    function _endCall() {
        kdc.end("call", { dismissAfter: 0 });
        kdc.call = null;
    }

    function callReceived(id, event, number, contact) {
        if (!kdc.callsOn || !K.validDeviceId(id))
            return "";
        const c = K.readCall(event, number, contact);
        if (!c)
            return "";
        const who = c.who !== "" ? c.who : qsTr("Unknown caller");
        if (c.event === "ringing") {
            kdc.call = { device: id, event: "ringing", who: who, notification: 0, muteKey: "", muted: false };
            const p = kdc._pendingNotification;
            if (p && kdc._now() - p.at <= 5000 && (p.summary === "" || p.summary === kdc._name(id)))
                kdc.call = Object.assign({}, kdc.call, { notification: p.id, muteKey: p.key });
            kdc._pendingNotification = null;
            return kdc.show("call", {
                kind: "call",
                priority: "high",
                alert: true,
                icon: "call-start",
                title: who,
                subtitle: qsTr("Incoming call · %1").arg(kdc._name(id)),
                timeout: K.RING_TIMEOUT_S,
                actions: kdc._muteAction()
            });
        }
        // missed
        if (kdc.missedCallFor <= 0) {
            if (kdc.call && kdc.call.device === id)
                kdc._endCall();
            return "";
        }
        kdc.call = { device: id, event: "missed", who: who, notification: 0, muteKey: "", muted: false };
        return kdc.show("call", {
            kind: "notification",
            priority: "normal",
            icon: "call-missed",
            title: who,
            subtitle: qsTr("Missed call · %1").arg(kdc._name(id)),
            timeout: kdc.missedCallFor,
            actions: kdc._findAction(id)
        });
    }

    // From the notification tap: the daemon's own call notification (title = device name).
    function notificationShown(notificationId, eventId, summary, actions) {
        if (eventId !== K.RINGING)
            return;
        const key = K.muteKey(actions);
        if (key === "")
            return;
        const c = kdc.call;
        if (c && c.event === "ringing" && (c.notification === 0 || c.notification === notificationId)
                && (summary === "" || summary === kdc._name(c.device))) {
            const first = c.muteKey === "";
            kdc.call = Object.assign({}, c, { notification: notificationId, muteKey: key });
            if (first)
                kdc.update("call", { actions: kdc._muteAction() });
            return;
        }
        // The signal may still be on its way.
        kdc._pendingNotification = { id: notificationId, key: key, summary: String(summary || ""), at: kdc._now() };
    }

    // The call notification closed: answered, hung up or dismissed on the desktop.
    function notificationClosed(notificationId) {
        if (kdc._pendingNotification && kdc._pendingNotification.id === notificationId)
            kdc._pendingNotification = null;
        if (kdc.call && kdc.call.event === "ringing" && kdc.call.notification === notificationId)
            kdc._endCall();
    }

    // The tap answered InvokeAction (true = sent).
    function muteSent(ok) {
        if (!ok || !kdc.call || kdc.call.event !== "ringing")
            return;
        kdc.call = Object.assign({}, kdc.call, { muted: true });
        kdc.update("call", { actions: kdc._muteAction() });
    }

    // ---- battery ----------------------------------------------------------------------------

    function _noun(id, phone, tablet, other) {
        const d = kdc._device(id);
        const type = d ? d.type : "";
        return type === "tablet" ? tablet : (type === "smartphone" || type === "phone" || type === "") ? phone : other;
    }

    function batteryChanged(id, charging, charge) {
        const d = kdc._device(id);
        if (!d || !kdc.batteryOn)
            return [];
        const r = K.battery(d.battery, charging, charge, { low: kdc.lowLevel });
        kdc._setDevice(id, Object.assign({}, d, { battery: r.battery }));
        for (const e of r.events) {
            const ring = { type: "ring", value: Math.max(0, Math.min(1, e.level / 100)) };
            const props = e.type === "low" ? {
                kind: "status",
                priority: "normal",
                mergeKey: "eyot.kdeconnect.battery." + d.n,
                leading: ring,
                title: kdc._noun(id, qsTr("Phone battery low · %1 %"), qsTr("Tablet battery low · %1 %"),
                                 qsTr("Device battery low · %1 %")).arg(e.level),
                subtitle: kdc._name(id),
                expandable: kdc._findAction(id).length > 0,
                actions: kdc._findAction(id)
            } : {
                kind: "status",
                mergeKey: "eyot.kdeconnect.battery." + d.n,
                leading: ring,
                title: kdc._noun(id, qsTr("Phone charged"), qsTr("Tablet charged"), qsTr("Device charged")),
                subtitle: kdc._name(id)
            };
            const tid = kdc.flash(props);
            if (tid !== "" && props.expandable) {
                const map = Object.assign({}, kdc._flashDevices);
                map[tid] = id;
                kdc._flashDevices = map;
            }
        }
        return r.events;
    }

    // ---- find phone -------------------------------------------------------------------------

    function ring(id) {
        const d = kdc._device(id);
        if (!kdc.findOn || !d || !d.reachable || !d.plugins.findmyphone)
            return false;
        kdc.ringRequested(id);
        return true;
    }

    // The daemon's answer to ring(): a short confirmation either way.
    function ringResult(id, ok) {
        return kdc.flash({
            kind: "status",
            mergeKey: "eyot.kdeconnect.ring",
            icon: "smartphone",
            title: ok ? qsTr("Ringing %1").arg(kdc._name(id)) : qsTr("Could not reach %1").arg(kdc._name(id))
        });
    }

    // ---- received files ---------------------------------------------------------------------

    function shareReceived(id, url) {
        if (!kdc.filesOn || !K.validDeviceId(id))
            return "";
        const s = K.readShare(url);
        if (!s || !kdc.inspectFile)
            return "";
        const info = kdc.inspectFile(s.target);
        if (!info || info.ok !== true)
            return "";
        const count = kdc.file && kdc.file.device === id ? kdc.file.count + 1 : 1;
        kdc.file = { device: id, count: count, info: info };
        const actions = [];
        if (info.openable)
            actions.push({ id: "open", label: qsTr("Open"), icon: "document-open" });
        actions.push({ id: "show", label: qsTr("Show in folder"), icon: "document-open-folder" });
        return kdc.show("file", {
            kind: "notification",
            priority: "normal",
            icon: String(info.icon || "text-x-generic"),
            title: count > 1 ? qsTr("%n files received", "", count) : String(info.name),
            subtitle: count > 1 ? qsTr("Last: %1 · from %2").arg(String(info.name)).arg(kdc._name(id))
                                : qsTr("Received from %1").arg(kdc._name(id)),
            timeout: K.FILE_TIMEOUT_S,
            defaultAction: info.openable ? "open" : "show",
            actions: actions
        });
    }

    // ---- actions and closes -----------------------------------------------------------------

    onActionInvoked: (id, actionId) => {
        if (id === kdc.activityId("call")) {
            if (actionId === "mute" && kdc.call && kdc.call.event === "ringing" && !kdc.call.muted
                    && kdc.call.muteKey !== "")
                kdc.muteRequested(kdc.call.notification, kdc.call.muteKey);
            else if (actionId === "find" && kdc.call)
                kdc.ring(kdc.call.device);
        } else if (id === kdc.activityId("file")) {
            if (!kdc.file)
                return;
            if (actionId === "open" && kdc.file.info.openable)
                kdc.openRequested(String(kdc.file.info.path));
            else if (actionId === "show")
                kdc.showRequested(String(kdc.file.info.path));
            else
                return;
            kdc.end("file", { dismissAfter: 0 });
            kdc.file = null;
        } else if (actionId === "find" && kdc._flashDevices[id] !== undefined) {
            kdc.ring(kdc._flashDevices[id]);
        }
    }

    onClosed: (id, reason) => {
        if (id === kdc.activityId("call"))
            kdc.call = null;
        else if (id === kdc.activityId("file"))
            kdc.file = null;
        else if (kdc._flashDevices[id] !== undefined) {
            const map = Object.assign({}, kdc._flashDevices);
            delete map[id];
            kdc._flashDevices = map;
        }
    }
}
