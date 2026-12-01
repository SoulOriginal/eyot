// SPDX-License-Identifier: GPL-3.0-or-later
#include "pipewiremonitor.h"

#include <QTimer>

#include <unistd.h>

#ifdef EYOT_HAVE_PIPEWIRE
#include <atomic>
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <map>

#include <pipewire/pipewire.h>
#include <spa/utils/dict.h>
#endif

namespace Eyot {

namespace {

// Back-off after the PipeWire daemon went away or could not be reached: a
// handful of attempts, then the monitor stays off until it is re-enabled.
constexpr int kRetryDelaysMs[] = {1000, 2000, 5000, 10000, 30000, 60000};
constexpr int kRetryCount = int(sizeof(kRetryDelaysMs) / sizeof(kRetryDelaysMs[0]));
// Changes arrive in bursts (a stream appears with its ports and links); one
// snapshot per burst.
constexpr int kCoalesceMs = 40;

} // namespace

#ifdef EYOT_HAVE_PIPEWIRE

namespace {

bool relevantClass(const char *cls)
{
    if (!cls)
        return false;
    return std::strcmp(cls, "Stream/Input/Audio") == 0 || std::strcmp(cls, "Stream/Input/Video") == 0
        || std::strncmp(cls, "Audio/Source", 12) == 0 || std::strcmp(cls, "Audio/Duplex") == 0
        || std::strncmp(cls, "Video/Source", 12) == 0;
}

QString text(const spa_dict *props, const char *key)
{
    const char *v = props ? spa_dict_lookup(props, key) : nullptr;
    return v ? QString::fromUtf8(v) : QString();
}

bool flag(const spa_dict *props, const char *key)
{
    const char *v = props ? spa_dict_lookup(props, key) : nullptr;
    return v && (std::strcmp(v, "true") == 0 || std::strcmp(v, "1") == 0);
}

const char *stateName(pw_node_state state)
{
    switch (state) {
    case PW_NODE_STATE_ERROR:
        return "error";
    case PW_NODE_STATE_CREATING:
        return "creating";
    case PW_NODE_STATE_SUSPENDED:
        return "suspended";
    case PW_NODE_STATE_IDLE:
        return "idle";
    case PW_NODE_STATE_RUNNING:
        return "running";
    }
    return "unknown";
}

} // namespace

struct PipeWireMonitor::Private
{
    struct Node
    {
        Private *d = nullptr;
        uint32_t id = 0;
        pw_proxy *proxy = nullptr;
        spa_hook hook{};
        QString mediaClass;
        pw_node_state state = PW_NODE_STATE_CREATING;
        QString appName, appId, binary, nodeName, description, deviceApi, portalAppId;
        int pid = 0;
        bool monitor = false, captureSink = false, isVirtual = false;

        QVariantMap toVariant() const
        {
            return {
                {QStringLiteral("id"), int(id)},
                {QStringLiteral("mediaClass"), mediaClass},
                {QStringLiteral("state"), QString::fromLatin1(stateName(state))},
                {QStringLiteral("appName"), appName},
                {QStringLiteral("appId"), appId},
                {QStringLiteral("binary"), binary},
                {QStringLiteral("pid"), pid},
                {QStringLiteral("nodeName"), nodeName},
                {QStringLiteral("description"), description},
                {QStringLiteral("deviceApi"), deviceApi},
                {QStringLiteral("portalAppId"), portalAppId},
                {QStringLiteral("monitor"), monitor},
                {QStringLiteral("captureSink"), captureSink},
                {QStringLiteral("virtual"), isVirtual},
            };
        }
    };

    struct Link
    {
        uint32_t id = 0;
        uint32_t output = 0;
        uint32_t input = 0;
    };

    PipeWireMonitor *q = nullptr;
    pw_thread_loop *loop = nullptr;
    pw_context *context = nullptr;
    pw_core *core = nullptr;
    pw_registry *registry = nullptr;
    spa_hook coreHook{};
    spa_hook registryHook{};
    std::map<uint32_t, Node *> nodes;
    std::map<uint32_t, Link> links;
    std::atomic<bool> posted{false};
    std::atomic<bool> lost{false};

