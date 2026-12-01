# SPDX-License-Identifier: GPL-3.0-or-later
#
# Unit tests of Plasma's OSD switch (replace mode) against a
# temporary configuration and state directory; `make check` runs them.

include(../../../../common/common.pri)
include(../../../../common/deps.pri)
include(../../../core.pri)

TEMPLATE = app
TARGET = tst_osdswitch
QT += core dbus qml testlib
QMAKE_CXXFLAGS += $$eyotQtSystemIncludes()
CONFIG += testcase no_testcase_installs

INCLUDEPATH += $$PWD/.. $$PWD/../../..
HEADERS += ../plasmaosdswitch.h ../../../osdrestore.h
SOURCES += tst_osdswitch.cpp ../plasmaosdswitch.cpp ../../../osdrestore.cpp
