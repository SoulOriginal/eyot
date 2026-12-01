// SPDX-License-Identifier: GPL-3.0-or-later
//
// Plasma Vault on the bus: the kded module org.kde.plasmavault at /modules/plasmavault
// of org.kde.kded6. The list is read once (availableDevices) and whenever kded comes back, then
// followed through vaultAdded / vaultChanged / vaultRemoved. Without plasma-vault nothing happens.

import QtQuick
import Eyot.Host

VaultCore {
    id: source

    readonly property LocalFiles files: LocalFiles {}
    // org.kde.kded6; with EYOT_DEBUG=1 a fake named by EYOT_VAULT_SERVICE (demonstrations).
    readonly property string service: files.vaultService()

    function refreshAll() {
        source.kded.call("availableDevices", [], "", (error, values) => {
            if (!error && values)
                source.reset(values[0] || []);
        });
    }

    onCloseRequested: device => source.kded.call("closeVault", [device], "s", (error) => {
        if (error)
            source.closeFailed(device, String(error));
    })
    onCloseAllRequested: source.kded.call("closeAllVaults", [], "", () => {})
    onFolderRequested: device => source.kded.call("openVaultInFileManager", [device], "s", () => {})

    readonly property DBusWatch kded: DBusWatch {
        service: source.service
        path: "/modules/plasmavault"
        interfaceName: "org.kde.plasmavault"
        signalNames: ["vaultAdded", "vaultChanged", "vaultRemoved"]
        onSignalReceived: (name, args, info) => {
            if (!source.known) {          // the module loaded after the island
                source.refreshAll();
                return;
            }
            if (args.length < 1)
                return;
            if (name === "vaultRemoved")
                source.removed(String(args[0]));
            else
                source.changed(args[0]);
        }
        onAvailableChanged: available ? source.refreshAll() : source.lost()
    }

    Component.onCompleted: if (kded.available) source.refreshAll()
}
