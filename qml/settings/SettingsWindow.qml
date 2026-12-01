// SPDX-License-Identifier: GPL-3.0-or-later
//
// The settings window: a sidebar of pages like System Settings, each a
// Kirigami.FormLayout; Defaults / Reset / Apply at the bottom. Apply writes settings.json and
// the user's presets; the running island picks them up by itself.

pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

Kirigami.ApplicationWindow {
    id: win

    required property var backend
    property string startPage: "appearance"
    property string page: ""

    title: qsTr("Eyot Settings")
    width: Kirigami.Units.gridUnit * 56
    height: Kirigami.Units.gridUnit * 42
    minimumWidth: Kirigami.Units.gridUnit * 36
    minimumHeight: Kirigami.Units.gridUnit * 26

    readonly property var pages: [
        { id: "appearance", text: qsTr("Appearance"), icon: "preferences-desktop-theme-global", file: "AppearancePage.qml" },
        { id: "content", text: qsTr("Content"), icon: "view-split-left-right", file: "ContentPage.qml" },
        { id: "sources", text: qsTr("Sources"), icon: "preferences-desktop-notification", file: "SourcesPage.qml" },
        { id: "animation", text: qsTr("Animation"), icon: "preferences-desktop-effects", file: "AnimationPage.qml" },
        { id: "behaviour", text: qsTr("Behaviour"), icon: "input-mouse", file: "BehaviourPage.qml" },
        { id: "presets", text: qsTr("Presets"), icon: "document-import", file: "PresetsPage.qml" },
        { id: "about", text: qsTr("About"), icon: "help-about", file: "AboutPage.qml" }
    ]

    Store {
        id: store
        backend: win.backend
    }

    function open(id: string) {
        const p = win.pages.find(x => x.id === id) || win.pages[0];
        win.page = p.id;
        win.pageStack.clear();
        win.pageStack.push(Qt.resolvedUrl("pages/" + p.file), { store: store });
    }

    globalDrawer: Kirigami.GlobalDrawer {
        id: drawer
        modal: false
        collapsible: false
        showHeaderWhenCollapsed: false
        width: Kirigami.Units.gridUnit * 12
        actions: win.pages.map(p => sidebarAction.createObject(drawer, { pageId: p.id, text: p.text, iconName: p.icon }))
    }

    Component {
        id: sidebarAction
        Kirigami.Action {
            property string pageId
            property string iconName
            icon.name: iconName
            checkable: true
            checked: win.page === pageId
            onTriggered: win.open(pageId)
        }
    }

    footer: QQC2.Pane {
        padding: Kirigami.Units.largeSpacing
        // The non-modal sidebar covers the left of the window, footer included.
        leftPadding: Kirigami.Units.largeSpacing + (drawer.modal ? 0 : drawer.width)
        contentItem: ColumnLayout {
            Kirigami.InlineMessage {
                Layout.fillWidth: true
                visible: store.message !== null
                text: store.message ? store.message.text : ""
                type: !store.message ? Kirigami.MessageType.Information
                      : store.message.type === "error" ? Kirigami.MessageType.Error
                      : store.message.type === "warning" ? Kirigami.MessageType.Warning
                      : store.message.type === "positive" ? Kirigami.MessageType.Positive
                      : Kirigami.MessageType.Information
                showCloseButton: true
                onVisibleChanged: if (!visible) store.message = null
            }
            RowLayout {
                QQC2.Button {
                    icon.name: "edit-undo"
                    text: qsTr("Defaults")
                    enabled: win.page !== "presets" && win.page !== "about"
                    onClicked: store.defaults(win.page)
                    QQC2.ToolTip.text: qsTr("Put the values on this page back to the preset's or the program's defaults")
                    QQC2.ToolTip.visible: hovered
                }
                Item {
                    Layout.fillWidth: true
                }
                QQC2.Button {
                    icon.name: "edit-reset"
                    text: qsTr("Reset")
                    enabled: store.dirty
                    onClicked: store.revert()
                }
                QQC2.Button {
                    icon.name: "dialog-ok-apply"
                    text: qsTr("Apply")
                    enabled: store.dirty
                    highlighted: true
                    onClicked: store.apply()
                }
            }
        }
    }

    Shortcut {
        sequences: [StandardKey.Save]
        onActivated: if (store.dirty) store.apply()
    }

    onClosing: close => {
        if (store.dirty) {
            close.accepted = false;
            unsaved.open();
        }
    }

    Kirigami.PromptDialog {
        id: unsaved
        title: qsTr("Apply the changes?")
        subtitle: qsTr("Some settings were changed but not applied.")
        standardButtons: Kirigami.Dialog.Apply | Kirigami.Dialog.Discard | Kirigami.Dialog.Cancel
        onApplied: {
            if (store.apply())
                Qt.quit();
        }
        onDiscarded: Qt.quit()
    }

    Component.onCompleted: {
        store.load();
        win.open(win.startPage);
    }
}
