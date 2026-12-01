// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <QDBusConnection>
#include <QDBusError>
#include <QList>
#include <QObject>
#include <QString>
#include <QVariantMap>

#include <memory>

class IoGithubEyotislandEyot1Interface;
class QDBusServiceWatcher;

namespace eyotctl {

// Exit statuses.
enum ExitCode {
    ExitOk = 0,
    ExitApiError = 1,
    ExitUsage = 2,
    ExitUnavailable = 3,
    ExitInterrupted = 130,
};

// A signal received from the island, kept in arrival order.
struct IslandEvent {
    enum Type { Action, Closed, State, Vanished } type;
    QString id;
    QString value; // action id or close reason
    QVariantMap state;
};

// The session-bus connection to the island: the generated proxy for the
// calls, and subscriptions that queue the island's signals. Signals are
// subscribed before the first call so that none can be missed, even if
// the island answers a call and closes the activity at once.
class Client : public QObject
{
    Q_OBJECT
public:
    Client();
    ~Client() override;

    // Connects to the session bus. On failure prints the reason (unless
    // `quiet`) and returns false.
    bool connectBus(bool quiet = false);

    IoGithubEyotislandEyot1Interface &api() { return *m_api; }
    QDBusConnection &connection() { return m_connection; }

    // Subscribes to ActionInvoked, ActivityClosed and StateChanged, and to the
    // island leaving the bus.
    void subscribe();

    // Takes the queued events; blocks in the event loop until at least one
    // is queued if `wait` is true.
    QList<IslandEvent> takeEvents(bool wait);

    // Reads the Version property (free of the rate limit).
    bool hostApiVersion(uint *version, QDBusError *error);

    // Error handling shared by all commands.
    static bool isUnavailable(const QDBusError &error);
    static int exitCodeFor(const QDBusError &error);
    // Prints "eyotctl: <error name>: <message>" (plus a hint) to stderr and
    // returns the exit status for it.
    static int report(const QDBusError &error, const QString &activityId = QString(),
                      bool hadToken = true);

private Q_SLOTS:
    void onActionInvoked(const QString &id, const QString &action);
    void onActivityClosed(const QString &id, const QString &reason);
    void onStateChanged(const QVariantMap &state);
    void onVanished();

private:
    QDBusConnection m_connection;
    std::unique_ptr<IoGithubEyotislandEyot1Interface> m_api;
    QDBusServiceWatcher *m_watcher = nullptr;
    QList<IslandEvent> m_events;
};

} // namespace eyotctl
