// SPDX-License-Identifier: GPL-3.0-or-later
//
// Holds the content of one shape and swaps it: content with the same key is
// updated in place (values and text only, no dissolve); a new key dissolves the old content out
// (faster) and the new one in (after a short delay), or cross-fades them in the simple style.
// Content is centred horizontally and keeps its own layout size, so the shape around it
// can grow or shrink freely.
pragma ComponentBehavior: Bound
import QtQuick
import "../logic/motion/motion.mjs" as Motion

Item {
    id: stack

    property var motionOptions: null
    property var motionTokens: null     // style.motion
    property DissolveItem current: null
    property string currentKey: ""
    property int outgoing: 0
    // the point content scales about while it dissolves (the main shape grows from its top centre)
    property int scaleOrigin: Item.Center
    // the content that present() last sent out, for retime()
    property DissolveItem _leaving: null
    readonly property bool busy: outgoing > 0 || (current !== null && current.dissolving)

    function dissolveTimings() {
        return Motion.dissolve(motionTokens || {}, motionOptions);
    }

    /** Shows `component` with `props` under `key`; returns the content item. */
    function present(component, props, key, animate) {
        if (current && key === currentKey) {
            for (const k in props)
                current[k] = props[k];
            return current;
        }
        // scale and blur come with the timings: only the expressive style uses them
        const d = animate ? dissolveTimings() : null;
        const scale = d ? d.scale : 1;
        retire(d, scale);
        if (!component) {
            current = null;
            currentKey = key;
            return null;
        }
        const item = component.createObject(stack, props);
        if (!item) {
            console.warn("eyot: could not create content", key);
            currentKey = key;
            return null;
        }
        item.blurRadius = d ? d.blur : 0;
        item.transformOrigin = stack.scaleOrigin;
        const it = item;
        it.x = Qt.binding(() => Math.round((stack.width - it.width) / 2));
        current = item;
        currentKey = key;
        item.dissolveIn(d, scale);
        return item;
    }

    /**
     * Plays the dissolve that present() has just started with other timings `d` (same shape as
     * Motion.dissolve): the caller learns how the shape moves only after sizing the new content.
     * Call it in the same turn as present(), before a frame shows the first timings.
     */
    function retime(d) {
        if (!d)
            return;
        if (_leaving && _leaving.dissolving)
            _leaving.dissolveOut(d, d.scale);
        if (current && current.dissolving)
            current.dissolveIn(d, d.scale);
    }

    /** Dissolves the current content out and leaves the stack empty. */
    function clear(animate) {
        present(null, {}, "", animate);
    }

    function retire(d, scale) {
        const old = current;
        _leaving = old;
        if (!old)
            return;
        current = null;
        outgoing += 1;
        old.z = -1;
        // content that followed the shape's width keeps the width it had (it leaves in place)
        old.width = old.width;
        old.dissolvedOut.connect(() => {
            outgoing -= 1;
            if (stack._leaving === old)
                stack._leaving = null;
            old.destroy();
        });
        old.dissolveOut(d, scale);
    }
}
