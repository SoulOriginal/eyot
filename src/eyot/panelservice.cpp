// SPDX-License-Identifier: GPL-3.0-or-later
#include "panelservice.h"

#include "panel_adaptor.h"

#include <QDBusMessage>
#include <QDBusServiceWatcher>
#include <QJSEngine>
#include <QRegularExpression>
#include <QTimer>

#include <cmath>

namespace Eyot {

namespace {

PanelService *s_instance = nullptr;

const QString kPath = QStringLiteral(EYOT_DBUS_PATH "/Panel");
const QString kInterface = QStringLiteral(EYOT_DBUS_INTERFACE ".Panel");
const QString kInvalid = QStringLiteral(EYOT_DBUS_INTERFACE ".Error.InvalidArgument");
const QString kLimit = QStringLiteral(EYOT_DBUS_INTERFACE ".Error.LimitReached");
const QString kRate = QStringLiteral(EYOT_DBUS_INTERFACE ".Error.RateLimited");

constexpr int kCoordinateLimit = 100000;
constexpr int kThicknessLimit = 1000;
constexpr int kNameLimit = 128;

const QStringList &edges()
{
    static const QStringList list = {QStringLiteral("top"), QStringLiteral("bottom"), QStringLiteral("left"),
                                     QStringLiteral("right")};
    return list;
}

// A whole number of the D-Bus integer or double types, within [lo, hi].
bool integer(const QVariant &v, int lo, int hi, int *out)
{
    bool ok = false;
    double d = 0;
    switch (v.metaType().id()) {
    case QMetaType::Int:
    case QMetaType::UInt:
    case QMetaType::Short:
    case QMetaType::UShort:
    case QMetaType::UChar:
    case QMetaType::LongLong:
    case QMetaType::ULongLong:
    case QMetaType::Double:
        d = v.toDouble(&ok);
        break;
    default:
        return false;
    }
    if (!ok || !std::isfinite(d))
        return false;
    const double r = std::round(d);
    if (r < lo || r > hi)
        return false;
    *out = int(r);
    return true;
}

} // namespace

PanelService::PanelService(QObject *parent)
    : QObject(parent)
    , m_bus(QStringLiteral("eyot-not-connected"))
{
    if (!s_instance)
        s_instance = this;
    m_clock.start();
    m_flush = new QTimer(this);
    m_flush->setSingleShot(true);
    m_flush->setInterval(0);
    connect(m_flush, &QTimer::timeout, this, &PanelService::flushChanges);
}

PanelService::~PanelService()
{
    unexport();
    if (s_instance == this)
        s_instance = nullptr;
}

PanelService *PanelService::instance()
{
    return s_instance;
}

PanelService *PanelService::create(QQmlEngine *, QJSEngine *jsEngine)
{
    // The host creates the service before the engine loads; tools that load the QML without the
    // host get an unexported one owned by their engine.
    PanelService *service = s_instance ? s_instance : new PanelService(jsEngine);
    QJSEngine::setObjectOwnership(service, QJSEngine::CppOwnership);
    return service;
}

bool PanelService::exportOn(const QDBusConnection &bus, QString *error)
{
    unexport();
    m_bus = bus;
    new PanelAdaptor(this); // child of this object; QtDBus finds it there
    if (!m_bus.registerObject(kPath, this, QDBusConnection::ExportAdaptors)) {
        *error = QStringLiteral("cannot export %1: %2").arg(kPath, m_bus.lastError().message());
        return false;
    }
    m_owners = new QDBusServiceWatcher(this);
    m_owners->setConnection(m_bus);
    m_owners->setWatchMode(QDBusServiceWatcher::WatchForUnregistration);
    connect(m_owners, &QDBusServiceWatcher::serviceUnregistered, this, &PanelService::ownerGone);
    m_exported = true;
    return true;
}

void PanelService::unexport()
{
    if (!m_exported)
        return;
    m_bus.unregisterObject(kPath);
    delete m_owners;
    m_owners = nullptr;
    m_exported = false;
}

QVariantList PanelService::anchors() const
{
    QVariantList list;
    for (const Anchor &a : m_anchors) {
        QVariantMap m = a.place;
        m.insert(QStringLiteral("key"), a.owner + QLatin1Char('/') + a.id);
        m.insert(QStringLiteral("id"), a.id);
        m.insert(QStringLiteral("owner"), a.owner);
        m.insert(QStringLiteral("serial"), double(a.serial));
        list.append(m);
    }
    return list;
}

QStringList PanelService::anchorKeys() const
{
    QStringList keys;
    for (const Anchor &a : m_anchors)
        keys.append(a.owner + QLatin1Char('/') + a.id);
    return keys;
}

void PanelService::setRestWidth(int width)
{
    width = qBound(0, width, kCoordinateLimit);
    if (width == m_restWidth)
        return;
    m_restWidth = width;
    Q_EMIT restSizeChanged();
    changed("RestWidth");
}

void PanelService::setRestHeight(int height)
{
    height = qBound(0, height, kCoordinateLimit);
    if (height == m_restHeight)
        return;
    m_restHeight = height;
    Q_EMIT restSizeChanged();
    changed("RestHeight");
}

void PanelService::setHiddenState(bool hidden)
{
    if (hidden == m_hidden)
        return;
    m_hidden = hidden;
    Q_EMIT hiddenChanged();
    changed("Hidden");
}

void PanelService::setFollowing(bool following)
{
    if (following == m_following)
        return;
    m_following = following;
    Q_EMIT followingChanged();
    changed("Following");
}

QVariantMap PanelService::normalise(const QString &id, const QVariantMap &place, QString *error)
{
    static const QRegularExpression idPattern(QStringLiteral("^[A-Za-z0-9_.:-]{1,64}$"));
    if (!idPattern.match(id).hasMatch()) {
        *error = QStringLiteral("the anchor id must be 1 to 64 letters, digits or _ . : -");
        return {};
    }
    QVariantMap out;
    struct Number {
        const char *key;
        int lo;
        int hi;
        int fallback; // INT_MIN: required
    };
    static const Number numbers[] = {
        {"x", -kCoordinateLimit, kCoordinateLimit, INT_MIN},
        {"y", -kCoordinateLimit, kCoordinateLimit, INT_MIN},
        {"width", 1, kCoordinateLimit, INT_MIN},
        {"height", 1, kCoordinateLimit, INT_MIN},
        {"screenX", -kCoordinateLimit, kCoordinateLimit, 0},
        {"screenY", -kCoordinateLimit, kCoordinateLimit, 0},
        {"screenWidth", 0, kCoordinateLimit, 0},
        {"screenHeight", 0, kCoordinateLimit, 0},
        {"thickness", 0, kThicknessLimit, 0},
    };
    for (const Number &n : numbers) {
        const QString key = QString::fromLatin1(n.key);
        int value = n.fallback;
        if (place.contains(key)) {
            if (!integer(place.value(key), n.lo, n.hi, &value)) {
                *error = QStringLiteral("%1 must be a whole number from %2 to %3").arg(key).arg(n.lo).arg(n.hi);
                return {};
            }
        } else if (n.fallback == INT_MIN) {
            *error = QStringLiteral("%1 is required").arg(key);
            return {};
        }
        out.insert(key, value);
    }
    const QVariant edge = place.value(QStringLiteral("edge"));
    if (edge.metaType().id() != QMetaType::QString || !edges().contains(edge.toString())) {
        *error = QStringLiteral("edge must be top, bottom, left or right");
        return {};
    }
    out.insert(QStringLiteral("edge"), edge.toString());
    const QVariant screen = place.value(QStringLiteral("screen"), QString());
    if (screen.metaType().id() != QMetaType::QString || screen.toString().size() > kNameLimit) {
        *error = QStringLiteral("screen must be a string of at most %1 characters").arg(kNameLimit);
        return {};
    }
    out.insert(QStringLiteral("screen"), screen.toString());
    const QVariant floating = place.value(QStringLiteral("floating"), false);
    if (floating.metaType().id() != QMetaType::Bool) {
        *error = QStringLiteral("floating must be a boolean");
        return {};
    }
    out.insert(QStringLiteral("floating"), floating.toBool());
    // The widget beneath takes the clicks on the resting island and its clock
    const QVariant through = place.value(QStringLiteral("clickThrough"), false);
    if (through.metaType().id() != QMetaType::Bool) {
        *error = QStringLiteral("clickThrough must be a boolean");
        return {};
    }
    out.insert(QStringLiteral("clickThrough"), through.toBool());
    // other keys are ignored: later revisions may add some
    return out;
}

QString PanelService::caller() const
{
    return calledFromDBus() ? message().service() : QString();
}

bool PanelService::admit(const QString &method, const QString &owner)
{
    if (owner.isEmpty() || m_rate.take(owner, m_clock.elapsed()))
        return true;
    fail(method, kRate, QStringLiteral("Too many calls; retry later"));
    return false;
}

void PanelService::fail(const QString &, const QString &error, const QString &message)
{
    if (calledFromDBus())
        sendErrorReply(error, message);
}

void PanelService::SetAnchor(const QString &id, const QVariantMap &place)
{
    const QString owner = caller();
    if (!admit(QStringLiteral("SetAnchor"), owner))
        return;
    QString error;
    const QVariantMap normal = normalise(id, place, &error);
    if (normal.isEmpty()) {
        fail(QStringLiteral("SetAnchor"), kInvalid, error);
        return;
    }
    int mine = 0;
    for (Anchor &a : m_anchors) {
        if (a.owner == owner && a.id == id) {
            if (a.place != normal) {
                a.place = normal;
                Q_EMIT anchorsChanged();
            }
            return;
        }
        if (a.owner == owner)
            ++mine;
    }
    if (mine >= kMaxPerConnection || m_anchors.size() >= kMaxAnchors) {
        fail(QStringLiteral("SetAnchor"), kLimit,
             QStringLiteral("At most %1 anchors per connection and %2 in all").arg(kMaxPerConnection).arg(kMaxAnchors));
        return;
    }
    m_anchors.append({owner, id, ++m_serial, normal});
    if (m_owners && !owner.isEmpty())
        m_owners->addWatchedService(owner);
    Q_EMIT anchorsChanged();
    changed("Anchors");
}

void PanelService::ReleaseAnchor(const QString &id)
{
    const QString owner = caller();
    if (!admit(QStringLiteral("ReleaseAnchor"), owner))
        return;
    const qsizetype before = m_anchors.size();
    m_anchors.removeIf([&](const Anchor &a) { return a.owner == owner && a.id == id; });
    if (m_anchors.size() == before)
        return; // releasing twice is not an error
    if (m_owners && !owner.isEmpty()
        && std::none_of(m_anchors.cbegin(), m_anchors.cend(), [&](const Anchor &a) { return a.owner == owner; }))
        m_owners->removeWatchedService(owner);
    Q_EMIT anchorsChanged();
    changed("Anchors");
}

void PanelService::ownerGone(const QString &owner)
{
    if (m_owners)
        m_owners->removeWatchedService(owner);
    m_rate.forget(owner);
    const qsizetype before = m_anchors.size();
    m_anchors.removeIf([&](const Anchor &a) { return a.owner == owner; });
    if (m_anchors.size() == before)
        return;
    Q_EMIT anchorsChanged();
    changed("Anchors");
}

void PanelService::SetHidden(bool hidden)
{
    if (!admit(QStringLiteral("SetHidden"), caller()))
        return;
    Q_EMIT hideRequested(hidden);
}

void PanelService::OpenSettings()
{
    if (!admit(QStringLiteral("OpenSettings"), caller()))
        return;
    Q_EMIT settingsRequested();
}

void PanelService::Restart()
{
    if (!admit(QStringLiteral("Restart"), caller()))
        return;
    // The reply is sent when this slot returns; whoever handles the request quits later.
    Q_EMIT restartRequested();
}

void PanelService::changed(const char *property)
{
    const QString name = QString::fromLatin1(property);
    if (!m_pending.contains(name))
        m_pending.append(name);
    if (m_exported)
        m_flush->start();
}

void PanelService::flushChanges()
{
    if (!m_exported || m_pending.isEmpty())
        return;
    QVariantMap props;
    for (const QString &name : std::as_const(m_pending))
        props.insert(name, property(name.toLatin1().constData()));
    m_pending.clear();
    QDBusMessage msg = QDBusMessage::createSignal(kPath, QStringLiteral("org.freedesktop.DBus.Properties"),
                                                  QStringLiteral("PropertiesChanged"));
    msg << kInterface << props << QStringList();
    m_bus.send(msg);
}

} // namespace Eyot
