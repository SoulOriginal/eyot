// SPDX-License-Identifier: GPL-3.0-or-later
#include "activityhelpers.h"

#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusServiceWatcher>
#include <QFile>
#include <QFileInfo>
#include <QLocale>
#include <QPointer>
#include <QRegularExpression>
#include <QStandardPaths>

#ifdef EYOT_HAVE_KCONFIG
#include <KDesktopFile>
#endif

#ifdef EYOT_HAVE_CANBERRA
#include <canberra.h>
#endif

namespace Eyot {

// --- DesktopEntries ----------------------------------------------------------

DesktopEntries::DesktopEntries(QObject *parent)
    : QObject(parent)
{
}

QString DesktopEntries::desktopId(const QString &appUri)
{
    QString id = appUri.trimmed();
    if (id.startsWith(QLatin1String("application://")))
        id = id.mid(14);
    // Desktop file ids are file names: no directories, no relative parts.
    static const QRegularExpression valid(QStringLiteral("^[A-Za-z0-9][A-Za-z0-9._+-]{0,190}$"));
    if (!valid.match(id).hasMatch() || id.contains(QLatin1String("..")))
        return QString();
    if (!id.endsWith(QLatin1String(".desktop")))
        id += QLatin1String(".desktop");
    return id;
}

QVariantMap DesktopEntries::readEntry(const QString &path)
{
    QVariantMap out;
#ifdef EYOT_HAVE_KCONFIG
    KDesktopFile file(path);
    if (file.hasApplicationType() || !file.readName().isEmpty()) {
        out.insert(QStringLiteral("name"), file.readName());
        out.insert(QStringLiteral("icon"), file.readIcon());
    }
#else
    // Minimal reader: [Desktop Entry] Name[ll_CC], Name[ll], Name and Icon.
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text) || file.size() > 256 * 1024)
        return out;
    const QString locale = QLocale().name();                 // ll_CC
    const QString lang = locale.section(QLatin1Char('_'), 0, 0);
    QString name, nameLang, nameLocale, icon;
    bool inEntry = false;
    while (!file.atEnd()) {
        const QString line = QString::fromUtf8(file.readLine()).trimmed();
        if (line.startsWith(QLatin1Char('['))) {
            inEntry = line == QLatin1String("[Desktop Entry]");
            continue;
        }
        if (!inEntry || line.startsWith(QLatin1Char('#')))
            continue;
        const int eq = line.indexOf(QLatin1Char('='));
        if (eq <= 0)
            continue;
        const QString key = line.left(eq).trimmed();
        const QString value = line.mid(eq + 1).trimmed();
        if (key == QLatin1String("Name"))
            name = value;
        else if (key == QStringLiteral("Name[%1]").arg(locale))
            nameLocale = value;
        else if (key == QStringLiteral("Name[%1]").arg(lang))
            nameLang = value;
        else if (key == QLatin1String("Icon"))
            icon = value;
    }
    const QString best = !nameLocale.isEmpty() ? nameLocale : !nameLang.isEmpty() ? nameLang : name;
    if (!best.isEmpty()) {
        out.insert(QStringLiteral("name"), best);
        out.insert(QStringLiteral("icon"), icon);
    }
#endif
    return out;
}

QVariantMap DesktopEntries::lookup(const QString &appUri)
{
    const QString id = desktopId(appUri);
    const QString key = id.isEmpty() ? appUri : id;
    auto it = m_cache.constFind(key);
    if (it != m_cache.constEnd())
        return *it;
    QString fallback = id.isEmpty() ? appUri : id.chopped(8);
    QVariantMap result{{QStringLiteral("id"), id},
                       {QStringLiteral("name"), fallback.left(120)},
                       {QStringLiteral("icon"), QString()},
                       {QStringLiteral("found"), false}};
    if (!id.isEmpty()) {
        const QString path = QStandardPaths::locate(QStandardPaths::ApplicationsLocation, id);
        if (!path.isEmpty()) {
            const QVariantMap entry = readEntry(path);
            if (!entry.value(QStringLiteral("name")).toString().isEmpty()) {
                result.insert(QStringLiteral("name"), entry.value(QStringLiteral("name")));
                result.insert(QStringLiteral("icon"), entry.value(QStringLiteral("icon")));
                result.insert(QStringLiteral("found"), true);
            }
        }
    }
    if (m_cache.size() > 256)
        m_cache.clear();
    m_cache.insert(key, result);
    return result;
}

// --- BusPeers ----------------------------------------------------------------

BusPeers::BusPeers(QObject *parent)
    : QObject(parent)
{
}

void BusPeers::setNames(const QStringList &names)
{
    QStringList unique;
    for (const QString &n : names) {
        if (n.startsWith(QLatin1Char(':')) && !unique.contains(n))
            unique.append(n);
    }
    if (unique == m_names)
        return;
    const QStringList before = m_names;
    m_names = unique;
    if (m_names.isEmpty()) {
        delete m_watcher;
        m_watcher = nullptr;
    } else {
        if (!m_watcher) {
            m_watcher = new QDBusServiceWatcher(this);
            m_watcher->setConnection(QDBusConnection::sessionBus());
            m_watcher->setWatchMode(QDBusServiceWatcher::WatchForUnregistration);
            connect(m_watcher, &QDBusServiceWatcher::serviceUnregistered, this, [this](const QString &name) {
                if (m_names.contains(name))
                    Q_EMIT vanished(name);
            });
        }
        m_watcher->setWatchedServices(m_names);
        // A peer may have left before the match rule was in place.
        for (const QString &n : m_names) {
            if (!before.contains(n))
                checkPresent(n);
        }
    }
    Q_EMIT namesChanged();
}

