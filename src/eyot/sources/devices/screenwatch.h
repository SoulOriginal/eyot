// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QObject>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

class QScreen;

namespace Eyot {

// The screens the compositor offers, for the display source:
//
//   ScreenWatch {
//       onScreensChanged: source.screensChanged(watch.screens)
//   }
//
// `screens` lists {name, manufacturer, model, serialNumber} of QGuiApplication::screens(),
// from screenAdded and screenRemoved (a screen being removed is left out). Nothing runs
// between changes.
class ScreenWatch : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QVariantList screens READ screens NOTIFY screensChanged)

public:
    explicit ScreenWatch(QObject *parent = nullptr);

    QVariantList screens() const;

Q_SIGNALS:
    void screensChanged();

private:
    void removed(QScreen *screen);

    QScreen *m_leaving = nullptr;
};

} // namespace Eyot
