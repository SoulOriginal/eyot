// SPDX-License-Identifier: GPL-3.0-or-later
//
// The removable-drives source without the bus: invented UDisks2 objects in (drives.mjs), model
// calls and UDisks2 method calls out (DrivesCore with a recording fake model and a scripted bus).

import QtQuick
import QtTest

import "../../qml/sources/devices"
import "../../qml/sources/devices/drives.mjs" as D
import "../../qml/logic/schema.mjs" as Schema

TestCase {
    id: test
    name: "DevicesDrives"

    readonly property string ud: "/org/freedesktop/UDisks2"
    readonly property string stick: ud + "/drives/Acme_Pocket_0001"
    readonly property string sdb: ud + "/block_devices/sdb"
    readonly property string sdb1: ud + "/block_devices/sdb1"

    property var objects: ({})
    property var opened: []
    property var busCalls: []
    // method → [error, values] answered by the fake bus; absent = success with no values.
    property var answers: ({})
    // Calls whose answer is held back until `release()`.
    property bool holdCalls: false
    property var held: []

    QtObject {
        id: fakeModel
        property var calls: []
        property string lastError: ""
        property var live: ({})
        function record(c) { calls = calls.concat([c]); }
        function show(props, caller) {
            record({ op: "show", id: props.id, props: props, caller: caller });
            const l = Object.assign({}, live);
            l[props.id] = true;
            live = l;
            return props.id;
        }
        function update(id, props, caller) {
            record({ op: "update", id: id, props: props, caller: caller });
            return !!live[id];
        }
        function end(id, options, caller) {
            record({ op: "end", id: id, options: options, caller: caller });
            const l = Object.assign({}, live);
            delete l[id];
            live = l;
            return true;
        }
        function flash(props, caller) { record({ op: "flash", props: props, caller: caller }); return "eyot.t-1"; }
        function list(caller) { return []; }
    }

    Component { id: coreComponent; DrivesCore {} }

    function settingsWith(fn) {
        const s = Schema.defaultSettings();
        if (fn)
            fn(s);
        return s;
    }

    function make(settings) {
        fakeModel.calls = [];
        fakeModel.live = ({});
        test.opened = [];
        test.busCalls = [];
        test.answers = ({});
        test.holdCalls = false;
        test.held = [];
        const o = createTemporaryObject(coreComponent, test, {
            model: fakeModel,
            settings: settings || settingsWith(),
            readObjects: () => test.objects,
            busCall: (path, iface, method, args, signature, callback) => {
                test.busCalls = test.busCalls.concat([{ path: path, iface: iface, method: method, args: args,
                                                        signature: signature }]);
                const a = test.answers[method] || [null, []];
                if (test.holdCalls)
                    test.held = test.held.concat([() => callback(a[0], a[1])]);
                else
                    callback(a[0], a[1]);
            },
            openUrl: url => { test.opened = test.opened.concat([url]); }
        });
        verify(o !== null);
        return o;
    }

    function release() {
        const h = test.held;
        test.held = [];
        for (const f of h)
            f();
    }

    function calls(op) {
        return fakeModel.calls.filter(c => c.op === op);
    }

    // ---- invented objects ---------------------------------------------------------------------

    function internalDisk() {
        const o = {};
        o[test.ud + "/drives/Acme_SSD_9"] = { "org.freedesktop.UDisks2.Drive": {
            Vendor: "Acme", Model: "SSD 9", Size: 512e9, Removable: false, MediaRemovable: false,
            MediaAvailable: true, ConnectionBus: "", CanPowerOff: false, Ejectable: false } };
        o[test.ud + "/block_devices/nvme0n1p2"] = {
            "org.freedesktop.UDisks2.Block": { Drive: test.ud + "/drives/Acme_SSD_9", IdLabel: "root",
                                                IdUsage: "filesystem", HintIgnore: false },
            "org.freedesktop.UDisks2.Filesystem": { MountPoints: ["/"] } };
        // A loop device (no drive) is never a removable drive.
        o[test.ud + "/block_devices/loop0"] = {
            "org.freedesktop.UDisks2.Block": { Drive: "/", IdUsage: "filesystem", HintIgnore: false },
            "org.freedesktop.UDisks2.Filesystem": { MountPoints: ["/var/lib/snap/core"] } };
        return o;
    }

    function withStick(base, options) {
        const opt = Object.assign({ mounted: false, label: "POCKET", size: 31.9e9 }, options || {});
        const o = Object.assign({}, base);
        o[test.stick] = { "org.freedesktop.UDisks2.Drive": {
            Vendor: "Acme", Model: "Pocket", Size: opt.size, Removable: true, MediaRemovable: true,
            MediaAvailable: true, ConnectionBus: "usb", CanPowerOff: true, Ejectable: true, Optical: false } };
        o[test.sdb] = { "org.freedesktop.UDisks2.Block": { Drive: test.stick, IdUsage: "", HintIgnore: false } };
        o[test.sdb1] = {
            "org.freedesktop.UDisks2.Block": { Drive: test.stick, IdLabel: opt.label, IdUsage: "filesystem",
                                                HintIgnore: false },
            "org.freedesktop.UDisks2.Filesystem": { MountPoints: opt.mounted ? ["/run/media/user/" + opt.label] : [] } };
        return o;
    }

    function withEncrypted(base, unlockedMounted) {
        const o = Object.assign({}, base);
        const drive = test.ud + "/drives/Acme_Vault_7";
        const part = test.ud + "/block_devices/sdc1";
        const clear = test.ud + "/block_devices/dm_2d0";
        o[drive] = { "org.freedesktop.UDisks2.Drive": {
            Vendor: "Acme", Model: "Vault", Size: 64e9, Removable: true, MediaRemovable: false,
            MediaAvailable: true, ConnectionBus: "usb", CanPowerOff: true, Ejectable: false } };
        o[part] = { "org.freedesktop.UDisks2.Block": { Drive: drive, IdUsage: "crypto", HintIgnore: false },
                    "org.freedesktop.UDisks2.Encrypted": { CleartextDevice: unlockedMounted ? clear : "/" } };
        if (unlockedMounted)
            o[clear] = { "org.freedesktop.UDisks2.Block": { Drive: "/", CryptoBackingDevice: part, IdLabel: "vault",
                                                            IdUsage: "filesystem", HintIgnore: false },
                         "org.freedesktop.UDisks2.Filesystem": { MountPoints: ["/run/media/user/vault"] } };
        return o;
    }

    // ---- drives.mjs ---------------------------------------------------------------------------

    function test_summarize_only_removable_drives_with_media() {
        compare(Object.keys(D.summarize(internalDisk())).length, 0);
        const s = D.summarize(withStick(internalDisk()));
        compare(Object.keys(s).length, 1);
        const d = s[test.stick];
        compare(d.label, "POCKET");
        compare(d.vendor, "Acme");
        compare(d.icon, "drive-removable-media-usb");
        compare(d.filesystems.length, 1);
        verify(d.filesystems[0].mountable);
        compare(d.mountPoints.length, 0);

        // A card reader without a card.
        const reader = {};
        reader[test.ud + "/drives/Card_Reader"] = { "org.freedesktop.UDisks2.Drive": {
            Removable: true, MediaRemovable: true, MediaAvailable: false, ConnectionBus: "usb" } };
        compare(Object.keys(D.summarize(reader)).length, 0);
        reader[test.ud + "/drives/Card_Reader"]["org.freedesktop.UDisks2.Drive"].MediaAvailable = true;
        reader[test.ud + "/drives/Card_Reader"]["org.freedesktop.UDisks2.Drive"].Media = "flash_sd";
        compare(D.summarize(reader)[test.ud + "/drives/Card_Reader"].icon, "media-flash-sd-mmc");

        // Every block hidden: not shown.
        const hidden = withStick({});
        hidden[test.sdb]["org.freedesktop.UDisks2.Block"].HintIgnore = true;
        hidden[test.sdb1]["org.freedesktop.UDisks2.Block"].HintIgnore = true;
        compare(Object.keys(D.summarize(hidden)).length, 0);
    }

    function test_summarize_encrypted_volume() {
        const s = D.summarize(withEncrypted({}, true));
        const d = s[test.ud + "/drives/Acme_Vault_7"];
        verify(d);
        compare(d.mountPoints.join(), "/run/media/user/vault");
        compare(d.label, "vault");
        compare(d.encrypted.length, 1);
        verify(d.encrypted[0].unlocked);
        compare(D.driveOfBlock(withEncrypted({}, true), test.ud + "/block_devices/dm_2d0"), test.ud + "/drives/Acme_Vault_7");
        const locked = D.summarize(withEncrypted({}, false))[test.ud + "/drives/Acme_Vault_7"];
        verify(!locked.encrypted[0].unlocked);
        compare(D.mountTarget(locked), "");
    }

    function test_diff_events() {
        const none = D.summarize(internalDisk());
        const plugged = D.summarize(withStick(internalDisk()));
        const mounted = D.summarize(withStick(internalDisk(), { mounted: true }));
        const relabelled = D.summarize(withStick(internalDisk(), { mounted: true, label: "TRIP" }));
        let e = D.diff(none, plugged);
        compare(e.length, 1);
        compare(e[0].type, "connected");
        e = D.diff(plugged, mounted);
        compare(e[0].type, "mounted");
        e = D.diff(mounted, relabelled);
        compare(e[0].type, "changed");
        e = D.diff(mounted, plugged);
        compare(e[0].type, "unmounted");
        e = D.diff(mounted, none);
        compare(e.length, 1);
        compare(e[0].type, "removed");
        compare(e[0].path, test.stick);
        compare(D.diff(plugged, plugged).length, 0);
    }

    function test_eject_plans() {
        let plan = D.ejectPlan(D.summarize(withStick({}, { mounted: true }))[test.stick]);
        compare(plan.map(s => s.method).join(), "Unmount,PowerOff");
        compare(plan[0].path, test.sdb1);
        compare(plan[0].interface, D.FILESYSTEM);
        compare(plan[1].path, test.stick);
        plan = D.ejectPlan(D.summarize(withEncrypted({}, true))[test.ud + "/drives/Acme_Vault_7"]);
        compare(plan.map(s => s.method).join(), "Unmount,Lock,PowerOff");
        compare(plan[1].path, test.ud + "/block_devices/sdc1");
        const optical = { path: "/x", filesystems: [], encrypted: [], canPowerOff: false, ejectable: true };
        compare(D.ejectPlan(optical).map(s => s.method).join(), "Eject");
        compare(D.ejectPlan({ path: "/x", filesystems: [], encrypted: [], canPowerOff: false, ejectable: false }).length, 0);
    }

    function test_errors() {
        compare(D.errorKind({ name: "org.freedesktop.UDisks2.Error.DeviceBusy", message: "" }), "busy");
        compare(D.errorKind({ name: "org.freedesktop.UDisks2.Error.Failed", message: "umount: target is busy." }), "busy");
        compare(D.errorKind({ name: "org.freedesktop.UDisks2.Error.NotAuthorizedDismissed" }), "cancelled");
        compare(D.errorKind({ name: "org.freedesktop.UDisks2.Error.NotAuthorizedCanObtain" }), "denied");
        compare(D.errorKind({ name: "org.freedesktop.DBus.Error.UnknownObject" }), "gone");
        compare(D.errorKind({ name: "org.freedesktop.UDisks2.Error.Failed", message: "I/O error" }), "failed");
        verify(D.harmless({ method: "Unmount" }, { name: "org.freedesktop.UDisks2.Error.NotMounted" }));
        verify(!D.harmless({ method: "Unmount" }, { name: "org.freedesktop.UDisks2.Error.Failed" }));
    }

    function test_helpers() {
        verify(/^d[0-9a-f]{8}$/.test(D.localIdOf(test.stick)));
        compare(D.localIdOf(test.stick), D.localIdOf(test.stick));
        verify(D.localIdOf(test.stick) !== D.localIdOf(test.sdb));
        compare(D.fileUrl("/run/media/user/My Files #2"), "file:///run/media/user/My%20Files%20%232");
        compare(JSON.stringify(D.sizeParts(31.9e9)), JSON.stringify({ value: "32", unit: "GB" }));
        compare(JSON.stringify(D.sizeParts(1.54e9)), JSON.stringify({ value: "1.5", unit: "GB" }));
        compare(JSON.stringify(D.sizeParts(512)), JSON.stringify({ value: "512", unit: "B" }));
    }

    // ---- DrivesCore ---------------------------------------------------------------------------

    function plugIn(core, options) {
        test.objects = withStick(internalDisk(), options);
        return core.flush();
    }

    function test_core_start_is_silent() {
        const c = make();
        c.flush();                                          // nothing known yet
        c.reset(withStick(internalDisk(), { mounted: true }));
        compare(fakeModel.calls.length, 0);
        verify(c.known);
    }

    function test_core_connect_mount_and_unplug() {
        const c = make();
        c.reset(internalDisk());
        plugIn(c);
        const shows = calls("show");
        compare(shows.length, 1);
        const id = "eyot.drives." + D.localIdOf(test.stick);
        compare(shows[0].props.id, id);
        compare(shows[0].caller, "builtin:drives");
        compare(shows[0].props.kind, "status");
        compare(shows[0].props.title, "POCKET");
        compare(shows[0].props.subtitle, "Not mounted · 32 GB");
        compare(shows[0].props.icon, "drive-removable-media-usb");
        compare(shows[0].props.actions.map(a => a.id).join(), "open,eject");
        compare(shows[0].props.timeout, D.SHOW_FOR);
        verify(!shows[0].props.sticky);

        test.objects = withStick(internalDisk(), { mounted: true });
        c.flush();
        const ups = calls("update");
        compare(ups.length, 1);
        compare(ups[0].id, id);
        compare(ups[0].props.subtitle, "Mounted · 32 GB");
        compare(ups[0].props.body, "/run/media/user/POCKET");

        // Pulled out without ejecting: the activity ends quietly.
        test.objects = internalDisk();
        c.flush();
        const ends = calls("end");
        compare(ends.length, 1);
        compare(ends[0].id, id);
        compare(ends[0].options.dismissAfter, 0);
        compare(Object.keys(c.shown).length, 0);
    }

    function test_core_mount_after_the_activity_left_shows_again() {
        const c = make();
        c.reset(internalDisk());
        plugIn(c);
        const id = calls("show")[0].props.id;
        c.closed(id, "expired");
        fakeModel.live = ({});
        compare(Object.keys(c.shown).length, 0);
        test.objects = withStick(internalDisk(), { mounted: true });
        c.flush();
        compare(calls("show").length, 2);
        compare(calls("show")[1].props.subtitle, "Mounted · 32 GB");
        // An unmount by someone else while nothing is shown says nothing.
        c.closed(id, "dismissed");
        test.objects = withStick(internalDisk());
        c.flush();
        compare(calls("show").length, 2);
        compare(calls("update").length, 0);
    }

    function test_core_without_label_uses_the_model() {
        const c = make();
        c.reset({});
        test.objects = withStick({}, { label: "" });
        c.flush();
        compare(calls("show")[0].props.title, "Acme Pocket");
    }

    function test_core_eject() {
        const c = make();
        c.reset(internalDisk());
        plugIn(c, { mounted: true });
        const id = calls("show")[0].props.id;
        test.holdCalls = true;
        c.actionInvoked(id, "eject");
        // Ejecting: the activity says so, keeps itself (sticky) and has no buttons.
        let u = calls("update");
        compare(u.length, 1);
        compare(u[0].props.subtitle, "Ejecting… · 32 GB");
        verify(u[0].props.sticky);
        verify(u[0].props.indeterminate);
        compare(u[0].props.actions.length, 0);
        compare(test.busCalls.length, 1);
        compare(test.busCalls[0].method, "Unmount");
        compare(test.busCalls[0].path, test.sdb1);
        compare(test.busCalls[0].iface, "org.freedesktop.UDisks2.Filesystem");
        compare(test.busCalls[0].signature, "a{sv}");
        // A second click while it runs does nothing.
        c.actionInvoked(id, "eject");
        compare(test.busCalls.length, 1);
        release();
        compare(test.busCalls.length, 2);
        compare(test.busCalls[1].method, "PowerOff");
        compare(test.busCalls[1].path, test.stick);
        // The drive goes away before the reply: the activity waits for it.
        test.objects = internalDisk();
        c.flush();
        compare(calls("end").length, 0);
        release();
        const ends = calls("end");
        compare(ends.length, 1);
        compare(ends[0].id, id);
        compare(ends[0].options.status, "success");
        compare(ends[0].options.final.title, "POCKET · safe to remove");
        compare(ends[0].options.final.subtitle, "32 GB");
        compare(ends[0].options.final.actions.length, 0);
        verify(ends[0].options.dismissAfter > 0);
        compare(Object.keys(c.shown).length, 0);
    }

    function test_core_eject_busy() {
        const c = make();
        c.reset(internalDisk());
        plugIn(c, { mounted: true });
        const id = calls("show")[0].props.id;
        test.answers = { Unmount: [{ name: "org.freedesktop.UDisks2.Error.DeviceBusy", message: "target is busy" }, []] };
        c.actionInvoked(id, "eject");
        compare(test.busCalls.length, 1);
        const u = calls("update");
        const last = u[u.length - 1];
        compare(last.props.subtitle, "In use — close what uses it and try again · 32 GB");
        verify(last.props.alert);
        verify(!last.props.sticky);
        compare(last.props.actions.map(a => a.id).join(), "open,eject");
        compare(calls("end").length, 0);
        // Tried again after closing the files: the message goes with the next step.
        test.answers = ({});
        c.actionInvoked(id, "eject");
        compare(calls("end").length, 1);
    }

    function test_core_eject_cancelled_and_failed() {
        const c = make();
        c.reset(internalDisk());
        plugIn(c, { mounted: true });
        const id = calls("show")[0].props.id;
        test.answers = { Unmount: [{ name: "org.freedesktop.UDisks2.Error.NotAuthorizedDismissed", message: "" }, []] };
        c.actionInvoked(id, "eject");
        let u = calls("update");
        compare(u[u.length - 1].props.subtitle, "Mounted · 32 GB");
        verify(!u[u.length - 1].props.alert);
        test.answers = { Unmount: [{ name: "org.freedesktop.UDisks2.Error.Failed", message: "Error unmounting: I/O error" }, []] };
        c.actionInvoked(id, "eject");
        u = calls("update");
        compare(u[u.length - 1].props.subtitle, "Could not eject · 32 GB");
        compare(u[u.length - 1].props.body, "Error unmounting: I/O error");
        // Power-off refused after a clean unmount: safe anyway.
        test.answers = { PowerOff: [{ name: "org.freedesktop.UDisks2.Error.Failed", message: "not supported" }, []] };
        c.actionInvoked(id, "eject");
        compare(calls("end").length, 1);
        compare(calls("end")[0].options.final.title, "POCKET · safe to remove");
    }

    function test_core_eject_after_dismiss_still_runs() {
        const c = make();
        c.reset(internalDisk());
        plugIn(c, { mounted: true });
        const id = calls("show")[0].props.id;
        test.holdCalls = true;
        c.actionInvoked(id, "eject");
        c.closed(id, "dismissed");
        fakeModel.live = ({});
        release();
        release();
        compare(test.busCalls.map(b => b.method).join(), "Unmount,PowerOff");
        compare(calls("end").length, 0);                 // nothing left to tell
    }

    function test_core_open() {
        const c = make();
        c.reset(internalDisk());
        plugIn(c, { mounted: true, label: "My Files" });
        const id = calls("show")[0].props.id;
        c.actionInvoked(id, "open");
        compare(test.opened.join(), "file:///run/media/user/My%20Files");
        compare(test.busCalls.length, 0);
    }

    function test_core_open_mounts_first() {
        const c = make();
        c.reset(internalDisk());
        plugIn(c);
        const id = calls("show")[0].props.id;
        test.answers = { Mount: [null, ["/run/media/user/POCKET"]] };
        test.holdCalls = true;
        c.actionInvoked(id, "open");
        compare(test.busCalls.length, 1);
        compare(test.busCalls[0].method, "Mount");
        compare(test.busCalls[0].path, test.sdb1);
        compare(calls("update")[0].props.subtitle, "Opening… · 32 GB");
        release();
        compare(test.opened.join(), "file:///run/media/user/POCKET");
        const u = calls("update");
        compare(u[u.length - 1].props.actions.length, 2);
        // Refused: says so.
        test.holdCalls = false;
        test.opened = [];
        test.answers = { Mount: [{ name: "org.freedesktop.UDisks2.Error.NotAuthorized", message: "" }, []] };
        c.actionInvoked(id, "open");
        compare(test.opened.length, 0);
        const v = calls("update");
        compare(v[v.length - 1].props.subtitle, "Not allowed · 32 GB");
    }

    function test_core_encrypted_locked_has_no_open() {
        const c = make();
        c.reset({});
        test.objects = withEncrypted({}, false);
        c.flush();
        const p = calls("show")[0].props;
        compare(p.title, "Acme Vault");
        compare(p.subtitle, "Encrypted · 64 GB");
        compare(p.actions.map(a => a.id).join(), "eject");
    }

    function test_core_replaced_keeps_the_new_activity() {
        const c = make();
        c.reset(internalDisk());
        plugIn(c, { mounted: true });
        const id = calls("show")[0].props.id;
        c.actionInvoked(id, "eject");
        compare(calls("end").length, 1);
        test.objects = internalDisk();
        c.flush();
        // Plugged in again while "Safe to remove" is still shown: the model replaces it.
        plugIn(c);
        c.closed(id, "replaced");
        verify(c.shown[test.stick] !== undefined);
    }

    function test_core_service_gone_ends_activities() {
        const c = make();
        c.reset(internalDisk());
        plugIn(c);
        c.reset({});
        compare(calls("end").length, 1);
        verify(c.known);
    }

    function test_core_settles_bursts() {
        const c = make();
        c.settleMs = 30;
        c.reset(internalDisk());
        test.objects = withStick(internalDisk());
        c.touch();
        c.touch();
        compare(calls("show").length, 0);
        tryCompare(c.settleTimer, "running", false, 1000);
        compare(calls("show").length, 1);
    }

    function test_core_timeout_override_and_off() {
        const c = make(settingsWith(s => { s.sources.drives.timeout = 0; }));
        c.reset(internalDisk());
        plugIn(c);
        compare(calls("show")[0].props.timeout, 0);
    }
}
