# SPDX-License-Identifier: GPL-3.0-or-later
#
# Start-up files of Eyot, generated from the *.in templates with
# the public names of config.pri and the paths of paths.pri:
#
#   $DBUS_SERVICES_DIR/io.github.eyotisland.Eyot.service   D-Bus activation
#   $APPLICATIONS_DIR/io.github.eyotisland.Eyot.desktop    launcher, "Settings" action
#   $AUTOSTART_DIR/io.github.eyotisland.Eyot.desktop       start at login
#   $ICONS_DIR/scalable/apps/io.github.eyotisland.Eyot.svg icon
#
# CONFIG flags:
#   eyot_no_autostart  do not install the autostart entry
#   eyot_systemd       install the optional systemd user unit
#                      ($SYSTEMD_USER_DIR/eyot.service), let D-Bus activation
#                      go through it, and leave out the autostart entry

TEMPLATE = aux

include(../config.pri)
include(paths.pri)

# The absolute path of the host, quoted so that a prefix with spaces works in
# the Exec lines of D-Bus service files, desktop entries and systemd units.
EYOT_HOST_EXEC = \"$$BINDIR/$$EYOT_HOST_BINARY\"

eyot_systemd {
    EYOT_DBUS_SYSTEMD_LINE = SystemdService=eyot.service
} else {
    EYOT_DBUS_SYSTEMD_LINE =
}

dbus_service.input = $$PWD/dbus/$${EYOT_APP_ID}.service.in
dbus_service.output = $$OUT_PWD/dbus/$${EYOT_APP_ID}.service
launcher.input = $$PWD/desktop/$${EYOT_APP_ID}.desktop.in
launcher.output = $$OUT_PWD/applications/$${EYOT_APP_ID}.desktop
autostart.input = $$PWD/desktop/$${EYOT_APP_ID}.autostart.desktop.in
autostart.output = $$OUT_PWD/autostart/$${EYOT_APP_ID}.desktop
QMAKE_SUBSTITUTES += dbus_service launcher autostart

dbus_service_file.files = $$dbus_service.output
dbus_service_file.path = $$DBUS_SERVICES_DIR
launcher_file.files = $$launcher.output
launcher_file.path = $$APPLICATIONS_DIR
icon_file.files = $$PWD/icons/$${EYOT_APP_ID}.svg
icon_file.path = $$ICONS_DIR/scalable/apps
INSTALLS += dbus_service_file launcher_file icon_file

eyot_systemd {
    systemd_unit.input = $$PWD/systemd/eyot.service.in
    systemd_unit.output = $$OUT_PWD/systemd/eyot.service
    QMAKE_SUBSTITUTES += systemd_unit
    systemd_unit_file.files = $$systemd_unit.output
    systemd_unit_file.path = $$SYSTEMD_USER_DIR
    INSTALLS += systemd_unit_file
} else: !eyot_no_autostart {
    autostart_file.files = $$autostart.output
    autostart_file.path = $$AUTOSTART_DIR
    INSTALLS += autostart_file
}

# The settings window launcher (category Settings).
include(settings.pri)
