// SPDX-License-Identifier: GPL-3.0-or-later
//
// Base of every content layer: it can dissolve in and out: opacity, scale and a blur
// that exists only while it runs (the MultiEffect layer is enabled only while the blur is
// above zero, so no effect layer exists at rest).
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects

Item {
    id: root

    property real blurAmount: 0
    property real blurRadius: 12
    readonly property bool dissolving: inAnim.running || outAnim.running

    signal dissolvedOut()

    layer.enabled: blurAmount > 0.003 && blurRadius >= 1
    layer.smooth: true
    layer.effect: MultiEffect {
        blurEnabled: true
        blurMax: Math.max(1, Math.round(root.blurRadius))
        blur: Math.max(0, Math.min(1, root.blurAmount))
        autoPaddingEnabled: true
    }

    /** d = Motion.dissolve(...); scaleFrom = motion.contentScale */
    function dissolveIn(d, scaleFrom) {
        outAnim.stop();
        if (!d || d.inMs <= 0) {
            inAnim.stop();
            root.opacity = 1;
            root.scale = 1;
            root.blurAmount = 0;
            return;
        }
        root.opacity = 0;
        root.scale = scaleFrom;
        root.blurAmount = 1;
        inDelay.duration = d.delayMs;
        for (const a of [inOpacity, inScale, inBlur]) {
            a.easing.bezierCurve = d.inCurve.points;
            a.duration = d.inMs;
        }
        inScale.from = scaleFrom;
        inAnim.restart();
    }

    function dissolveOut(d, scaleTo) {
        inAnim.stop();
        if (!d || d.outMs <= 0) {
            root.dissolvedOut();
            return;
        }
        for (const a of [outOpacity, outScale, outBlur]) {
            a.easing.bezierCurve = d.outCurve.points;
            a.duration = d.outMs;
        }
        outOpacity.from = root.opacity;
        outScale.from = root.scale;
        outScale.to = scaleTo;
        outBlur.from = root.blurAmount;
        outAnim.restart();
    }

    SequentialAnimation {
        id: inAnim
        PauseAnimation { id: inDelay; duration: 0 }
        ParallelAnimation {
            NumberAnimation { id: inOpacity; target: root; property: "opacity"; from: 0; to: 1; easing.type: Easing.BezierSpline }
            NumberAnimation { id: inScale; target: root; property: "scale"; to: 1; easing.type: Easing.BezierSpline }
            NumberAnimation { id: inBlur; target: root; property: "blurAmount"; from: 1; to: 0; easing.type: Easing.BezierSpline }
        }
    }
    ParallelAnimation {
        id: outAnim
        NumberAnimation { id: outOpacity; target: root; property: "opacity"; to: 0; easing.type: Easing.BezierSpline }
        NumberAnimation { id: outScale; target: root; property: "scale"; easing.type: Easing.BezierSpline }
        NumberAnimation { id: outBlur; target: root; property: "blurAmount"; to: 1; easing.type: Easing.BezierSpline }
        onFinished: root.dissolvedOut()
    }
}
