// SPDX-License-Identifier: GPL-3.0-or-later
//
// Notification mirror (settings sources.notifications, off by default):
// Plasma forwards each notification to our watcher; it becomes an expandable `notification`
// transient (compact: icon and summary only; card: summary, body, up to three actions).
// Nothing is mirrored while notifications are inhibited (Do Not Disturb, screen sharing).
// Plasma's notifications are never closed or consumed. Mapping in notifications.mjs.

import QtQuick
import Eyot.Host
import ".."
import "notifications.mjs" as Notifications

EyotSource {
    id: mirror

    sourceId: "notifications"

    // notification id → transient id, and back.
    property var transients: ({})
    readonly property bool inhibited: mirror.inhibition.properties.Inhibited === true

    function received(n) {
        const props = Notifications.toFlash(n, mirror.sourceSettings, mirror.inhibited);
        if (!props)
            return;
        const tid = mirror.flash(props);
        if (tid === "")
            return;
        const t = Object.assign({}, mirror.transients);
        t[String(n.replacesId > 0 ? n.replacesId : n.id)] = tid;
        mirror.transients = t;
    }

    function forget(notificationId, end) {
        const key = String(notificationId);
        const tid = mirror.transients[key];
        if (!tid)
            return;
        const t = Object.assign({}, mirror.transients);
        delete t[key];
        mirror.transients = t;
        if (end && mirror.model)
            mirror.model.end(tid, { dismissAfter: 0 }, mirror.caller);
    }

    function notificationOf(transientId) {
        for (const key of Object.keys(mirror.transients)) {
            if (mirror.transients[key] === transientId)
                return Number(key);
        }
        return -1;
    }

    onActionInvoked: (id, actionId) => {
        const n = mirror.notificationOf(id);
        if (n >= 0)
            mirror.watcher.invokeAction(n, actionId);
    }
    onClosed: (id, reason) => {
        const n = mirror.notificationOf(id);
        if (n >= 0)
            mirror.forget(n, false);
    }

    readonly property NotificationWatcher watcher: NotificationWatcher {
        enabled: mirror.enabled
        onNotified: (id, app, replacesId, icon, summary, body, actions, hints, timeout) => mirror.received(
            { id: id, app: app, replacesId: replacesId, icon: icon, summary: summary, body: body,
              actions: actions, hints: hints, timeout: timeout })
        onClosedByServer: id => mirror.forget(id, true)
        onErrorChanged: if (error !== "") Host.report("notifications", error)
    }

    // Do Not Disturb and Plasma's screen-sharing inhibition.
    readonly property DBusWatch inhibition: DBusWatch {
        enabled: mirror.enabled
        service: "org.freedesktop.Notifications"
        path: "/org/freedesktop/Notifications"
        interfaceName: "org.freedesktop.Notifications"
        watchProperties: true
    }
}
