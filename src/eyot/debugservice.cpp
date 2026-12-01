// SPDX-License-Identifier: GPL-3.0-or-later
#include "debugservice.h"

#include "apiservice.h"
#include "host.h"

namespace Eyot {

DebugService::DebugService(QObject *parent)
    : QObject(parent)
{
}

QVariantMap DebugService::Counters()
{
    Host *host = Host::instance();
    return host ? host->debugCounters() : QVariantMap();
}

void DebugService::SimulateUserEvent(const QVariantMap &event)
{
    Host *host = Host::instance();
    QString error, message;
    if (!host || !host->api()) {
        sendErrorReply(QStringLiteral("org.freedesktop.DBus.Error.Failed"), QStringLiteral("No host"));
        return;
    }
    if (!host->api()->simulateUserEvent(event, &error, &message))
        sendErrorReply(error, message);
}

void DebugService::Reset()
{
    if (Host *host = Host::instance())
        host->resetDebugCounters();
}

} // namespace Eyot
