// SPDX-License-Identifier: GPL-3.0-or-later
//
// The viscous split and merge: the main shape and the detached circles as
// one smooth-minimum field. It exists only while a split or merge runs (the view loads it on
// demand); at rest the island is drawn with plain rectangles of the same geometry.
pragma ComponentBehavior: Bound
import QtQuick

ShaderEffect {
    id: goo

    // Geometry in the coordinates of the parent (the island's surface). The item covers only the
    // band of the island: the bounding box of the main shape and the circles (stretched), grown
    // by what the field draws outside them (neck, shadow, highlight) and snapped to device
    // pixels, so the shader runs on that box instead of the whole surface. The uniforms below
    // are the same geometry in the item's own coordinates.
    property rect mainArea: Qt.rect(0, 0, 0, 0)
    property rect circleAreaA: Qt.rect(0, 0, 0, 0)
    property rect circleAreaB: Qt.rect(0, 0, 0, 0)

    property real mainRadius: 0
    property real attached: 0
    property real kA: 0
    property real kB: 0
    property point stretchA: Qt.point(1, 1)
    property point stretchB: Qt.point(1, 1)
    property color fillColor: "black"
    property color edgeColor: "transparent"
    property real edgeWidth: 0
    property color highlightColor: "transparent"
    property color shadowColor: "transparent"
    property real shadowBlur: 0
    property real shadowOffsetY: 0
    property real aa: 1

    /** What the field draws outside the shapes: the neck (k / 2), the shadow, the highlight. */
    readonly property real margin: Math.max(kA, kB) / 2 + 2 * Math.max(0, shadowBlur)
                                   + Math.abs(shadowOffsetY) + 1 + 2 * aa
    readonly property rect band: goo.bounds(mainArea, circleAreaA, stretchA, circleAreaB, stretchB,
                                            margin, aa)

    x: band.x
    y: band.y
    width: band.width
    height: band.height

    property size itemSize: Qt.size(width, height)
    property rect mainRect: Qt.rect(mainArea.x - band.x, mainArea.y - band.y, mainArea.width, mainArea.height)
    property rect circleA: circleAreaA.width >= 0.5
                           ? Qt.rect(circleAreaA.x - band.x, circleAreaA.y - band.y, circleAreaA.width, circleAreaA.height)
                           : Qt.rect(0, 0, 0, 0)
    property rect circleB: circleAreaB.width >= 0.5
                           ? Qt.rect(circleAreaB.x - band.x, circleAreaB.y - band.y, circleAreaB.width, circleAreaB.height)
                           : Qt.rect(0, 0, 0, 0)

    fragmentShader: Qt.resolvedUrl("../../shaders/goo.frag.qsb")

    /**
     * Bounding box of the main rectangle and the circles (each scaled by its stretch about its
     * centre, as the shader draws it), grown by `grow` and snapped outwards to `pixel`.
     * Absent shapes (width or height under 0.5) do not count; nothing present gives an empty box.
     */
    function bounds(main, a, sa, b, sb, grow, pixel) {
        let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
        const add = (r, sx, sy) => {
            if (r.width < 0.5 || r.height < 0.5)
                return;
            const cx = r.x + r.width / 2, cy = r.y + r.height / 2;
            const hx = r.width / 2 * Math.max(1, sx), hy = r.height / 2 * Math.max(1, sy);
            x0 = Math.min(x0, cx - hx);
            y0 = Math.min(y0, cy - hy);
            x1 = Math.max(x1, cx + hx);
            y1 = Math.max(y1, cy + hy);
        };
        add(main, 1, 1);
        add(a, sa.x, sa.y);
        add(b, sb.x, sb.y);
        if (x0 > x1)
            return Qt.rect(0, 0, 0, 0);
        const px = pixel > 0 ? pixel : 1;
        const l = Math.floor((x0 - grow) / px) * px, t = Math.floor((y0 - grow) / px) * px;
        const r = Math.ceil((x1 + grow) / px) * px, btm = Math.ceil((y1 + grow) / px) * px;
        return Qt.rect(l, t, r - l, btm - t);
    }
}
