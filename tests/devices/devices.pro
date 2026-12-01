# SPDX-License-Identifier: GPL-3.0-or-later
#
# Unit tests of the device sources' C++ parts: the
# object-manager watch against a fake object manager on a private session bus
# (dbus-daemon with tests/dbus/session.conf: no service directories, no
# activation). `make check` runs them headless.

include(../../src/common/common.pri)
include(../../src/eyot/core.pri)

TEMPLATE = app
TARGET = tst_devices
QT += core dbus qml testlib
QMAKE_CXXFLAGS += $$eyotQtSystemIncludes()
CONFIG += testcase no_testcase_installs
DEFINES += EYOT_TEST_BUS_CONFIG=\\\"$$PWD/../dbus/session.conf\\\"
INCLUDEPATH += ../../src/eyot ../../src/eyot/sources/devices

HEADERS += ../../src/eyot/sources/devices/objectmanagerwatch.h
SOURCES += tst_devices.cpp ../../src/eyot/sources/devices/objectmanagerwatch.cpp
