# SPDX-License-Identifier: GPL-3.0-or-later
#
# Unit tests of the host's D-Bus name watch (DBusNameWatch) on a private
# session bus: dbus-daemon with tests/dbus/session.conf (no service
# directories, no activation). `make check` runs them headless.

include(../../src/common/common.pri)
include(../../src/eyot/core.pri)

TEMPLATE = app
TARGET = tst_dbuswatch
QT += core dbus qml testlib
QMAKE_CXXFLAGS += $$eyotQtSystemIncludes()
CONFIG += testcase no_testcase_installs
DEFINES += EYOT_TEST_BUS_CONFIG=\\\"$$PWD/../dbus/session.conf\\\"
INCLUDEPATH += ../../src/eyot

HEADERS += ../../src/eyot/dbuswatch.h ../../src/eyot/jsconvert.h
SOURCES += tst_dbuswatch.cpp ../../src/eyot/dbuswatch.cpp ../../src/eyot/jsconvert.cpp
