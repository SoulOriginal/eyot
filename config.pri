# SPDX-License-Identifier: GPL-3.0-or-later
#
# The one place where Eyot's public names are defined.
# C++ gets them as preprocessor defines, QML through the host's context
# properties, packaging files through QMAKE_SUBSTITUTES (*.in templates).
# Change them here and nowhere else.

EYOT_VERSION        = 0.1.0
EYOT_APP_ID         = io.github.eyotisland.Eyot
EYOT_DBUS_NAME      = io.github.eyotisland.Eyot
EYOT_DBUS_INTERFACE = io.github.eyotisland.Eyot1
EYOT_DBUS_PATH      = /io/github/eyotisland/Eyot
EYOT_HOST_BINARY    = eyot
EYOT_CTL_BINARY     = eyotctl
EYOT_CONFIG_DIRNAME = eyot

DEFINES += \
    EYOT_VERSION=\\\"$$EYOT_VERSION\\\" \
    EYOT_APP_ID=\\\"$$EYOT_APP_ID\\\" \
    EYOT_DBUS_NAME=\\\"$$EYOT_DBUS_NAME\\\" \
    EYOT_DBUS_INTERFACE=\\\"$$EYOT_DBUS_INTERFACE\\\" \
    EYOT_DBUS_PATH=\\\"$$EYOT_DBUS_PATH\\\" \
    EYOT_CONFIG_DIRNAME=\\\"$$EYOT_CONFIG_DIRNAME\\\"
