// SPDX-License-Identifier: GPL-3.0-or-later
#include "screenwatch.h"

#include <QGuiApplication>
#include <QScreen>

namespace Eyot {

ScreenWatch::ScreenWatch(QObject *parent)
    : QObject(parent)
{
    auto *app = qobject_cast<QGuiApplication *>(QCoreApplication::instance());
    if (!app)
        return;
    connect(app, &QGuiApplication::screenAdded, this, &ScreenWatch::screensChanged);
    connect(app, &QGuiApplication::screenRemoved, this, &ScreenWatch::removed);
}

void ScreenWatch::removed(QScreen *screen)
{
    // Left out of the list even if Qt still lists it while it is being removed.
    m_leaving = screen;
    Q_EMIT screensChanged();
    m_leaving = nullptr;
}

QVariantList ScreenWatch::screens() const
{
    QVariantList out;
    if (!qobject_cast<QGuiApplication *>(QCoreApplication::instance()))
        return out;
    const QList<QScreen *> all = QGuiApplication::screens();
    for (QScreen *s : all) {
        if (!s || s == m_leaving)
            continue;
        out.append(QVariantMap{
            {QStringLiteral("name"), s->name()},
            {QStringLiteral("manufacturer"), s->manufacturer()},
            {QStringLiteral("model"), s->model()},
            {QStringLiteral("serialNumber"), s->serialNumber()},
        });
    }
    return out;
}

} // namespace Eyot
