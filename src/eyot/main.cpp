// SPDX-License-Identifier: GPL-3.0-or-later
//
// eyot: the island host.
//
//   eyot                 run the island (single instance per session)
//   eyot --settings      open the settings window (separate process)
//   eyot --restore-osd   put Plasma's OSD setting back (used by the uninstaller)

#include "apiservice.h"
#include "frameprobe.h"
#include "host.h"
#include "iconprovider.h"
#include "idlereclaim.h"
#include "osdrestore.h"
#include "panelservice.h"
#include "plasmaglobals.h"
#include "settingslaunch.h"
#include "translations.h"
#include "unixsignals.h"

#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QGuiApplication>
#include <QIcon>
#include <QQmlApplicationEngine>
#include <QQuickWindow>
#include <QUrl>

#include <cstdio>
#include <cstring>

namespace {

enum class Mode { Host, Settings, RestoreOsd, Help, Version, Usage };

Mode parseMode(int argc, char **argv, const char **bad)
{
    Mode mode = Mode::Host;
    for (int i = 1; i < argc; ++i) {
        const char *a = argv[i];
        Mode m;
        // Everything after --settings belongs to eyot-settings (for example --page <id>).
        if (!std::strcmp(a, "--settings"))
            return mode == Mode::Host ? Mode::Settings : (*bad = a, Mode::Usage);
        else if (!std::strcmp(a, "--restore-osd"))
            m = Mode::RestoreOsd;
        else if (!std::strcmp(a, "--help") || !std::strcmp(a, "-h"))
            return Mode::Help;
        else if (!std::strcmp(a, "--version") || !std::strcmp(a, "-v"))
            return Mode::Version;
        else {
            *bad = a;
            return Mode::Usage;
        }
        if (mode != Mode::Host && mode != m) {
            *bad = a;
            return Mode::Usage;
        }
        mode = m;
    }
    return mode;
}

void printHelp(FILE *out)
{
    std::fprintf(out,
                 "Usage: " EYOT_HOST_BINARY " [--settings | --restore-osd | --help | --version]\n"
                 "\n"
                 "Runs the Eyot island on the Plasma Wayland session. Only one instance runs\n"
                 "per session; starting it again does nothing. Clients talk to it over D-Bus\n"
                 "(" EYOT_DBUS_NAME ") or with " EYOT_CTL_BINARY ".\n"
                 "\n"
                 "  --settings      open the settings window (further options go to it,\n"
                 "                  for example --page about)\n"
                 "  --restore-osd   restore Plasma's on-screen display setting changed by the\n"
                 "                  \"replace\" mode, then exit\n"
                 "  --help          show this help\n"
                 "  --version       show the version\n"
                 "\n"
                 "Environment: EYOT_DEBUG=1 logs rejected calls and exports the debug interface.\n");
}

// The island is a layer-shell surface: Wayland only, and Qt must never fall
// back to another platform plugin. The offscreen platform is
// accepted for the API tests on a private bus.
bool checkPlatform()
{
    const QByteArray platform = qgetenv("QT_QPA_PLATFORM");
    if (platform.isEmpty()) {
        if (qEnvironmentVariableIsEmpty("WAYLAND_DISPLAY") && qEnvironmentVariableIsEmpty("WAYLAND_SOCKET")) {
            std::fprintf(stderr, "eyot: no Wayland session found (WAYLAND_DISPLAY is not set); "
                                 "Eyot runs only on Plasma's Wayland session\n");
            return false;
        }
        qputenv("QT_QPA_PLATFORM", "wayland");
        return true;
    }
    if (platform.startsWith("wayland") || platform == "offscreen")
        return true;
    std::fprintf(stderr, "eyot: QT_QPA_PLATFORM=%s is not supported; Eyot runs only on Plasma's Wayland session\n",
                 platform.constData());
    return false;
}

int runHost(int argc, char **argv, qint64 mainNs)
{
    if (!checkPlatform())
        return 1;

    QQuickWindow::setDefaultAlphaBuffer(true);
    QGuiApplication app(argc, argv);
    QCoreApplication::setApplicationName(QStringLiteral(EYOT_HOST_BINARY));
    QCoreApplication::setApplicationVersion(QStringLiteral(EYOT_VERSION));
    QGuiApplication::setDesktopFileName(QStringLiteral(EYOT_APP_ID));
    QGuiApplication::setQuitOnLastWindowClosed(false);
    Eyot::installTranslations();
    // Without Plasma's platform theme (QT_QPA_PLATFORMTHEME=generic saves its 27 KF6 libraries,
    // which keeps start-up light) Qt knows no icon theme: use the one of kdeglobals.
    if (const QString icons = QIcon::themeName(); icons.isEmpty() || icons == QLatin1String("hicolor")) {
        if (const QString theme = Eyot::PlasmaGlobals::iconTheme(); !theme.isEmpty())
            QIcon::setThemeName(theme);
    }
    // EYOT_PERF_FRAMES=<file>: frame and start-up record for tests/perf.
    Eyot::FrameProbe::install(mainNs);

    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.isConnected()) {
        std::fprintf(stderr, "eyot: cannot connect to the session bus: %s\n", qPrintable(bus.lastError().message()));
        return 1;
    }
    const QString busName = QStringLiteral(EYOT_DBUS_NAME);
    // Fast path for a second start; the authoritative check is the name
    // request below.
    if (bus.interface()->isServiceRegistered(busName)) {
        std::fprintf(stdout, "eyot: already running\n");
        return 0;
    }

