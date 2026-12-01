// SPDX-License-Identifier: GPL-3.0-or-later
#include "client.h"

#include "eyot1_interface.h"
#include "output.h"

#include <QCoreApplication>
#include <QDBusConnectionInterface>
#include <QDBusMessage>
#include <QDBusReply>
#include <QDBusServiceWatcher>
#include <QDBusVariant>
#include <QEventLoop>
#include <QTextStream>

#include <cstdio>

namespace eyotctl {

namespace {

const QString kName = QStringLiteral(EYOT_DBUS_NAME);
const QString kPath = QStringLiteral(EYOT_DBUS_PATH);
const QString kInterface = QStringLiteral(EYOT_DBUS_INTERFACE);
const QString kErrorPrefix = QStringLiteral(EYOT_DBUS_INTERFACE ".Error.");

void printErr(const QString &text)
{
    const QByteArray bytes = text.toLocal8Bit();
    std::fwrite(bytes.constData(), 1, size_t(bytes.size()), stderr);
    std::fflush(stderr);
}

} // namespace

Client::Client()
    : m_connection(QStringLiteral("none"))
{
}

Client::~Client() = default;

bool Client::connectBus(bool quiet)
{
    m_connection = QDBusConnection::sessionBus();
    if (!m_connection.isConnected()) {
        if (quiet)
            return false;
        const QDBusError error = m_connection.lastError();
        printErr(QStringLiteral("eyotctl: cannot connect to the session bus%1\n"
                                "eyotctl: the island is not available\n")
                     .arg(error.isValid() ? QStringLiteral(": ") + error.message() : QString()));
        return false;
    }
    m_api = std::make_unique<IoGithubEyotislandEyot1Interface>(kName, kPath, m_connection);
    return true;
}

void Client::subscribe()
{
    m_connection.connect(QString(), kPath, kInterface, QStringLiteral("ActionInvoked"), this,
                         SLOT(onActionInvoked(QString, QString)));
    m_connection.connect(QString(), kPath, kInterface, QStringLiteral("ActivityClosed"), this,
                         SLOT(onActivityClosed(QString, QString)));
    m_connection.connect(QString(), kPath, kInterface, QStringLiteral("StateChanged"), this,
                         SLOT(onStateChanged(QVariantMap)));
    m_watcher = new QDBusServiceWatcher(kName, m_connection, QDBusServiceWatcher::WatchForUnregistration, this);
    connect(m_watcher, &QDBusServiceWatcher::serviceUnregistered, this, &Client::onVanished);
}

QList<IslandEvent> Client::takeEvents(bool wait)
{
    if (wait) {
        while (m_events.isEmpty())
            QCoreApplication::processEvents(QEventLoop::WaitForMoreEvents);
    } else {
        QCoreApplication::processEvents();
    }
    QList<IslandEvent> events;
    events.swap(m_events);
    return events;
}

bool Client::hostApiVersion(uint *version, QDBusError *error)
{
    QDBusMessage call = QDBusMessage::createMethodCall(kName, kPath, QStringLiteral("org.freedesktop.DBus.Properties"),
                                                       QStringLiteral("Get"));
    call << kInterface << QStringLiteral("Version");
    const QDBusMessage reply = m_connection.call(call);
    if (reply.type() == QDBusMessage::ErrorMessage) {
        *error = QDBusError(reply);
        return false;
    }
    const QVariant value = demarshal(reply.arguments().value(0));
    bool ok = false;
    *version = value.toUInt(&ok);
    if (!ok) {
        *error = QDBusError(QDBusError::InvalidSignature, QStringLiteral("unexpected type of the Version property"));
        return false;
    }
    return true;
}

bool Client::isUnavailable(const QDBusError &error)
{
    switch (error.type()) {
    case QDBusError::ServiceUnknown:
    case QDBusError::NoReply:
    case QDBusError::Timeout:
    case QDBusError::TimedOut:
    case QDBusError::Disconnected:
    case QDBusError::NoServer:
    case QDBusError::NoNetwork:
        return true;
    default:
        break;
    }
    const QString name = error.name();
    return name.startsWith(QLatin1String("org.freedesktop.DBus.Error.Spawn."))
        || name == QLatin1String("org.freedesktop.DBus.Error.NameHasNoOwner");
}

int Client::exitCodeFor(const QDBusError &error)
{
    return isUnavailable(error) ? ExitUnavailable : ExitApiError;
}

int Client::report(const QDBusError &error, const QString &activityId, bool hadToken)
{
    if (isUnavailable(error)) {
        printErr(QStringLiteral("eyotctl: the island is not available (not running, and it could not be started)\n"
                                "eyotctl: %1: %2\n")
                     .arg(error.name(), error.message()));
        return ExitUnavailable;
    }
    printErr(QStringLiteral("eyotctl: %1: %2\n").arg(error.name(), error.message()));
    const QString shortName = error.name().startsWith(kErrorPrefix) ? error.name().mid(kErrorPrefix.size()) : QString();
    if (shortName == QLatin1String("NotOwner")) {
        if (!hadToken)
            printErr(QStringLiteral("eyotctl: hint: \"%1\" was not created by eyotctl here, so there is no "
                                    "stored token for it\n").arg(activityId));
        else
            printErr(QStringLiteral("eyotctl: hint: \"%1\" belongs to another program\n").arg(activityId));
    } else if (shortName == QLatin1String("UnknownActivity")) {
        printErr(QStringLiteral("eyotctl: hint: there is no activity \"%1\" (it may have ended or expired)\n")
                     .arg(activityId));
    } else if (shortName == QLatin1String("RateLimited")) {
        printErr(QStringLiteral("eyotctl: hint: too many calls in a short time; retry in a moment\n"));
    } else if (shortName == QLatin1String("Disabled")) {
        printErr(QStringLiteral("eyotctl: hint: activities from other programs are turned off in the island's settings\n"));
    } else if (error.type() == QDBusError::UnknownMethod || error.type() == QDBusError::UnknownInterface
               || error.type() == QDBusError::UnknownObject) {
        printErr(QStringLiteral("eyotctl: hint: the program that owns %1 does not implement %2\n").arg(kName, kInterface));
    }
    return ExitApiError;
}

void Client::onActionInvoked(const QString &id, const QString &action)
{
    m_events << IslandEvent{IslandEvent::Action, id, action, {}};
}

void Client::onActivityClosed(const QString &id, const QString &reason)
{
    m_events << IslandEvent{IslandEvent::Closed, id, reason, {}};
}

void Client::onStateChanged(const QVariantMap &state)
{
    m_events << IslandEvent{IslandEvent::State, QString(), QString(), demarshalMap(state)};
}

void Client::onVanished()
{
    m_events << IslandEvent{IslandEvent::Vanished, QString(), QString(), {}};
}

} // namespace eyotctl
