# SPDX-License-Identifier: GPL-3.0-or-later
#
# The panel widget's interface: PanelService and its adaptor (class PanelAdaptor in
# panel_adaptor.h/.cpp), generated from dbus/<interface>.Panel.xml the way eyot.pro generates the
# main adaptor. Shared by the host and tests/panel.

INCLUDEPATH += $$PWD
HEADERS += $$PWD/panelservice.h
SOURCES += $$PWD/panelservice.cpp

EYOT_PANEL_XML = $$clean_path($$PWD/../../dbus/$${EYOT_DBUS_INTERFACE}.Panel.xml)
!exists($$EYOT_PANEL_XML): error("D-Bus interface description not found: $$EYOT_PANEL_XML")
EYOT_PANEL_QDBUSXML2CPP = $$[QT_HOST_BINS]/qdbusxml2cpp
EYOT_PANEL_ADAPTOR_XML = $$EYOT_PANEL_XML
EYOT_PANEL_GENERATE = $$EYOT_PANEL_QDBUSXML2CPP -c PanelAdaptor -a panel_adaptor.h:panel_adaptor.cpp ${QMAKE_FILE_IN}

eyot_panel_header.input = EYOT_PANEL_ADAPTOR_XML
eyot_panel_header.output = panel_adaptor.h
eyot_panel_header.commands = $$EYOT_PANEL_GENERATE
eyot_panel_header.depends += $$EYOT_PANEL_QDBUSXML2CPP
eyot_panel_header.variable_out = EYOT_PANEL_ADAPTOR_HEADERS
eyot_panel_header.CONFIG += no_link target_predeps
eyot_panel_header.name = QDBUSXML2CPP PANEL ADAPTOR ${QMAKE_FILE_IN}

# Written together with the header; regenerated here only if it went missing.
eyot_panel_source.input = EYOT_PANEL_ADAPTOR_XML
eyot_panel_source.output = panel_adaptor.cpp
eyot_panel_source.commands = test -f ${QMAKE_FILE_OUT} || $$EYOT_PANEL_GENERATE
eyot_panel_source.depends += panel_adaptor.h
eyot_panel_source.variable_out = SOURCES
eyot_panel_source.name = QDBUSXML2CPP PANEL ADAPTOR SOURCE ${QMAKE_FILE_IN}

eyot_panel_moc.input = EYOT_PANEL_ADAPTOR_HEADERS
EYOT_PANEL_MOC = $$[QT_HOST_LIBEXECS]/moc
eyot_panel_moc.output = moc_${QMAKE_FILE_BASE}.cpp
eyot_panel_moc.commands = $$EYOT_PANEL_MOC $(DEFINES) $(INCPATH) ${QMAKE_FILE_IN} -o ${QMAKE_FILE_OUT}
eyot_panel_moc.depends += $$EYOT_PANEL_MOC
eyot_panel_moc.variable_out = GENERATED_SOURCES
eyot_panel_moc.name = MOC ${QMAKE_FILE_IN}

QMAKE_EXTRA_COMPILERS += eyot_panel_header eyot_panel_source eyot_panel_moc