    // PipeWire thread, loop lock held.
    void changed()
    {
        if (!posted.exchange(true))
            QMetaObject::invokeMethod(q, [m = q] { m->scheduleSnapshot(); }, Qt::QueuedConnection);
    }

    void dropNode(uint32_t id)
    {
        auto it = nodes.find(id);
        if (it == nodes.end())
            return;
        Node *n = it->second;
        nodes.erase(it);
        spa_hook_remove(&n->hook);
        pw_proxy_destroy(n->proxy);
        delete n;
    }

    static void onNodeInfo(void *data, const pw_node_info *info)
    {
        auto *n = static_cast<Node *>(data);
        if (!info)
            return;
        if (info->change_mask & PW_NODE_CHANGE_MASK_STATE)
            n->state = info->state;
        if ((info->change_mask & PW_NODE_CHANGE_MASK_PROPS) && info->props) {
            const spa_dict *p = info->props;
            const QString cls = text(p, PW_KEY_MEDIA_CLASS);
            if (!cls.isEmpty())
                n->mediaClass = cls;
            n->appName = text(p, PW_KEY_APP_NAME);
            n->appId = text(p, PW_KEY_APP_ID);
            n->binary = text(p, PW_KEY_APP_PROCESS_BINARY);
            n->pid = text(p, PW_KEY_APP_PROCESS_ID).toInt();
            n->nodeName = text(p, PW_KEY_NODE_NAME);
            n->description = text(p, PW_KEY_NODE_DESCRIPTION);
            n->deviceApi = text(p, PW_KEY_DEVICE_API);
            n->portalAppId = text(p, "pipewire.access.portal.app_id");
            n->monitor = flag(p, PW_KEY_STREAM_MONITOR);
            n->captureSink = flag(p, PW_KEY_STREAM_CAPTURE_SINK);
            n->isVirtual = flag(p, PW_KEY_NODE_VIRTUAL);
        }
        n->d->changed();
    }

    static void onGlobal(void *data, uint32_t id, uint32_t, const char *type, uint32_t, const spa_dict *props)
    {
        auto *d = static_cast<Private *>(data);
        if (!type)
            return;
        if (std::strcmp(type, PW_TYPE_INTERFACE_Node) == 0) {
            const char *cls = props ? spa_dict_lookup(props, PW_KEY_MEDIA_CLASS) : nullptr;
            if (!relevantClass(cls) || d->nodes.count(id))
                return;
            auto *proxy = static_cast<pw_proxy *>(pw_registry_bind(d->registry, id, type, PW_VERSION_NODE, 0));
            if (!proxy)
                return;
            auto *n = new Node;
            n->d = d;
            n->id = id;
            n->proxy = proxy;
            n->mediaClass = QString::fromUtf8(cls);
            pw_node_add_listener(reinterpret_cast<pw_node *>(proxy), &n->hook, &nodeEvents(), n);
            d->nodes[id] = n;
            d->changed();
        } else if (std::strcmp(type, PW_TYPE_INTERFACE_Link) == 0) {
            const char *out = props ? spa_dict_lookup(props, PW_KEY_LINK_OUTPUT_NODE) : nullptr;
            const char *in = props ? spa_dict_lookup(props, PW_KEY_LINK_INPUT_NODE) : nullptr;
            if (!out || !in)
                return;
            d->links[id] = Link{id, uint32_t(std::strtoul(out, nullptr, 10)), uint32_t(std::strtoul(in, nullptr, 10))};
            d->changed();
        }
    }

    static void onGlobalRemove(void *data, uint32_t id)
    {
        auto *d = static_cast<Private *>(data);
        bool any = false;
        if (d->nodes.count(id)) {
            d->dropNode(id);
            any = true;
        }
        if (d->links.erase(id))
            any = true;
        if (any)
            d->changed();
    }

