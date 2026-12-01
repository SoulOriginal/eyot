# SPDX-License-Identifier: GPL-3.0-or-later
#
# The island host `eyot`. QML, the logic modules, the
# built-in presets and the compiled shaders are embedded as resources; the
# D-Bus adaptor is generated from the interface XML at build time.
#
#   make qmllint   lint qml/ against the generated Eyot.Host type information
#   make check     the same (the C++ unit tests live in autotests/)

include(../common/common.pri)
include(../common/deps.pri)
include(../common/translations.pri)
include(core.pri)
# The panel widget's interface: PanelService and its generated adaptor.
include(panel.pri)
# Built-in sources: shared helpers and each group's C++ parts (docs/sources.md).
include(sources/sources.pri)
# Placement inside a top panel.
include(placement.pri)

TEMPLATE = app
TARGET = $$EYOT_HOST_BINARY
QT += core gui qml quick dbus concurrent
QMAKE_CXXFLAGS += $$eyotQtSystemIncludes()

# C++ types for QML: `import Eyot.Host` (Host, IslandSurface, DBusWatch,
# DBusNameWatch). The type information also lets qmllint check qml/.
CONFIG += qmltypes
QML_IMPORT_NAME = Eyot.Host
QML_IMPORT_MAJOR_VERSION = 1
EYOT_QML_IMPORTS = $$OUT_PWD/qmlimports
EYOT_QML_MODULE_DIR = $$EYOT_QML_IMPORTS/Eyot/Host
QMLTYPES_FILENAME = $$EYOT_QML_MODULE_DIR/eyot-host.qmltypes
!exists($$EYOT_QML_MODULE_DIR): mkpath($$EYOT_QML_MODULE_DIR)
# qmltypes.prf looks for Qt's metatypes only under build-type names
# (qt6quick_release_metatypes.json); some distributions ship them without the
# build type. Without them base types such as QQuickWindow stay unresolved.
for(module, $$list(core gui qml qmlmeta qmlmodels qmlworkerscript quick dbus concurrent network opengl)) {
    file = $$[QT_INSTALL_ARCHDATA]/metatypes/qt6$${module}_metatypes.json
    exists($$file): QML_FOREIGN_METATYPES += $$file
}
# The type registrar reads <target>_metatypes.json, which moc's collector
# writes during the build; an empty placeholder spares qmake's "Failure to
# find" warning on the first run (the build rewrites it).
EYOT_METATYPES_JSON = $$OUT_PWD/$${TARGET}_metatypes.json
!exists($$EYOT_METATYPES_JSON) {
    EYOT_EMPTY_JSON = "[]"
    write_file($$EYOT_METATYPES_JSON, EYOT_EMPTY_JSON)
}
eyot_qmldir.input = $$PWD/qmldir.in
eyot_qmldir.output = $$EYOT_QML_MODULE_DIR/qmldir
QMAKE_SUBSTITUTES += eyot_qmldir

HEADERS += \
    apiservice.h \
    configstore.h \
    dbuswatch.h \
    debugservice.h \
    frameprobe.h \
    host.h \
    iconprovider.h \
    idlereclaim.h \
    islandsurface.h \
    jsconvert.h \
    osdrestore.h \
    plasmaglobals.h \
    settingslaunch.h \
    unixsignals.h

SOURCES += \
    apiservice.cpp \
    configstore.cpp \
    dbuswatch.cpp \
    debugservice.cpp \
    frameprobe.cpp \
    host.cpp \
    iconprovider.cpp \
    idlereclaim.cpp \
    islandsurface.cpp \
    jsconvert.cpp \
    main.cpp \
    osdrestore.cpp \
    plasmaglobals.cpp \
    settingslaunch.cpp \
    unixsignals.cpp

# The adaptor (class Eyot1Adaptor in eyot1_adaptor.h/.cpp) is generated from
# the contract, never from C++ declarations, with Qt 6's
# qdbusxml2cpp from $$[QT_HOST_BINS] (one found in PATH may be Qt 5's). Own
# rules instead of DBUS_ADAPTORS: one run writes both files with both names
# given; the stock rules leave the header name out and qdbusxml2cpp warns.
EYOT_DBUS_XML = $$clean_path($$PWD/../../dbus/$${EYOT_DBUS_INTERFACE}.xml)
!exists($$EYOT_DBUS_XML): error("D-Bus interface description not found: $$EYOT_DBUS_XML")
EYOT_QDBUSXML2CPP = $$[QT_HOST_BINS]/qdbusxml2cpp
EYOT_ADAPTOR_XML = $$EYOT_DBUS_XML
EYOT_ADAPTOR_GENERATE = $$EYOT_QDBUSXML2CPP -c Eyot1Adaptor -a eyot1_adaptor.h:eyot1_adaptor.cpp ${QMAKE_FILE_IN}

