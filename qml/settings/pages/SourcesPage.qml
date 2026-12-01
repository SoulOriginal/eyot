// SPDX-License-Identifier: GPL-3.0-or-later
// Sources: each built-in source on or off with its options, its
// priority and timeout, the order of kinds, the queue, pop-up timeouts and other programs.

pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import "../controls"
import "../settingsmodel.mjs" as Model
import "../fields.mjs" as Fields

Kirigami.ScrollablePage {
    id: page

    required property var store
    readonly property var priorityOptions: [{ value: "", text: qsTr("As the source decides") },
        { value: "critical", text: qsTr("Critical") }, { value: "high", text: qsTr("High") },
        { value: "normal", text: qsTr("Normal") }, { value: "low", text: qsTr("Low") }]
    readonly property var kindNames: ({ call: qsTr("Calls"), recording: qsTr("Recording"), privacy: qsTr("Microphone and camera"),
        timer: qsTr("Timers"), navigation: qsTr("Navigation"), progress: qsTr("Progress"), media: qsTr("Music"),
        notification: qsTr("Notifications"), status: qsTr("Status"), generic: qsTr("Other") })
    readonly property var hudNames: ({ volume: qsTr("Volume"), mute: qsTr("Mute"), microphone: qsTr("Microphone"),
        brightness: qsTr("Brightness"), keyboardBrightness: qsTr("Keyboard brightness"), layout: qsTr("Keyboard layout"),
        powerProfile: qsTr("Power profile") })
    readonly property var features: page.store.backend ? page.store.backend.hostFeatures || [] : []
    // Replace mode needs PulseAudioQt (volume pop-ups) and KConfig (Plasma's switch).
    readonly property bool replaceAvailable: page.features.indexOf("pulseaudio") >= 0 && page.features.indexOf("kconfig") >= 0
    readonly property var osdReports: (page.store.backend && page.store.backend.hostRunning ? page.store.backend.hostReports || [] : [])
        .filter(r => String(r).indexOf("osd: ") === 0).map(r => String(r).substring(5))

    function on(id: string): bool {
        return page.store.value("settings", "sources." + id + ".enabled") === true;
    }

    title: qsTr("Sources")

    // Priority and timeout of one source: shared by every section below. A source that only
    // shows pop-ups gets "Pop-ups stay" (their duration) instead of "Hide after"; a source with
    // its own duration setting gets neither (Fields.SOURCES `timeout`).
    component SourceExtras: ColumnLayout {
        id: extras
        required property string sourceId
        readonly property var timeout: page.store.value("settings", "sources." + extras.sourceId + ".timeout")
        readonly property string timeoutKind: Fields.sourceTimeoutKind(extras.sourceId)
        readonly property bool flash: extras.timeoutKind === "flash"
        enabled: page.on(extras.sourceId)
        RowLayout {
            visible: (Fields.SOURCES.find(s => s.id === extras.sourceId) || {}).priority !== ""
            QQC2.Label { text: qsTr("Priority:") }
            ChoiceField { store: page.store; path: "priorities." + extras.sourceId; options: page.priorityOptions }
        }
        RowLayout {
            visible: extras.timeoutKind !== "none"
            QQC2.CheckBox {
                id: ownTimeout
                text: extras.flash ? qsTr("Pop-ups stay") : qsTr("Hide after")
                checked: extras.timeout !== null
                onToggled: page.store.set("settings", "sources." + extras.sourceId + ".timeout",
                                          checked ? (extras.flash ? Fields.SOURCE_FLASH_DURATION.initial : 10) : null)
            }
            NumberField {
                visible: ownTimeout.checked
                store: page.store
                path: "sources." + extras.sourceId + ".timeout"
                from: extras.flash ? Fields.SOURCE_FLASH_DURATION.min : Fields.SOURCE_TIMEOUT.min
                to: extras.flash ? Fields.SOURCE_FLASH_DURATION.max : Fields.SOURCE_TIMEOUT.max
                realStep: extras.flash ? Fields.SOURCE_FLASH_DURATION.step : Fields.SOURCE_TIMEOUT.step
            }
        }
    }

    Kirigami.FormLayout {
        CheckField { store: page.store; path: "sources.media.enabled"; Kirigami.FormData.label: qsTr("Music:"); text: qsTr("Show what is playing") }
        NumberField { store: page.store; path: "sources.media.hideWhenPausedAfter"; enabled: page.on("media"); Kirigami.FormData.label: qsTr("Hide when paused after:") }
        NumberField { store: page.store; path: "sources.media.wheelStep"; enabled: page.on("media"); Kirigami.FormData.label: qsTr("Wheel volume step:") }
        NumberField { store: page.store; path: "sources.media.equaliserTimeout"; enabled: page.on("media"); Kirigami.FormData.label: qsTr("Equaliser stops after:") }
        CheckField { store: page.store; path: "sources.media.fetchRemoteArt"; enabled: page.on("media"); text: qsTr("Download cover art from the internet") }
        QQC2.TextArea {
            readonly property string path: "sources.media.trustedArtHosts"
            Kirigami.FormData.label: qsTr("Always download covers from:")
            Layout.preferredWidth: Kirigami.Units.gridUnit * 16
            enabled: page.on("media")
            placeholderText: qsTr("One host name per line")
            text: (page.store.value("settings", "sources.media.trustedArtHosts") || []).join("\n")
            onEditingFinished: page.store.set("settings", "sources.media.trustedArtHosts",
                                              Model.parseLines(text.toLowerCase(), Fields.SETTINGS["sources.media.trustedArtHosts"].maxCount))
        }
        CheckField {
            store: page.store; path: "sources.media.spectrum"
            enabled: page.on("media") && !!page.store.backend && page.store.backend.spectrumToolFound
            text: page.store.backend && page.store.backend.spectrumToolFound ? qsTr("Real spectrum (cava)") : qsTr("Real spectrum (install cava)")
        }
        SourceExtras { sourceId: "media" }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.clock.enabled"; Kirigami.FormData.label: qsTr("Clock:"); text: qsTr("Date and time in the parts") }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.osd.enabled"; Kirigami.FormData.label: qsTr("Pop-ups:"); text: qsTr("Volume, brightness, layout and more") }
        ChoiceField {
            store: page.store; path: "sources.osd.mode"
            enabled: page.on("osd")
            options: [{ value: "mirror", text: qsTr("Next to Plasma's pop-ups") },
                      { value: "replace", text: page.replaceAvailable ? qsTr("Instead of Plasma's pop-ups") : qsTr("Instead of Plasma's pop-ups (unavailable)") }]
            onActivated: index => {
                if (options[index].value === "replace") {
                    page.store.set("settings", "sources.osd.mode", "mirror");
                    if (page.replaceAvailable)
                        replaceDialog.open();
                    else if (!page.store.backend || !page.store.backend.hostRunning)
                        page.store.notify(qsTr("Start the island first: replacing Plasma's pop-ups depends on how it was built."), "warning");
                    else
                        page.store.notify(qsTr("Replacing Plasma's pop-ups needs a build with PulseAudioQt and KConfig; without them volume pop-ups would disappear."), "warning");
                }
            }
        }
        CheckField {
            store: page.store; path: "sources.osd.keysOnly"
            enabled: page.on("osd") && page.store.value("settings", "sources.osd.mode") === "replace"
            text: qsTr("Only for keys and shortcuts, not for changes made by other programs")
        }
        Kirigami.InlineMessage {
            Layout.preferredWidth: Kirigami.Units.gridUnit * 24
            visible: page.osdReports.length > 0
            type: Kirigami.MessageType.Warning
            text: page.osdReports.join("\n")
        }
        Flow {
            readonly property string path: "sources.osd.huds"
            Layout.preferredWidth: Kirigami.Units.gridUnit * 24
            enabled: page.on("osd")
            spacing: Kirigami.Units.smallSpacing
            Repeater {
                model: Fields.SETTINGS["sources.osd.huds"].values
                delegate: QQC2.CheckBox {
                    required property string modelData
                    readonly property var list: page.store.value("settings", "sources.osd.huds") || []
                    text: page.hudNames[modelData] || modelData
                    checked: list.indexOf(modelData) >= 0
                    onToggled: page.store.set("settings", "sources.osd.huds", checked ? list.concat([modelData]) : list.filter(x => x !== modelData))
                }
            }
        }
        SourceExtras { sourceId: "osd" }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.dnd.enabled"; Kirigami.FormData.label: qsTr("Do Not Disturb:"); text: qsTr("Show the moon while it is on") }
        CheckField { store: page.store; path: "sources.dnd.flash"; enabled: page.on("dnd"); text: qsTr("Tell when it changes") }
        SourceExtras { sourceId: "dnd" }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.battery.enabled"; Kirigami.FormData.label: qsTr("Battery:"); text: qsTr("Low battery and charging") }
        TextValueField {
            store: page.store; path: "sources.battery.thresholds"
            enabled: page.on("battery")
            Kirigami.FormData.label: qsTr("Warn at (%):")
            parse: t => Model.parseNumbers(t, 1, 99, 3)
            format: v => Model.formatNumbers(v)
        }
        CheckField { store: page.store; path: "sources.battery.chargeEvents"; enabled: page.on("battery"); text: qsTr("Tell when plugged in, unplugged or full") }
        SourceExtras { sourceId: "battery" }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.jobs.enabled"; Kirigami.FormData.label: qsTr("Progress:"); text: qsTr("Downloads and other tasks of applications") }
        NumberField { store: page.store; path: "sources.jobs.expiry"; enabled: page.on("jobs"); Kirigami.FormData.label: qsTr("Forget without news after:") }
        SourceExtras { sourceId: "jobs" }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.privacy.enabled"; Kirigami.FormData.label: qsTr("Privacy:"); text: qsTr("Microphone, camera and screen in use") }
        CheckField { store: page.store; path: "sources.privacy.microphone"; enabled: page.on("privacy"); text: qsTr("Microphone") }
        CheckField { store: page.store; path: "sources.privacy.camera"; enabled: page.on("privacy"); text: qsTr("Camera") }
        CheckField { store: page.store; path: "sources.privacy.screen"; enabled: page.on("privacy"); text: qsTr("Screen sharing and recording") }
        SourceExtras { sourceId: "privacy" }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.notifications.enabled"; Kirigami.FormData.label: qsTr("Notifications:"); text: qsTr("Mirror Plasma's notifications") }
        NumberField { store: page.store; path: "sources.notifications.duration"; enabled: page.on("notifications"); Kirigami.FormData.label: qsTr("Show for:") }
        CheckField { store: page.store; path: "sources.notifications.showBody"; enabled: page.on("notifications"); text: qsTr("Show the text in the card") }
        QQC2.TextArea {
            readonly property string path: "sources.notifications.denyList"
            Kirigami.FormData.label: qsTr("Never from:")
            Layout.preferredWidth: Kirigami.Units.gridUnit * 16
            enabled: page.on("notifications")
            placeholderText: qsTr("One application name per line")
            text: (page.store.value("settings", "sources.notifications.denyList") || []).join("\n")
            onEditingFinished: page.store.set("settings", "sources.notifications.denyList", Model.parseLines(text, 64))
        }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.timer.enabled"; Kirigami.FormData.label: qsTr("Timer:"); text: qsTr("Timers from the card and from eyotctl") }
        TextValueField {
            store: page.store; path: "sources.timer.quick"
            enabled: page.on("timer")
            Kirigami.FormData.label: qsTr("Quick timers (min):")
            parse: t => Model.parseNumbers(t, 1, 600, 6)
            format: v => Model.formatNumbers(v)
        }
        CheckField { store: page.store; path: "sources.timer.sound"; enabled: page.on("timer"); text: qsTr("Play a sound when a timer ends") }
        SourceExtras { sourceId: "timer" }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.network.enabled"; Kirigami.FormData.label: qsTr("Network:"); text: qsTr("Connections, airplane mode and internet access") }
        CheckField { store: page.store; path: "sources.network.wifi"; enabled: page.on("network"); text: qsTr("Wi-Fi connected or lost") }
        CheckField { store: page.store; path: "sources.network.wired"; enabled: page.on("network"); text: qsTr("Cable connected or unplugged") }
        CheckField { store: page.store; path: "sources.network.vpn"; enabled: page.on("network"); text: qsTr("VPN connected, disconnected or failed") }
        CheckField { store: page.store; path: "sources.network.airplane"; enabled: page.on("network"); text: qsTr("Airplane mode and the Wi-Fi switch") }
        ChoiceField {
            store: page.store; path: "sources.network.noInternet"
            enabled: page.on("network")
            Kirigami.FormData.label: qsTr("No internet:")
            options: [{ value: "activity", text: qsTr("Keep showing until it is back") },
                      { value: "flash", text: qsTr("Tell once") }, { value: "off", text: qsTr("Do not tell") }]
        }
        CheckField { store: page.store; path: "sources.network.showNames"; enabled: page.on("network"); text: qsTr("Show network and VPN names") }
        SourceExtras { sourceId: "network" }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.bluetooth.enabled"; Kirigami.FormData.label: qsTr("Bluetooth:"); text: qsTr("Devices and their battery") }
        CheckField { store: page.store; path: "sources.bluetooth.connections"; enabled: page.on("bluetooth"); text: qsTr("Tell when a device connects or disconnects") }
        NumberField {
            store: page.store; path: "sources.bluetooth.lowBattery"
            enabled: page.on("bluetooth")
            Kirigami.FormData.label: qsTr("Warn when a device's battery is below (0 = never):")
        }
        SourceExtras { sourceId: "bluetooth" }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField {
            store: page.store; path: "sources.audioOutput.enabled"
            Kirigami.FormData.label: qsTr("Sound output:")
            // Without PulseAudioQt the source stays quiet; said only when the island runs.
            text: !!page.store.backend && page.store.backend.hostRunning && page.features.indexOf("pulseaudio") < 0
                  ? qsTr("Tell when sound moves to another device (needs a build with PulseAudioQt)")
                  : qsTr("Tell when sound moves to another device")
        }
        CheckField { store: page.store; path: "sources.audioOutput.ports"; enabled: page.on("audioOutput"); text: qsTr("Also when headphones are plugged into the jack") }
        SourceExtras { sourceId: "audioOutput" }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.display.enabled"; Kirigami.FormData.label: qsTr("Displays:"); text: qsTr("Tell when a monitor is connected or disconnected") }
        CheckField { store: page.store; path: "sources.display.builtIn"; enabled: page.on("display"); text: qsTr("Also the built-in screen (lid closed or opened)") }
        SourceExtras { sourceId: "display" }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.drives.enabled"; Kirigami.FormData.label: qsTr("Drives:"); text: qsTr("USB drives and memory cards, with Open and Eject") }
        SourceExtras { sourceId: "drives" }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.kdeconnect.enabled"; Kirigami.FormData.label: qsTr("Phone (KDE Connect):"); text: qsTr("Calls, phone battery and received files") }
        CheckField { store: page.store; path: "sources.kdeconnect.calls"; enabled: page.on("kdeconnect"); text: qsTr("Incoming and missed calls") }
        CheckField {
            store: page.store; path: "sources.kdeconnect.muteButton"
            enabled: page.on("kdeconnect") && page.store.value("settings", "sources.kdeconnect.calls") !== false
            text: qsTr("“Mute” button for incoming calls")
        }
        NumberField {
            store: page.store; path: "sources.kdeconnect.missedCallFor"
            enabled: page.on("kdeconnect") && page.store.value("settings", "sources.kdeconnect.calls") !== false
            Kirigami.FormData.label: qsTr("Keep a missed call for:")
        }
        CheckField { store: page.store; path: "sources.kdeconnect.battery"; enabled: page.on("kdeconnect"); text: qsTr("Phone battery low or charged") }
        NumberField {
            store: page.store; path: "sources.kdeconnect.lowBattery"
            enabled: page.on("kdeconnect") && page.store.value("settings", "sources.kdeconnect.battery") !== false
            Kirigami.FormData.label: qsTr("Phone battery is low at:")
        }
        CheckField { store: page.store; path: "sources.kdeconnect.files"; enabled: page.on("kdeconnect"); text: qsTr("Files received from the phone") }
        CheckField { store: page.store; path: "sources.kdeconnect.findPhone"; enabled: page.on("kdeconnect"); text: qsTr("“Find phone” button") }
        SourceExtras { sourceId: "kdeconnect" }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.nightlight.enabled"; Kirigami.FormData.label: qsTr("Night Light:"); text: qsTr("Tell when it turns on, off or is suspended") }
        CheckField { store: page.store; path: "sources.nightlight.transitions"; enabled: page.on("nightlight"); text: qsTr("Tell when the evening and morning transitions start") }
        SourceExtras { sourceId: "nightlight" }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.vault.enabled"; Kirigami.FormData.label: qsTr("Plasma Vault:"); text: qsTr("Keep a lock on the island while a vault is open") }
        CheckField { store: page.store; path: "sources.vault.flash"; enabled: page.on("vault"); text: qsTr("Tell when a vault opens or closes") }
        SourceExtras { sourceId: "vault" }

        Kirigami.Separator { Kirigami.FormData.isSection: true }
        CheckField { store: page.store; path: "sources.health.enabled"; Kirigami.FormData.label: qsTr("System health:"); text: qsTr("Low disk space and overheating (checks every few minutes)") }
        CheckField { store: page.store; path: "sources.health.disk"; enabled: page.on("health"); text: qsTr("Low disk space") }
        NumberField {
            store: page.store; path: "sources.health.diskPercent"
            enabled: page.on("health") && page.store.value("settings", "sources.health.disk") !== false
            Kirigami.FormData.label: qsTr("Warn when free space is below:")
        }
        NumberField {
            store: page.store; path: "sources.health.diskGiB"
            enabled: page.on("health") && page.store.value("settings", "sources.health.disk") !== false
            Kirigami.FormData.label: qsTr("and below:")
        }
        CheckField { store: page.store; path: "sources.health.temperature"; enabled: page.on("health"); text: qsTr("Overheating") }
        NumberField {
            store: page.store; path: "sources.health.tempLimit"
            enabled: page.on("health") && page.store.value("settings", "sources.health.temperature") !== false
            Kirigami.FormData.label: qsTr("Hot at:")
        }
        SourceExtras { sourceId: "health" }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: qsTr("Order and timing")
        }
        ColumnLayout {
            Kirigami.FormData.label: qsTr("Kinds, most important first:")
            readonly property var order: page.store.value("settings", "priorities.kindOrder") || []
            id: orderBox
            readonly property string path: "priorities.kindOrder"
            Repeater {
                model: orderBox.order.length
                delegate: RowLayout {
                    id: kindRow
                    required property int index
                    readonly property var entry: orderBox.order[kindRow.index]
                    QQC2.Label {
                        Layout.preferredWidth: Kirigami.Units.gridUnit * 13
                        text: (kindRow.index + 1) + ". " + (Array.isArray(kindRow.entry) ? kindRow.entry : [kindRow.entry])
                              .map(k => page.kindNames[k] || k).join(" = ")
                    }
                    QQC2.ToolButton {
                        icon.name: "arrow-up"
                        enabled: kindRow.index > 0
                        onClicked: page.store.set("settings", "priorities.kindOrder", Model.moveKindOrder(orderBox.order, kindRow.index, -1))
                        Accessible.name: qsTr("Move up")
                    }
                    QQC2.ToolButton {
                        icon.name: "arrow-down"
                        enabled: kindRow.index < orderBox.order.length - 1
                        onClicked: page.store.set("settings", "priorities.kindOrder", Model.moveKindOrder(orderBox.order, kindRow.index, 1))
                        Accessible.name: qsTr("Move down")
                    }
                    QQC2.ToolButton {
                        icon.name: Array.isArray(kindRow.entry) ? "split" : "merge"
                        enabled: Array.isArray(kindRow.entry) || kindRow.index < orderBox.order.length - 1
                        onClicked: page.store.set("settings", "priorities.kindOrder", Model.toggleKindGroup(orderBox.order, kindRow.index))
                        Accessible.name: Array.isArray(kindRow.entry) ? qsTr("Rank separately") : qsTr("Rank equal with the next")
                        QQC2.ToolTip.text: Accessible.name
                        QQC2.ToolTip.visible: hovered
                    }
                }
            }
        }
        NumberField { store: page.store; path: "queue.maxCircles"; Kirigami.FormData.label: qsTr("Circles beside the island:") }
        CheckField { store: page.store; path: "queue.keepMediaVisible"; text: qsTr("Keep playing music visible") }
        NumberField { store: page.store; path: "timeouts.hud"; Kirigami.FormData.label: qsTr("Volume pop-up stays:") }
        NumberField { store: page.store; path: "timeouts.flash"; Kirigami.FormData.label: qsTr("Short messages stay:") }
        NumberField { store: page.store; path: "timeouts.alert"; Kirigami.FormData.label: qsTr("Alerts stay open:") }
        NumberField { store: page.store; path: "timeouts.transientWait"; Kirigami.FormData.label: qsTr("Waiting pop-ups are dropped after:") }
        CheckField { store: page.store; path: "api.enabled"; Kirigami.FormData.label: qsTr("Other programs:"); text: qsTr("Let other programs and scripts show activities") }
    }

    Kirigami.PromptDialog {
        id: replaceDialog
        title: qsTr("Replace Plasma's pop-ups?")
        subtitle: qsTr("Eyot will turn off Plasma's own pop-ups (the on-screen display setting in plasmarc) and show volume, "
                       + "microphone, brightness, keyboard layout and power profile changes itself.\n\n"
                       + "Plasma's previous setting is remembered and put back when you choose \"Next to Plasma's pop-ups\" "
                       + "again, when the island is uninstalled, and at the next start after a crash; \"eyot --restore-osd\" "
                       + "puts it back by hand. Turning Plasma's pop-ups on again yourself also stops replacing them.")
        standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel
        onAccepted: page.store.set("settings", "sources.osd.mode", "replace")
    }
}
