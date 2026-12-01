// SPDX-License-Identifier: GPL-3.0-or-later
//
// eyotctl: command-line client of the Eyot D-Bus API (docs/api.md).
// Every value is typed from the key schema, so shell
// scripts never deal with D-Bus type syntax.

#include "cli.h"
#include "client.h"
#include "duration.h"
#include "eyot1_interface.h"
#include "keyschema.h"
#include "output.h"
#include "runner.h"
#include "tokenstore.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QStandardPaths>
#include <QThread>

#include <csignal>
#include <cstdio>
#include <cstring>
#include <unistd.h>

using namespace eyotctl;

namespace {

const char *const kVersion = EYOT_VERSION;

void writeOut(const QString &text)
{
    const QByteArray bytes = text.toUtf8();
    std::fwrite(bytes.constData(), 1, size_t(bytes.size()), stdout);
    std::fflush(stdout);
}

void writeErr(const QString &text)
{
    const QByteArray bytes = text.toLocal8Bit();
    std::fwrite(bytes.constData(), 1, size_t(bytes.size()), stderr);
    std::fflush(stderr);
}

int usageError(const QString &command, const QString &message)
{
    writeErr(QStringLiteral("eyotctl: %1\n").arg(message));
    writeErr(command.isEmpty() ? QStringLiteral("Try \"eyotctl --help\".\n")
                               : QStringLiteral("Try \"eyotctl help %1\".\n").arg(command));
    return ExitUsage;
}

// --- help texts -------------------------------------------------------------

const char kMainHelp[] =
    "Usage: eyotctl COMMAND [OPTIONS]\n"
    "\n"
    "Show your own content in the Eyot island through its D-Bus API.\n"
    "\n"
    "Commands:\n"
    "  show [OPTIONS]              Show an activity; prints its id\n"
    "  update ID [OPTIONS]         Change some keys of an activity\n"
    "  end ID [OPTIONS]            Finish an activity\n"
    "  flash [OPTIONS]             Show a short heads-up; prints its id\n"
    "  list [--json]               List the activities created with eyotctl\n"
    "  state [--json]              Print what the island shows now\n"
    "  caps [--json]               Print what the island supports\n"
    "  watch [ID]                  Print state changes, and the signals of ID\n"
    "  timer DURATION [LABEL]      Start a countdown timer; prints its id\n"
    "  run [OPTIONS] -- CMD [ARG]  Show an activity while CMD runs\n"
    "  settings                    Open the island's settings\n"
    "  version                     Print the versions of eyotctl and the island\n"
    "  help [COMMAND]              Show the options of a command\n"
    "\n"
    "Examples:\n"
    "  eyotctl show --id myscript.build --kind progress --title Building --progress 0\n"
    "  eyotctl update myscript.build --progress 60%\n"
    "  eyotctl end myscript.build --status success --dismiss-after 3\n"
    "  eyotctl flash --icon edit-copy --title Copied --duration 1.5\n"
    "  eyotctl run --title Backup -- rsync -a src/ dest/\n"
    "\n"
    "Exit status: 0 success, 1 the island returned an error (its D-Bus error\n"
    "name is printed), 2 usage error, 3 the island is not available,\n"
    "130 interrupted while waiting.\n";

const char kDisplayOptions[] =
    "  --title TEXT           Main text\n"
    "  --subtitle TEXT        Second line\n"
    "  --body TEXT            Longer text, shown in the expanded card\n"
    "  --icon NAME|PATH       Icon theme name, or an image file (a path with \"/\")\n"
    "  --image PATH           PNG, JPEG or SVG file, for example cover art\n"
    "  --progress P           0..1 or N%; -1 removes the progress\n"
    "  --indeterminate        Work of unknown length (a spinner)\n"
    "  --countdown DURATION   Show the time left until now + DURATION\n"
    "  --priority P           critical, high, normal or low\n"
    "  --kind KIND            generic, progress, timer, media, call, recording,\n"
    "                         navigation, notification, status, privacy\n"
    "  --accent COLOR         #rrggbb, #aarrggbb or auto\n"
    "  --timeout DURATION     Expire after DURATION without updates\n"
    "  --action ID:LABEL[:ICON]\n"
    "                         A button of the card; repeat for up to 3\n"
    "  --alert                Open the card briefly\n"
    "  --sticky               Never expire by timeout, never evicted\n"
    "  --private              Show only the title in the pill\n"
    "  --json FILE|-          Read keys from a JSON object in FILE or on standard\n"
    "                         input; the options above override them\n";

const char kDurations[] =
    "Durations: 90, 1.5, 90s, 25m, 1h30m, 10:00 (m:ss) or 1:30:00 (h:mm:ss).\n";

QString helpFor(const QString &command)
{
    const QString display = QString::fromLatin1(kDisplayOptions);
    const QString durations = QString::fromLatin1(kDurations);
    if (command == QLatin1String("show")) {
        return QStringLiteral(
                   "Usage: eyotctl show [--id ID] [OPTIONS] [--wait]\n\n"
                   "Shows an ongoing activity (or replaces the one with the same id) and\n"
                   "prints its id. Without --id the island chooses one. The owner token is\n"
                   "stored, so later \"update\", \"end\" and \"watch\" calls from any shell work.\n\n"
                   "Options:\n"
                   "  --id ID                Activity id, 1 to 64 of A-Z a-z 0-9 . _ : -\n"
                   "                         (prefix it with your script's name)\n")
            + display
            + QStringLiteral("  --wait                 Wait for a button press or the end of the activity\n"
                             "                         and print \"action ACTION\" or \"closed REASON\"\n\n")
            + durations;
    }
    if (command == QLatin1String("update")) {
        return QStringLiteral(
                   "Usage: eyotctl update ID [OPTIONS] [--wait]\n\n"
                   "Changes the given keys of an activity; the others keep their values.\n"
                   "A key given with its empty value returns to its default\n"
                   "(--subtitle \"\", --progress -1).\n\n"
                   "Options:\n")
            + display
            + QStringLiteral("  --wait                 Wait for a button press or the end of the activity\n\n")
            + durations;
    }
    if (command == QLatin1String("end")) {
        return QStringLiteral(
                   "Usage: eyotctl end ID [--status S] [--dismiss-after DURATION] [OPTIONS]\n\n"
                   "Finishes an activity. Display options are applied as its last content.\n\n"
                   "Options:\n"
                   "  --status S             success, error or cancelled (a check, a cross, a dash)\n"
                   "  --dismiss-after D      Keep the final state on screen for D (0 = remove now)\n"
                   "  --title TEXT, --subtitle TEXT, --body TEXT, --icon NAME|PATH,\n"
                   "  --image PATH, --progress P, --accent COLOR\n"
                   "                         Last content\n"
                   "  --json FILE|-          Last content as a JSON object\n\n")
            + durations;
    }
    if (command == QLatin1String("flash")) {
        return QStringLiteral(
                   "Usage: eyotctl flash [OPTIONS] [--duration DURATION] [--wait]\n\n"
                   "Shows a short heads-up over the island that leaves by itself, and\n"
                   "prints its id.\n\n"
                   "Options:\n"
                   "  --title TEXT, --subtitle TEXT, --icon NAME|PATH, --image PATH,\n"
                   "  --progress P, --priority P, --kind KIND, --accent COLOR\n"
                   "                         Content, as for \"show\"\n"
                   "  --duration DURATION    Time on screen, 0.5 to 10 seconds (default 2.5)\n"
                   "  --json FILE|-          Keys from a JSON object\n"
                   "  --wait                 Wait until it leaves and print \"closed REASON\"\n\n")
            + durations;
    }
    if (command == QLatin1String("list")) {
        return QStringLiteral(
            "Usage: eyotctl list [--json]\n\n"
            "Lists the activities created with eyotctl that still exist (those with a\n"
            "stored token), in the island's order.\n\n"
            "Options:\n"
            "  --json                 Print a JSON array of the full dictionaries\n");
    }
    if (command == QLatin1String("state")) {
        return QStringLiteral(
            "Usage: eyotctl state [--json]\n\n"
            "Prints what the island shows now: view, primary, secondary, expanded,\n"
            "pinned, paused and count, as key=value lines.\n\n"
            "Options:\n"
            "  --json                 Print a JSON object\n");
    }
    if (command == QLatin1String("caps")) {
        return QStringLiteral(
            "Usage: eyotctl caps [--json]\n\n"
            "Prints the island's API revision, limits, accepted kinds and content\n"
            "types, and the optional features available now.\n\n"
            "Options:\n"
            "  --json                 Print a JSON object\n");
    }
    if (command == QLatin1String("watch")) {
        return QStringLiteral(
            "Usage: eyotctl watch [ID]\n\n"
            "Prints the current state, then one line per change:\n"
            "  state view=… primary=… secondary=… expanded=… pinned=… paused=… count=…\n"
            "With ID (an activity created with eyotctl) it also prints\n"
            "  action ID ACTION      a button of the activity was pressed\n"
            "  closed ID REASON      the activity left the island\n"
            "Runs until interrupted. Exits with status 3 if the island quits while an\n"
            "activity is watched.\n");
    }
    if (command == QLatin1String("timer")) {
        return QStringLiteral(
                   "Usage: eyotctl timer DURATION [LABEL] [OPTIONS]\n\n"
                   "Starts a countdown that the island manages: it offers +1 min, pause and\n"
                   "cancel, and alerts at zero. Prints its id; \"eyotctl end ID\" cancels it.\n\n"
                   "Options:\n"
                   "  --id ID                Activity id\n"
                   "  --subtitle TEXT        Second line\n"
                   "  --icon NAME|PATH       Icon\n"
                   "  --priority P           critical, high, normal or low\n"
                   "  --wait                 Wait until the timer leaves and print \"closed REASON\"\n\n")
            + durations;
    }
    if (command == QLatin1String("run")) {
        return QStringLiteral(
            "Usage: eyotctl run [OPTIONS] -- CMD [ARGS...]\n\n"
            "Runs CMD and shows an activity while it runs. When CMD exits the activity\n"
            "ends with a check (\"Finished in m:ss\"), a cross (\"Exit code N\") or, if CMD\n"
            "was killed by a signal, a dash; it leaves after 4 seconds. CMD's input and\n"
            "output are not touched, and eyotctl exits with CMD's status (127 if CMD was\n"
            "not found, 128 + N if it was killed by signal N). SIGINT, SIGTERM and SIGHUP\n"
            "sent to eyotctl are passed on to CMD. Without the island CMD still runs.\n\n"
            "Options:\n"
            "  --id ID                Activity id\n"
            "  --title TEXT           Main text (default: the command's name)\n"
            "  --subtitle TEXT        Second line\n"
            "  --icon NAME|PATH, --image PATH, --priority P, --kind KIND (default\n"
            "  progress), --accent COLOR\n");
    }
    if (command == QLatin1String("settings")) {
        return QStringLiteral("Usage: eyotctl settings\n\nOpens the island's settings (eyot --settings).\n");
    }
    if (command == QLatin1String("version")) {
        return QStringLiteral(
            "Usage: eyotctl version\n\n"
            "Prints the version of eyotctl and the API revision of the running island.\n"
            "\"eyotctl --version\" prints only the version of eyotctl.\n");
    }
    if (command == QLatin1String("help")) {
        return QStringLiteral("Usage: eyotctl help [COMMAND]\n");
    }
    return QString();
}

// --- option sets ------------------------------------------------------------

QList<OptionSpec> displaySpecs()
{
    return {
        {QStringLiteral("title"), true, false},
        {QStringLiteral("subtitle"), true, false},
        {QStringLiteral("body"), true, false},
        {QStringLiteral("icon"), true, false},
        {QStringLiteral("image"), true, false},
        {QStringLiteral("progress"), true, false},
        {QStringLiteral("indeterminate"), false, false},
        {QStringLiteral("countdown"), true, false},
        {QStringLiteral("priority"), true, false},
        {QStringLiteral("kind"), true, false},
        {QStringLiteral("accent"), true, false},
        {QStringLiteral("timeout"), true, false},
        {QStringLiteral("action"), true, true},
        {QStringLiteral("alert"), false, false},
        {QStringLiteral("sticky"), false, false},
        {QStringLiteral("private"), false, false},
        {QStringLiteral("json"), true, false},
    };
}

QList<OptionSpec> only(const QStringList &names, const QList<OptionSpec> &extra = {})
{
    QList<OptionSpec> result;
    for (const OptionSpec &spec : displaySpecs()) {
        if (names.contains(spec.name))
            result << spec;
    }
    result << extra;
    return result;
}

const OptionSpec kIdOption{QStringLiteral("id"), true, false};
const OptionSpec kWaitOption{QStringLiteral("wait"), false, false};
const OptionSpec kJsonFlag{QStringLiteral("json"), false, false};

// --- building dictionaries ----------------------------------------------------

QString absolutePath(const QString &path)
{
    QString p = path;
    if (p == QLatin1String("~") || p.startsWith(QLatin1String("~/")))
        p = QDir::homePath() + p.mid(1);
    return QDir::cleanPath(QFileInfo(p).absoluteFilePath());
}

bool readJsonObject(const QString &source, QJsonObject *object, QString *error)
{
    QFile file;
    if (source == QLatin1String("-")) {
        if (!file.open(stdin, QIODevice::ReadOnly)) {
            *error = QStringLiteral("cannot read standard input");
            return false;
        }
    } else {
        file.setFileName(source);
        if (!file.open(QIODevice::ReadOnly)) {
            *error = QStringLiteral("cannot read %1: %2").arg(source, file.errorString());
            return false;
        }
    }
    constexpr qint64 kMaxJson = 1 << 20;
    const QByteArray data = file.read(kMaxJson + 1);
    if (data.size() > kMaxJson) {
        *error = QStringLiteral("the JSON input is larger than 1 MiB");
        return false;
    }
    QJsonParseError parseError;
    const QJsonDocument doc = QJsonDocument::fromJson(data, &parseError);
    if (parseError.error != QJsonParseError::NoError) {
        *error = QStringLiteral("invalid JSON at offset %1: %2").arg(parseError.offset).arg(parseError.errorString());
        return false;
    }
    if (!doc.isObject()) {
        *error = QStringLiteral("the JSON input must be an object ({...})");
        return false;
    }
    *object = doc.object();
    return true;
}

// Applies --json and then the explicit display options. Returns false with
// *error on a usage error.
bool buildContent(const ParsedArgs &p, QVariantMap *map, QString *error)
{
    if (p.has(QStringLiteral("json"))) {
        QJsonObject object;
        if (!readJsonObject(p.value(QStringLiteral("json")), &object, error))
            return false;
        if (!jsonToActivity(object, map, error))
            return false;
    }
    for (const char *key : {"title", "subtitle", "body", "kind", "accent"}) {
        const QString name = QString::fromLatin1(key);
        if (p.has(name))
            map->insert(name, p.value(name));
    }
    if (p.has(QStringLiteral("icon"))) {
        const QString icon = p.value(QStringLiteral("icon"));
        const bool isPath = icon.contains(QLatin1Char('/')) || icon.startsWith(QLatin1Char('~'));
        map->insert(QStringLiteral("icon"), isPath ? absolutePath(icon) : icon);
    }
    if (p.has(QStringLiteral("image"))) {
        const QString image = p.value(QStringLiteral("image"));
        map->insert(QStringLiteral("image"), image.isEmpty() ? image : absolutePath(image));
    }
    if (p.has(QStringLiteral("progress"))) {
        double progress = 0;
        if (!parseProgress(p.value(QStringLiteral("progress")), &progress)) {
            *error = QStringLiteral("--progress needs 0..1, N% or -1, got \"%1\"").arg(p.value(QStringLiteral("progress")));
            return false;
        }
        map->insert(QStringLiteral("progress"), progress);
    }
    if (p.has(QStringLiteral("priority"))) {
        const QString priority = p.value(QStringLiteral("priority"));
        static const QStringList allowed = {QStringLiteral("critical"), QStringLiteral("high"),
                                            QStringLiteral("normal"), QStringLiteral("low")};
        if (!allowed.contains(priority)) {
            *error = QStringLiteral("--priority must be critical, high, normal or low, got \"%1\"").arg(priority);
            return false;
        }
        map->insert(QStringLiteral("priority"), priority);
    }
    if (p.has(QStringLiteral("timeout"))) {
        double seconds = 0;
        if (!parseDuration(p.value(QStringLiteral("timeout")), &seconds)) {
            *error = QStringLiteral("--timeout: \"%1\" is not a duration").arg(p.value(QStringLiteral("timeout")));
            return false;
        }
        map->insert(QStringLiteral("timeout"), seconds);
    }
    if (p.has(QStringLiteral("countdown"))) {
        double seconds = 0;
        if (!parseDuration(p.value(QStringLiteral("countdown")), &seconds)) {
            *error = QStringLiteral("--countdown: \"%1\" is not a duration").arg(p.value(QStringLiteral("countdown")));
            return false;
        }
        map->insert(QStringLiteral("countdown"),
                    qlonglong(QDateTime::currentMSecsSinceEpoch() + qint64(seconds * 1000.0)));
    }
    if (p.has(QStringLiteral("action"))) {
        const QStringList specs = p.values.value(QStringLiteral("action"));
        if (specs.size() > 3) {
            *error = QStringLiteral("at most 3 --action options are allowed");
            return false;
        }
        QList<QVariantMap> actions;
        for (const QString &spec : specs) {
            QVariantMap action;
            if (!parseAction(spec, &action, error))
                return false;
            actions << action;
        }
        map->insert(QStringLiteral("actions"), actionsVariant(actions));
    }
    for (const char *key : {"indeterminate", "alert", "sticky", "private"}) {
        const QString name = QString::fromLatin1(key);
        if (p.has(name))
            map->insert(name, true);
    }
    return true;
}

bool parseCommand(const QString &command, const QStringList &args, const QList<OptionSpec> &specs,
                  bool commandMode, ParsedArgs *p, int *exitCode)
{
    QString error;
    if (!parseArgs(args, specs, commandMode, p, &error)) {
        *exitCode = usageError(command, error);
        return false;
    }
    if (p->help) {
        writeOut(helpFor(command));
        *exitCode = ExitOk;
        return false;
    }
    return true;
}

bool requireId(const QString &command, const QString &id, int *exitCode)
{
    if (!isValidId(id)) {
        *exitCode = usageError(command, QStringLiteral("\"%1\" is not a valid activity id "
                                                       "(1 to 64 characters of A-Z a-z 0-9 . _ : -)").arg(id));
        return false;
    }
    return true;
}

// --- waiting ----------------------------------------------------------------------

extern "C" void exitInterrupted(int)
{
    ::_exit(ExitInterrupted);
}

void exitOnInterrupt()
{
    struct sigaction action;
    std::memset(&action, 0, sizeof action);
    action.sa_handler = exitInterrupted;
    sigemptyset(&action.sa_mask);
    ::sigaction(SIGINT, &action, nullptr);
}

// Waits for the first ActionInvoked or ActivityClosed of `id`, prints it and
// returns the exit status.
int waitForOutcome(Client &client, const QString &id, const TokenStore &store)
{
    for (;;) {
        const QList<IslandEvent> events = client.takeEvents(true);
        for (const IslandEvent &event : events) {
            if (event.type == IslandEvent::Action && event.id == id) {
                writeOut(QStringLiteral("action %1\n").arg(event.value));
                return ExitOk;
            }
            if (event.type == IslandEvent::Closed && event.id == id) {
                store.remove(id);
                writeOut(QStringLiteral("closed %1\n").arg(event.value));
                return ExitOk;
            }
            if (event.type == IslandEvent::Vanished) {
                writeErr(QStringLiteral("eyotctl: the island quit while waiting\n"));
                return ExitUnavailable;
            }
        }
    }
}

// --- commands -------------------------------------------------------------------

int cmdShow(const QStringList &args)
{
    ParsedArgs p;
    int code = 0;
    if (!parseCommand(QStringLiteral("show"), args, QList<OptionSpec>(displaySpecs()) << kIdOption << kWaitOption,
                      false, &p, &code))
        return code;
    if (!p.positionals.isEmpty())
        return usageError(QStringLiteral("show"), QStringLiteral("unexpected argument \"%1\" (use --id ID to choose the id)")
                                                      .arg(p.positionals.first()));
    const QString id = p.value(QStringLiteral("id"));
    if (p.has(QStringLiteral("id")) && !requireId(QStringLiteral("show"), id, &code))
        return code;
    QVariantMap activity;
    QString error;
    if (!buildContent(p, &activity, &error))
        return usageError(QStringLiteral("show"), error);

    Client client;
    if (!client.connectBus())
        return ExitUnavailable;
    TokenStore store;
    store.collectGarbage();
    QString token = activity.value(QStringLiteral("token")).toString();
    if (token.isEmpty())
        token = id.isEmpty() ? QString() : store.load(id);
    if (token.isEmpty())
        token = TokenStore::generate();
    activity.insert(QStringLiteral("token"), token);

    const bool wait = p.has(QStringLiteral("wait"));
    if (wait) {
        // Before the call: Ctrl+C at any point of the wait exits with 130.
        exitOnInterrupt();
        client.subscribe();
    }
    QDBusPendingReply<QString> reply = client.api().Show(id, activity);
    reply.waitForFinished();
    if (reply.isError())
        return Client::report(reply.error(), id);
    const QString newId = reply.value();
    if (!store.save(newId, token, &error))
        writeErr(QStringLiteral("eyotctl: warning: %1; later calls cannot change \"%2\"\n").arg(error, newId));
    writeOut(newId + QLatin1Char('\n'));
    return wait ? waitForOutcome(client, newId, store) : ExitOk;
}

int cmdUpdate(const QStringList &args)
{
    ParsedArgs p;
    int code = 0;
    if (!parseCommand(QStringLiteral("update"), args, QList<OptionSpec>(displaySpecs()) << kWaitOption, false, &p, &code))
        return code;
    if (p.positionals.size() != 1)
        return usageError(QStringLiteral("update"), p.positionals.isEmpty() ? QStringLiteral("update needs the activity id")
                                                                           : QStringLiteral("update takes one activity id"));
    const QString id = p.positionals.first();
    if (!requireId(QStringLiteral("update"), id, &code))
        return code;
    QVariantMap changes;
    QString error;
    if (!buildContent(p, &changes, &error))
        return usageError(QStringLiteral("update"), error);

    Client client;
    if (!client.connectBus())
        return ExitUnavailable;
    TokenStore store;
    const QString token = store.load(id);
    if (!token.isEmpty() && !changes.contains(QStringLiteral("token")))
        changes.insert(QStringLiteral("token"), token);
    const bool wait = p.has(QStringLiteral("wait"));
    if (wait) {
        // Before the call: Ctrl+C at any point of the wait exits with 130.
        exitOnInterrupt();
        client.subscribe();
    }
    QDBusPendingReply<> reply = client.api().Update(id, changes);
    reply.waitForFinished();
    // UnknownActivity also means "ended": the token is kept, "end" still needs it.
    if (reply.isError())
        return Client::report(reply.error(), id, !token.isEmpty());
    return wait ? waitForOutcome(client, id, store) : ExitOk;
}

int cmdEnd(const QStringList &args)
{
    ParsedArgs p;
    int code = 0;
    const QList<OptionSpec> specs = only({QStringLiteral("title"), QStringLiteral("subtitle"), QStringLiteral("body"),
                                          QStringLiteral("icon"), QStringLiteral("image"), QStringLiteral("progress"),
                                          QStringLiteral("accent"), QStringLiteral("json")},
                                         {{QStringLiteral("status"), true, false},
                                          {QStringLiteral("dismiss-after"), true, false}});
    if (!parseCommand(QStringLiteral("end"), args, specs, false, &p, &code))
        return code;
    if (p.positionals.size() != 1)
        return usageError(QStringLiteral("end"), p.positionals.isEmpty() ? QStringLiteral("end needs the activity id")
                                                                        : QStringLiteral("end takes one activity id"));
    const QString id = p.positionals.first();
    if (!requireId(QStringLiteral("end"), id, &code))
        return code;
    QVariantMap finalKeys;
    QString error;
    if (!buildContent(p, &finalKeys, &error))
        return usageError(QStringLiteral("end"), error);
    QVariantMap options;
    if (!finalKeys.isEmpty())
        options.insert(QStringLiteral("final"), finalKeys);
    if (p.has(QStringLiteral("status"))) {
        const QString status = p.value(QStringLiteral("status"));
        if (status != QLatin1String("success") && status != QLatin1String("error") && status != QLatin1String("cancelled"))
            return usageError(QStringLiteral("end"),
                              QStringLiteral("--status must be success, error or cancelled, got \"%1\"").arg(status));
        options.insert(QStringLiteral("status"), status);
    }
    double dismissAfter = -1;
    if (p.has(QStringLiteral("dismiss-after"))) {
        if (!parseDuration(p.value(QStringLiteral("dismiss-after")), &dismissAfter))
            return usageError(QStringLiteral("end"), QStringLiteral("--dismiss-after: \"%1\" is not a duration")
                                                         .arg(p.value(QStringLiteral("dismiss-after"))));
        options.insert(QStringLiteral("dismissAfter"), dismissAfter);
    }

    Client client;
    if (!client.connectBus())
        return ExitUnavailable;
    TokenStore store;
    const QString token = store.load(id);
    if (!token.isEmpty())
        options.insert(QStringLiteral("token"), token);
    QDBusPendingReply<> reply = client.api().End(id, options);
    reply.waitForFinished();
    if (reply.isError()) {
        if (reply.error().name() == QLatin1String(EYOT_DBUS_INTERFACE ".Error.UnknownActivity"))
            store.remove(id);
        return Client::report(reply.error(), id, !token.isEmpty());
    }
    // Removed at once: nothing can use the token any more. Otherwise it is
    // kept until the activity is known to be gone ("list", "watch", --wait).
    if (dismissAfter == 0)
        store.remove(id);
    return ExitOk;
}

int cmdFlash(const QStringList &args)
{
    ParsedArgs p;
    int code = 0;
    const QList<OptionSpec> specs = only({QStringLiteral("title"), QStringLiteral("subtitle"), QStringLiteral("icon"),
                                          QStringLiteral("image"), QStringLiteral("progress"), QStringLiteral("priority"),
                                          QStringLiteral("kind"), QStringLiteral("accent"), QStringLiteral("json")},
                                         {{QStringLiteral("duration"), true, false}, kWaitOption});
    if (!parseCommand(QStringLiteral("flash"), args, specs, false, &p, &code))
        return code;
    if (!p.positionals.isEmpty())
        return usageError(QStringLiteral("flash"), QStringLiteral("unexpected argument \"%1\"").arg(p.positionals.first()));
    QVariantMap hud;
    QString error;
    if (!buildContent(p, &hud, &error))
        return usageError(QStringLiteral("flash"), error);
    if (p.has(QStringLiteral("duration"))) {
        double seconds = 0;
        if (!parseDuration(p.value(QStringLiteral("duration")), &seconds))
            return usageError(QStringLiteral("flash"), QStringLiteral("--duration: \"%1\" is not a duration")
                                                           .arg(p.value(QStringLiteral("duration"))));
        hud.insert(QStringLiteral("duration"), seconds);
    }

    Client client;
    if (!client.connectBus())
        return ExitUnavailable;
    const bool wait = p.has(QStringLiteral("wait"));
    if (wait) {
        // Before the call: Ctrl+C at any point of the wait exits with 130.
        exitOnInterrupt();
        client.subscribe();
    }
    QDBusPendingReply<QString> reply = client.api().Flash(hud);
    reply.waitForFinished();
    if (reply.isError())
        return Client::report(reply.error());
    const QString id = reply.value();
    writeOut(id + QLatin1Char('\n'));
    return wait ? waitForOutcome(client, id, TokenStore()) : ExitOk;
}

int cmdList(const QStringList &args)
{
    ParsedArgs p;
    int code = 0;
    if (!parseCommand(QStringLiteral("list"), args, {kJsonFlag}, false, &p, &code))
        return code;
    if (!p.positionals.isEmpty())
        return usageError(QStringLiteral("list"), QStringLiteral("unexpected argument \"%1\"").arg(p.positionals.first()));

    Client client;
    if (!client.connectBus())
        return ExitUnavailable;
    TokenStore store;
    store.collectGarbage();
    const QString rateLimited = QStringLiteral(EYOT_DBUS_INTERFACE ".Error.RateLimited");
    for (const QString &id : store.ids()) {
        const QString token = store.load(id);
        if (token.isEmpty()) {
            store.remove(id);
            continue;
        }
        // An update with only the token is the claim (api.md, "Owner, token and signal delivery"): from now on
        // this connection sees the activity in List.
        for (int attempt = 0;; ++attempt) {
            QDBusPendingReply<> reply = client.api().Update(id, {{QStringLiteral("token"), token}});
            reply.waitForFinished();
            if (!reply.isError())
                break;
            if (Client::isUnavailable(reply.error()))
                return Client::report(reply.error());
            if (reply.error().name() == rateLimited && attempt < 100) {
                QThread::msleep(60);
                continue;
            }
            // UnknownActivity: it is gone, or ended and only waiting for its
            // dismiss window to pass; NotOwner: the id now belongs to someone
            // else. Either way the token cannot change anything any more.
            store.remove(id);
            break;
        }
    }
    QDBusPendingReply<QList<QVariantMap>> reply = client.api().List();
    reply.waitForFinished();
    if (reply.isError())
        return Client::report(reply.error());
    QList<QVariantMap> activities;
    for (const QVariantMap &a : reply.value())
        activities << demarshalMap(a);
    if (p.has(QStringLiteral("json"))) {
        QJsonArray array;
        for (const QVariantMap &a : activities)
            array.append(toJson(a));
        writeOut(QString::fromUtf8(QJsonDocument(array).toJson(QJsonDocument::Indented)));
    } else {
        writeOut(activityTable(activities));
    }
    return ExitOk;
}

int cmdStateOrCaps(const QString &command, const QStringList &args)
{
    ParsedArgs p;
    int code = 0;
    if (!parseCommand(command, args, {kJsonFlag}, false, &p, &code))
        return code;
    if (!p.positionals.isEmpty())
        return usageError(command, QStringLiteral("unexpected argument \"%1\"").arg(p.positionals.first()));
    Client client;
    if (!client.connectBus())
        return ExitUnavailable;
    const bool state = command == QLatin1String("state");
    QDBusPendingReply<QVariantMap> reply = state ? client.api().GetState() : client.api().GetCapabilities();
    reply.waitForFinished();
    if (reply.isError())
        return Client::report(reply.error());
    const QVariantMap map = demarshalMap(reply.value());
    if (p.has(QStringLiteral("json")))
        writeOut(QString::fromUtf8(QJsonDocument(toJson(map).toObject()).toJson(QJsonDocument::Indented)));
    else
        writeOut(keyValueLines(map, state ? stateKeyOrder() : capsKeyOrder()));
    return ExitOk;
}

int cmdWatch(const QStringList &args)
{
    ParsedArgs p;
    int code = 0;
    if (!parseCommand(QStringLiteral("watch"), args, {}, false, &p, &code))
        return code;
    if (p.positionals.size() > 1)
        return usageError(QStringLiteral("watch"), QStringLiteral("watch takes at most one activity id"));
    const QString id = p.positionals.value(0);
    if (!id.isEmpty() && !requireId(QStringLiteral("watch"), id, &code))
        return code;

    Client client;
    if (!client.connectBus())
        return ExitUnavailable;
    exitOnInterrupt();
    client.subscribe();
    TokenStore store;
    if (!id.isEmpty()) {
        const QString token = store.load(id);
        if (token.isEmpty()) {
            writeErr(QStringLiteral("eyotctl: there is no stored token for \"%1\"; only activities created with "
                                    "eyotctl can be watched\n").arg(id));
            return ExitApiError;
        }
        QDBusPendingReply<> reply = client.api().Update(id, {{QStringLiteral("token"), token}});
        reply.waitForFinished();
        if (reply.isError())
            return Client::report(reply.error(), id);
    }
    QDBusPendingReply<QVariantMap> initial = client.api().GetState();
    initial.waitForFinished();
    if (initial.isError())
        return Client::report(initial.error());
    writeOut(stateLine(demarshalMap(initial.value())) + QLatin1Char('\n'));

    for (;;) {
        const QList<IslandEvent> events = client.takeEvents(true);
        for (const IslandEvent &event : events) {
            switch (event.type) {
            case IslandEvent::State:
                writeOut(stateLine(event.state) + QLatin1Char('\n'));
                break;
            case IslandEvent::Action:
                if (event.id == id)
                    writeOut(QStringLiteral("action %1 %2\n").arg(event.id, event.value));
                break;
            case IslandEvent::Closed:
                if (event.id == id) {
                    store.remove(id);
                    writeOut(QStringLiteral("closed %1 %2\n").arg(event.id, event.value));
                }
                break;
            case IslandEvent::Vanished:
                writeErr(QStringLiteral("eyotctl: the island quit\n"));
                if (!id.isEmpty())
                    return ExitUnavailable;
                break;
            }
        }
    }
}

int cmdTimer(const QStringList &args)
{
    ParsedArgs p;
    int code = 0;
    const QList<OptionSpec> specs = only({QStringLiteral("subtitle"), QStringLiteral("icon"), QStringLiteral("priority")},
                                         {kIdOption, kWaitOption});
    if (!parseCommand(QStringLiteral("timer"), args, specs, false, &p, &code))
        return code;
    if (p.positionals.isEmpty())
        return usageError(QStringLiteral("timer"), QStringLiteral("timer needs a duration, for example \"eyotctl timer 25m Tea\""));
    double seconds = 0;
    if (!parseDuration(p.positionals.first(), &seconds) || seconds <= 0)
        return usageError(QStringLiteral("timer"), QStringLiteral("\"%1\" is not a duration").arg(p.positionals.first()));
    const QString label = p.positionals.mid(1).join(QLatin1Char(' '));
    const QString id = p.value(QStringLiteral("id"));
    if (p.has(QStringLiteral("id")) && !requireId(QStringLiteral("timer"), id, &code))
        return code;
    QVariantMap activity;
    QString error;
    if (!buildContent(p, &activity, &error))
        return usageError(QStringLiteral("timer"), error);
    activity.insert(QStringLiteral("kind"), QStringLiteral("timer"));
    activity.insert(QStringLiteral("countdown"), qlonglong(QDateTime::currentMSecsSinceEpoch() + qint64(seconds * 1000.0)));
    if (!label.isEmpty())
        activity.insert(QStringLiteral("title"), label);

    Client client;
    if (!client.connectBus())
        return ExitUnavailable;
    TokenStore store;
    store.collectGarbage();
    QString token = id.isEmpty() ? QString() : store.load(id);
    if (token.isEmpty())
        token = TokenStore::generate();
    activity.insert(QStringLiteral("token"), token);
    const bool wait = p.has(QStringLiteral("wait"));
    if (wait) {
        // Before the call: Ctrl+C at any point of the wait exits with 130.
        exitOnInterrupt();
        client.subscribe();
    }
    QDBusPendingReply<QString> reply = client.api().Show(id, activity);
    reply.waitForFinished();
    if (reply.isError())
        return Client::report(reply.error(), id);
    const QString newId = reply.value();
    if (!store.save(newId, token, &error))
        writeErr(QStringLiteral("eyotctl: warning: %1; \"eyotctl end %2\" will not work\n").arg(error, newId));
    writeOut(newId + QLatin1Char('\n'));
    return wait ? waitForOutcome(client, newId, store) : ExitOk;
}

int cmdRun(const QStringList &args)
{
    ParsedArgs p;
    int code = 0;
    const QList<OptionSpec> specs = only({QStringLiteral("title"), QStringLiteral("subtitle"), QStringLiteral("icon"),
                                          QStringLiteral("image"), QStringLiteral("priority"), QStringLiteral("kind"),
                                          QStringLiteral("accent")},
                                         {kIdOption});
    if (!parseCommand(QStringLiteral("run"), args, specs, true, &p, &code))
        return code;
    if (p.command.isEmpty())
        return usageError(QStringLiteral("run"), QStringLiteral("run needs a command: eyotctl run [OPTIONS] -- CMD [ARGS...]"));
    const QString id = p.value(QStringLiteral("id"));
    if (p.has(QStringLiteral("id")) && !requireId(QStringLiteral("run"), id, &code))
        return code;
    QVariantMap activity;
    QString error;
    if (!buildContent(p, &activity, &error))
        return usageError(QStringLiteral("run"), error);
    if (!activity.contains(QStringLiteral("kind")))
        activity.insert(QStringLiteral("kind"), QStringLiteral("progress"));
    if (!activity.contains(QStringLiteral("title")))
        activity.insert(QStringLiteral("title"), QFileInfo(p.command.first()).fileName());
    activity.insert(QStringLiteral("indeterminate"), true);
    return runCommand(p.command, id, activity);
}

int cmdSettings(const QStringList &args)
{
    ParsedArgs p;
    int code = 0;
    if (!parseCommand(QStringLiteral("settings"), args, {}, false, &p, &code))
        return code;
    if (!p.positionals.isEmpty())
        return usageError(QStringLiteral("settings"), QStringLiteral("unexpected argument \"%1\"").arg(p.positionals.first()));
    const QString host = QStringLiteral(EYOT_HOST_BINARY);
    QString program = QCoreApplication::applicationDirPath() + QLatin1Char('/') + host;
    if (!QFileInfo(program).isExecutable())
        program = QStandardPaths::findExecutable(host);
    if (program.isEmpty()) {
        writeErr(QStringLiteral("eyotctl: cannot find the program \"%1\"; is Eyot installed?\n").arg(host));
        return ExitUnavailable;
    }
    if (!QProcess::startDetached(program, {QStringLiteral("--settings")})) {
        writeErr(QStringLiteral("eyotctl: cannot start %1 --settings\n").arg(program));
        return ExitUnavailable;
    }
    return ExitOk;
}

int cmdVersion(const QStringList &args)
{
    ParsedArgs p;
    int code = 0;
    if (!parseCommand(QStringLiteral("version"), args, {}, false, &p, &code))
        return code;
    if (!p.positionals.isEmpty())
        return usageError(QStringLiteral("version"), QStringLiteral("unexpected argument \"%1\"").arg(p.positionals.first()));
    writeOut(QStringLiteral("eyotctl %1\n").arg(QString::fromLatin1(kVersion)));
    Client client;
    if (!client.connectBus())
        return ExitUnavailable;
    uint version = 0;
    QDBusError error;
    if (!client.hostApiVersion(&version, &error))
        return Client::report(error);
    writeOut(QStringLiteral("island api %1\n").arg(version));
    return ExitOk;
}

} // namespace

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    QCoreApplication::setApplicationName(QStringLiteral(EYOT_CTL_BINARY));
    QCoreApplication::setApplicationVersion(QString::fromLatin1(kVersion));
    registerDBusTypes();

    QStringList args = QCoreApplication::arguments().mid(1);
    if (args.isEmpty()) {
        writeErr(QString::fromLatin1(kMainHelp));
        return ExitUsage;
    }
    const QString command = args.takeFirst();
    if (command == QLatin1String("-h") || command == QLatin1String("--help")) {
        writeOut(QString::fromLatin1(kMainHelp));
        return ExitOk;
    }
    if (command == QLatin1String("--version")) {
        writeOut(QStringLiteral("eyotctl %1\n").arg(QString::fromLatin1(kVersion)));
        return ExitOk;
    }
    if (command == QLatin1String("help")) {
        if (args.isEmpty()) {
            writeOut(QString::fromLatin1(kMainHelp));
            return ExitOk;
        }
        const QString text = helpFor(args.first());
        if (text.isEmpty())
            return usageError(QString(), QStringLiteral("unknown command \"%1\"").arg(args.first()));
        writeOut(text);
        return ExitOk;
    }
    if (command == QLatin1String("show"))
        return cmdShow(args);
    if (command == QLatin1String("update"))
        return cmdUpdate(args);
    if (command == QLatin1String("end"))
        return cmdEnd(args);
    if (command == QLatin1String("flash"))
        return cmdFlash(args);
    if (command == QLatin1String("list"))
        return cmdList(args);
    if (command == QLatin1String("state") || command == QLatin1String("caps"))
        return cmdStateOrCaps(command, args);
    if (command == QLatin1String("watch"))
        return cmdWatch(args);
    if (command == QLatin1String("timer"))
        return cmdTimer(args);
    if (command == QLatin1String("run"))
        return cmdRun(args);
    if (command == QLatin1String("settings"))
        return cmdSettings(args);
    if (command == QLatin1String("version"))
        return cmdVersion(args);
    return usageError(QString(), QStringLiteral("unknown command \"%1\"").arg(command));
}
