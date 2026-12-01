// SPDX-License-Identifier: GPL-3.0-or-later
#include "placement.h"

#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusServiceWatcher>
#include <QFile>
#include <QFileSystemWatcher>
#include <QGuiApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QScreen>
#include <QStandardPaths>
#include <QTimer>

#ifdef EYOT_HAVE_LAYERSHELLQT
#include <LayerShellQt/Window>
#endif

namespace Eyot {

namespace {

const QString kShellService = QStringLiteral("org.kde.plasmashell");
const QString kShellPath = QStringLiteral("/PlasmaShell");
const QString kShellInterface = QStringLiteral("org.kde.PlasmaShell");
const QString kMarker = QStringLiteral("PANELS ");

// The shell's configuration files that change when panels are added, removed, moved or
// resized. Only their change notifications are used; they are never read or written.
const QStringList kShellFiles = {
    QStringLiteral("plasmashellrc"),
    QStringLiteral("plasma-org.kde.plasma.desktop-appletsrc"),
};

constexpr int kDebounceMs = 400;       // file and screen changes come in bursts
constexpr int kShellStartMs = 1500;    // the shell owns its name before its panels exist
constexpr int kShellSettleMs = 6000;   // ... so ask once more when it has settled
constexpr int kCallTimeoutMs = 5000;

QVariantMap failure(const QString &error)
{
    return {{QStringLiteral("ok"), false}, {QStringLiteral("panels"), QVariantList()}, {QStringLiteral("error"), error}};
}

} // namespace

PanelProbe::PanelProbe(QObject *parent)
    : QObject(parent)
{
    // until the first answer: not placed in a panel yet, and nothing to report
    m_result = failure(QString());
    m_result.insert(QStringLiteral("pending"), true);
    m_debounce = new QTimer(this);
    m_debounce->setSingleShot(true);
    connect(m_debounce, &QTimer::timeout, this, &PanelProbe::probe);
    m_settle = new QTimer(this);
    m_settle->setSingleShot(true);
    m_settle->setInterval(kShellSettleMs);
    connect(m_settle, &QTimer::timeout, this, &PanelProbe::probe);
}

PanelProbe::~PanelProbe() = default;

void PanelProbe::setActive(bool active)
{
    if (m_active == active)
        return;
    m_active = active;
    if (active) {
        QDBusConnection bus = QDBusConnection::sessionBus();
        m_shellWatch = new QDBusServiceWatcher(kShellService, bus, QDBusServiceWatcher::WatchForOwnerChange, this);
        connect(m_shellWatch, &QDBusServiceWatcher::serviceRegistered, this, [this] {
            schedule(kShellStartMs);
            m_settle->start();
        });
        connect(m_shellWatch, &QDBusServiceWatcher::serviceUnregistered, this, [this] {
            setResult(failure(QStringLiteral("the Plasma shell is not running")));
        });
        m_connections << connect(qGuiApp, &QGuiApplication::screenAdded, this, [this](QScreen *s) {
            watchScreen(s);
            schedule(kDebounceMs);
        });
        m_connections << connect(qGuiApp, &QGuiApplication::screenRemoved, this, [this] { schedule(kDebounceMs); });
        m_connections << connect(qGuiApp, &QGuiApplication::primaryScreenChanged, this, [this] { schedule(kDebounceMs); });
        const QList<QScreen *> screens = QGuiApplication::screens();
        for (QScreen *s : screens)
            watchScreen(s);
        watchFiles();
        schedule(0);
    } else {
        for (const QMetaObject::Connection &c : std::as_const(m_connections))
            disconnect(c);
        m_connections.clear();
        delete m_shellWatch;
        m_shellWatch = nullptr;
        delete m_files;
        m_files = nullptr;
        m_debounce->stop();
        m_settle->stop();
    }
    Q_EMIT activeChanged();
}

void PanelProbe::watchScreen(QScreen *screen)
{
    if (!screen)
        return;
    m_connections << connect(screen, &QScreen::geometryChanged, this, [this] { schedule(kDebounceMs); });
}

void PanelProbe::watchFiles()
{
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation);
    m_files = new QFileSystemWatcher(this);
    for (const QString &name : kShellFiles) {
        const QString path = dir + QLatin1Char('/') + name;
        if (QFile::exists(path))
            m_files->addPath(path);
    }
    connect(m_files, &QFileSystemWatcher::fileChanged, this, [this](const QString &path) {
        // A configuration file is replaced by a rename, which ends the watch on the old file.
        if (!m_files->files().contains(path) && QFile::exists(path))
            m_files->addPath(path);
        schedule(kDebounceMs);
    });
}

void PanelProbe::refresh()
{
    if (m_active)
        schedule(0);
}

void PanelProbe::schedule(int delayMs)
{
    if (!m_active)
        return;
    // the earliest pending request wins
    if (m_debounce->isActive() && m_debounce->remainingTime() <= delayMs)
        return;
    m_debounce->start(delayMs);
}

void PanelProbe::probe()
{
    if (!m_active)
        return;
    if (m_pending) {
        // a reply is on its way; ask again once it is here
        schedule(kDebounceMs);
        return;
    }
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.isConnected()) {
        setResult(failure(QStringLiteral("no session bus")));
        return;
    }
    if (!bus.interface() || !bus.interface()->isServiceRegistered(kShellService)) {
        setResult(failure(QStringLiteral("the Plasma shell is not running")));
        return;
    }
    QDBusMessage call = QDBusMessage::createMethodCall(kShellService, kShellPath, kShellInterface,
                                                       QStringLiteral("evaluateScript"));
    call << script();
    call.setAutoStartService(false);
    m_pending = true;
    auto *watcher = new QDBusPendingCallWatcher(bus.asyncCall(call, kCallTimeoutMs), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, &PanelProbe::finished);
}