    static void onCoreError(void *data, uint32_t id, int, int res, const char *message)
    {
        auto *d = static_cast<Private *>(data);
        if (id != PW_ID_CORE || res != -EPIPE)
            return;
        if (d->lost.exchange(true))
            return;
        const QString reason = message ? QString::fromUtf8(message) : QStringLiteral("connection lost");
        QMetaObject::invokeMethod(d->q, [m = d->q, reason] { m->onDisconnected(reason); }, Qt::QueuedConnection);
    }

    static const pw_node_events &nodeEvents()
    {
        static const pw_node_events events = [] {
            pw_node_events e{};
            e.version = PW_VERSION_NODE_EVENTS;
            e.info = &Private::onNodeInfo;
            return e;
        }();
        return events;
    }

    static const pw_registry_events &registryEvents()
    {
        static const pw_registry_events events = [] {
            pw_registry_events e{};
            e.version = PW_VERSION_REGISTRY_EVENTS;
            e.global = &Private::onGlobal;
            e.global_remove = &Private::onGlobalRemove;
            return e;
        }();
        return events;
    }

    static const pw_core_events &coreEvents()
    {
        static const pw_core_events events = [] {
            pw_core_events e{};
            e.version = PW_VERSION_CORE_EVENTS;
            e.error = &Private::onCoreError;
            return e;
        }();
        return events;
    }

    // GUI thread. Returns an error text, or an empty string on success.
    QString open()
    {
        static bool initialised = false;
        if (!initialised) {
            pw_init(nullptr, nullptr);
            initialised = true;
        }
        lost = false;
        posted = false;
        loop = pw_thread_loop_new("eyot-pipewire", nullptr);
        if (!loop)
            return QStringLiteral("cannot create the PipeWire thread loop");
        context = pw_context_new(pw_thread_loop_get_loop(loop), nullptr, 0);
        if (!context)
            return QStringLiteral("cannot create a PipeWire context");
        if (pw_thread_loop_start(loop) < 0)
            return QStringLiteral("cannot start the PipeWire thread");
        pw_thread_loop_lock(loop);
        core = pw_context_connect(context, nullptr, 0);
        if (!core) {
            const int err = errno;
            pw_thread_loop_unlock(loop);
            return QStringLiteral("cannot connect to PipeWire (%1)").arg(QString::fromLocal8Bit(std::strerror(err)));
        }
        pw_core_add_listener(core, &coreHook, &coreEvents(), this);
        registry = pw_core_get_registry(core, PW_VERSION_REGISTRY, 0);
        if (registry)
            pw_registry_add_listener(registry, &registryHook, &registryEvents(), this);
        pw_thread_loop_unlock(loop);
        return registry ? QString() : QStringLiteral("cannot get the PipeWire registry");
    }

    // GUI thread. The loop thread is stopped first, so no callback runs while
    // the objects go away.
    void close()
    {
        if (loop)
            pw_thread_loop_stop(loop);
        while (!nodes.empty())
            dropNode(nodes.begin()->first);
        links.clear();
        if (registry) {
            spa_hook_remove(&registryHook);
            pw_proxy_destroy(reinterpret_cast<pw_proxy *>(registry));
            registry = nullptr;
        }
        if (core) {
            spa_hook_remove(&coreHook);
            pw_core_disconnect(core);
            core = nullptr;
        }
        if (context) {
            pw_context_destroy(context);
            context = nullptr;
        }
        if (loop) {
            pw_thread_loop_destroy(loop);
            loop = nullptr;
        }
        registryHook = spa_hook{};
        coreHook = spa_hook{};
    }

