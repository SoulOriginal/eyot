// SPDX-License-Identifier: GPL-3.0-or-later
//
// Live preview of the island with the edited settings: the island view itself (the same QML
// the host shows) over an invented backdrop, fed with mock presentations. A click on the island
// opens or closes its card; "Play" steps once through every state to show the animations.

pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import "../../views"
import "mocks.mjs" as Mocks

ColumnLayout {
    id: pane

    required property var store
    property string scenario: "idle"
    property double now: Date.now()
    readonly property var settings: pane.store.settings
    readonly property bool inPanel: pane.settings.placement && pane.settings.placement.mode === "in-top-panel"
    readonly property int panelThickness: pane.settings.placement && typeof pane.settings.placement.panelThickness === "number"
                                          ? pane.settings.placement.panelThickness : 32

    spacing: Kirigami.Units.smallSpacing

    function show(name: string) {
        pane.now = Date.now();
        pane.scenario = name;
    }

    Rectangle {
        id: backdrop
        Layout.fillWidth: true
        Layout.preferredHeight: 230
        radius: Kirigami.Units.cornerRadius
        clip: true
        gradient: Gradient {
            GradientStop { position: 0; color: "#20323a" }
            GradientStop { position: 1; color: "#0d1418" }
        }

        Rectangle {                                    // a mock top panel (placement in the panel)
            visible: pane.inPanel
            width: parent.width
            height: pane.panelThickness
            color: "#e61b1e20"
        }

        IslandView {
            id: island
            anchors.fill: parent
            anchors.topMargin: pane.inPanel ? Math.max(0, (pane.panelThickness - (pane.store.previewTokens.shape.height || 34)) / 2) : 0
            presentation: Mocks.presentation(pane.scenario, pane.now)
            preset: pane.store.previewTokens
            screenWidth: width
            animationFactor: pane.settings.motion.followPlasmaSpeed && pane.store.backend
                             ? pane.store.backend.plasmaAnimationFactor : 1
            animationsEnabled: pane.settings.motion.enabled !== false
            animationStyle: pane.settings.appearance ? String(pane.settings.appearance.animationStyle) : "expressive"
            overshoot: pane.settings.motion.overshoot !== false
            reduceMotion: pane.settings.motion.reduce === true
            onUserEvent: event => {
                if (event.type === "click" || event.type === "middleClick")
                    pane.show(pane.scenario === "card" ? "media" : "card");
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        QQC2.Label {
            text: qsTr("Preview:")
        }
        Repeater {
            model: [{ id: "idle", text: qsTr("Idle") }, { id: "media", text: qsTr("Music") },
                    { id: "timer", text: qsTr("Timer") }, { id: "two", text: qsTr("Two activities") },
                    { id: "hud", text: qsTr("Volume") }, { id: "card", text: qsTr("Card") }]
            delegate: QQC2.Button {
                required property var modelData
                text: modelData.text
                checkable: true
                flat: true
                checked: pane.scenario === modelData.id
                onClicked: pane.show(modelData.id)
            }
        }
        Item {
            Layout.fillWidth: true
        }
        QQC2.Button {
            icon.name: "media-playback-start"
            text: qsTr("Play")
            onClicked: {
                player.step = 0;
                player.restart();
            }
        }
    }

    // Steps once through the states; stops by itself (nothing runs while the window is idle).
    Timer {
        id: player
        property int step: 0
        interval: 1400
        repeat: true
        onTriggered: {
            if (player.step >= Mocks.SCENARIOS.length) {
                player.stop();
                pane.show("idle");
                return;
            }
            pane.show(Mocks.SCENARIOS[player.step]);
            player.step += 1;
        }
    }
}
