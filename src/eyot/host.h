// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QJSValue>
#include <QList>
#include <QObject>
#include <QPointer>
#include <QStringList>
#include <QUrl>
#include <QVariantList>
#include <QVariantMap>
#include <QWindow>
#include <QtQml/qqmlregistration.h>

class QJSEngine;
class QQmlEngine;


namespace Eyot {

class ApiService;
class PanelService;
class ConfigStore;
class IslandSurface;
class PlasmaGlobals;

// The host as seen from QML (singleton `Host` in `import Eyot.Host`).
//
// It carries what only C++ can know or do: the public names, Plasma's
// animation factor and theme colours, the raw settings and presets (validated
// by schema.mjs in QML), the outputs that show the island, the input and blur
// regions of the surfaces, and the link between the model (IslandModel) and
// the D-Bus API. Decision logic stays in the QML/JavaScript layer.
class Host : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    Q_PROPERTY(QVariantMap names READ names CONSTANT)
    Q_PROPERTY(QString version READ version CONSTANT)
    Q_PROPERTY(QString platform READ platform CONSTANT)
    Q_PROPERTY(bool debug READ debug CONSTANT)

    Q_PROPERTY(qreal plasmaAnimationFactor READ plasmaAnimationFactor NOTIFY animationFactorChanged)
    Q_PROPERTY(qreal animationFactor READ animationFactor NOTIFY animationFactorChanged)
    Q_PROPERTY(bool animationsEnabled READ animationsEnabled NOTIFY animationFactorChanged)
    Q_PROPERTY(QVariantMap plasmaTheme READ plasmaTheme NOTIFY plasmaThemeChanged)

    Q_PROPERTY(QVariantMap settings READ settings NOTIFY settingsChanged)
    Q_PROPERTY(QVariantMap presets READ presets NOTIFY presetsChanged)
    Q_PROPERTY(QString activePresetId READ activePresetId NOTIFY activePresetChanged)
    Q_PROPERTY(QVariantMap activePreset READ activePreset NOTIFY activePresetChanged)
    Q_PROPERTY(QStringList diagnostics READ diagnostics NOTIFY diagnosticsChanged)

    Q_PROPERTY(QVariantList screens READ screens NOTIFY screensChanged)
    Q_PROPERTY(bool followActiveScreen READ followActiveScreen NOTIFY screensChanged)
    Q_PROPERTY(bool blurAvailable READ blurAvailable NOTIFY blurAvailableChanged)
    Q_PROPERTY(QStringList features READ features NOTIFY featuresChanged)

    Q_PROPERTY(QVariantMap savedState READ savedState NOTIFY savedStateChanged)

public:
    // Not default-constructible on purpose: QML must get this instance through
    // create(), not construct its own singleton.
    explicit Host(QObject *parent);
    ~Host() override;

    static Host *instance();
    static Host *create(QQmlEngine *qmlEngine, QJSEngine *jsEngine);

    // Start-up: reads configuration and Plasma's globals synchronously.
    void initialise(QJSEngine *engine);
    ApiService *api() const { return m_api; }
    PanelService *panel() const { return m_panel; }
    bool modelAttached() const;
    void shutdown();
    // Called once this process owns the bus name: from now on the reports of
    // the sources are kept in the state directory (diagnostics.json) for the
    // settings window's Diagnostics. A second start never writes it.
    void publishDiagnostics();

    QVariantMap names() const;
    QString version() const;
    QString platform() const;
    bool debug() const { return m_debug; }

    qreal plasmaAnimationFactor() const;
    qreal animationFactor() const;
    bool animationsEnabled() const { return animationFactor() > 0; }
    QVariantMap plasmaTheme() const;

    QVariantMap settings() const;
    QVariantMap presets() const;
    QString activePresetId() const;
    QVariantMap activePreset() const;
    QStringList diagnostics() const;

    QVariantList screens() const;
    bool followActiveScreen() const { return m_followActive; }
    bool blurAvailable() const { return m_blurAvailable; }
    QStringList features() const;
    QVariantMap savedState() const { return m_savedState; }

    // A setting by dotted path ("api.enabled"): nested objects, or the
    // literal dotted key at top level. Returns `fallback` when absent.
    QVariant setting(const QString &path, const QVariant &fallback = QVariant()) const;
    bool settingBool(const QString &path, bool fallback) const;

    // --- QML API ---------------------------------------------------------
    Q_INVOKABLE void setInputShape(QWindow *window, const QVariant &shapes, const QVariant &holes = QVariant());
    Q_INVOKABLE void setBlurShape(QWindow *window, const QVariant &shapes, const QVariant &clip = QVariant());

    // The model (IslandModel) and its notifications, wired by Main.qml.
    Q_INVOKABLE bool attachModel(const QJSValue &model);
    Q_INVOKABLE void activityClosed(const QString &id, const QString &reason, const QString &owner);
    Q_INVOKABLE void actionInvoked(const QString &id, const QString &action, const QString &owner);
    Q_INVOKABLE void publishState(const QVariant &state);
    // pathChecker of the model: the canonical path, or "" if refused.
    Q_INVOKABLE QString checkPath(const QString &path, const QString &kind) const;

    // Text of an embedded resource below qrc:/qml/ (manifests of the built-in
    // sources); "" for anything else or a missing file.
    Q_INVOKABLE QString resourceText(const QUrl &url) const;

    Q_INVOKABLE void openSettings();
    Q_INVOKABLE void saveState(const QVariantMap &state);
    Q_INVOKABLE void report(const QString &source, const QString &message);
    Q_INVOKABLE void setFeature(const QString &feature, bool available);
    // EYOT_DEBUG=1: a function the Debug interface calls for what runs in
    // QML (running animations and timers); its result is "qml" in Counters().
    Q_INVOKABLE void setDebugProbe(const QJSValue &probe);

    // Surfaces register themselves (debug counters, blur availability).
    void registerSurface(IslandSurface *surface);
    void unregisterSurface(IslandSurface *surface);
    QList<IslandSurface *> surfaces() const;
    QVariantMap debugCounters() const;
    void resetDebugCounters();

Q_SIGNALS:
    void animationFactorChanged();
    void plasmaThemeChanged();
    void settingsChanged();
    void presetsChanged();
    void activePresetChanged();
    void diagnosticsChanged();
    void screensChanged();
    void blurAvailableChanged();
    void featuresChanged();
    void savedStateChanged();

private:
    void updateScreens();
    void updateBlurAvailable();
    void applySettings();
    void writeDiagnostics();

    static Host *s_instance;
    bool m_debug = false;
    ConfigStore *m_config = nullptr;
    PlasmaGlobals *m_plasma = nullptr;
    ApiService *m_api = nullptr;
    PanelService *m_panel = nullptr;
    QJSEngine *m_engine = nullptr;
    QList<QPointer<IslandSurface>> m_surfaces;
    QVariantList m_screens;
    bool m_followActive = false;
    bool m_blurAvailable = false;
    QStringList m_extraFeatures;
    QStringList m_reports;
    bool m_publishDiagnostics = false;
    QVariantMap m_savedState;
    QJSValue m_debugProbe;
    QString m_activePresetId;
};

} // namespace Eyot
