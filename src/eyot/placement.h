// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QObject>
#include <QPointer>
#include <QString>
#include <QVariantList>
#include <QVariantMap>
#include <QWindow>
#include <QtQml/qqmlregistration.h>

class QDBusPendingCallWatcher;
class QDBusServiceWatcher;
class QFileSystemWatcher;
class QScreen;
class QTimer;

namespace Eyot {

// Reads the panels of the Plasma shell for the "in the top panel" placement,
// as singleton `PanelProbe` in `import Eyot.Host`.
//
// It asks the shell through its scripting interface (org.kde.PlasmaShell.evaluateScript) with a
// script that only reads: the location, thickness, floating and hiding mode of every panel and
// the geometry of its screen. Nothing is written and no Plasma configuration file is touched.
// It does nothing until `active` is set. While active it asks again, without polling, when:
// the shell (re)appears on the bus, a screen is added, removed or changes, or one of the shell's
// configuration files changes on disk (inotify; the shell writes them when panels change).
// Requests are debounced and never start the shell (no D-Bus activation).
//
// `result` = {ok, panels: [{location, thickness, floating, hiding, screen: {x, y, width,
// height}}], error} (and `pending` before the first answer); the choice of the panel per screen
// is made in QML (views/placement.mjs).
class PanelProbe : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    Q_PROPERTY(bool active READ active WRITE setActive NOTIFY activeChanged)
    Q_PROPERTY(QVariantMap result READ result NOTIFY resultChanged)
    // Answers received so far (Diagnostics; constant while nothing changes: no polling).
    Q_PROPERTY(int probes READ probes NOTIFY probesChanged)

public:
    explicit PanelProbe(QObject *parent = nullptr);
    ~PanelProbe() override;

    bool active() const { return m_active; }
    void setActive(bool active);
    QVariantMap result() const { return m_result; }
    int probes() const { return m_probes; }

    // Asks the shell again (debounced).
    Q_INVOKABLE void refresh();

    // The read-only script sent to the shell, and the parser of its output (for tests).
    static QString script();
    static QVariantMap parseOutput(const QString &output);

Q_SIGNALS:
    void activeChanged();
    void resultChanged();
    void probesChanged();

private:
    void schedule(int delayMs);
    void probe();
    void finished(QDBusPendingCallWatcher *call);
    void setResult(const QVariantMap &result);
    void watchFiles();
    void watchScreen(QScreen *screen);

    bool m_active = false;
    bool m_pending = false;
    int m_probes = 0;
    QVariantMap m_result;
    QTimer *m_debounce = nullptr;
    QTimer *m_settle = nullptr;
    QDBusServiceWatcher *m_shellWatch = nullptr;
    QFileSystemWatcher *m_files = nullptr;
    QList<QMetaObject::Connection> m_connections;
};

// Lets a layer-shell surface overlap the panels (exclusive zone -1) or stay below them
// (exclusive zone 0). Used by the "in the top panel" placement.
// `left` >= 0 anchors the surface to the top and left edges with that left margin (the island
// on a panel widget's anchor); -1 keeps it anchored to the top only, centred.
class PanelOverlap : public QObject
{
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QWindow *window READ window WRITE setWindow NOTIFY windowChanged)
    Q_PROPERTY(bool overlap READ overlap WRITE setOverlap NOTIFY overlapChanged)
    Q_PROPERTY(int left READ left WRITE setLeft NOTIFY leftChanged)

public:
    explicit PanelOverlap(QObject *parent = nullptr);

    QWindow *window() const { return m_window; }
    void setWindow(QWindow *window);
    bool overlap() const { return m_overlap; }
    void setOverlap(bool overlap);
    int left() const { return m_left; }
    void setLeft(int left);

Q_SIGNALS:
    void windowChanged();
    void overlapChanged();
    void leftChanged();

private:
    void apply();

    QPointer<QWindow> m_window;
    bool m_overlap = false;
    int m_left = -1;
};

} // namespace Eyot