void PanelProbe::finished(QDBusPendingCallWatcher *call)
{
    call->deleteLater();
    m_pending = false;
    ++m_probes;
    Q_EMIT probesChanged();
    if (!m_active)
        return;
    QDBusPendingReply<QString> reply = *call;
    if (reply.isError()) {
        // e.g. "Widgets are locked" or an administrative policy against scripting
        setResult(failure(reply.error().message()));
        return;
    }
    setResult(parseOutput(reply.value()));
}

void PanelProbe::setResult(const QVariantMap &result)
{
    if (result == m_result)
        return;
    m_result = result;
    Q_EMIT resultChanged();
}

QString PanelProbe::script()
{
    // Reads only. Prints one line: the marker and a JSON list of the panels.
    return QStringLiteral(
        "var out = [];\n"
        "var list = panels();\n"
        "for (var i = 0; i < list.length; ++i) {\n"
        "    var p = list[i];\n"
        "    var g = screenGeometry(p.screen);\n"
        "    out.push({ location: String(p.location), thickness: Number(p.height),\n"
        "               floating: p.floating === true, hiding: String(p.hiding),\n"
        "               screen: { x: g.x, y: g.y, width: g.width, height: g.height } });\n"
        "}\n"
        "print(\"\\n%1\" + JSON.stringify(out) + \"\\n\");\n").arg(kMarker);
}

QVariantMap PanelProbe::parseOutput(const QString &output)
{
    const QStringList lines = output.split(QLatin1Char('\n'));
    for (const QString &line : lines) {
        if (!line.startsWith(kMarker))
            continue;
        QJsonParseError error;
        const QJsonDocument doc = QJsonDocument::fromJson(line.mid(kMarker.size()).toUtf8(), &error);
        if (error.error != QJsonParseError::NoError || !doc.isArray())
            return failure(QStringLiteral("unexpected answer from the Plasma shell"));
        QVariantList panels;
        const QJsonArray list = doc.array();
        for (const QJsonValue &v : list) {
            const QJsonObject p = v.toObject();
            const QJsonObject g = p.value(QStringLiteral("screen")).toObject();
            const double thickness = p.value(QStringLiteral("thickness")).toDouble(-1);
            if (!p.value(QStringLiteral("location")).isString() || thickness <= 0 || thickness > 1000)
                continue;
            panels.append(QVariantMap{
                {QStringLiteral("location"), p.value(QStringLiteral("location")).toString()},
                {QStringLiteral("thickness"), qRound(thickness)},
                {QStringLiteral("floating"), p.value(QStringLiteral("floating")).toBool()},
                {QStringLiteral("hiding"), p.value(QStringLiteral("hiding")).toString()},
                {QStringLiteral("screen"), QVariantMap{
                    {QStringLiteral("x"), g.value(QStringLiteral("x")).toDouble()},
                    {QStringLiteral("y"), g.value(QStringLiteral("y")).toDouble()},
                    {QStringLiteral("width"), g.value(QStringLiteral("width")).toDouble()},
                    {QStringLiteral("height"), g.value(QStringLiteral("height")).toDouble()},
                }},
            });
        }
        return {{QStringLiteral("ok"), true}, {QStringLiteral("panels"), panels}, {QStringLiteral("error"), QString()}};
    }
    return failure(QStringLiteral("no answer from the Plasma shell's script"));
}

// ---- PanelOverlap -------------------------------------------------------------------------

PanelOverlap::PanelOverlap(QObject *parent)
    : QObject(parent)
{
}

void PanelOverlap::setWindow(QWindow *window)
{
    if (m_window == window)
        return;
    m_window = window;
    apply();
    Q_EMIT windowChanged();
}

void PanelOverlap::setOverlap(bool overlap)
{
    if (m_overlap == overlap)
        return;
    m_overlap = overlap;
    apply();
    Q_EMIT overlapChanged();
}

void PanelOverlap::setLeft(int left)
{
    left = left < 0 ? -1 : left;
    if (m_left == left)
        return;
    m_left = left;
    apply();
    Q_EMIT leftChanged();
}

void PanelOverlap::apply()
{
#ifdef EYOT_HAVE_LAYERSHELLQT
    if (!m_window || !QGuiApplication::platformName().startsWith(QLatin1String("wayland")))
        return;
    // The surface already has its layer-shell object (IslandSurface creates it); get() returns it.
    LayerShellQt::Window *layer = LayerShellQt::Window::get(m_window);
    if (!layer)
        return;
    layer->setExclusiveZone(m_overlap ? -1 : 0);
    const LayerShellQt::Window::Anchors anchors = m_left >= 0
        ? LayerShellQt::Window::Anchors(LayerShellQt::Window::AnchorTop | LayerShellQt::Window::AnchorLeft)
        : LayerShellQt::Window::Anchors(LayerShellQt::Window::AnchorTop);
    const QMargins margins(qMax(0, m_left), 0, 0, 0);
    if (layer->anchors() != anchors || layer->margins() != margins) {
        layer->setAnchors(anchors);
        layer->setMargins(margins);
        // anchors and margins are applied with the surface's next commit
        m_window->requestUpdate();
    }
#endif
}

} // namespace Eyot