    void snapshot(QVariantList *outNodes, QVariantList *outLinks)
    {
        if (!loop)
            return;
        pw_thread_loop_lock(loop);
        posted = false;
        for (const auto &entry : nodes)
            outNodes->append(entry.second->toVariant());
        for (const auto &entry : links) {
            const Link &l = entry.second;
            outLinks->append(QVariantMap{{QStringLiteral("id"), int(l.id)},
                                         {QStringLiteral("output"), int(l.output)},
                                         {QStringLiteral("input"), int(l.input)}});
        }
        pw_thread_loop_unlock(loop);
    }
};

#else // !EYOT_HAVE_PIPEWIRE

struct PipeWireMonitor::Private
{
    PipeWireMonitor *q = nullptr;
    QString open() { return QStringLiteral("built without PipeWire"); }
    void close() {}
    void snapshot(QVariantList *, QVariantList *) {}
};

#endif

PipeWireMonitor::PipeWireMonitor(QObject *parent)
    : QObject(parent)
    , d(std::make_unique<Private>())
{
    d->q = this;
    m_coalesce = new QTimer(this);
    m_coalesce->setSingleShot(true);
    m_coalesce->setInterval(kCoalesceMs);
    connect(m_coalesce, &QTimer::timeout, this, &PipeWireMonitor::takeSnapshot);
    m_retry = new QTimer(this);
    m_retry->setSingleShot(true);
    connect(m_retry, &QTimer::timeout, this, [this] {
        if (m_enabled)
            start();
    });
}

PipeWireMonitor::~PipeWireMonitor()
{
    d->close();
}

bool PipeWireMonitor::supported()
{
#ifdef EYOT_HAVE_PIPEWIRE
    return true;
#else
    return false;
#endif
}

int PipeWireMonitor::ownPid() const
{
    return int(::getpid());
}

void PipeWireMonitor::setEnabled(bool enabled)
{
    if (m_enabled == enabled)
        return;
    m_enabled = enabled;
    m_retries = 0;
    if (enabled)
        start();
    else
        stop();
    Q_EMIT enabledChanged();
}

void PipeWireMonitor::start()
{
    m_retry->stop();
    d->close();
    if (!supported()) {
        setError(QStringLiteral("built without PipeWire"));
        return;
    }
    const QString failure = d->open();
    if (!failure.isEmpty()) {
        d->close();
        onDisconnected(failure);
        return;
    }
    setError(QString());
    setConnected(true);
}

void PipeWireMonitor::stop()
{
    m_retry->stop();
    m_coalesce->stop();
    d->close();
    setConnected(false);
    setError(QString());
    if (!m_nodes.isEmpty() || !m_links.isEmpty()) {
        m_nodes.clear();
        m_links.clear();
        Q_EMIT graphChanged();
    }
}

void PipeWireMonitor::onDisconnected(const QString &reason)
{
    m_coalesce->stop();
    d->close();
    setConnected(false);
    if (!m_nodes.isEmpty() || !m_links.isEmpty()) {
        m_nodes.clear();
        m_links.clear();
        Q_EMIT graphChanged();
    }
    if (!m_enabled)
        return;
    if (m_retries < kRetryCount) {
        setError(reason);
        m_retry->start(kRetryDelaysMs[m_retries++]);
    } else {
        setError(reason + QStringLiteral(" (gave up; turn the source off and on to retry)"));
    }
}

void PipeWireMonitor::scheduleSnapshot()
{
    if (!m_coalesce->isActive())
        m_coalesce->start();
}

void PipeWireMonitor::takeSnapshot()
{
    QVariantList nodes;
    QVariantList links;
    d->snapshot(&nodes, &links);
    m_retries = 0;
    if (nodes == m_nodes && links == m_links)
        return;
    m_nodes = nodes;
    m_links = links;
    Q_EMIT graphChanged();
}

void PipeWireMonitor::setConnected(bool connected)
{
    if (m_connected == connected)
        return;
    m_connected = connected;
    Q_EMIT connectedChanged();
}

void PipeWireMonitor::setError(const QString &error)
{
    if (m_error == error)
        return;
    m_error = error;
    Q_EMIT errorChanged();
}

} // namespace Eyot
