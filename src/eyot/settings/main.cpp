// SPDX-License-Identifier: GPL-3.0-or-later
//
// eyot-settings: the settings window. Started by `eyot --settings`, the
// "Settings" action of the launcher, the island's context menu and `eyotctl settings`. A separate
// program so that the always-running host never loads QtWidgets or Kirigami; it is the only
// writer of settings.json and the user's presets, and the host applies them live.
//
//   eyot-settings [--page appearance|content|sources|animation|behaviour|presets|about]

#include "settingsbackend.h"
#include "../iconprovider.h"

#include <QApplication>
#include <QCommandLineParser>
#include <QDir>
#include <QFileInfo>
#include <QIcon>
#include <QQmlApplicationEngine>
#include <QQuickStyle>
#include <QUrl>

#include "translations.h"

#include <cstdio>

namespace {

// org.kde.desktop draws with QStyle and needs QApplication; Fusion when it is not installed.
void chooseStyle(const QStringList &importPaths)
{
    if (!qEnvironmentVariableIsEmpty("QT_QUICK_CONTROLS_STYLE"))
        return;
    for (const QString &p : importPaths) {
        if (QFileInfo::exists(p + QStringLiteral("/org/kde/desktop/qmldir"))) {
            QQuickStyle::setStyle(QStringLiteral("org.kde.desktop"));
            return;
        }
    }
    QQuickStyle::setStyle(QStringLiteral("Fusion"));
}

} // namespace

int main(int argc, char **argv)
{
    if (qEnvironmentVariableIsEmpty("QT_QPA_PLATFORM") && qEnvironmentVariableIsEmpty("WAYLAND_DISPLAY")
        && qEnvironmentVariableIsEmpty("DISPLAY")) {
        std::fprintf(stderr, EYOT_HOST_BINARY "-settings: no graphical session found\n");
        return 1;
    }
    QApplication app(argc, argv);
    Eyot::installTranslations();
    QCoreApplication::setApplicationName(QStringLiteral(EYOT_HOST_BINARY "-settings"));
    QCoreApplication::setApplicationVersion(QStringLiteral(EYOT_VERSION));
    QGuiApplication::setApplicationDisplayName(QStringLiteral("Eyot Settings"));
    QGuiApplication::setDesktopFileName(QStringLiteral(EYOT_APP_ID ".Settings"));
    QApplication::setWindowIcon(QIcon::fromTheme(QStringLiteral(EYOT_APP_ID), QIcon::fromTheme(QStringLiteral("preferences-desktop"))));

    QCommandLineParser parser;
    parser.setApplicationDescription(QStringLiteral("Settings of the Eyot island"));
    parser.addHelpOption();
    parser.addVersionOption();
    const QCommandLineOption pageOption(QStringLiteral("page"), QStringLiteral("Page to open first."),
                                        QStringLiteral("page"), QStringLiteral("appearance"));
    parser.addOption(pageOption);
    parser.process(app);

    QQmlApplicationEngine engine;
    chooseStyle(engine.importPathList());
    engine.addImageProvider(QStringLiteral("icon"), new Eyot::IconProvider);

    Eyot::SettingsBackend backend(qEnvironmentVariable("EYOT_SETTINGS_CONFIG_DIR"));
    engine.setInitialProperties({{QStringLiteral("backend"), QVariant::fromValue<QObject *>(&backend)},
                                 {QStringLiteral("startPage"), parser.value(pageOption)}});
    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app,
                     [] { QCoreApplication::exit(1); }, Qt::QueuedConnection);
    engine.load(QUrl(QStringLiteral("qrc:/qml/settings/SettingsWindow.qml")));
    if (engine.rootObjects().isEmpty()) {
        std::fprintf(stderr, EYOT_HOST_BINARY "-settings: the window could not be loaded\n");
        return 1;
    }
    backend.refreshHost();
    return app.exec();
}
