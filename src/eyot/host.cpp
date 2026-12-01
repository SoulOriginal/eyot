// SPDX-License-Identifier: GPL-3.0-or-later
#include "host.h"

#include "apiservice.h"
#include "configstore.h"
#include "islandsurface.h"
#include "jsonfile.h"
#include "panelservice.h"
#include "pathcheck.h"
#include "plasmaglobals.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QGuiApplication>
#include <QJSEngine>
#include <QProcess>
#include <QQmlEngine>
#include <QScreen>
#include <QThreadPool>
#include <QtConcurrent/QtConcurrentRun>

#ifdef EYOT_HAVE_KWINDOWSYSTEM
#include <KWindowEffects>
#endif

namespace Eyot {

Host *Host::s_instance = nullptr;

namespace {
constexpr qint64 kStateFileMax = 64 * 1024;

QString stateFilePath()
{
    return stateDirectory() + QStringLiteral("/state.json");
}

QString diagnosticsFilePath()
{
    return stateDirectory() + QStringLiteral("/diagnostics.json");
}

// Optional parts this build was made with (deps.pri, activity.pri), reported
// in GetCapabilities whether or not the source that uses them is turned on.
QStringList builtFeatures()
{
    QStringList f;
#ifdef EYOT_HAVE_PIPEWIRE
    f.append(QStringLiteral("pipewire"));
#endif
#ifdef EYOT_HAVE_PULSEAUDIOQT
    f.append(QStringLiteral("pulseaudio"));
#endif
#ifdef EYOT_HAVE_KCONFIG
    f.append(QStringLiteral("kconfig"));
#endif
#ifdef EYOT_HAVE_CANBERRA
    f.append(QStringLiteral("canberra"));
#endif
    return f;
}

// State files are written one after another, never two at once (off the GUI thread).
QThreadPool *stateWriter()
{
    static QThreadPool pool;
    pool.setMaxThreadCount(1);
    return &pool;
}
} // namespace

Host::Host(QObject *parent)
    : QObject(parent)
{
    Q_ASSERT(!s_instance);
    s_instance = this;
    m_debug = qEnvironmentVariable("EYOT_DEBUG") == QLatin1String("1");
}

Host::~Host()
{
    if (s_instance == this)
        s_instance = nullptr;
}

Host *Host::instance()
{
    return s_instance;
}

Host *Host::create(QQmlEngine *, QJSEngine *)
{
    Q_ASSERT(s_instance);
    QJSEngine::setObjectOwnership(s_instance, QJSEngine::CppOwnership);
    return s_instance;
}

void Host::initialise(QJSEngine *engine)
{
    m_engine = engine;

    m_config = new ConfigStore(this);
    m_plasma = new PlasmaGlobals(this);
    m_api = new ApiService(engine, this);
    m_api->setDebugLogging(m_debug);
    // The panel widget's interface; `PanelAnchors` in QML.
    m_panel = new PanelService(this);
    connect(m_panel, &PanelService::settingsRequested, this, &Host::openSettings);
    m_extraFeatures.append(QStringLiteral("panel"));
    // revision 2: an anchor may let the widget beneath take the clicks
    m_extraFeatures.append(QStringLiteral("panel-click-through"));

    connect(m_config, &ConfigStore::settingsChanged, this, [this] {
        applySettings();
        Q_EMIT settingsChanged();
    });
    connect(m_config, &ConfigStore::presetsChanged, this, [this] {
        Q_EMIT presetsChanged();
        Q_EMIT activePresetChanged();
    });
    connect(m_config, &ConfigStore::diagnosticsChanged, this, &Host::diagnosticsChanged);
    connect(m_plasma, &PlasmaGlobals::animationFactorChanged, this, &Host::animationFactorChanged);
    connect(m_plasma, &PlasmaGlobals::themeChanged, this, &Host::plasmaThemeChanged);

    m_config->loadNow();
    m_plasma->loadNow();

    QVariantMap state;
    if (readJsonObject(stateFilePath(), kStateFileMax, &state, nullptr))
        m_savedState = state;

    auto *app = qGuiApp;
    if (app) {
        connect(app, &QGuiApplication::screenAdded, this, &Host::updateScreens);
        connect(app, &QGuiApplication::screenRemoved, this, &Host::updateScreens);
        connect(app, &QGuiApplication::primaryScreenChanged, this, &Host::updateScreens);
    }
    applySettings();
    updateBlurAvailable();
}

bool Host::modelAttached() const
{
    return m_api && m_api->hasModel();
}

void Host::shutdown()
{
    // Before the QML engine goes: no JavaScript value may outlive it.
    m_debugProbe = QJSValue();
    if (m_api)
        m_api->unexport();
}

QVariantMap Host::names() const
{
    return {
        {QStringLiteral("appId"), QStringLiteral(EYOT_APP_ID)},
        {QStringLiteral("busName"), QStringLiteral(EYOT_DBUS_NAME)},
        {QStringLiteral("interfaceName"), QStringLiteral(EYOT_DBUS_INTERFACE)},
        {QStringLiteral("objectPath"), QStringLiteral(EYOT_DBUS_PATH)},
        {QStringLiteral("configDirName"), QStringLiteral(EYOT_CONFIG_DIRNAME)},
        {QStringLiteral("hostBinary"), QStringLiteral(EYOT_HOST_BINARY)},
        {QStringLiteral("ctlBinary"), QStringLiteral(EYOT_CTL_BINARY)},
        {QStringLiteral("version"), QStringLiteral(EYOT_VERSION)},
    };
}

QString Host::version() const
{
    return QStringLiteral(EYOT_VERSION);
}

QString Host::platform() const
{
    return QGuiApplication::platformName();
}

qreal Host::plasmaAnimationFactor() const
{
    return m_plasma ? m_plasma->animationFactor() : 1.0;
}

qreal Host::animationFactor() const
{
    // Motion off or "reduce motion" act as factor 0; otherwise Plasma's
    // speed applies unless the user opted out.
    if (!settingBool(QStringLiteral("motion.enabled"), true) || settingBool(QStringLiteral("motion.reduce"), false))
        return 0.0;
    if (!settingBool(QStringLiteral("motion.followPlasmaSpeed"), true))
        return 1.0;
    return plasmaAnimationFactor();
}

QVariantMap Host::plasmaTheme() const
{
    return m_plasma ? m_plasma->theme() : QVariantMap();
}

QVariantMap Host::settings() const
{
    return m_config ? m_config->settings() : QVariantMap();
}

QVariantMap Host::presets() const
{
    return m_config ? m_config->presets() : QVariantMap();
}

QString Host::activePresetId() const
{
    const QVariantMap all = presets();
    const QVariant wanted = setting(QStringLiteral("preset"));
    if (wanted.metaType().id() == QMetaType::QString && all.contains(wanted.toString()))
        return wanted.toString();
    // Default preset; if even that is missing, any preset.
    if (all.contains(QStringLiteral("three-part")) || all.isEmpty())
        return QStringLiteral("three-part");
    return all.firstKey();
}

QVariantMap Host::activePreset() const
{
    return presets().value(activePresetId()).toMap();
}

QStringList Host::diagnostics() const
{
    QStringList all = m_config ? m_config->diagnostics() : QStringList();
    all += m_reports;
    return all;
}

QVariantList Host::screens() const
{
    return m_screens;
}

QStringList Host::features() const
{
    QStringList f = builtFeatures();
    if (m_blurAvailable)
        f.append(QStringLiteral("blur"));
    for (const QString &extra : m_extraFeatures) {
        if (!f.contains(extra))
            f.append(extra);
    }
    return f;
}

QVariant Host::setting(const QString &path, const QVariant &fallback) const
{
    const QVariantMap s = settings();
    if (s.contains(path))
        return s.value(path);
    const QStringList parts = path.split(QLatin1Char('.'));
    QVariant node = s;
    for (const QString &part : parts) {
        if (node.metaType().id() != QMetaType::QVariantMap)
            return fallback;
        const QVariantMap map = node.toMap();
        const auto it = map.constFind(part);
        if (it == map.cend())
            return fallback;
        node = it.value();
    }
    return node;
}

bool Host::settingBool(const QString &path, bool fallback) const
{
    const QVariant v = setting(path);
    return v.metaType().id() == QMetaType::Bool ? v.toBool() : fallback;
}

void Host::applySettings()
{
    // api.enabled and the rest of the behaviour are applied by the model,
    // which receives the settings from Main.qml.
    updateScreens();
    Q_EMIT animationFactorChanged();
}

void Host::updateScreens()
{
    const QString mode = setting(QStringLiteral("screens.mode"), QStringLiteral("primary")).toString();
    QVariantList list;
    if (mode == QLatin1String("all")) {
        const QList<QScreen *> all = QGuiApplication::screens();
        for (QScreen *s : all)
            list.append(QVariant::fromValue(static_cast<QObject *>(s)));
    } else if (QScreen *primary = QGuiApplication::primaryScreen()) {
        list.append(QVariant::fromValue(static_cast<QObject *>(primary)));
    }
    const bool follow = mode == QLatin1String("active");
    if (list == m_screens && follow == m_followActive)
        return;
    m_screens = list;
    m_followActive = follow;
    Q_EMIT screensChanged();
}

void Host::updateBlurAvailable()
{
    bool available = false;
#ifdef EYOT_HAVE_KWINDOWSYSTEM
    if (QGuiApplication::platformName().startsWith(QLatin1String("wayland")))
        available = KWindowEffects::isEffectAvailable(KWindowEffects::BlurBehind);
#endif
    for (const auto &s : std::as_const(m_surfaces)) {
        if (s && s->blurAvailable())
            available = true;
    }
    if (available == m_blurAvailable)
        return;
    m_blurAvailable = available;
    Q_EMIT blurAvailableChanged();
    Q_EMIT featuresChanged();
    if (m_api)
        m_api->setFeatures(features());
}

void Host::setInputShape(QWindow *window, const QVariant &shapes, const QVariant &holes)
{
    if (auto *surface = qobject_cast<IslandSurface *>(window))
        surface->setInputShape(shapes, holes);
}

void Host::setBlurShape(QWindow *window, const QVariant &shapes, const QVariant &clip)
{
    if (auto *surface = qobject_cast<IslandSurface *>(window))
        surface->setBlurShape(shapes, clip);
}

bool Host::attachModel(const QJSValue &model)
{
    if (!m_api)
        return false;
    QString error;
    if (!m_api->attachModel(model, &error)) {
        qWarning("eyot: the model cannot be used: %s", qPrintable(error));
        return false;
    }
    m_api->setFeatures(features());
    return true;
}

void Host::activityClosed(const QString &id, const QString &reason, const QString &owner)
{
    if (m_api)
        m_api->activityClosed(id, reason, owner);
}

void Host::actionInvoked(const QString &id, const QString &action, const QString &owner)
{
    if (m_api)
        m_api->actionInvoked(id, action, owner);
}

void Host::publishState(const QVariant &state)
{
    QVariant v = state;
    if (v.metaType().id() == qMetaTypeId<QJSValue>())
        v = v.value<QJSValue>().toVariant();
    if (m_api)
        m_api->publishState(v.toMap());
}

QString Host::checkPath(const QString &path, const QString &kind) const
{
    Q_UNUSED(kind)  // icons that are files follow the image rules
    const PathCheck check = checkImageFile(path);
    return check.ok ? check.canonical : QString();
}

QString Host::resourceText(const QUrl &url) const
{
    constexpr qint64 kMaxResourceBytes = 64 * 1024;
    if (url.scheme() != QLatin1String("qrc"))
        return {};
    const QString path = QDir::cleanPath(url.path());
    if (!path.startsWith(QLatin1String("/qml/")))
        return {};
    QFile file(QLatin1Char(':') + path);
    if (!file.open(QIODevice::ReadOnly) || file.size() > kMaxResourceBytes)
        return {};
    return QString::fromUtf8(file.readAll());
}

void Host::openSettings()
{
    // Our own binary with a fixed argument; nothing derived from payloads.
    QProcess::startDetached(QCoreApplication::applicationFilePath(), {QStringLiteral("--settings")});
}

void Host::saveState(const QVariantMap &state)
{
    if (state == m_savedState)
        return;
    m_savedState = state;
    Q_EMIT savedStateChanged();
    // Written on a worker thread; mode 0600.
    (void)QtConcurrent::run(stateWriter(), [state] {
        QString error;
        if (!writeJsonObject(stateFilePath(), state, QFileDevice::ReadOwner | QFileDevice::WriteOwner, &error))
            qWarning("eyot: state.json: %s", qPrintable(error));
    });
}

void Host::report(const QString &source, const QString &message)
{
    const QString line = source.isEmpty() ? message : source + QStringLiteral(": ") + message;
    if (line.isEmpty() || m_reports.contains(line))
        return;
    qWarning("eyot: %s", qPrintable(line));
    m_reports.append(line);
    while (m_reports.size() > 50)
        m_reports.removeFirst();
    Q_EMIT diagnosticsChanged();
    writeDiagnostics();
}

void Host::publishDiagnostics()
{
    m_publishDiagnostics = true;
    writeDiagnostics();
}

void Host::writeDiagnostics()
{
    if (!m_publishDiagnostics)
        return;
    // Replaced at every start, so it never shows an earlier run's problems; mode 0600.
    const QVariantMap doc{{QStringLiteral("reports"), m_reports}};
    (void)QtConcurrent::run(stateWriter(), [doc] {
        QString error;
        if (!writeJsonObject(diagnosticsFilePath(), doc, QFileDevice::ReadOwner | QFileDevice::WriteOwner, &error))
            qWarning("eyot: diagnostics.json: %s", qPrintable(error));
    });
}

void Host::setFeature(const QString &feature, bool available)
{
    const bool has = m_extraFeatures.contains(feature);
    if (has == available)
        return;
    if (available)
        m_extraFeatures.append(feature);
    else
        m_extraFeatures.removeAll(feature);
    Q_EMIT featuresChanged();
    if (m_api)
        m_api->setFeatures(features());
}

void Host::setDebugProbe(const QJSValue &probe)
{
    if (m_debug && probe.isCallable())
        m_debugProbe = probe;
}

void Host::registerSurface(IslandSurface *surface)
{
    m_surfaces.append(surface);
    connect(surface, &IslandSurface::blurAvailableChanged, this, &Host::updateBlurAvailable);
}

void Host::unregisterSurface(IslandSurface *surface)
{
    m_surfaces.removeIf([surface](const QPointer<IslandSurface> &p) { return !p || p == surface; });
}

QList<IslandSurface *> Host::surfaces() const
{
    QList<IslandSurface *> out;
    for (const auto &s : m_surfaces) {
        if (s)
            out.append(s);
    }
    return out;
}

QVariantMap Host::debugCounters() const
{
    QVariantMap qmlCounters;
    if (m_debugProbe.isCallable()) {
        const QJSValue r = m_debugProbe.call();
        if (r.isError())
            qWarning("eyot: debug probe: %s", qPrintable(r.toString()));
        else
            qmlCounters = r.toVariant(QJSValue::ConvertJSObjects).toMap();
    }
    quint64 frames = 0, masks = 0, blurs = 0;
    QVariantList windows;
    const QList<IslandSurface *> list = surfaces();
    for (IslandSurface *s : list) {
        frames += s->frames();
        masks += s->maskUpdates();
        blurs += s->blurUpdates();
        windows.append(QVariantMap{
            {QStringLiteral("screen"), s->screenName()},
            {QStringLiteral("frames"), s->frames()},
            {QStringLiteral("maskUpdates"), s->maskUpdates()},
            {QStringLiteral("blurUpdates"), s->blurUpdates()},
            {QStringLiteral("width"), s->width()},
            {QStringLiteral("height"), s->height()},
            {QStringLiteral("visible"), s->isVisible()},
        });
    }
    return {
        {QStringLiteral("frames"), frames},
        {QStringLiteral("maskUpdates"), masks},
        {QStringLiteral("blurUpdates"), blurs},
        {QStringLiteral("windows"), windows},
        {QStringLiteral("qml"), qmlCounters},
    };
}

void Host::resetDebugCounters()
{
    const QList<IslandSurface *> list = surfaces();
    for (IslandSurface *s : list)
        s->resetCounters();
}

} // namespace Eyot
