// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QList>
#include <QRegion>
#include <QVariant>

namespace Eyot {

// One visible shape of the island in window coordinates (logical pixels).
struct ShapeRect {
    qreal x = 0;
    qreal y = 0;
    qreal width = 0;
    qreal height = 0;
    qreal radius = 0;
};

// Accepts what QML hands over: a list of {x, y, width, height, radius}
// objects (radius optional), a list of rects, or a single object or rect.
// Entries without a positive size are skipped.
QList<ShapeRect> parseShapes(const QVariant &value);

// A rounded rectangle as a region in whole pixels: a centre cross
// of two rectangles plus elliptic corners, grown by `slack` pixels on every
// side. The radius is clamped to half the smaller side.
QRegion roundedRegion(const ShapeRect &shape, int slack = 0);

// The union of the shapes.
QRegion shapesRegion(const QList<ShapeRect> &shapes, int slack = 0);

// The input region of the shapes grown by `slack`, without the `holes` (not
// grown): where clicks pass through to the surface beneath. Never
// empty: what is left of nothing is acceptNothingRegion().
QRegion inputRegion(const QList<ShapeRect> &shapes, const QList<ShapeRect> &holes, int slack = 0);

// The input region that accepts nothing: one pixel in the top-left corner,
// inside the top-margin band and away from any shape. An empty QRegion would
// mean "the whole surface".
QRegion acceptNothingRegion();

} // namespace Eyot
