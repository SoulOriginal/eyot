// SPDX-License-Identifier: GPL-3.0-or-later
//
// Network (settings sources.network): NetworkManager's Wi-Fi, wired and VPN
// connections, airplane mode and internet access turned into flashes and one ongoing
// "no internet" activity. The rules are in network.mjs; Network.qml feeds what the bus says
// through managerChanged, connectionChanged, connectionState, accessPointRead and
// wiredChanged. One single-shot timer runs only while something waits to settle.

import QtQuick
import ".."
import "network.mjs" as Net

EyotSource {
    id: net

    sourceId: "network"

    // function() → Unix ms; tests inject a fake clock.
    property var clock: null
    // function(connectionPath, accessPointPath): reads the access point's Ssid and Strength
    // and answers with accessPointRead(). Set by Network.qml; without it the connection name
    // is used and the strength is unknown.
    property var readAccessPoint: null

    property var state: Net.initialState()
    property var status: null

    environment: net.status ? ({ status: { network: net.status } }) : ({})

    // What is known from the bus.
    property bool present: false
    property var managerProps: ({})
    // path → the active connection's properties plus reason, apPath, apState, ssid,
    // strength, carrier and speed.
    property var connections: ({})

    readonly property var options: ({
        wifi: net.sourceSettings.wifi !== false,
        wired: net.sourceSettings.wired !== false,
        vpn: net.sourceSettings.vpn !== false,
        airplane: net.sourceSettings.airplane !== false,
        noInternet: typeof net.sourceSettings.noInternet === "string" ? net.sourceSettings.noInternet : "activity"
    })
    readonly property bool showNames: net.sourceSettings.showNames !== false

    readonly property var _pathRe: /^\/[A-Za-z0-9_]+(\/[A-Za-z0-9_]+)*$/

    function now(): real {
        return net.clock ? Number(net.clock()) : Date.now();
    }

    function validPath(path): bool {
        return typeof path === "string" && path !== "/" && net._pathRe.test(path);
    }

    // The manager's properties (all of them, as DBusWatch.properties holds them).
    function managerChanged(props) {
        net.present = true;
        net.managerProps = props || {};
        const listed = net.activePaths();
        const kept = {};
        for (const p of listed) {
            if (net.connections[p])
                kept[p] = net.connections[p];
        }
        net.connections = kept;
        net.refresh();
    }

    // NetworkManager left the bus: the next reading is taken silently again.
    function managerLost() {
        net.present = false;
        net.managerProps = {};
        net.connections = {};
        net.refresh();
    }

    // Active connection paths of the manager (valid object paths only).
    function activePaths() {
        const v = net.managerProps.ActiveConnections;
        const out = [];
        if (v && typeof v !== "string" && typeof v.length === "number") {
            for (let i = 0; i < v.length && out.length < 256; i++) {
                if (net.validPath(v[i]) && out.indexOf(v[i]) < 0)
                    out.push(String(v[i]));
            }
        }
        return out;
    }

    function _listed(path): bool {
        return net.activePaths().indexOf(path) >= 0;
    }

    function _set(path, c) {
        const all = Object.assign({}, net.connections);
        all[path] = c;
        net.connections = all;
    }

    // props: the active connection's properties.
    function connectionChanged(path, props) {
        if (!net._listed(path) || !props || props.State === undefined)
            return;
        const c = Object.assign({}, net.connections[path] || {}, props, { known: true });
        // Wi-Fi: read the access point once (name and strength at connection time).
        const ap = props.SpecificObject;
        if (props.Type === "802-11-wireless" && net.validPath(ap) && c.apPath !== ap
                && Number(props.State) <= Net.AC_STATE.activated) {
            c.apPath = ap;
            if (net.readAccessPoint) {
                c.apState = "pending";
                net._set(path, c);
                net.readAccessPoint(path, ap);
                return net.refresh();
            }
            c.apState = "done";
        }
        net._set(path, c);
        net.refresh();
    }

    // The StateChanged(state, reason) signal of an active connection.
    function connectionState(path, state, reason) {
        const old = net.connections[path];
        if (!old || !net._listed(path))
            return;
        net._set(path, Object.assign({}, old, { State: Number(state), reason: Number(reason) }));
        net.refresh();
    }

    // props: the access point's properties, or null when they could not be read.
    function accessPointRead(path, apPath, props) {
        const old = net.connections[path];
        if (!old || old.apPath !== apPath || old.apState !== "pending")
            return;
        const c = Object.assign({}, old, { apState: "done" });
        if (props) {
            c.ssid = Net.decodeSsid(props.Ssid);
            const s = Number(props.Strength);
            c.strength = isFinite(s) ? Math.max(0, Math.min(100, Math.round(s))) : -1;
        }
        net._set(path, c);
        net.refresh();
    }

    // props: org.freedesktop.NetworkManager.Device.Wired of the connection's device.
    function wiredChanged(path, props) {
        const old = net.connections[path];
        if (!old || !props)
            return;
        const c = Object.assign({}, old);
        if (typeof props.Carrier === "boolean")
            c.carrier = props.Carrier;
        if (props.Speed !== undefined)
            c.speed = Number(props.Speed);
        net._set(path, c);
        net.refresh();
    }

    function refresh() {
        const snapshot = {
            present: net.present,
            manager: net.managerProps,
            connections: net.connections
        };
        net._take(Net.update(net.state, snapshot, net.now(), net.options));
    }

    function tick() {
        net._take(Net.tick(net.state, net.now(), net.options));
    }

    function _take(r) {
        net.state = r.state;
        if (JSON.stringify(r.status) !== JSON.stringify(net.status))
            net.status = r.status;
        for (const e of r.events)
            net._apply(e);
        if (r.wakeAt > 0) {
            net.wake.interval = Math.max(1, Math.ceil(r.wakeAt - net.now()));
            net.wake.restart();
        } else {
            net.wake.stop();
        }
    }

    readonly property Timer wake: Timer {
        repeat: false
        onTriggered: net.tick()
    }

    // ---- presentation ---------------------------------------------------------------------

    function _name(e): string {
        return net.showNames && typeof e.name === "string" ? e.name : "";
    }

    function _join(parts): string {
        return parts.filter(p => typeof p === "string" && p !== "").join(" · ");
    }

    function _flash(key, icon, title, subtitle) {
        return net.flash({
            kind: "status",
            mergeKey: "eyot.network." + key,
            leading: { type: "icon", value: icon },
            title: title,
            subtitle: subtitle || "",
            trailing: { type: "none" }
        });
    }

    function _vpnWhy(why): string {
        switch (why) {
        case "secrets": return qsTr("A password or key is needed");
        case "login": return qsTr("Sign-in failed");
        case "timeout": return qsTr("No answer from the server");
        default: return "";
        }
    }

    function _internetProps(e) {
        const props = {
            kind: "status",
            priority: "low",
            leading: { type: "icon", value: "network-limited" },
            title: e.portal ? qsTr("Sign in to the network") : qsTr("No internet"),
            subtitle: e.portal ? net._name(e) : net._join([net._name(e), qsTr("connected without internet access")]),
            trailing: { type: "none" }
        };
        if (e.portal && e.uri !== "")
            props.actions = [{ id: "signin", label: qsTr("Sign in") }];
        return props;
    }

    function _apply(e) {
        switch (e.type) {
        case "wifiConnected":
            net._flash("wifi", Net.wifiIcon(e.strength),
                       net._name(e) !== "" ? qsTr("Connected to %1").arg(net._name(e)) : qsTr("Wi-Fi connected"),
                       e.strength >= 0 ? qsTr("Wi-Fi · signal %1 %").arg(e.strength) : qsTr("Wi-Fi"));
            break;
        case "wifiLost":
            net._flash("wifi", "network-wireless-disconnected",
                       e.user ? qsTr("Wi-Fi disconnected") : qsTr("Wi-Fi connection lost"), net._name(e));
            break;
        case "wiredConnected":
            net._flash("wired", "network-wired-activated", qsTr("Ethernet connected"),
                       net._join([net._name(e), Net.speedText(e.speed)]));
            break;
        case "wiredLost":
            net._flash("wired", "network-wired-disconnected",
                       e.unplugged ? qsTr("Cable unplugged") : qsTr("Ethernet disconnected"), net._name(e));
            break;
        case "vpnConnected":
            net._flash("vpn", "network-vpn", qsTr("VPN connected"), net._name(e));
            break;
        case "vpnDisconnected":
            net._flash("vpn", "network-vpn", qsTr("VPN disconnected"), net._name(e));
            break;
        case "vpnFailed":
            net._flash("vpn", "network-vpn", qsTr("VPN connection failed"),
                       net._join([net._name(e), net._vpnWhy(e.why)]));
            break;
        case "airplane":
            net._flash("radio", e.on ? "network-flightmode-on" : "network-flightmode-off",
                       e.on ? qsTr("Airplane mode on") : qsTr("Airplane mode off"), "");
            break;
        case "wifiRadio":
            net._flash("radio", e.on ? "network-wireless-on" : "network-wireless-off",
                       e.on ? qsTr("Wi-Fi on") : qsTr("Wi-Fi off"), "");
            break;
        case "noInternet":
            if (e.mode === "flash") {
                const p = net._internetProps(e);
                net._flash("internet", p.leading.value, p.title, p.subtitle);
            } else if (e.update) {
                const p = net._internetProps(e);
                if (!p.actions)
                    p.actions = [];
                net.update("internet", p);
            } else {
                net.show("internet", net._internetProps(e));
            }
            break;
        case "internetEnd":
            if (e.restored)
                net.end("internet", { status: "success", dismissAfter: 3,
                                      final: { title: qsTr("Connected to the internet"), subtitle: "", actions: [] } });
            else
                net.end("internet", { dismissAfter: 0 });
            break;
        }
    }

    onActionInvoked: (id, actionId) => {
        const info = net.state.internet ? net.state.internet.info : null;
        if (id === net.activityId("internet") && actionId === "signin" && info && Net.portalUri(info.uri) !== "")
            Qt.openUrlExternally(Net.portalUri(info.uri));
    }

    onClosed: (id, reason) => {
        if (id === net.activityId("internet") && reason !== "ended" && reason !== "replaced")
            net.state = Net.internetClosed(net.state);
    }

    onOptionsChanged: if (net.present) net.refresh()
}
