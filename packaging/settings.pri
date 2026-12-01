# SPDX-License-Identifier: GPL-3.0-or-later
#
# Launcher of the settings window: $APPLICATIONS_DIR/<app id>.Settings.desktop,
# category Settings. Included by packaging.pro after paths.pri (needs EYOT_HOST_EXEC).

settings_launcher.input = $$PWD/desktop/$${EYOT_APP_ID}.Settings.desktop.in
settings_launcher.output = $$OUT_PWD/applications/$${EYOT_APP_ID}.Settings.desktop
QMAKE_SUBSTITUTES += settings_launcher

settings_launcher_file.files = $$settings_launcher.output
settings_launcher_file.path = $$APPLICATIONS_DIR
INSTALLS += settings_launcher_file
