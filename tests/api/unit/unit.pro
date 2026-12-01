# SPDX-License-Identifier: GPL-3.0-or-later
#
# Unit tests of eyotctl's parsing and typing (no bus needed). "make check"
# runs them.

TEMPLATE = app
TARGET = tst_eyotctl
QT = core dbus testlib
CONFIG += console c++17 warn_on no_keywords testcase no_testcase_installs
CONFIG -= app_bundle

exists($$PWD/../../../src/common/common.pri) {
    include($$PWD/../../../src/common/common.pri)
    QMAKE_CXXFLAGS += $$eyotQtSystemIncludes()
} else {
    include(../../../config.pri)
    # Qt's headers are system headers for us (see src/eyotctl/eyotctl.pro).
    for(module, $$list(. QtCore QtDBus QtTest)): QMAKE_CXXFLAGS += -isystem $$[QT_INSTALL_HEADERS]/$$module
}

CTL = $$PWD/../../../src/eyotctl
INCLUDEPATH += $$CTL

HEADERS += \
    $$CTL/cli.h \
    $$CTL/duration.h \
    $$CTL/keyschema.h \
    $$CTL/output.h \
    $$CTL/tokenstore.h

SOURCES += \
    tst_eyotctl.cpp \
    $$CTL/cli.cpp \
    $$CTL/duration.cpp \
    $$CTL/keyschema.cpp \
    $$CTL/output.cpp \
    $$CTL/tokenstore.cpp
