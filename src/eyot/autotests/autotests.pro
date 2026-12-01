# SPDX-License-Identifier: GPL-3.0-or-later
#
# Unit tests of the host's C++ rules (no bus, no window); `make check` runs
# them headless.

include(../../common/common.pri)
include(../core.pri)

TEMPLATE = app
TARGET = tst_hostcore
QT += core gui dbus qml testlib
QMAKE_CXXFLAGS += $$eyotQtSystemIncludes()
CONFIG += testcase no_testcase_installs

SOURCES += tst_hostcore.cpp