    // Host before the engine: QML refers to it until the engine is gone.
    Eyot::Host host(nullptr);
    QQmlApplicationEngine engine;
    Eyot::FrameProbe::mark("engine");
    host.initialise(&engine);
    // image://icon/<name> for theme icons in activities (the engine owns it).
    engine.addImageProvider(QStringLiteral("icon"), new Eyot::IconProvider);

    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app,
                     [] { QCoreApplication::exit(1); }, Qt::QueuedConnection);
    engine.load(QUrl(QStringLiteral("qrc:/qml/Main.qml")));
    if (engine.rootObjects().isEmpty()) {
        std::fprintf(stderr, "eyot: the user interface could not be loaded\n");
        return 1;
    }
    if (!host.modelAttached()) {
        std::fprintf(stderr, "eyot: the user interface did not provide the activity model\n");
        return 1;
    }
    Eyot::FrameProbe::mark("qml");
    Eyot::FrameProbe::attachWindows();
    // Memory back to the system once the island rests.
    Eyot::IdleReclaim reclaim(3000);
    if (Eyot::IdleReclaim::enabledByEnvironment()) {
        reclaim.setEngine(&engine);
        reclaim.watchWindows();
    }

    // The name is requested only now, when calls can be served: D-Bus
    // activation never delivers a call to a host that is not ready.
    QString error;
    if (!host.api()->exportOn(bus, host.debug(), &error) || !host.panel()->exportOn(bus, &error)) {
        std::fprintf(stderr, "eyot: %s\n", qPrintable(error));
        return 1;
    }
    // Restart from the panel widget: the reply goes out first, then the host quits
    // with EX_TEMPFAIL; the systemd unit or the widget starts it again.
    QObject::connect(host.panel(), &Eyot::PanelService::restartRequested, &app,
                     [] { QCoreApplication::exit(75); }, Qt::QueuedConnection);
    const QDBusReply<QDBusConnectionInterface::RegisterServiceReply> reply = bus.interface()->registerService(
        busName, QDBusConnectionInterface::DontQueueService, QDBusConnectionInterface::DontAllowReplacement);
    if (!reply.isValid()) {
        std::fprintf(stderr, "eyot: cannot request %s: %s\n", qPrintable(busName), qPrintable(reply.error().message()));
        return 1;
    }
    if (reply.value() != QDBusConnectionInterface::ServiceRegistered) {
        std::fprintf(stdout, "eyot: already running\n");
        return 0;
    }
    Eyot::FrameProbe::mark("bus");

    host.publishDiagnostics();

    // Recovery after a crash in replace mode: with the OSD
    // source on in replace mode its switch restores Plasma's setting itself;
    // otherwise a setting left by an earlier run is put back here. Only now,
    // as the one running host, so a second start never touches it.
    {
        const QVariantMap sources = host.settings().value(QStringLiteral("sources")).toMap();
        const QVariantMap osd = sources.value(QStringLiteral("osd")).toMap();
        const QVariant enabled = osd.value(QStringLiteral("enabled"));
        const bool osdOn = enabled.typeId() == QMetaType::Bool ? enabled.toBool() : true;
        const bool replace = osd.value(QStringLiteral("mode")).toString() == QLatin1String("replace");
        if (!(osdOn && replace))
            Eyot::OsdRestore::restore(false);
    }

    Eyot::UnixSignals unixSignals;
    QObject::connect(&unixSignals, &Eyot::UnixSignals::terminationRequested, &app, [](int) {
        QCoreApplication::quit();
    });
    QObject::connect(&app, &QCoreApplication::aboutToQuit, &app, [&] {
        // The OSD switch and the notification watcher clean up when the
        // engine's objects go away.
        host.shutdown();
        bus.unregisterService(busName);
    });

    return app.exec();
}

} // namespace

int main(int argc, char **argv)
{
    const qint64 mainNs = Eyot::FrameProbe::now();
    const char *bad = nullptr;
    switch (parseMode(argc, argv, &bad)) {
    case Mode::Help:
        printHelp(stdout);
        return 0;
    case Mode::Version:
        std::fprintf(stdout, EYOT_HOST_BINARY " " EYOT_VERSION "\n");
        return 0;
    case Mode::Usage:
        std::fprintf(stderr, "eyot: unknown or conflicting option: %s\n\n", bad ? bad : "");
        printHelp(stderr);
        return 2;
    case Mode::RestoreOsd: {
        QCoreApplication app(argc, argv);
        QCoreApplication::setApplicationName(QStringLiteral(EYOT_HOST_BINARY));
        return Eyot::OsdRestore::restore(true);
    }
    case Mode::Settings:
        return Eyot::execSettings(argc, argv);
    case Mode::Host:
        break;
    }
    return runHost(argc, argv, mainNs);
}
