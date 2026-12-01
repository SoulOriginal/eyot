// SPDX-License-Identifier: GPL-3.0-or-later
#include "runner.h"

#include "client.h"
#include "duration.h"
#include "eyot1_interface.h"
#include "tokenstore.h"

#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>

#include <cerrno>
#include <csignal>
#include <cstdio>
#include <cstring>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>
#include <vector>

extern char **environ;

namespace eyotctl {

namespace {

volatile sig_atomic_t g_child = 0;

// CMD runs in our process group, so a signal from the terminal (Ctrl+C) has
// already reached it. Only signals sent by another process (si_code <= 0:
// kill, sigqueue, tgkill) are forwarded, so CMD never gets one twice.
void forwardSignal(int sig, siginfo_t *info, void *)
{
    const pid_t child = g_child;
    if (child > 0 && info && info->si_code <= 0)
        ::kill(child, sig);
}

void printErr(const QString &text)
{
    const QByteArray bytes = text.toLocal8Bit();
    std::fwrite(bytes.constData(), 1, size_t(bytes.size()), stderr);
    std::fflush(stderr);
}

} // namespace

int runCommand(const QStringList &command, const QString &requestedId, QVariantMap activity)
{
    std::vector<QByteArray> storage;
    storage.reserve(size_t(command.size()));
    for (const QString &arg : command)
        storage.push_back(QFile::encodeName(arg));
    std::vector<char *> argv;
    for (QByteArray &arg : storage)
        argv.push_back(arg.data());
    argv.push_back(nullptr);

    // Block the forwarded signals until the handlers know the child, and
    // start the child with the original mask.
    sigset_t forwarded, original;
    sigemptyset(&forwarded);
    sigaddset(&forwarded, SIGINT);
    sigaddset(&forwarded, SIGTERM);
    sigaddset(&forwarded, SIGHUP);
    ::pthread_sigmask(SIG_BLOCK, &forwarded, &original);

    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_setsigmask(&attr, &original);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSIGMASK);
    pid_t pid = 0;
    const int rc = ::posix_spawnp(&pid, argv[0], nullptr, &attr, argv.data(), environ);
    posix_spawnattr_destroy(&attr);
    if (rc != 0) {
        ::pthread_sigmask(SIG_SETMASK, &original, nullptr);
        if (rc == ENOENT) {
            printErr(QStringLiteral("eyotctl: %1: command not found\n").arg(command.first()));
            return 127;
        }
        printErr(QStringLiteral("eyotctl: %1: %2\n").arg(command.first(), QString::fromLocal8Bit(std::strerror(rc))));
        return 126;
    }
    QElapsedTimer elapsed;
    elapsed.start();

    g_child = pid;
    struct sigaction action;
    std::memset(&action, 0, sizeof action);
    action.sa_sigaction = forwardSignal;
    action.sa_flags = SA_SIGINFO | SA_RESTART;
    sigemptyset(&action.sa_mask);
    for (int sig : {SIGINT, SIGTERM, SIGHUP}) {
        struct sigaction previous;
        ::sigaction(sig, nullptr, &previous);
        // Keep a signal ignored if we were started with it ignored (nohup).
        if (previous.sa_handler != SIG_IGN)
            ::sigaction(sig, &action, nullptr);
    }
    ::pthread_sigmask(SIG_SETMASK, &original, nullptr);

    // The activity, best effort: the command already runs.
    TokenStore store;
    store.collectGarbage();
    Client client;
    QString id;
    QString token;
    bool shown = false;
    if (client.connectBus(true)) {
        token = requestedId.isEmpty() ? QString() : store.load(requestedId);
        if (token.isEmpty())
            token = TokenStore::generate();
        activity.insert(QStringLiteral("token"), token);
        QDBusPendingReply<QString> reply = client.api().Show(requestedId, activity);
        reply.waitForFinished();
        if (reply.isError()) {
            if (Client::isUnavailable(reply.error()))
                printErr(QStringLiteral("eyotctl: the island is not available; running the command without it\n"));
            else
                Client::report(reply.error(), requestedId);
        } else {
            id = reply.value();
            shown = true;
            QString error;
            if (!store.save(id, token, &error))
                printErr(QStringLiteral("eyotctl: warning: %1\n").arg(error));
        }
    } else {
        printErr(QStringLiteral("eyotctl: the island is not available; running the command without it\n"));
    }

    int status = 0;
    while (::waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR) {
            printErr(QStringLiteral("eyotctl: waitpid: %1\n").arg(QString::fromLocal8Bit(std::strerror(errno))));
            status = 0;
            break;
        }
    }
    g_child = 0;

    int exitCode = 0;
    QString endStatus;
    QString subtitle;
    if (WIFSIGNALED(status)) {
        exitCode = 128 + WTERMSIG(status);
        endStatus = QStringLiteral("cancelled");
        subtitle = QStringLiteral("Stopped by signal %1").arg(WTERMSIG(status));
    } else {
        exitCode = WIFEXITED(status) ? WEXITSTATUS(status) : 1;
        if (exitCode == 0) {
            endStatus = QStringLiteral("success");
            subtitle = QStringLiteral("Finished in %1").arg(formatClock(elapsed.elapsed() / 1000));
        } else {
            endStatus = QStringLiteral("error");
            subtitle = QStringLiteral("Exit code %1").arg(exitCode);
        }
    }

    if (shown) {
        const QVariantMap finalKeys = {
            {QStringLiteral("subtitle"), subtitle},
            {QStringLiteral("indeterminate"), false},
        };
        const QVariantMap options = {
            {QStringLiteral("status"), endStatus},
            {QStringLiteral("dismissAfter"), 4.0},
            {QStringLiteral("final"), finalKeys},
            {QStringLiteral("token"), token},
        };
        QDBusPendingReply<> reply = client.api().End(id, options);
        reply.waitForFinished();
        // Unavailable or UnknownActivity: the island restarted or the user
        // dismissed the activity meanwhile; nothing to report about CMD.
        if (reply.isError() && !Client::isUnavailable(reply.error())
            && reply.error().name() != QLatin1String(EYOT_DBUS_INTERFACE ".Error.UnknownActivity"))
            Client::report(reply.error(), id);
        // The activity cannot be updated any more; its token is not needed.
        store.remove(id);
    }
    return exitCode;
}

} // namespace eyotctl