eyot_adaptor_header.input = EYOT_ADAPTOR_XML
eyot_adaptor_header.output = eyot1_adaptor.h
eyot_adaptor_header.commands = $$EYOT_ADAPTOR_GENERATE
eyot_adaptor_header.depends += $$EYOT_QDBUSXML2CPP
eyot_adaptor_header.variable_out = EYOT_ADAPTOR_HEADERS
eyot_adaptor_header.CONFIG += no_link target_predeps
eyot_adaptor_header.name = QDBUSXML2CPP ADAPTOR ${QMAKE_FILE_IN}

# Written together with the header; regenerated here only if it went missing.
eyot_adaptor_source.input = EYOT_ADAPTOR_XML
eyot_adaptor_source.output = eyot1_adaptor.cpp
eyot_adaptor_source.commands = test -f ${QMAKE_FILE_OUT} || $$EYOT_ADAPTOR_GENERATE
eyot_adaptor_source.depends += eyot1_adaptor.h
eyot_adaptor_source.variable_out = SOURCES
eyot_adaptor_source.name = QDBUSXML2CPP ADAPTOR SOURCE ${QMAKE_FILE_IN}

eyot_adaptor_moc.input = EYOT_ADAPTOR_HEADERS
EYOT_MOC = $$[QT_HOST_LIBEXECS]/moc
eyot_adaptor_moc.output = moc_${QMAKE_FILE_BASE}.cpp
eyot_adaptor_moc.commands = $$EYOT_MOC $(DEFINES) $(INCPATH) ${QMAKE_FILE_IN} -o ${QMAKE_FILE_OUT}
eyot_adaptor_moc.depends += $$EYOT_MOC
eyot_adaptor_moc.variable_out = GENERATED_SOURCES
eyot_adaptor_moc.name = MOC ${QMAKE_FILE_IN}

QMAKE_EXTRA_COMPILERS += eyot_adaptor_header eyot_adaptor_source eyot_adaptor_moc

# Resources: everything under qml/ that QML loads, the built-in presets and
# the precompiled shaders. Re-run qmake after adding files.
EYOT_ROOT = $$clean_path($$PWD/../..)
EYOT_QML_FILES = \
    $$files($$EYOT_ROOT/qml/*.qml, true) \
    $$files($$EYOT_ROOT/qml/*.mjs, true) \
    $$files($$EYOT_ROOT/qml/*.js, true) \
    $$files($$EYOT_ROOT/qml/*.json, true) \
    $$files($$EYOT_ROOT/qml/qmldir, true)
eyot_resources.files = \
    $$EYOT_QML_FILES \
    $$files($$EYOT_ROOT/presets/*.json) \
    $$files($$EYOT_ROOT/shaders/*.qsb)
eyot_resources.base = $$EYOT_ROOT
eyot_resources.prefix = /
RESOURCES += eyot_resources

# Ahead-of-time compilation of the QML and JavaScript above (qmlcachegen):
# the compiled byte code is part of the binary, so
# nothing is parsed, compiled or cached on disk at run time. The sources stay
# in the resources: a Qt whose byte code format differs compiles them at run
# time instead. Only byte code by default: qmlcachegen's C++ generation
# (CONFIG+=eyot_qml_aot) crashes on some of these files with Qt 6.12 and, with
# its lookup check turned off, produces code that crashes the host.
# CONFIG+=eyot_no_qmlcompiler builds without any of it.
!eyot_no_qmlcompiler {
    CONFIG += qtquickcompiler
    QMLCACHE_FLAGS += -I $$EYOT_QML_IMPORTS
    !eyot_qml_aot: QMLCACHE_FLAGS += --only-bytecode
    qmlcache.depends += $$QMLTYPES_FILENAME
}

# Lint qml/ against the type information generated above.
EYOT_QMLLINT = $$[QT_HOST_BINS]/qmllint
qmllint.commands = $$EYOT_QMLLINT -I $$EYOT_QML_IMPORTS \
    $$files($$EYOT_ROOT/qml/*.qml, true) $$files($$EYOT_ROOT/qml/*.mjs, true)
qmllint.depends = $(TARGET)
check.depends = qmllint
QMAKE_EXTRA_TARGETS += qmllint check

target.path = $$PREFIX/bin
INSTALLS += target

OTHER_FILES += qmldir.in $$EYOT_QML_FILES
