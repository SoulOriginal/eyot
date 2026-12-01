// SPDX-License-Identifier: GPL-3.0-or-later
//
// Eyot in a panel: keeps a free place of the island's width at rest where it sits,
// tells the island where that place is (io.github.eyotisland.Eyot1.Panel, SetAnchor), starts
// the island when it is not running and offers a small menu (settings, hide or show, restart).
// It draws nothing over that place while the island runs: the island draws itself there, with
// all its animations. Without the island it shows a small placeholder that starts it on click.
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Window
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami
import org.kde.plasma.workspace.dbus as DBus

import "anchor.mjs" as Anchor

PlasmoidItem {
    id: root

    // The island's public names (config.pri; tools/build-plasmoid.sh checks that they match).
    readonly property string busName: "io.github.eyotisland.Eyot"
    readonly property string panelPath: "/io/github/eyotisland/Eyot/Panel"
    readonly property string panelInterface: "io.github.eyotisland.Eyot1.Panel"

    readonly property bool hostRunning: hostWatch.registered
    readonly property bool islandHidden: hostRunning && Anchor.flag(panelProperties.properties, "Hidden")
    readonly property bool inPanel: Anchor.edgeOf(Plasmoid.location) !== ""
    readonly property bool horizontal: Plasmoid.formFactor !== PlasmaCore.Types.Vertical
    readonly property bool editMode: Plasmoid.containment && Plasmoid.containment.corona
                                     ? Plasmoid.containment.corona.editMode === true : false
    readonly property int placeWidth: Anchor.restWidth(hostRunning ? panelProperties.properties : null,
                                                        Kirigami.Units.gridUnit * 5, Kirigami.Units.gridUnit)

    // menu texts (i18n is the shell's context function; read once here)
    readonly property string textStart: i18n("Start the Island")
    readonly property string textSettings: i18n("Island Settings…")
    readonly property string textShow: i18n("Show the Island")
    readonly property string textHide: i18n("Hide the Island")
    readonly property string textRestart: i18n("Restart the Island")

    // the anchor last sent (text form), "" = none registered
    property string sent: ""
    // Restart asked: start the island again once it has left the bus
    property bool restarting: false
    property string lastError: ""
    // removed from the panel (the removal can still be undone)
    property bool removed: false

    preferredRepresentation: fullRepresentation
    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground
    toolTipMainText: i18n("Eyot")
    toolTipSubText: !hostRunning ? (lastError !== "" ? lastError : i18n("The island is not running. Click to start it."))
                  : islandHidden ? i18n("The island is hidden.")
                  : inPanel && horizontal ? i18n("The island sits here.")
                  : i18n("The island follows this widget in a top panel only.")

    function call(member, args, signature, done) {
        DBus.SessionBus.asyncCall({ service: root.busName, path: root.panelPath, iface: root.panelInterface,
                                    member: member, arguments: args, signature: signature },
                                  () => {
                                      root.lastError = "";
                                      if (done)
                                          done();
                                  },
                                  error => {
                                      root.lastError = error && error.message ? String(error.message) : "";
                                  });
    }

    // D-Bus activation (the island's service file): any call to the name starts it.
    function startHost() {
        DBus.SessionBus.asyncCall({ service: root.busName, path: "/", iface: "org.freedesktop.DBus.Peer",
                                    member: "Ping", arguments: [], signature: "" },
                                  () => { root.lastError = ""; },
                                  error => {
                                      root.lastError = i18n("The island could not be started: %1",
                                                            error && error.message ? String(error.message) : "");
                                  });
    }

    function release() {
        if (sent === "")
            return;
        sent = "";
        if (hostRunning)
            call("ReleaseAnchor", [String(Plasmoid.id)], "(s)");
    }

    // Sends the widget's place when it changed (debounced through `settle`).
    function report() {
        const item = root.fullRepresentationItem;
        const c = Plasmoid.containment;
        if (!hostRunning || !item || !item.Window.window || !c || removed)
            return;
        const g = item.mapToGlobal(0, 0);
        const w = item.Window.window;
        const sg = c.screenGeometry;
        const a = Anchor.anchor({
            global: { x: g.x, y: g.y },
            width: item.width,
            height: item.height,
            screen: { x: sg.x, y: sg.y, width: sg.width, height: sg.height },
            screenName: item.Screen.name,
            location: Plasmoid.location,
            thickness: horizontal ? w.height : w.width,
            floating: w.floating === true
        });
        if (!a) {
            release();
            return;
        }
        const k = Anchor.key(a);
        if (k === sent)
            return;
        sent = k;
        call("SetAnchor", [String(Plasmoid.id), a], "(sa{sv})");
    }

    function schedule() {
        settle.restart();
    }

    Timer {
        id: settle
        // panel layouts move their widgets in several steps; one report after they settle
        interval: 150
        onTriggered: root.report()
    }

    DBus.DBusServiceWatcher {
        id: hostWatch
        busType: DBus.BusType.Session
        watchedService: root.busName
        onRegisteredChanged: {
            root.sent = "";
            if (registered) {
                root.restarting = false;
                panelProperties.updateAll();
                root.schedule();
            } else if (root.restarting) {
                root.startHost();
            }
        }
    }

    DBus.Properties {
        id: panelProperties
        busType: DBus.BusType.Session
        service: root.busName
        path: root.panelPath
        iface: root.panelInterface
    }

    // Every ancestor's move or resize moves the widget on the screen (the panel lays its widgets
    // out in nested items); they are followed through signals, nothing is polled.
    property var followed: []
    function follow() {
        for (const f of followed)
            f.target[f.signal].disconnect(root.schedule);
        const list = [];
        for (let p = root.fullRepresentationItem; p; p = p.parent) {
            for (const s of ["xChanged", "yChanged", "widthChanged", "heightChanged", "parentChanged"]) {
                if (p[s]) {
                    p[s].connect(root.schedule);
                    list.push({ target: p, signal: s });
                }
            }
        }
        followed = list;
        schedule();
    }

    fullRepresentation: Item {
        id: place

        Layout.minimumWidth: root.horizontal ? root.placeWidth : -1
        Layout.preferredWidth: root.horizontal ? root.placeWidth : -1
        Layout.maximumWidth: root.horizontal ? root.placeWidth : -1
        Layout.minimumHeight: root.horizontal ? -1 : Kirigami.Units.iconSizes.medium
        Layout.fillHeight: root.horizontal
        Layout.fillWidth: !root.horizontal

        // Shown without the island, while it is hidden, and in edit mode: the place itself.
        Rectangle {
            anchors.centerIn: parent
            width: Math.min(parent.width, root.placeWidth) - 2
            height: Math.min(parent.height - 4, Kirigami.Units.gridUnit * 1.5)
            radius: height / 2
            visible: !root.hostRunning || root.islandHidden || root.editMode
            color: "transparent"
            border.width: 1
            border.color: Qt.alpha(Kirigami.Theme.textColor, root.editMode ? 0.5 : 0.25)

            Kirigami.Icon {
                anchors.centerIn: parent
                width: Math.min(parent.height - 4, Kirigami.Units.iconSizes.small)
                height: width
                visible: !root.hostRunning || root.islandHidden
                source: !root.hostRunning ? "media-playback-start" : "view-visible"
                opacity: 0.6
            }
        }

        MouseArea {
            anchors.fill: parent
            enabled: !root.hostRunning || root.islandHidden
            onClicked: {
                if (!root.hostRunning)
                    root.startHost();
                else
                    root.call("SetHidden", [false], "(b)");
            }
        }

        Window.onWindowChanged: root.follow()
        Component.onCompleted: root.follow()
    }

    Connections {
        target: Plasmoid.containment
        ignoreUnknownSignals: true
        function onScreenGeometryChanged() {
            root.schedule();
        }
    }
    Connections {
        target: root.fullRepresentationItem ? root.fullRepresentationItem.Window.window : null
        ignoreUnknownSignals: true
        function onXChanged() { root.schedule(); }
        function onYChanged() { root.schedule(); }
        function onWidthChanged() { root.schedule(); }
        function onHeightChanged() { root.schedule(); }
        function onScreenChanged() { root.schedule(); }
    }
    Connections {
        target: Plasmoid
        // Removed from the panel: the island goes back to its own placement at once (the widget
        // object stays until the removal can no longer be undone).
        function onDestroyedChanged(destroyed: bool) {
            root.removed = destroyed;
            if (destroyed)
                root.release();
            else
                root.schedule();
        }
        function onLocationChanged() { root.schedule(); }
        function onFormFactorChanged() { root.schedule(); }
    }

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: root.textStart
            icon.name: "media-playback-start"
            visible: !root.hostRunning
            onTriggered: root.startHost()
        },
        PlasmaCore.Action {
            text: root.textSettings
            icon.name: "configure"
            visible: root.hostRunning
            onTriggered: root.call("OpenSettings", [], "")
        },
        PlasmaCore.Action {
            text: root.islandHidden ? root.textShow : root.textHide
            icon.name: root.islandHidden ? "view-visible" : "view-hidden"
            visible: root.hostRunning
            onTriggered: root.call("SetHidden", [!root.islandHidden], "(b)")
        },
        PlasmaCore.Action {
            text: root.textRestart
            icon.name: "view-refresh"
            visible: root.hostRunning
            onTriggered: {
                root.restarting = true;
                root.call("Restart", [], "");
            }
        }
    ]

    Component.onCompleted: {
        // nothing to configure here: the island has its own settings window (menu)
        Plasmoid.removeInternalAction("configure");
        if (!hostRunning)
            startHost();
    }
    Component.onDestruction: release()
}