void BusPeers::checkPresent(const QString &name)
{
    const QDBusMessage call = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.DBus"), QStringLiteral("/org/freedesktop/DBus"),
        QStringLiteral("org.freedesktop.DBus"), QStringLiteral("NameHasOwner"));
    auto *w = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(QDBusMessage(call) << name), this);
    connect(w, &QDBusPendingCallWatcher::finished, this, [this, w, name] {
        w->deleteLater();
        const QDBusPendingReply<bool> reply = *w;
        if (!reply.isError() && !reply.value() && m_names.contains(name))
            Q_EMIT vanished(name);
    });
}

QString BusPeers::programOf(uint pid)
{
    if (pid == 0)
        return QString();
    const QString base = QStringLiteral("/proc/%1/").arg(pid);
    const QString exe = QFileInfo(base + QStringLiteral("exe")).symLinkTarget();
    if (!exe.isEmpty())
        return QFileInfo(exe).fileName();
    QFile cmdline(base + QStringLiteral("cmdline"));
    if (cmdline.open(QIODevice::ReadOnly)) {
        const QByteArray first = cmdline.read(4096).split('\0').value(0);
        if (!first.isEmpty())
            return QFileInfo(QString::fromLocal8Bit(first)).fileName();
    }
    return QString();
}

void BusPeers::processOf(const QString &busName, const QJSValue &callback)
{
    const QDBusMessage call = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.DBus"), QStringLiteral("/org/freedesktop/DBus"),
        QStringLiteral("org.freedesktop.DBus"), QStringLiteral("GetConnectionUnixProcessID"));
    auto *w = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(QDBusMessage(call) << busName),
                                          this);
    connect(w, &QDBusPendingCallWatcher::finished, this, [w, callback] {
        w->deleteLater();
        const QDBusPendingReply<uint> reply = *w;
        const uint pid = reply.isError() ? 0 : reply.value();
        const QString program = programOf(pid);
        if (callback.isCallable())
            QJSValue(callback).call({QJSValue(int(pid)), QJSValue(program)});
    });
}

// --- EventSound --------------------------------------------------------------

#ifdef EYOT_HAVE_CANBERRA
namespace {

struct PlayToken
{
    QPointer<EventSound> owner;
};

void playFinished(ca_context *, uint32_t, int, void *userdata)
{
    // libcanberra's thread: hand over to the GUI thread.
    auto *token = static_cast<PlayToken *>(userdata);
    QMetaObject::invokeMethod(
        QCoreApplication::instance(),
        [token] {
            if (token->owner)
                QMetaObject::invokeMethod(token->owner.data(), "finished", Qt::DirectConnection);
            delete token;
        },
        Qt::QueuedConnection);
}

} // namespace
#endif

EventSound::EventSound(QObject *parent)
    : QObject(parent)
{
}

EventSound::~EventSound()
{
    release();
}

bool EventSound::available()
{
#ifdef EYOT_HAVE_CANBERRA
    return true;
#else
    return false;
#endif
}

bool EventSound::play(const QString &eventId, const QString &description)
{
#ifdef EYOT_HAVE_CANBERRA
    static const QRegularExpression validId(QStringLiteral("^[a-z0-9-]{1,64}$"));
    if (!validId.match(eventId).hasMatch())
        return false;
    if (!m_context) {
        ca_context *context = nullptr;
        if (ca_context_create(&context) != CA_SUCCESS || !context)
            return false;
        ca_context_change_props(context, CA_PROP_APPLICATION_NAME, "Eyot", CA_PROP_APPLICATION_ID, EYOT_APP_ID,
                                nullptr);
        m_context = context;
    }
    ca_proplist *props = nullptr;
    if (ca_proplist_create(&props) != CA_SUCCESS) {
        if (m_playing == 0)
            release();
        return false;
    }
    ca_proplist_sets(props, CA_PROP_EVENT_ID, eventId.toUtf8().constData());
    if (!description.isEmpty())
        ca_proplist_sets(props, CA_PROP_EVENT_DESCRIPTION, description.left(120).toUtf8().constData());
    auto *token = new PlayToken{QPointer<EventSound>(this)};
    const int result = ca_context_play_full(static_cast<ca_context *>(m_context), 0, props, &playFinished, token);
    ca_proplist_destroy(props);
    if (result != CA_SUCCESS) {
        delete token;
        if (m_playing == 0)
            release();
        return false;
    }
    ++m_playing;
    if (m_playing == 1)
        Q_EMIT playingChanged();
    return true;
#else
    Q_UNUSED(eventId)
    Q_UNUSED(description)
    return false;
#endif
}

void EventSound::finished()
{
    if (m_playing <= 0)
        return;
    --m_playing;
    if (m_playing == 0) {
        release();
        Q_EMIT playingChanged();
    }
}

void EventSound::release()
{
#ifdef EYOT_HAVE_CANBERRA
    if (m_context) {
        auto *context = static_cast<ca_context *>(m_context);
        m_context = nullptr;
        m_playing = 0;
        ca_context_destroy(context);
    }
#endif
}

} // namespace Eyot
