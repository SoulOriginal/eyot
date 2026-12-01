# SPDX-License-Identifier: GPL-3.0-or-later
#
# Host sources without windows or QML engine dependencies beyond QJSValue;
# shared by the host and its unit tests (autotests/).

INCLUDEPATH += $$PWD

HEADERS += \
    $$PWD/dbustyping.h \
    $$PWD/filewatch.h \
    $$PWD/jsonfile.h \
    $$PWD/pathcheck.h \
    $$PWD/payload.h \
    $$PWD/ratelimit.h \
    $$PWD/shaperegion.h

SOURCES += \
    $$PWD/dbustyping.cpp \
    $$PWD/filewatch.cpp \
    $$PWD/jsonfile.cpp \
    $$PWD/pathcheck.cpp \
    $$PWD/payload.cpp \
    $$PWD/ratelimit.cpp \
    $$PWD/shaperegion.cpp
