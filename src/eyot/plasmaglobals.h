// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QFutureWatcher>
#include <QObject>
#include <QVariantMap>

namespace Eyot {

class FileWatch;

// Follows Plasma's global settings in kdeglobals: the animation speed
// (`[KDE] AnimationDurationFactor`) and the colours and font used to
// resolve "auto" tokens.
//
// kdeglobals is read with KConfig (cascade included). Changes are seen through
// an inotify watch on the user's file that is re-armed after atomic saves, so
// writes with and without KConfig's change notification are both followed and
// nothing polls. Re-reads after start-up run on a worker thread.
class PlasmaGlobals : public QObject
{
    Q_OBJECT
public:
    struct Values {
        double animationFactor = 1.0;
        QVariantMap theme;
        bool operator==(const Values &o) const
        {
            return animationFactor == o.animationFactor && theme == o.theme;
        }
    };

    explicit PlasmaGlobals(QObject *parent = nullptr);
    ~PlasmaGlobals() override;

    static Values read();
    static QString kdeglobalsPath();
    // The icon theme of kdeglobals ([Icons] Theme, "breeze" when unset; "" without KConfig).
    // Plasma's platform theme tells Qt; without it (QT_QPA_PLATFORMTHEME=generic, to save libraries)
    // the host sets it itself.
    static QString iconTheme();

    void loadNow();
    double animationFactor() const { return m_values.animationFactor; }
    QVariantMap theme() const { return m_values.theme; }

Q_SIGNALS:
    void animationFactorChanged();
    void themeChanged();

private:
    void reloadAsync();
    void apply(const Values &v);

    FileWatch *m_watch = nullptr;
    QFutureWatcher<Values> m_future;
    bool m_reloadPending = false;
    Values m_values;
};

} // namespace Eyot
