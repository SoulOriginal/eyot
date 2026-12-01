# SPDX-License-Identifier: GPL-3.0-or-later
#
# The network source (qml/sources/network) on a private bus that stands in for
# the system bus: dbus-daemon with tests/dbus/session.conf (no service
# directories, no activation) and a fake NetworkManager inside the test. The
# QML is loaded from the source tree; `make check` runs it headless.

include(../../src/common/common.pri)
include(../../src/eyot/core.pri)

TEMPLATE = app
TARGET = tst_network
QT += core dbus qml testlib
QMAKE_CXXFLAGS += $$eyotQtSystemIncludes()
CONFIG += testcase no_testcase_installs
DEFINES += EYOT_TEST_BUS_CONFIG=\\\"$$PWD/../dbus/session.conf\\\"
DEFINES += EYOT_NETWORK_TEST_DIR=\\\"$$PWD\\\"
INCLUDEPATH += ../../src/eyot

HEADERS += ../../src/eyot/dbuswatch.h ../../src/eyot/jsconvert.h
SOURCES += tst_network.cpp ../../src/eyot/dbuswatch.cpp ../../src/eyot/jsconvert.cpp
OTHER_FILES += harness.qml
