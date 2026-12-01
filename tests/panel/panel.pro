# SPDX-License-Identifier: GPL-3.0-or-later
#
# The panel widget's interface (PanelService) on a private session bus: dbus-daemon with
# tests/dbus/session.conf (no service directories, no activation). `make check` runs it headless.

include(../../src/common/common.pri)
include(../../src/eyot/core.pri)
include(../../src/eyot/panel.pri)

TEMPLATE = app
TARGET = tst_panel
QT += core dbus qml testlib
QMAKE_CXXFLAGS += $$eyotQtSystemIncludes()
CONFIG += testcase no_testcase_installs
DEFINES += EYOT_TEST_BUS_CONFIG=\\\"$$PWD/../dbus/session.conf\\\"
INCLUDEPATH += ../../src/eyot

SOURCES += tst_panel.cpp
