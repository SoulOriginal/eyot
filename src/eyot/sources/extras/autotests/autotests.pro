# SPDX-License-Identifier: GPL-3.0-or-later
#
# Unit tests of the extras sources' C++ parts (health probe, notification
# tap filter, received files) without a bus; `make check` runs them.

include(../../../../common/common.pri)
include(../../../core.pri)

TEMPLATE = app
TARGET = tst_extras
QT += core gui dbus qml testlib
QMAKE_CXXFLAGS += $$eyotQtSystemIncludes()
CONFIG += testcase no_testcase_installs

INCLUDEPATH += $$PWD/..
HEADERS += ../healthprobe.h ../localfiles.h ../notificationtap.h
SOURCES += tst_extras.cpp ../healthprobe.cpp ../localfiles.cpp ../notificationtap.cpp
