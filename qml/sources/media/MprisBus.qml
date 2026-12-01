// SPDX-License-Identifier: GPL-3.0-or-later
//
// The MPRIS players on the session bus: follows the names of the
// org.mpris.MediaPlayer2 namespace (initial ListNames, then NameOwnerChanged with an
// arg0namespace match, so other bus traffic does not wake the host) and keeps one
// MprisPlayer per name. Its signals and methods are the bus side that MediaCore.qml expects.

pragma ComponentBehavior: Bound

import QtQuick
import Eyot.Host
import "media.mjs" as Media

QtObject {
    id: mpris

    property bool enabled: true

    signal playerAppeared(string name, string owner)
    signal playerVanished(string name)
    signal rootChanged(string name, var changed)
    signal playerChanged(string name, var changed, var invalidated)
    signal seeked(string name, real positionUs)

    readonly property ListModel names: ListModel {}

    function _index(name: string): int {
        for (let i = 0; i < mpris.names.count; ++i) {
            if (mpris.names.get(i).busName === name)
                return i;
        }
        return -1;
    }

    function _player(name: string): MprisPlayer {
        for (let i = 0; i < mpris.players.count; ++i) {
            const p = mpris.players.objectAt(i) as MprisPlayer;
            if (p && p.busName === name)
                return p;
        }
        return null;
    }

    function _added(name: string, owner: string) {
        if (!Media.isPlayerName(name))
            return;
        mpris.playerAppeared(name, owner);
        if (mpris._index(name) < 0)
            mpris.names.append({ busName: name });
    }

    function _removed(name: string) {
        const i = mpris._index(name);
        if (i < 0)
            return;
        mpris.names.remove(i);
        mpris.playerVanished(name);
    }

    readonly property DBusNameWatch watch: DBusNameWatch {
        nameNamespace: Media.BUS_NAMESPACE
        enabled: mpris.enabled
        onNameAppeared: (name, owner) => mpris._added(name, owner)
        onNameVanished: name => mpris._removed(name)
        // Another process took the name: a new player (its watches refetch on their own).
        onNameOwnerChanged: (name, oldOwner, newOwner) => mpris.playerAppeared(name, newOwner)
    }

    readonly property Instantiator players: Instantiator {
        model: mpris.names
        delegate: MprisPlayer {
            onRootChanged: (name, changed) => mpris.rootChanged(name, changed)
            onPlayerChanged: (name, changed, invalidated) => mpris.playerChanged(name, changed, invalidated)
            onSeeked: (name, positionUs) => mpris.seeked(name, positionUs)
        }
    }

    function call(name: string, method: string, args: var, signature: string, callback: var) {
        const p = mpris._player(name);
        if (p)
            p.call(method, args, signature, callback);
    }

    function setVolume(name: string, volume: real, callback: var) {
        const p = mpris._player(name);
        if (p)
            p.setVolume(volume, callback);
    }

    function readProperty(name: string, property: string, callback: var) {
        const p = mpris._player(name);
        if (p)
            p.readProperty(property, callback);
    }

    function raise(name: string) {
        const p = mpris._player(name);
        if (p)
            p.raise();
    }
}
