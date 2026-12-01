# SPDX-License-Identifier: GPL-3.0-or-later
#
# eyotctl: command-line client of the Eyot D-Bus API.
# QtCore and QtDBus only; the proxy is generated from the interface XML.

TEMPLATE = app
TARGET = eyotctl
QT = core dbus
CONFIG += console c++17 warn_on no_keywords
CONFIG -= app_bundle

exists($$PWD/../common/common.pri) {
    # The build settings shared by the C++ projects of the tree.
    include($$PWD/../common/common.pri)
    QMAKE_CXXFLAGS += $$eyotQtSystemIncludes()
} else {
    include(../../config.pri)
    DEFINES += \
        EYOT_HOST_BINARY=\\\"$$EYOT_HOST_BINARY\\\" \
        EYOT_CTL_BINARY=\\\"$$EYOT_CTL_BINARY\\\" \
        QT_NO_URL_CAST_FROM_STRING
    # Qt's headers as system headers: newer GCC versions warn inside them
    # (-Wsfinae-incomplete with GCC 16 and Qt 6.11), which is not our code.
    for(module, $$list(. QtCore QtDBus)): QMAKE_CXXFLAGS += -isystem $$[QT_INSTALL_HEADERS]/$$module
}
include(../../packaging/paths.pri)

DEFINES += QT_NO_CAST_TO_ASCII

# The proxy (class IoGithubEyotislandEyot1Interface in eyot1_interface.h/.cpp)
# is generated from the contract by Qt 6's qdbusxml2cpp from
# $$[QT_HOST_BINS] (one found in PATH may be Qt 5's). One run writes both
# files; the stock DBUS_INTERFACES rules leave the header name out of the
# source run, and qdbusxml2cpp warns about it.
EYOT_PROXY_XML = $$clean_path($$PWD/../../dbus/$${EYOT_DBUS_INTERFACE}.xml)
!exists($$EYOT_PROXY_XML): error("D-Bus interface description not found: $$EYOT_PROXY_XML")
EYOT_QDBUSXML2CPP = $$[QT_HOST_BINS]/qdbusxml2cpp
EYOT_PROXY_GENERATE = $$EYOT_QDBUSXML2CPP -p eyot1_interface.h:eyot1_interface.cpp ${QMAKE_FILE_IN}

eyot_proxy_header.input = EYOT_PROXY_XML
eyot_proxy_header.output = eyot1_interface.h
eyot_proxy_header.commands = $$EYOT_PROXY_GENERATE
eyot_proxy_header.depends += $$EYOT_QDBUSXML2CPP
eyot_proxy_header.variable_out = EYOT_PROXY_HEADERS
eyot_proxy_header.CONFIG += no_link target_predeps
eyot_proxy_header.name = QDBUSXML2CPP PROXY ${QMAKE_FILE_IN}

# Written together with the header; regenerated here only if it went missing.
eyot_proxy_source.input = EYOT_PROXY_XML
eyot_proxy_source.output = eyot1_interface.cpp
eyot_proxy_source.commands = test -f ${QMAKE_FILE_OUT} || $$EYOT_PROXY_GENERATE
eyot_proxy_source.depends += eyot1_interface.h
eyot_proxy_source.variable_out = SOURCES
eyot_proxy_source.name = QDBUSXML2CPP PROXY SOURCE ${QMAKE_FILE_IN}

EYOT_MOC = $$[QT_HOST_LIBEXECS]/moc
eyot_proxy_moc.input = EYOT_PROXY_HEADERS
eyot_proxy_moc.output = moc_${QMAKE_FILE_BASE}.cpp
eyot_proxy_moc.commands = $$EYOT_MOC $(DEFINES) $(INCPATH) ${QMAKE_FILE_IN} -o ${QMAKE_FILE_OUT}
eyot_proxy_moc.depends += $$EYOT_MOC
eyot_proxy_moc.variable_out = GENERATED_SOURCES
eyot_proxy_moc.name = MOC ${QMAKE_FILE_IN}

QMAKE_EXTRA_COMPILERS += eyot_proxy_header eyot_proxy_source eyot_proxy_moc

HEADERS += \
    cli.h \
    client.h \
    duration.h \
    keyschema.h \
    output.h \
    runner.h \
    tokenstore.h

SOURCES += \
    cli.cpp \
    client.cpp \
    duration.cpp \
    keyschema.cpp \
    main.cpp \
    output.cpp \
    runner.cpp \
    tokenstore.cpp

target.path = $$BINDIR
INSTALLS += target
