// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QQuickImageProvider>

namespace Eyot {

// image://icon/<name>: a named icon of the current icon theme.
// Names are [A-Za-z0-9._-]{1,128}, as the model already enforces; anything
// else, or an icon the theme does not have, is an error, and the view shows
// its glyph instead. Pixmaps are made on the GUI thread (synchronous loads).
class IconProvider : public QQuickImageProvider
{
public:
    IconProvider();

    QPixmap requestPixmap(const QString &id, QSize *size, const QSize &requestedSize) override;

    static bool validName(const QString &name);
};

} // namespace Eyot
