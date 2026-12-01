// SPDX-License-Identifier: GPL-3.0-or-later
#include "iconprovider.h"

#include <QIcon>
#include <QRegularExpression>

#include <algorithm>

namespace Eyot {

namespace {
constexpr int kDefaultSize = 64;
constexpr int kMaxSize = 512;
} // namespace

IconProvider::IconProvider()
    : QQuickImageProvider(QQuickImageProvider::Pixmap)
{
}

bool IconProvider::validName(const QString &name)
{
    static const QRegularExpression re(QStringLiteral("^[A-Za-z0-9._-]{1,128}$"));
    return re.match(name).hasMatch();
}

QPixmap IconProvider::requestPixmap(const QString &id, QSize *size, const QSize &requestedSize)
{
    if (!validName(id))
        return {};
    const QIcon icon = QIcon::fromTheme(id);
    if (icon.isNull())
        return {};
    const int w = requestedSize.width() > 0 ? requestedSize.width() : kDefaultSize;
    const int h = requestedSize.height() > 0 ? requestedSize.height() : w;
    const QSize wanted(std::min(w, kMaxSize), std::min(h, kMaxSize));
    const QPixmap pixmap = icon.pixmap(wanted);
    if (size)
        *size = pixmap.size();
    return pixmap;
}

} // namespace Eyot
