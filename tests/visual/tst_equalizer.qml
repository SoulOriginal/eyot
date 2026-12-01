// SPDX-License-Identifier: GPL-3.0-or-later
//
// The media equaliser: a running spectrum is drawn without a frame timer of our
// own, the timeout stops the motion, and nothing runs while paused.

import QtQuick
import QtTest
import "../../qml/components"

Item {
    id: top
    width: 200
    height: 100

    QtObject {
        id: fakeSpectrum
        property bool running: false
        property var levels: []
    }

    Equalizer {
        id: eq
        bars: 4
        maxHeight: 20
        timeout: 0
    }

    TestCase {
        name: "Equalizer"
        when: windowShown

        function init() {
            eq.playing = false;
            eq.timeout = 0;
            eq.spectrum = null;
            fakeSpectrum.running = false;
            fakeSpectrum.levels = [];
        }

        function test_paused_is_still() {
            verify(!eq.animating);
        }

        function test_own_frames_while_playing() {
            eq.playing = true;
            verify(eq.animating);
            verify(!eq.external);
            eq.playing = false;
            verify(!eq.animating);
        }

        function test_spectrum_levels_are_drawn() {
            eq.spectrum = fakeSpectrum;
            eq.playing = true;
            verify(!eq.external);              // not running yet: our own frames
            fakeSpectrum.levels = [0.1, 0.5, 1, 0.25];
            fakeSpectrum.running = true;
            verify(eq.external);
            verify(eq.animating);
            const bar = findChild(eq, "eqBar2");
            verify(bar !== null);
            compare(bar.height, 20);
            compare(findChild(eq, "eqBar1").height, 10);
            fakeSpectrum.running = false;
            verify(!eq.external);
        }

        function test_timeout_stops_the_motion() {
            eq.timeout = 100;
            eq.playing = true;
            verify(eq.animating);
            tryVerify(function () { return !eq.animating; }, 2000);
            eq.hovered = true;                 // hover starts it again
            verify(eq.animating);
            eq.hovered = false;
            tryVerify(function () { return !eq.animating; }, 2000);
            eq.trackKey = "next";              // so does a new track
            verify(eq.animating);
        }
    }
}
