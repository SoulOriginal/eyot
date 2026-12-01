// SPDX-License-Identifier: GPL-3.0-or-later
//
// Network rules over invented NetworkManager readings: silent start-up, Wi-Fi
// and wired connections coming and going (with the settle window, network switches and quick
// reconnects), the cable, airplane mode and the Wi-Fi switch, VPNs and their failures, the
// "no internet" activity (grace, captive portal, dismissal, modes), sleep and the manager
// leaving the bus. Connections that are not ours are ignored.

import QtQuick
import QtTest

import "../../qml/sources/network/network.mjs" as Net

TestCase {
    id: test
    name: "NetworkLogic"

    readonly property string pre: "/org/freedesktop/NetworkManager/ActiveConnection/"

    function mgr(extra) {
        return Object.assign({
            State: 70, Connectivity: 4, NetworkingEnabled: true,
            WirelessEnabled: true, WirelessHardwareEnabled: true, WwanEnabled: true, WwanHardwareEnabled: true,
            RadioFlags: 1, ActiveConnections: [], PrimaryConnection: "/",
            ConnectivityCheckUri: "http://check.example.org/online.txt"
        }, extra || {});
    }

    function ac(type, state, extra) {
        return Object.assign({ known: true, Id: "Connection", Uuid: "u-" + type, Type: type, State: state,
                               StateFlags: 0 }, extra || {});
    }

    function wifi(state, extra) {
        return ac("802-11-wireless", state, Object.assign({ Id: "Harbour", Uuid: "u-harbour", apState: "done",
                                                            ssid: "Harbour", strength: 72 }, extra || {}));
    }

    function wired(state, extra) {
        return ac("802-3-ethernet", state, Object.assign({ Id: "Wired connection 1", Uuid: "u-wired",
                                                           carrier: true, speed: 1000 }, extra || {}));
    }

    function vpn(state, extra) {
        return ac("vpn", state, Object.assign({ Id: "Office", Uuid: "u-office" }, extra || {}));
    }

    // A driver: feeds snapshots at given times and collects the events.
    function driver(options) {
        return {
            s: Net.initialState(),
            now: 1000000,
            options: options || {},
            events: [],
            last: null,
            feed: function (m, conns, present) {
                const paths = Object.keys(conns || {});
                const man = m === null ? null : Object.assign({}, m);
                if (man && (!man.ActiveConnections || man.ActiveConnections.length === 0) && paths.length > 0)
                    man.ActiveConnections = paths;
                this.last = Net.update(this.s, { present: present !== false, manager: man, connections: conns || {} },
                                       this.now, this.options);
                this.s = this.last.state;
                for (const e of this.last.events) this.events.push(e);
                return this.last.events;
            },
            wait: function (ms) {
                this.now += ms;
                this.last = Net.tick(this.s, this.now, this.options);
                this.s = this.last.state;
                for (const e of this.last.events) this.events.push(e);
                return this.last.events;
            },
            types: function () { return this.events.map(e => e.type); },
            clear: function () { this.events = []; }
        };
    }

    function conns(list) {
        const out = {};
        for (let i = 0; i < list.length; i++)
            out[test.pre + list[i][0]] = list[i][1];
        return out;
    }

    // ---- helpers -----------------------------------------------------------------------

    function test_kinds() {
        compare(Net.kindOf("802-11-wireless"), "wifi");
        compare(Net.kindOf("802-3-ethernet"), "wired");
        compare(Net.kindOf("vpn"), "vpn");
        compare(Net.kindOf("wireguard"), "vpn");
        compare(Net.kindOf("bridge"), "");
        compare(Net.kindOf("loopback"), "");
        compare(Net.kindOf("tun"), "");
        compare(Net.kindOf(undefined), "");
    }

    function test_ssid_decoding() {
        compare(Net.decodeSsid([72, 97, 114, 98, 111, 117, 114]), "Harbour");
        compare(Net.decodeSsid([0xd0, 0x94, 0xd0, 0xbe, 0xd0, 0xbc]), "Дом");          // UTF-8
        compare(Net.decodeSsid([0x43, 0x61, 0x66, 0xe9]), "Café");                // Latin-1 fallback
        compare(Net.decodeSsid([0x41, 0x0a, 0x42]), "A B");                            // control → space
        compare(Net.decodeSsid([0xf0, 0x9f, 0x8c, 0x8a]), "\u{1F30A}");
        compare(Net.decodeSsid([0xe2, 0x82]), "â");                                      // cut sequence → Latin-1
        const buf = new ArrayBuffer(3);
        const v = new Uint8Array(buf);
        v[0] = 0x4e; v[1] = 0x65; v[2] = 0x74;
        compare(Net.decodeSsid(buf), "Net");
        compare(Net.decodeSsid("Plain"), "Plain");
        compare(Net.decodeSsid(null), "");
        compare(Net.decodeSsid(new Array(40).fill(65)).length, 32);                     // SSIDs are ≤ 32 bytes
    }

    function test_icons_and_texts() {
        compare(Net.wifiIcon(95), "network-wireless-signal-excellent");
        compare(Net.wifiIcon(60), "network-wireless-signal-good");
        compare(Net.wifiIcon(40), "network-wireless-signal-ok");
        compare(Net.wifiIcon(10), "network-wireless-signal-weak");
        compare(Net.wifiIcon(2), "network-wireless-signal-none");
        compare(Net.wifiIcon(-1), "network-wireless-signal-good");
        compare(Net.speedText(100), "100 Mb/s");
        compare(Net.speedText(1000), "1 Gb/s");
        compare(Net.speedText(2500), "2.5 Gb/s");
        compare(Net.speedText(0), "");
        compare(Net.speedText(undefined), "");
    }

    function test_portal_uri() {
        compare(Net.portalUri("http://check.example.org/online.txt"), "http://check.example.org/online.txt");
        compare(Net.portalUri("https://portal.example.net/"), "https://portal.example.net/");
        compare(Net.portalUri("file:///etc/passwd"), "");
        compare(Net.portalUri("javascript:alert(1)"), "");
        compare(Net.portalUri("http://user:pw@example.org/"), "");
        compare(Net.portalUri("http://exa mple.org/"), "");
        compare(Net.portalUri(""), "");
        compare(Net.portalUri(42), "");
    }

    function test_radios() {
        compare(Net.radiosOf(mgr()), { airplane: false, wifi: true, wlan: true });
        compare(Net.radiosOf(mgr({ WirelessEnabled: false })), { airplane: false, wifi: false, wlan: true });
        compare(Net.radiosOf(mgr({ WirelessEnabled: false, WwanEnabled: false })).airplane, true);
        compare(Net.radiosOf(mgr({ WirelessHardwareEnabled: false })).airplane, true);      // the switch
        // No Wi-Fi hardware: the hardware flag means nothing; no RadioFlags (old daemon): assume Wi-Fi.
        compare(Net.radiosOf(mgr({ RadioFlags: 0, WirelessHardwareEnabled: false })).airplane, false);
        compare(Net.radiosOf(mgr({ RadioFlags: undefined })).wlan, true);
    }

    // ---- start-up ----------------------------------------------------------------------

    function test_startup_is_silent() {
        const d = driver();
        const c = conns([["1", wired(2)], ["2", wifi(2)], ["3", vpn(2)]]);
        d.feed(mgr({ PrimaryConnection: test.pre + "1" }), c);
        compare(d.events.length, 0);
        compare(d.last.status, { airplane: false, vpn: true, wifi: true, wired: true, limited: false });
        compare(d.last.wakeAt, 0);
    }

    function test_startup_properties_arrive_later() {
        // The manager is read first; a connection's properties come after: still the start.
        const d = driver();
        const m = mgr({ ActiveConnections: [test.pre + "1"] });
        d.feed(m, { [test.pre + "1"]: { known: false } });
        d.feed(m, conns([["1", wifi(2)]]));
        compare(d.events.length, 0);
        verify(d.last.status.wifi);
    }

    function test_connecting_at_startup_is_news() {
        const d = driver();
        d.feed(mgr(), conns([["1", wifi(1)]]));
        d.feed(mgr(), conns([["1", wifi(2)]]));
        compare(d.types(), ["wifiConnected"]);
    }

    function test_no_internet_at_startup_shows_at_once() {
        const d = driver();
        d.feed(mgr({ State: 60, Connectivity: 3, PrimaryConnection: test.pre + "1" }), conns([["1", wifi(2)]]));
        compare(d.types(), ["noInternet"]);
        compare(d.events[0].update, false);
        compare(d.events[0].mode, "activity");
        compare(d.events[0].name, "Harbour");
        compare(d.events[0].kind, "wifi");
        compare(d.events[0].portal, false);
        compare(d.events[0].uri, "");
        // a flash would be old news at start-up
        const f = driver({ noInternet: "flash" });
        f.feed(mgr({ State: 60, Connectivity: 3 }), conns([["1", wifi(2)]]));
        compare(f.events.length, 0);
    }

    // ---- Wi-Fi -------------------------------------------------------------------------

    function test_wifi_connects_with_name_and_strength() {
        const d = driver();
        d.feed(mgr(), {});
        d.feed(mgr(), conns([["4", wifi(1, { apState: "pending", ssid: undefined, strength: undefined })]]));
        d.feed(mgr(), conns([["4", wifi(2, { apState: "pending", ssid: undefined, strength: undefined })]]));
        compare(d.events.length, 0);                       // waits for the access point
        d.feed(mgr(), conns([["4", wifi(2, { ssid: "Harbour \u{1F30A}", strength: 64 })]]));
        compare(d.types(), ["wifiConnected"]);
        compare(d.events[0].name, "Harbour \u{1F30A}");
        compare(d.events[0].strength, 64);
        // nothing more while it stays up
        d.feed(mgr(), conns([["4", wifi(2, { ssid: "Harbour \u{1F30A}", strength: 30 })]]));
        compare(d.events.length, 1);
    }

    function test_wifi_without_access_point_uses_connection_name() {
        const d = driver();
        d.feed(mgr(), {});
        d.feed(mgr(), conns([["4", wifi(2, { ssid: undefined, strength: undefined, Id: "Harbour 5G" })]]));
        compare(d.events[0].name, "Harbour 5G");
        compare(d.events[0].strength, -1);
    }

    function test_wifi_loss_settles() {
        const d = driver();
        d.feed(mgr(), conns([["1", wifi(2)]]));
        d.feed(mgr(), conns([["1", wifi(3)]]));                    // deactivating
        d.feed(mgr(), {});                                          // gone
        compare(d.events.length, 0);
        verify(d.last.wakeAt > d.now);
        compare(d.last.wakeAt, d.now + Net.LOSS_SETTLE);
        d.wait(Net.LOSS_SETTLE - 1);
        compare(d.events.length, 0);
        d.wait(1);
        compare(d.types(), ["wifiLost"]);
        compare(d.events[0].user, false);
        compare(d.events[0].name, "Harbour");
        compare(d.last.wakeAt, 0);
        compare(d.last.status.wifi, false);
    }

    function test_wifi_disconnected_by_the_user() {
        const d = driver();
        d.feed(mgr(), conns([["1", wifi(2)]]));
        d.feed(mgr(), conns([["1", wifi(4, { reason: Net.AC_REASON.userDisconnected })]]));
        d.feed(mgr(), {});
        d.wait(Net.LOSS_SETTLE);
        compare(d.types(), ["wifiLost"]);
        compare(d.events[0].user, true);
    }

    function test_switching_networks_tells_only_the_new_one() {
        const d = driver();
        d.feed(mgr(), conns([["1", wifi(2)]]));
        const other = wifi(1, { Id: "Pier", Uuid: "u-pier", ssid: "Pier", strength: 50 });
        d.feed(mgr(), conns([["1", wifi(3)], ["2", other]]));
        d.feed(mgr(), conns([["2", other]]));
        d.wait(Net.LOSS_SETTLE);
        compare(d.events.length, 0);
        d.feed(mgr(), conns([["2", Object.assign({}, other, { State: 2 })]]));
        compare(d.types(), ["wifiConnected"]);
        compare(d.events[0].name, "Pier");
    }

    function test_quick_reconnect_is_not_news() {
        const d = driver();
        d.feed(mgr(), conns([["1", wifi(2)]]));
        d.feed(mgr(), {});
        d.wait(300);
        d.feed(mgr(), conns([["5", wifi(1)]]));
        d.feed(mgr(), conns([["5", wifi(2)]]));
        d.wait(Net.LOSS_SETTLE);
        compare(d.events.length, 0);
    }

    function test_reconnect_after_a_told_loss_is_news() {
        const d = driver();
        d.feed(mgr(), conns([["1", wifi(2)]]));
        d.feed(mgr(), {});
        d.wait(Net.LOSS_SETTLE);
        d.wait(20000);
        d.feed(mgr(), conns([["6", wifi(2)]]));
        compare(d.types(), ["wifiLost", "wifiConnected"]);
    }

    // ---- radios ------------------------------------------------------------------------

    function test_airplane_mode_is_one_event() {
        const d = driver();
        d.feed(mgr(), conns([["1", wifi(2)]]));
        d.feed(mgr({ WirelessEnabled: false }), conns([["1", wifi(3)]]));
        d.wait(100);
        d.feed(mgr({ WirelessEnabled: false, WwanEnabled: false }), {});
        d.wait(Net.LOSS_SETTLE + Net.RADIO_SETTLE);
        compare(d.types(), ["airplane"]);
        compare(d.events[0].on, true);
        compare(d.last.status.airplane, true);
        d.clear();
        // off again: Wi-Fi first, then mobile
        d.feed(mgr({ WirelessEnabled: true, WwanEnabled: false }), {});
        d.wait(50);
        d.feed(mgr(), {});
        d.wait(Net.RADIO_SETTLE);
        compare(d.types(), ["airplane"]);
        compare(d.events[0].on, false);
        d.clear();
        // off again: mobile first (airplane already ends there), then Wi-Fi: still one event
        d.feed(mgr({ WirelessEnabled: false, WwanEnabled: false }), {});
        d.wait(Net.RADIO_SETTLE);
        d.clear();
        d.feed(mgr({ WirelessEnabled: false, WwanEnabled: true }), {});
        d.wait(50);
        d.feed(mgr(), {});
        d.wait(Net.RADIO_SETTLE);
        compare(d.types(), ["airplane"]);
        compare(d.events[0].on, false);
    }

    function test_wifi_switch() {
        const d = driver();
        d.feed(mgr(), conns([["1", wifi(2)]]));
        d.feed(mgr({ WirelessEnabled: false }), {});
        d.wait(Net.LOSS_SETTLE);
        compare(d.types(), ["wifiRadio"]);                 // the lost connection is not told
        compare(d.events[0].on, false);
        d.clear();
        d.feed(mgr(), {});
        d.wait(Net.RADIO_SETTLE);
        compare(d.types(), ["wifiRadio"]);
        compare(d.events[0].on, true);
        d.clear();
        // off and on again within the settle window: nothing
        d.feed(mgr({ WirelessEnabled: false }), {});
        d.wait(100);
        d.feed(mgr(), {});
        d.wait(Net.RADIO_SETTLE);
        compare(d.events.length, 0);
    }

    function test_hardware_switch_is_airplane_mode() {
        const d = driver();
        d.feed(mgr(), {});
        d.feed(mgr({ WirelessHardwareEnabled: false }), {});
        d.wait(Net.RADIO_SETTLE);
        compare(d.types(), ["airplane"]);
    }

    function test_no_wifi_hardware_no_wifi_switch_events() {
        const d = driver();
        d.feed(mgr({ RadioFlags: 0 }), {});
        d.feed(mgr({ RadioFlags: 0, WirelessEnabled: false }), {});
        d.wait(Net.RADIO_SETTLE);
        compare(d.events.length, 0);
    }

    // ---- wired -------------------------------------------------------------------------

    function test_wired_connects_with_speed() {
        const d = driver();
        d.feed(mgr(), {});
        d.feed(mgr(), conns([["2", wired(1)]]));
        d.feed(mgr(), conns([["2", wired(2)]]));
        compare(d.types(), ["wiredConnected"]);
        compare(d.events[0].speed, 1000);
        compare(d.events[0].name, "Wired connection 1");
    }

    function test_cable_unplugged_is_told_before_the_deactivation() {
        const d = driver();
        d.feed(mgr(), conns([["2", wired(2)]]));
        d.feed(mgr(), conns([["2", wired(2, { carrier: false })]]));
        d.wait(Net.LOSS_SETTLE);
        compare(d.types(), ["wiredLost"]);
        compare(d.events[0].unplugged, true);
        compare(d.last.status.wired, false);
        // NetworkManager gives up a few seconds later: nothing more
        d.wait(5000);
        d.feed(mgr(), conns([["2", wired(3, { carrier: false })]]));
        d.feed(mgr(), {});
        d.wait(Net.LOSS_SETTLE);
        compare(d.events.length, 1);
    }

    function test_cable_back_in_time() {
        const d = driver();
        d.feed(mgr(), conns([["2", wired(2)]]));
        d.feed(mgr(), conns([["2", wired(2, { carrier: false })]]));
        d.wait(200);
        d.feed(mgr(), conns([["2", wired(2, { carrier: true })]]));
        d.wait(Net.LOSS_SETTLE);
        compare(d.events.length, 0);
        // later: told, and told back
        d.feed(mgr(), conns([["2", wired(2, { carrier: false })]]));
        d.wait(Net.LOSS_SETTLE);
        d.feed(mgr(), conns([["2", wired(2, { carrier: true })]]));
        compare(d.types(), ["wiredLost", "wiredConnected"]);
    }

    function test_wired_disconnected_by_the_user() {
        const d = driver();
        d.feed(mgr(), conns([["2", wired(2)]]));
        d.feed(mgr(), conns([["2", wired(4, { reason: Net.AC_REASON.userDisconnected })]]));
        d.wait(Net.LOSS_SETTLE);
        compare(d.types(), ["wiredLost"]);
        compare(d.events[0].unplugged, false);
        compare(d.events[0].user, true);
    }

    // ---- VPN ---------------------------------------------------------------------------

    function test_vpn_on_and_off() {
        const d = driver();
        d.feed(mgr(), conns([["1", wired(2)]]));
        d.feed(mgr(), conns([["1", wired(2)], ["7", vpn(1)]]));
        d.feed(mgr(), conns([["1", wired(2)], ["7", vpn(2)]]));
        compare(d.types(), ["vpnConnected"]);
        compare(d.events[0].name, "Office");
        verify(d.last.status.vpn);
        d.feed(mgr(), conns([["1", wired(2)]]));
        d.wait(Net.LOSS_SETTLE);
        compare(d.types(), ["vpnConnected", "vpnDisconnected"]);
        verify(!d.last.status.vpn);
        // WireGuard profiles of NetworkManager are VPNs too
        d.clear();
        d.feed(mgr(), conns([["1", wired(2)], ["8", ac("wireguard", 2, { Id: "Tunnel" })]]));
        compare(d.types(), ["vpnConnected"]);
        compare(d.events[0].name, "Tunnel");
    }

    function test_vpn_failures() {
        const reasons = [[Net.AC_REASON.noSecrets, "secrets"], [Net.AC_REASON.loginFailed, "login"],
                         [Net.AC_REASON.connectTimeout, "timeout"], [Net.AC_REASON.serviceStartFailed, "failed"]];
        for (const r of reasons) {
            const d = driver();
            d.feed(mgr(), {});
            d.feed(mgr(), conns([["7", vpn(1)]]));
            d.feed(mgr(), conns([["7", vpn(4, { reason: r[0] })]]));
            d.feed(mgr(), {});
            d.wait(Net.LOSS_SETTLE);
            compare(d.types(), ["vpnFailed"], r[1]);
            compare(d.events[0].why, r[1]);
        }
        // the reason may come after the state: told once, when it is known
        const late = driver();
        late.feed(mgr(), {});
        late.feed(mgr(), conns([["7", vpn(4)]]));
        compare(late.events.length, 0);
        late.feed(mgr(), conns([["7", vpn(4, { reason: Net.AC_REASON.loginFailed })]]));
        late.feed(mgr(), {});
        compare(late.types(), ["vpnFailed"]);
        // cancelled by the user: nothing
        const user = driver();
        user.feed(mgr(), {});
        user.feed(mgr(), conns([["7", vpn(1)]]));
        user.feed(mgr(), conns([["7", vpn(4, { reason: Net.AC_REASON.userDisconnected })]]));
        user.feed(mgr(), {});
        user.wait(Net.LOSS_SETTLE);
        compare(user.events.length, 0);
    }

    function test_connections_that_are_not_ours() {
        const d = driver();
        d.feed(mgr(), {});
        const external = Net.AC_FLAG_EXTERNAL | 0x4;
        d.feed(mgr(), conns([
            ["10", ac("bridge", 2, { Id: "br0" })],
            ["11", ac("802-3-ethernet", 2, { Id: "veth0", StateFlags: external })],
            ["12", ac("tun", 2, { Id: "tun0" })],
            ["13", ac("wireguard", 2, { Id: "wg0", StateFlags: external })],
            ["14", ac("loopback", 2, { Id: "lo" })]
        ]));
        d.feed(mgr(), {});
        d.wait(Net.LOSS_SETTLE);
        compare(d.events.length, 0);
        compare(d.last.status.vpn, false);
        compare(d.last.status.wired, false);
    }

    // ---- no internet -------------------------------------------------------------------

    function test_no_internet_grace_and_return() {
        const d = driver();
        const c = conns([["1", wifi(2)]]);
        d.feed(mgr({ PrimaryConnection: test.pre + "1" }), c);
        d.feed(mgr({ State: 60, Connectivity: 3, PrimaryConnection: test.pre + "1" }), c);
        compare(d.events.length, 0);
        compare(d.last.wakeAt, d.now + Net.INTERNET_GRACE);
        d.wait(Net.INTERNET_GRACE - 1);
        compare(d.events.length, 0);
        d.wait(1);
        compare(d.types(), ["noInternet"]);
        verify(d.last.status.limited);
        // portal now: updated in place, with the check address for "Sign in"
        d.feed(mgr({ State: 60, Connectivity: 2, PrimaryConnection: test.pre + "1" }), c);
        compare(d.types(), ["noInternet", "noInternet"]);
        compare(d.events[1].update, true);
        compare(d.events[1].portal, true);
        compare(d.events[1].uri, "http://check.example.org/online.txt");
        d.feed(mgr({ State: 70, Connectivity: 4, PrimaryConnection: test.pre + "1" }), c);
        compare(d.types(), ["noInternet", "noInternet", "internetEnd"]);
        compare(d.events[2].restored, true);
        verify(!d.last.status.limited);
    }

    function test_no_internet_blip_is_not_shown() {
        const d = driver();
        const c = conns([["1", wired(2)]]);
        d.feed(mgr(), c);
        d.feed(mgr({ State: 60, Connectivity: 3 }), c);
        d.wait(1000);
        d.feed(mgr(), c);
        d.wait(Net.INTERNET_GRACE);
        compare(d.events.length, 0);
        compare(d.last.wakeAt, 0);
    }

    function test_no_internet_ends_quietly_when_disconnected() {
        const d = driver();
        d.feed(mgr({ State: 60, Connectivity: 3 }), conns([["1", wifi(2)]]));
        d.feed(mgr({ State: 20, Connectivity: 1 }), {});
        compare(d.types(), ["noInternet", "internetEnd"]);
        compare(d.events[1].restored, false);
    }

    function test_no_internet_dismissed_stays_hidden() {
        const d = driver();
        const c = conns([["1", wifi(2)]]);
        d.feed(mgr({ State: 60, Connectivity: 3 }), c);
        d.s = Net.internetClosed(d.s);
        d.feed(mgr({ State: 60, Connectivity: 2 }), c);
        d.wait(Net.INTERNET_GRACE);
        compare(d.types(), ["noInternet"]);
        // a new episode shows again
        d.feed(mgr(), c);
        d.feed(mgr({ State: 60, Connectivity: 3 }), c);
        d.wait(Net.INTERNET_GRACE);
        compare(d.types(), ["noInternet", "noInternet"]);
    }

    function test_no_internet_modes() {
        const f = driver({ noInternet: "flash" });
        const c = conns([["1", wifi(2)]]);
        f.feed(mgr(), c);
        f.feed(mgr({ State: 60, Connectivity: 3 }), c);
        f.wait(Net.INTERNET_GRACE);
        compare(f.types(), ["noInternet"]);
        compare(f.events[0].mode, "flash");
        f.feed(mgr({ State: 60, Connectivity: 2 }), c);       // once per episode
        f.feed(mgr(), c);
        compare(f.types(), ["noInternet"]);                     // nothing to end
        const off = driver({ noInternet: "off" });
        off.feed(mgr({ State: 60, Connectivity: 3 }), c);
        off.wait(Net.INTERNET_GRACE);
        compare(off.events.length, 0);
        // turned off while shown: ended
        const d = driver();
        d.feed(mgr({ State: 60, Connectivity: 3 }), c);
        d.options = { noInternet: "off" };
        d.feed(mgr({ State: 60, Connectivity: 3 }), c);
        compare(d.types(), ["noInternet", "internetEnd"]);
    }

    function test_unknown_connectivity_is_not_no_internet() {
        const d = driver();
        d.feed(mgr({ State: 60, Connectivity: 0 }), conns([["1", wired(2)]]));
        d.wait(Net.INTERNET_GRACE);
        compare(d.events.length, 0);
    }

    // ---- sleep and the manager going away ------------------------------------------------

    function test_sleep_and_wake_are_quiet() {
        const d = driver();
        d.feed(mgr(), conns([["1", wifi(2)], ["7", vpn(2)]]));
        d.feed(mgr({ State: 10 }), conns([["1", wifi(3)]]));
        d.feed(mgr({ State: 10, Connectivity: 1 }), {});
        d.wait(Net.LOSS_SETTLE);
        compare(d.events.length, 0);
        d.wait(3600000);                                       // asleep for an hour
        d.feed(mgr({ State: 20, Connectivity: 1 }), {});
        d.wait(5000);
        d.feed(mgr(), conns([["9", wifi(2)]]));               // the same network back
        compare(d.events.length, 0);
        // another network after wake-up is news
        d.feed(mgr(), conns([["9", wifi(2)], ["10", vpn(2, { Uuid: "u-other", Id: "Other" })]]));
        compare(d.types(), ["vpnConnected"]);
    }

    function test_loss_just_before_sleep_counts_as_before_sleep() {
        const d = driver();
        d.feed(mgr(), conns([["1", wifi(2)]]));
        d.feed(mgr(), {});                                     // lost, then the daemon says asleep
        d.wait(100);
        d.feed(mgr({ State: 10, Connectivity: 1 }), {});
        d.wait(Net.LOSS_SETTLE);
        d.wait(600000);
        d.feed(mgr({ State: 20 }), {});
        d.wait(8000);
        d.feed(mgr(), conns([["9", wifi(2)]]));
        compare(d.events.length, 0);
        // after the quiet window, a reconnect is news again
        d.feed(mgr(), {});
        d.wait(Net.LOSS_SETTLE);
        d.wait(Net.QUIET_AFTER_WAKE);
        d.feed(mgr(), conns([["11", wifi(2)]]));
        compare(d.types(), ["wifiLost", "wifiConnected"]);
    }

    function test_networking_off_is_like_sleep() {
        const d = driver();
        d.feed(mgr(), conns([["2", wired(2)]]));
        d.feed(mgr({ NetworkingEnabled: false, State: 20 }), {});
        d.wait(Net.LOSS_SETTLE);
        compare(d.events.length, 0);
    }

    function test_manager_leaves_and_comes_back() {
        const d = driver();
        d.feed(mgr({ State: 60, Connectivity: 3 }), conns([["1", wifi(2)]]));
        compare(d.types(), ["noInternet"]);
        d.feed(null, {}, false);
        compare(d.types(), ["noInternet", "internetEnd"]);
        compare(d.last.status, null);
        verify(!d.s.baseline);
        // back: a new start, silent (an ongoing state shows again)
        d.clear();
        d.feed(mgr(), conns([["1", wifi(2)], ["2", vpn(2)]]));
        compare(d.events.length, 0);
    }

    function test_manager_present_but_not_read_yet() {
        const d = driver();
        d.feed({}, {});
        compare(d.events.length, 0);
        verify(!d.s.baseline);
        d.feed(mgr(), conns([["1", wifi(2)]]));
        compare(d.events.length, 0);
    }

    // ---- options -----------------------------------------------------------------------

    function test_options_filter_events() {
        const d = driver({ wifi: false, wired: false, vpn: false, airplane: false });
        d.feed(mgr(), {});
        d.feed(mgr(), conns([["1", wifi(2)], ["2", wired(2)], ["3", vpn(2)]]));
        d.feed(mgr({ WirelessEnabled: false, WwanEnabled: false }), {});
        d.wait(Net.LOSS_SETTLE);
        compare(d.events.length, 0);
        compare(Net.optionsOf({ noInternet: "nonsense" }).noInternet, "activity");
        compare(Net.optionsOf(null), { wifi: true, wired: true, vpn: true, airplane: true, noInternet: "activity" });
    }

    function test_state_is_not_shared() {
        const s0 = Net.initialState();
        const r = Net.update(s0, { present: true, manager: mgr(), connections: conns([["1", wifi(2)]]) }, 5, {});
        compare(Object.keys(s0.conns).length, 0);
        verify(r.state !== s0);
    }
}
