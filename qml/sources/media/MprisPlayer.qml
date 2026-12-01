// SPDX-License-Identifier: GPL-3.0-or-later
//
// One MPRIS player on the session bus: its org.mpris.MediaPlayer2 and
// org.mpris.MediaPlayer2.Player properties (GetAll once, then PropertiesChanged) and the Seeked
// signal. Everything is asynchronous; the watches follow the bus name's owner and fetch the
// properties again when it changes.

pragma ComponentBehavior: Bound

import QtQuick
import Eyot.Host
import "media.mjs" as Media

QtObject {
    id: player

    required property string busName

    signal rootChanged(string name, var changed)
    signal playerChanged(string name, var changed, var invalidated)
    signal seeked(string name, real positionUs)

    readonly property DBusWatch rootWatch: DBusWatch {
        service: player.busName
        path: Media.OBJECT_PATH
        interfaceName: Media.ROOT_INTERFACE
        watchProperties: true
        onPropertiesUpdated: (changed, invalidated) => player.rootChanged(player.busName, changed)
    }

    readonly property DBusWatch playerWatch: DBusWatch {
        service: player.busName
        path: Media.OBJECT_PATH
        interfaceName: Media.PLAYER_INTERFACE
        watchProperties: true
        signalNames: ["Seeked"]
        onPropertiesUpdated: (changed, invalidated) => player.playerChanged(player.busName, changed, invalidated)
        onSignalReceived: (name, args, info) => {
            if (name === "Seeked" && args.length > 0)
                player.seeked(player.busName, Number(args[0]));
        }
    }

    function call(method: string, args: var, signature: string, callback: var) {
        player.playerWatch.call(method, args, signature, (error, values) => {
            if (callback)
                callback(error);
        });
    }

    function setVolume(volume: real, callback: var) {
        player.playerWatch.setRemoteProperty("Volume", volume, "d", (error, values) => {
            if (callback)
                callback(error);
        });
    }

    // Properties.Get of one Player property (Position is never announced by PropertiesChanged).
    function readProperty(property: string, callback: var) {
        player.playerWatch.callAt(Media.OBJECT_PATH, "org.freedesktop.DBus.Properties", "Get",
                                  [Media.PLAYER_INTERFACE, property], "ss", (error, values) => {
            if (!error && values && values.length > 0)
                callback(values[0]);
        });
    }

    function raise() {
        player.rootWatch.call("Raise");
    }
}
