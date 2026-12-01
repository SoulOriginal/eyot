// SPDX-License-Identifier: GPL-3.0-or-later
//
// Plasma Vault, without the bus: Vault.qml feeds the kded module's records in.
//   any vault open → ongoing `status` `eyot.vault.open`, priority high, sticky: a lock, the vault's
//                    name or "N vaults open", the card lists them with Close / Open folder
//   opened, closed → flash `status` (sources.vault.flash)
// The state found at start-up (or when kded comes back) is taken without flashes.

import QtQuick
import ".."
import "vault.mjs" as V

EyotSource {
    id: vault

    sourceId: "vault"

    property var vaults: ({})          // device → info (vault.mjs readInfo)
    property bool known: false         // the first full list has been read
    property var shown: []             // open vaults on the card, in action order
    property string shownSig: ""
    property string dismissedSig: ""   // the user dismissed the card while this set was open

    readonly property bool flashOn: vault.sourceSettings.flash !== false

    signal closeRequested(string device)
    signal closeAllRequested()
    signal folderRequested(string device)

    // availableDevices(): the whole list, silently.
    function reset(list) {
        vault.vaults = V.readAll(list);
        vault.known = true;
        vault._sync(false);
    }

    // vaultAdded / vaultChanged
    function changed(raw) {
        const v = V.readInfo(raw);
        if (!v || !vault.known)
            return "";
        const before = vault.vaults[v.device] || null;
        if (!before && Object.keys(vault.vaults).length >= V.MAX_VAULTS)
            return "";
        const map = Object.assign({}, vault.vaults);
        map[v.device] = v;
        vault.vaults = map;
        return vault._after(V.transition(before, v), v);
    }

    // vaultRemoved
    function removed(device) {
        const before = vault.vaults[String(device)];
        if (!before)
            return "";
        const map = Object.assign({}, vault.vaults);
        delete map[String(device)];
        vault.vaults = map;
        return vault._after(V.transition(before, null), before);
    }

    // kded (or its vault module) went away.
    function lost() {
        vault.vaults = {};
        vault.known = false;
        vault.dismissedSig = "";
        vault._sync(false);
    }

    function closeFailed(device, message) {
        const v = vault.vaults[String(device)];
        return vault.flash({
            kind: "status", mergeKey: "eyot.vault", icon: "object-unlocked",
            title: qsTr("Could not close %1").arg(v ? v.name : String(device)),
            subtitle: String(message || "").slice(0, 200)
        });
    }

    function _after(change, v) {
        let id = "";
        if (change !== "" && vault.flashOn)
            id = vault.flash({
                kind: "status",
                mergeKey: "eyot.vault",
                icon: change === "opened" ? "object-unlocked" : "object-locked",
                title: change === "opened" ? qsTr("Vault opened") : qsTr("Vault closed"),
                subtitle: v.name
            });
        vault._sync(change === "opened");
        return id;
    }

    // Show, update or end the ongoing card to match the open vaults.
    function _sync(news) {
        const open = V.openVaults(vault.vaults);
        const sig = V.signature(open);
        if (open.length === 0) {
            vault.dismissedSig = "";
            if (vault.shownSig !== "")
                vault.end("open", { dismissAfter: 0 });
            vault.shown = [];
            vault.shownSig = "";
            return;
        }
        if (news)
            vault.dismissedSig = "";
        if (vault.dismissedSig !== "" || sig === vault.shownSig)
            return;
        const props = vault._props(open);
        if (vault.shownSig === "")
            vault.show("open", props);
        else
            vault.update("open", { title: props.title, subtitle: props.subtitle, body: props.body,
                                   actions: props.actions });
        vault.shown = open;
        vault.shownSig = sig;
    }

    function _props(open) {
        const one = open.length === 1;
        const actions = one
            ? [{ id: "close", label: qsTr("Close"), icon: "object-locked" },
               { id: "folder", label: qsTr("Open folder"), icon: "document-open-folder" }]
            : [{ id: "closeAll", label: qsTr("Close all"), icon: "object-locked" }].concat(
                  open.slice(0, 2).map((v, i) => ({ id: "folder:" + i, label: qsTr("Open %1").arg(v.name),
                                                    icon: "document-open-folder" })));
        return {
            kind: "status",
            priority: "high",
            sticky: true,
            icon: "object-unlocked",
            title: one ? open[0].name : qsTr("%n vaults open", "", open.length),
            subtitle: one ? qsTr("Vault open") : open.map(v => v.name).join(", "),
            body: open.map(v => v.mountPoint !== "" ? v.name + " · " + v.mountPoint : v.name).join("\n"),
            actions: actions
        };
    }

    onActionInvoked: (id, actionId) => {
        if (id !== vault.activityId("open") || vault.shown.length === 0)
            return;
        if (actionId === "close" || actionId === "folder") {
            const d = vault.shown[0].device;
            actionId === "close" ? vault.closeRequested(d) : vault.folderRequested(d);
        } else if (actionId === "closeAll") {
            vault.closeAllRequested();
        } else if (actionId.startsWith("folder:")) {
            const v = vault.shown[Number(actionId.slice(7))];
            if (v)
                vault.folderRequested(v.device);
        }
    }

    onClosed: (id, reason) => {
        if (id !== vault.activityId("open"))
            return;
        const sig = vault.shownSig;
        vault.shown = [];
        vault.shownSig = "";
        // Dismissed: back only with news (another vault opens). Expired (8 h ttl) or evicted
        // while vaults are still open: shown again.
        if (reason === "dismissed")
            vault.dismissedSig = sig;
        else if (reason === "expired" || reason === "evicted")
            Qt.callLater(() => vault._sync(false));
    }
}
