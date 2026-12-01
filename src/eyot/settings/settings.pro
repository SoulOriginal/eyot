# SPDX-License-Identifier: GPL-3.0-or-later
#
# eyot-settings, the settings window: QApplication + Kirigami with the
# org.kde.desktop style (Fusion when missing). Built next to the host and started by
# `eyot --settings`; the host itself never links QtWidgets. QML (the window, the island view
# used by the preview, the logic modules), the built-in presets and the shaders are resources.

include(../../common/common.pri)
# Only KConfig (Plasma's colours for "auto" tokens) of the host's dependencies.
CONFIG += eyot_no_layershell eyot_no_kwindowsystem eyot_no_pipewire eyot_no_pulseaudioqt
include(../../common/deps.pri)
include(../../common/translations.pri)

TEMPLATE = app
TARGET = $${EYOT_HOST_BINARY}-settings
QT += core gui widgets qml quick quickcontrols2 dbus concurrent
QMAKE_CXXFLAGS += $$eyotQtSystemIncludes()

HEADERS += \
    settingsbackend.h \
    ../filewatch.h \
    ../iconprovider.h \
    ../jsonfile.h \
    ../plasmaglobals.h

SOURCES += \
    main.cpp \
    settingsbackend.cpp \
    ../filewatch.cpp \
    ../iconprovider.cpp \
    ../jsonfile.cpp \
    ../plasmaglobals.cpp

EYOT_ROOT = $$clean_path($$PWD/../../..)
EYOT_SETTINGS_QML = \
    $$files($$EYOT_ROOT/qml/settings/*.qml, true) \
    $$files($$EYOT_ROOT/qml/settings/*.mjs, true) \
    $$files($$EYOT_ROOT/qml/settings/*.png, true) \
    $$files($$EYOT_ROOT/qml/views/*.qml, true) \
    $$files($$EYOT_ROOT/qml/views/*.mjs, true) \
    $$files($$EYOT_ROOT/qml/components/*.qml, true) \
    $$files($$EYOT_ROOT/qml/logic/*.mjs, true) \
    $$EYOT_ROOT/qml/host/config.mjs
settings_resources.files = \
    $$EYOT_SETTINGS_QML \
    $$files($$EYOT_ROOT/presets/*.json) \
    $$files($$EYOT_ROOT/shaders/*.qsb)
settings_resources.base = $$EYOT_ROOT
settings_resources.prefix = /
RESOURCES += settings_resources

target.path = $$PREFIX/bin
INSTALLS += target

OTHER_FILES += $$EYOT_SETTINGS_QML
