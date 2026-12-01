// SPDX-License-Identifier: GPL-3.0-or-later
//
// Sound output: the rules as pure functions over the outputs AudioOutputWatch
// reports ({name, description, formFactor, bus, api, virtual, portName, portDescription,
// portType, portCount, age}). No Qt imports, no clock.
//
// A new default output, or a new active port of it (headphones plugged into the jack), is shown,
// except:
//   - in the first SETTLE_MS after the source starts (the audio server is still being read);
//   - port switches when `ports` is off;
//   - a Bluetooth output that becomes the default within HANDOVER_MS of appearing, while the
//     Bluetooth source is on: that source already says the headphones connected.

export const SETTLE_MS = 2000;
export const HANDOVER_MS = 5000;

function str(v) {
    return typeof v === "string" ? v.trim() : "";
}

// sourceSettings: settings.sources.audioOutput; bluetoothSettings: settings.sources.bluetooth.
export function optionsOf(sourceSettings, bluetoothSettings) {
    const s = sourceSettings || {};
    const b = bluetoothSettings || {};
    return {
        ports: s.ports !== false,
        bluetoothSource: b.enabled !== false && b.connections !== false
    };
}

export function isBluetooth(o) {
    const out = o || {};
    return str(out.api) === "bluez5" || str(out.bus) === "bluetooth" || str(out.portType) === "Bluetooth"
           || str(out.name).indexOf("bluez_") === 0;
}

// ctx: {sinceStart (ms since the source started), options}.
export function shouldShow(output, reason, ctx) {
    const o = output || {};
    const c = ctx || {};
    const opts = c.options || optionsOf({}, {});
    if (str(o.name) === "")
        return false;
    if (typeof c.sinceStart === "number" && c.sinceStart < SETTLE_MS)
        return false;
    if (reason === "port")
        return opts.ports;
    if (reason !== "device")
        return false;
    const age = Number(o.age);
    if (opts.bluetoothSource && isBluetooth(o) && isFinite(age) && age >= 0 && age < HANDOVER_MS)
        return false;
    return true;
}

const PORT_ICONS = {
    Headphones: "audio-headphones",
    Headset: "audio-headset",
    Handsfree: "audio-headset",
    Handset: "audio-headset",
    Earpiece: "audio-headset",
    HDMI: "video-display",
    TV: "video-display",
    Video: "video-display",
    Speaker: "audio-speakers",
    Car: "audio-speakers",
    HiFi: "audio-speakers",
    Portable: "audio-speakers"
};

const FORM_ICONS = {
    headphone: "audio-headphones",
    headset: "audio-headset",
    "hands-free": "audio-headset",
    handset: "audio-headset",
    tv: "video-display",
    speaker: "audio-speakers",
    internal: "audio-speakers",
    hifi: "audio-speakers",
    portable: "audio-speakers",
    car: "audio-speakers",
    computer: "audio-speakers"
};

export function iconOf(output) {
    const o = output || {};
    const port = PORT_ICONS[str(o.portType)];
    if (port)
        return port;
    const form = FORM_ICONS[str(o.formFactor)];
    if (form)
        return form;
    if (isBluetooth(o))
        return "audio-headphones";
    if (str(o.bus) === "usb")
        return "audio-card";
    return "audio-speakers";
}

// {title, detail}: the port's name when the device has several ports (or the port switched),
// with the device as detail; else the device's description.
export function labelsOf(output, reason) {
    const o = output || {};
    const device = str(o.description) || str(o.name);
    const port = str(o.portDescription);
    if (port !== "" && port !== device && (reason === "port" || Number(o.portCount) > 1))
        return { title: port, detail: device };
    return { title: device, detail: "" };
}
