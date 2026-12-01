// SPDX-License-Identifier: GPL-3.0-or-later
//
// OSD HUD rules: classification by icon name in mirror mode, the
// HUD dictionaries, per-HUD switches, the user-originated rules of replace mode and the
// effective mode.

import QtQuick
import QtTest

import "../../qml/sources/system/osd.mjs" as Osd

TestCase {
    name: "SystemOsd"

    readonly property var all: ({ sources: { osd: { enabled: true, mode: "mirror", huds: Osd.HUD_TYPES } } })

    function only(types) {
        return { sources: { osd: { enabled: true, mode: "mirror", huds: types } } };
    }

    function test_classify_data() {
        return [
            { tag: "volume high", icon: "audio-volume-high", type: "volume" },
            { tag: "volume low", icon: "audio-volume-low", type: "volume" },
            { tag: "volume over", icon: "audio-volume-high-danger", type: "volume" },
            { tag: "muted", icon: "audio-volume-muted", type: "mute" },
            { tag: "mic", icon: "microphone-sensitivity-high", type: "microphone" },
            { tag: "mic muted", icon: "microphone-sensitivity-muted", type: "microphone" },
            { tag: "brightness", icon: "video-display-brightness", type: "brightness" },
            { tag: "kbd brightness", icon: "input-keyboard-brightness", type: "keyboardBrightness" },
            { tag: "layout", icon: "keyboard-layout", type: "layout" },
            { tag: "powersave", icon: "battery-profile-powersave", type: "powerProfile" },
            { tag: "balanced", icon: "speedometer", type: "powerProfile" },
            { tag: "performance", icon: "battery-profile-performance", type: "powerProfile" },
            { tag: "touchpad", icon: "input-touchpad-on", type: "" },
            { tag: "desktop", icon: "user-desktop", type: "" },
            { tag: "empty", icon: "", type: "" },
            { tag: "undefined", icon: undefined, type: "" }
        ];
    }

    function test_classify(data) {
        compare(Osd.classify(data.icon), data.type);
    }

    function test_mirror_volume_bar() {
        const h = Osd.fromOsdProgress("audio-volume-high", 95, 100, "", all);
        compare(h.kind, "hud");
        compare(h.icon, "audio-volume-high");
        compare(h.progress, 0.95);
        compare(h.title, "95");
        compare(h.mergeKey, "eyot.osd.audio");
        verify(h.subtitle === undefined);
    }

    function test_mirror_volume_above_hundred_scales_to_maximum() {
        const h = Osd.fromOsdProgress("audio-volume-high-warning", 120, 150, "", all);
        compare(h.progress, 1.2);
        compare(h.maximum, 1.5);
        verify(Osd.fromOsdProgress("audio-volume-high", 50, 100, "", all).maximum === undefined);
        compare(h.title, "120");
    }

    function test_mirror_progress_clamps_and_rounds() {
        compare(Osd.fromOsdProgress("audio-volume-low", -5, 100, "", all).progress, 0);
        compare(Osd.fromOsdProgress("audio-volume-high", 140, 100, "", all).progress, 1);
        compare(Osd.fromOsdProgress("audio-volume-high", 33.6, 100, "", all).title, "34");
        // a maximum below 100 is not trusted
        compare(Osd.fromOsdProgress("audio-volume-high", 50, 0, "", all).progress, 0.5);
    }

    function test_mirror_additional_text_is_subtitle() {
        const h = Osd.fromOsdProgress("audio-volume-medium", 40, 100, "Player", all);
        compare(h.subtitle, "Player");
    }

    function test_mirror_mute_text_is_kept_as_is() {
        // Plasma localises the text; it is shown, never parsed
        const h = Osd.fromOsdText("audio-volume-muted", "Звук выключен", all);
        compare(h.title, "Звук выключен");
        compare(h.icon, "audio-volume-muted");
        compare(h.mergeKey, "eyot.osd.audio");
        verify(h.progress === undefined);
    }

    function test_mirror_output_switch_text_is_not_mirrored() {
        // a default output switch arrives as osdText(symbolic volume icon, device name);
        // the audio output source shows it, the mirror must not show it a second time
        compare(Osd.fromOsdText("audio-volume-high-symbolic", "Speakers", all), null);
        compare(Osd.fromOsdText("audio-volume-low-symbolic", "HDMI", all), null);
        compare(Osd.fromOsdText("audio-volume-muted-symbolic", "Headphones", all), null);
        compare(Osd.fromOsdText("audio-volume-high", "Speakers", all), null);
        compare(Osd.fromOsdText("audio-card-symbolic", "USB Audio", all), null);
        // muting still comes through
        verify(Osd.fromOsdText("audio-volume-muted", "Muted", all) !== null);
        compare(Osd.fromOsdText("audio-volume-muted-rtl", "Muted", all).mergeKey, "eyot.osd.audio");
        // and volume bars are unaffected
        verify(Osd.fromOsdProgress("audio-volume-high-symbolic", 40, 100, "", all) !== null);
    }

    function test_mirror_mute_and_volume_share_a_pill() {
        compare(Osd.fromOsdText("audio-volume-muted", "x", all).mergeKey,
                Osd.fromOsdProgress("audio-volume-high", 100, 100, "", all).mergeKey);
        verify(Osd.fromOsdProgress("microphone-sensitivity-high", 100, 100, "", all).mergeKey
               !== Osd.fromOsdProgress("audio-volume-high", 100, 100, "", all).mergeKey);
    }

    function test_mirror_microphone() {
        const muted = Osd.fromOsdText("microphone-sensitivity-muted", "Microphone muted", all);
        compare(muted.icon, "microphone-sensitivity-muted");
        compare(muted.title, "Microphone muted");
        const on = Osd.fromOsdProgress("microphone-sensitivity-high", 100, 100, "", all);
        compare(on.progress, 1);
        compare(on.mergeKey, "eyot.osd.microphone");
    }

    function test_mirror_layout_and_profile_texts() {
        const l = Osd.fromOsdText("keyboard-layout", "English (US)", all);
        compare(l.title, "English (US)");
        compare(l.mergeKey, "eyot.osd.layout");
        const p = Osd.fromOsdText("speedometer", "Balanced", all);
        compare(p.title, "Balanced");
        compare(p.mergeKey, "eyot.osd.powerProfile");
    }

    function test_mirror_several_displays_text() {
        const h = Osd.fromOsdText("video-display-brightness", "A: 50%\nB: 80%", all);
        compare(h.title, "A: 50%\nB: 80%");
        compare(h.mergeKey, "eyot.osd.brightness");
    }

    function test_mirror_unknown_icons_are_ignored() {
        compare(Osd.fromOsdText("input-touchpad-off", "Touchpad off", all), null);
        compare(Osd.fromOsdProgress("something-else", 10, 100, "", all), null);
    }

    function test_per_hud_switches() {
        const s = only(["brightness"]);
        compare(Osd.fromOsdProgress("audio-volume-high", 50, 100, "", s), null);
        compare(Osd.fromOsdText("audio-volume-muted", "m", s), null);
        compare(Osd.fromOsdText("keyboard-layout", "US", s), null);
        verify(Osd.fromOsdProgress("video-display-brightness", 50, 100, "", s) !== null);
        // mute can be off while volume stays on
        const v = only(["volume"]);
        verify(Osd.fromOsdProgress("audio-volume-high", 50, 100, "", v) !== null);
        compare(Osd.fromOsdText("audio-volume-muted", "m", v), null);
        // missing list = all
        verify(Osd.fromOsdText("keyboard-layout", "US", {}) !== null);
    }

    function test_icon_names_are_valid_activity_icons() {
        const re = /^[A-Za-z0-9._-]{1,128}$/;
        for (const p of [0, 10, 50, 90, 110, 140]) {
            verify(re.test(Osd.volumeIcon(p, false)));
            verify(re.test(Osd.microphoneIcon(p, false)));
        }
    }

    // ---- replace mode -------------------------------------------------------------------

    function test_volume_icons() {
        compare(Osd.volumeIcon(0, false), "audio-volume-muted");
        compare(Osd.volumeIcon(25, false), "audio-volume-low");
        compare(Osd.volumeIcon(26, false), "audio-volume-medium");
        compare(Osd.volumeIcon(100, false), "audio-volume-high");
        compare(Osd.volumeIcon(120, false), "audio-volume-high-warning");
        compare(Osd.volumeIcon(150, false), "audio-volume-high-danger");
        compare(Osd.volumeIcon(80, true), "audio-volume-muted");
        compare(Osd.microphoneIcon(80, true), "microphone-sensitivity-muted");
        compare(Osd.microphoneIcon(100, false), "microphone-sensitivity-high");
    }

    function test_sink_hud() {
        const v = Osd.sinkHud(45, false, "Muted", all);
        compare(v.icon, "audio-volume-medium");
        compare(v.progress, 0.45);
        compare(v.title, "45");
        const over = Osd.sinkHud(120, false, "Muted", all);
        compare(over.progress, 1.2);
        compare(over.maximum, 1.5);
        const m = Osd.sinkHud(45, true, "Muted", all);
        compare(m.icon, "audio-volume-muted");
        compare(m.title, "Muted");
        verify(m.progress === undefined);
        compare(Osd.sinkHud(45, true, "Muted", only(["volume"])), null);
        compare(Osd.sinkHud(45, false, "Muted", only(["mute"])), null);
    }

    function test_source_hud() {
        compare(Osd.sourceHud(60, false, "Mic off", all).icon, "microphone-sensitivity-medium");
        compare(Osd.sourceHud(60, true, "Mic off", all).title, "Mic off");
        compare(Osd.sourceHud(60, true, "Mic off", only(["volume"])), null);
    }

    function test_brightness_only_for_user_contexts() {
        const h = Osd.brightnessHud(9500, 10000, "brightness_key", all);
        compare(h.progress, 0.95);
        compare(h.icon, "video-display-brightness");
        compare(Osd.brightnessHud(3000, 10000, "profile_brightness", all), null);
        compare(Osd.brightnessHud(3000, 10000, "", all), null);
        compare(Osd.brightnessHud(3000, 10000, "brightness_key", only(["volume"])), null);
        compare(Osd.percentOf(5, 0), 0);
        compare(Osd.percentOf(255, 255), 100);
    }

    function test_keyboard_brightness() {
        compare(Osd.keyboardBrightnessHud(2, 3, all).title, "67");
        compare(Osd.keyboardBrightnessHud(2, 3, only([])), null);
    }

    function test_layout_names_from_cached_list() {
        const list = [["de", "", "German"], ["us", "", "English (US)"], ["ru", "phonetic", ""]];
        compare(Osd.layoutName(list, 1).long, "English (US)");
        compare(Osd.layoutName(list, 1).short, "us");
        compare(Osd.layoutName(list, 2).long, "ru (phonetic)");
        compare(Osd.layoutName(list, 7).long, "");
        compare(Osd.layoutName(null, 0).long, "");
        compare(Osd.layoutHud(list, 0, all).title, "German");
        compare(Osd.layoutHud(list, 9, all), null);
        compare(Osd.layoutHud(list, 0, only(["volume"])), null);
    }

    function test_power_profile() {
        const names = { "power-saver": "Power Save", balanced: "Balanced", performance: "Performance" };
        compare(Osd.powerProfileHud("power-saver", names, all).icon, "battery-profile-powersave");
        compare(Osd.powerProfileHud("balanced", names, all).icon, "speedometer");
        compare(Osd.powerProfileHud("performance", names, all).title, "Performance");
        compare(Osd.powerProfileHud("custom", names, all).title, "custom");
        compare(Osd.powerProfileHud("", names, all), null);
    }

    function test_key_correlation() {
        let s = Osd.keyState(1000);
        // nothing during the settle window after start-up
        compare(Osd.changeShown(s, "sink", 1500, false), false);
        compare(Osd.changeShown(s, "sink", 2100, false), true);
        // keys only: a change needs its own shortcut just before
        compare(Osd.changeShown(s, "sink", 3000, true), false);
        s = Osd.onShortcut(s, "kmix", "increase_volume", 3000);
        compare(Osd.changeShown(s, "sink", 3050, true), true);
        compare(Osd.changeShown(s, "source", 3050, true), false);
        compare(Osd.changeShown(s, "sink", 4100, true), false);
        s = Osd.onShortcut(s, "kmix", "mic_mute", 5000);
        compare(Osd.changeShown(s, "source", 5010, true), true);
        s = Osd.onShortcut(s, "org_kde_powerdevil", "Increase Keyboard Brightness", 6000);
        compare(Osd.changeShown(s, "keyboardBrightness", 6010, true), true);
        s = Osd.onShortcut(s, "org_kde_powerdevil", "powerProfile", 7000);
        compare(Osd.changeShown(s, "powerProfile", 7200, true), true);
        compare(Osd.changeShown(s, "sink", 7200, true), false);
        // other components and shortcuts do not count
        s = Osd.onShortcut(s, "kwin", "increase_volume", 8000);
        compare(Osd.changeShown(s, "sink", 8010, true), false);
        s = Osd.onShortcut(s, "kmix", "push_to_talk", 9000);
        compare(Osd.changeShown(s, "source", 9010, true), false);
        // a default-device switch settles again, keys or not
        s = Osd.onShortcut(s, "kmix", "decrease_volume", 10000);
        s = Osd.onDeviceSwitch(s, 10000);
        compare(Osd.changeShown(s, "sink", 10100, true), false);
        compare(Osd.changeShown(s, "sink", 11100, false), true);
    }

    function test_effective_mode() {
        const mirror = { sources: { osd: { enabled: true, mode: "mirror" } } };
        const replace = { sources: { osd: { enabled: true, mode: "replace" } } };
        const off = { sources: { osd: { enabled: false, mode: "replace" } } };
        compare(Osd.effectiveMode(mirror, true, false), "mirror");
        compare(Osd.effectiveMode(replace, true, false), "replace");
        // without PulseAudioQt replace mode is not offered
        compare(Osd.effectiveMode(replace, false, false), "mirror");
        // the user turned Plasma's pop-ups back on
        compare(Osd.effectiveMode(replace, true, true), "mirror");
        compare(Osd.effectiveMode(off, true, false), "off");
        compare(Osd.effectiveMode({}, true, false), "mirror");
    }
}
