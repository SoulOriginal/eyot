// SPDX-License-Identifier: GPL-3.0-or-later
//
// sources.media.equaliserTimeout reaches the equaliser already on screen: the host
// passes the setting to the view, and a change while the media pill or card is shown applies
// at once (it used to wait for the next content). Run with qmltestrunner -platform offscreen.
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import "../../qml/core"
import "../../qml/views"
import "../../qml/logic/tokens.mjs" as T

TestCase {
    id: tc
    name: "ViewEqualiser"
    width: 900
    height: 400
    when: windowShown
    visible: true

    readonly property double t0: new Date(2026, 10, 30, 14, 25, 0).getTime()

    Component {
        id: pair
        Item {
            id: host
            width: 900
            height: 400
            readonly property alias model: model
            readonly property alias view: view
            IslandModel {
                id: model
                clock: () => tc.t0
                tokens: T.defaultTokens("classic")
                environment: ({ screenWidth: 1920 })
            }
            IslandView {
                id: view
                anchors.fill: parent
                presentation: model.presentation
                preset: model.tokens
                animationFactor: 0
                now: tc.t0
                screenWidth: 1920
                equaliserTimeout: 30000
            }
        }
    }

    // the visible equaliser under `item` (duck-typed: restPose + timeout)
    function equaliser(item) {
        if (!item)
            return null;
        if (item.visible && item.restPose !== undefined && item.timeout !== undefined)
            return item;
        for (let i = 0; i < item.children.length; i++) {
            const e = equaliser(item.children[i]);
            if (e)
                return e;
        }
        return null;
    }

    function test_timeout_change_reaches_the_shown_equaliser() {
        const h = createTemporaryObject(pair, tc);
        const m = h.model, v = h.view;
        tryCompare(v, "shownView", "idle", 1000);
        verify(m.show({ id: "media.player", kind: "media", title: "Song", subtitle: "Artist", playing: true },
                      "builtin:media") !== "", "show: " + m.lastError);
        tryCompare(v, "shownView", "compact", 1000);
        wait(0);
        const eq = equaliser(v);
        verify(eq !== null, "the media pill draws an equaliser");
        compare(eq.timeout, 30000);
        tryCompare(eq, "animating", true, 500);
        // the setting changes while the pill is shown
        v.equaliserTimeout = 300;
        tryCompare(eq, "timeout", 300, 500);
        tryCompare(eq, "animating", false, 2000);
        // 0 = no limit: it moves again and keeps moving
        v.equaliserTimeout = 0;
        tryCompare(eq, "timeout", 0, 500);
        tryCompare(eq, "animating", true, 500);
        wait(500);
        verify(eq.animating, "no limit");
    }
}
