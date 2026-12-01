// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "ratelimit.h"

#include <QDBusConnection>
#include <QDBusContext>
#include <QElapsedTimer>
#include <QList>
#include <QObject>
#include <QSet>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class QDBusServiceWatcher;
class QJSEngine;
class QQmlEngine;
class QTimer;

namespace Eyot {

// The panel widget's interface io.github.eyotisland.Eyot1.Panel (api.md
// "Panel interface"), on <path>/Panel, and the anchors it registers, as singleton `PanelAnchors`
// in `import Eyot.Host`.
//
// An anchor is runtime state: the place of a panel widget on its screen, registered by the
// widget's connection (the shell). It lives while that connection is on the bus and the widget
// does not release it. Nothing is written to the settings: the island follows an
// anchor when placement.followAnchor is on, and goes back to placement.mode when the last anchor
// of a screen goes. The placement itself is chosen in QML (views/placement.mjs); QML reports back
// what the bus shows (rest size, hidden, following).
class PanelService : public QObject, protected QDBusContext
{
    Q_OBJECT
    QML_NAMED_ELEMENT(PanelAnchors)
    QML_SINGLETON

    // D-Bus properties (read by the generated adaptor).
    Q_PROPERTY(int RestWidth READ restWidth)
    Q_PROPERTY(int RestHeight READ restHeight)
    Q_PROPERTY(bool Hidden READ hidden)
    Q_PROPERTY(bool Following READ following)
    Q_PROPERTY(QStringList Anchors READ anchorKeys)

    // QML.
    // [{key, id, owner, serial, screen, screenX, screenY, screenWidth, screenHeight, x, y, width,
    //   height, thickness, edge, floating}], oldest first
    Q_PROPERTY(QVariantList anchors READ anchors NOTIFY anchorsChanged)
    Q_PROPERTY(int restWidth READ restWidth WRITE setRestWidth NOTIFY restSizeChanged)
    Q_PROPERTY(int restHeight READ restHeight WRITE setRestHeight NOTIFY restSizeChanged)
    Q_PROPERTY(bool hidden READ hidden WRITE setHiddenState NOTIFY hiddenChanged)
    Q_PROPERTY(bool following READ following WRITE setFollowing NOTIFY followingChanged)

public:
    static constexpr int kMaxPerConnection = 4;
    static constexpr int kMaxAnchors = 16;

    // No default argument: QML then creates the singleton through create(), never a second instance.
    explicit PanelService(QObject *parent);
    ~PanelService() override;

    static PanelService *instance();
    static PanelService *create(QQmlEngine *qmlEngine, QJSEngine *jsEngine);

    // Exports the object at <path>/Panel and follows the anchors' connections.
    bool exportOn(const QDBusConnection &bus, QString *error);
    void unexport();

    QVariantList anchors() const;
    QStringList anchorKeys() const;
    int restWidth() const { return m_restWidth; }
    int restHeight() const { return m_restHeight; }
    bool hidden() const { return m_hidden; }
    bool following() const { return m_following; }

    void setRestWidth(int width);
    void setRestHeight(int height);
    void setHiddenState(bool hidden);
    void setFollowing(bool following);

    // The checks of SetAnchor without the bus: the anchor's dictionary, or an empty map and
    // `error` (for tests).
    static QVariantMap normalise(const QString &id, const QVariantMap &place, QString *error);

public Q_SLOTS:
    void SetAnchor(const QString &id, const QVariantMap &place);
    void ReleaseAnchor(const QString &id);
    void SetHidden(bool hidden);
    void OpenSettings();
    void Restart();

Q_SIGNALS:
    void anchorsChanged();
    void restSizeChanged();
    void hiddenChanged();
    void followingChanged();
    // Requests from the widget for the rest of the host.
    void hideRequested(bool hidden);
    void settingsRequested();
    void restartRequested();

private:
    struct Anchor {
        QString owner;
        QString id;
        quint64 serial = 0;
        QVariantMap place;
    };

    QString caller() const;
    bool admit(const QString &method, const QString &owner);
    void fail(const QString &method, const QString &error, const QString &message);
    void ownerGone(const QString &owner);
    void changed(const char *property);
    void flushChanges();

    QList<Anchor> m_anchors;
    quint64 m_serial = 0;
    int m_restWidth = 0;
    int m_restHeight = 0;
    bool m_hidden = false;
    bool m_following = false;

    QDBusConnection m_bus;
    bool m_exported = false;
    QDBusServiceWatcher *m_owners = nullptr;
    RateLimiter m_rate;
    QElapsedTimer m_clock;
    QStringList m_pending;
    QTimer *m_flush = nullptr;
};

} // namespace Eyot
