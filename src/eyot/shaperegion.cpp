// SPDX-License-Identifier: GPL-3.0-or-later
#include "shaperegion.h"

#include <QJSValue>
#include <QRect>
#include <QRectF>
#include <QVariantList>
#include <QVariantMap>

#include <algorithm>
#include <cmath>

namespace Eyot {

namespace {

bool finitePositive(qreal v)
{
    return std::isfinite(v) && v > 0;
}

bool toShape(const QVariant &v, ShapeRect *out)
{
    ShapeRect s;
    const int type = v.metaType().id();
    if (type == QMetaType::QRectF || type == QMetaType::QRect) {
        const QRectF r = v.toRectF();
        s.x = r.x();
        s.y = r.y();
        s.width = r.width();
        s.height = r.height();
    } else if (type == QMetaType::QVariantMap) {
        const QVariantMap m = v.toMap();
        s.x = m.value(QStringLiteral("x")).toReal();
        s.y = m.value(QStringLiteral("y")).toReal();
        s.width = m.value(QStringLiteral("width")).toReal();
        s.height = m.value(QStringLiteral("height")).toReal();
        s.radius = m.value(QStringLiteral("radius")).toReal();
    } else {
        return false;
    }
    if (!std::isfinite(s.x) || !std::isfinite(s.y) || !finitePositive(s.width) || !finitePositive(s.height))
        return false;
    if (!std::isfinite(s.radius) || s.radius < 0)
        s.radius = 0;
    *out = s;
    return true;
}

} // namespace

QList<ShapeRect> parseShapes(const QVariant &value)
{
    QList<ShapeRect> out;
    QVariant v = value;
    if (v.metaType().id() == qMetaTypeId<QJSValue>())
        v = v.value<QJSValue>().toVariant();
    if (v.metaType().id() == QMetaType::QVariantList) {
        const QVariantList list = v.toList();
        for (const QVariant &e : list) {
            ShapeRect s;
            if (toShape(e, &s))
                out.append(s);
        }
    } else {
        ShapeRect s;
        if (toShape(v, &s))
            out.append(s);
    }
    return out;
}

QRegion roundedRegion(const ShapeRect &shape, int slack)
{
    const int x0 = int(std::floor(shape.x)) - slack;
    const int y0 = int(std::floor(shape.y)) - slack;
    const int x1 = int(std::ceil(shape.x + shape.width)) + slack;
    const int y1 = int(std::ceil(shape.y + shape.height)) + slack;
    const int w = x1 - x0;
    const int h = y1 - y0;
    if (w <= 0 || h <= 0)
        return {};

    const int r = std::min(int(std::lround(shape.radius)) + (shape.radius > 0 ? slack : 0), std::min(w, h) / 2);
    if (r < 1)
        return QRegion(x0, y0, w, h);

    const int d = 2 * r;
    QRegion region(x0 + r, y0, w - d, h);
    region += QRegion(x0, y0 + r, w, h - d);
    region += QRegion(QRect(x0, y0, d, d), QRegion::Ellipse);
    region += QRegion(QRect(x1 - d, y0, d, d), QRegion::Ellipse);
    region += QRegion(QRect(x0, y1 - d, d, d), QRegion::Ellipse);
    region += QRegion(QRect(x1 - d, y1 - d, d, d), QRegion::Ellipse);
    return region;
}

QRegion shapesRegion(const QList<ShapeRect> &shapes, int slack)
{
    QRegion region;
    for (const ShapeRect &s : shapes)
        region += roundedRegion(s, slack);
    return region;
}

QRegion acceptNothingRegion()
{
    return QRegion(0, 0, 1, 1);
}

QRegion inputRegion(const QList<ShapeRect> &shapes, const QList<ShapeRect> &holes, int slack)
{
    QRegion region = shapesRegion(shapes, slack);
    if (!holes.isEmpty())
        region -= shapesRegion(holes);
    return region.isEmpty() ? acceptNothingRegion() : region;
}

} // namespace Eyot
