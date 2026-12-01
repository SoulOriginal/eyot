# SPDX-License-Identifier: GPL-3.0-or-later
#
# External dependencies of the host: explicit include and library
# paths, no pkg-config. Every path is a variable that can be overridden on the
# qmake command line, for example:
#
#   qmake6 DEP_INCDIR=/opt/kde/include DEP_LIBDIR=/opt/kde/lib64
#   qmake6 KF6_INCDIR=/usr/include/KF6
#
# Required: LayerShellQt, KF6 WindowSystem, KF6 Config (Core). They can be left
# out only for headless test builds, which then cannot show the island:
#
#   CONFIG+=eyot_no_layershell CONFIG+=eyot_no_kwindowsystem CONFIG+=eyot_no_kconfig
#
# Optional, detected by their headers, compiled in behind EYOT_HAVE_* defines
# and reported through GetCapabilities and Diagnostics; force them off with:
#
#   CONFIG+=eyot_no_pipewire CONFIG+=eyot_no_pulseaudioqt

isEmpty(DEP_INCDIR):          DEP_INCDIR = /usr/include
isEmpty(DEP_LIBDIR):          DEP_LIBDIR = $$[QT_INSTALL_LIBS]
isEmpty(KF6_INCDIR):          KF6_INCDIR = $$DEP_INCDIR/KF6
isEmpty(LAYERSHELLQT_INCDIR): LAYERSHELLQT_INCDIR = $$DEP_INCDIR
isEmpty(PIPEWIRE_INCDIR):     PIPEWIRE_INCDIR = $$DEP_INCDIR/pipewire-0.3
isEmpty(SPA_INCDIR):          SPA_INCDIR = $$DEP_INCDIR/spa-0.2
isEmpty(PULSEAUDIOQT_INCDIR): PULSEAUDIOQT_INCDIR = $$KF6_INCDIR/KF6PulseAudioQt

# Needs eyotSystemInclude() from common.pri.
EYOT_FEATURES =

!eyot_no_layershell {
    !exists($$LAYERSHELLQT_INCDIR/LayerShellQt/window.h): \
        error("LayerShellQt headers not found under $$LAYERSHELLQT_INCDIR (set LAYERSHELLQT_INCDIR, or CONFIG+=eyot_no_layershell for a headless build)")
    QMAKE_CXXFLAGS += $$eyotSystemInclude($$LAYERSHELLQT_INCDIR)
    LIBS += -L$$DEP_LIBDIR -lLayerShellQtInterface
    DEFINES += EYOT_HAVE_LAYERSHELLQT
    EYOT_FEATURES += layershellqt
}

!eyot_no_kwindowsystem {
    !exists($$KF6_INCDIR/KWindowSystem/kwindoweffects.h): \
        error("KF6 WindowSystem headers not found under $$KF6_INCDIR/KWindowSystem (set KF6_INCDIR, or CONFIG+=eyot_no_kwindowsystem)")
    QMAKE_CXXFLAGS += $$eyotSystemInclude($$KF6_INCDIR/KWindowSystem)
    LIBS += -L$$DEP_LIBDIR -lKF6WindowSystem
    DEFINES += EYOT_HAVE_KWINDOWSYSTEM
    EYOT_FEATURES += kwindowsystem
}

!eyot_no_kconfig {
    !exists($$KF6_INCDIR/KConfigCore/kconfig.h): \
        error("KF6 Config headers not found under $$KF6_INCDIR/KConfigCore (set KF6_INCDIR, or CONFIG+=eyot_no_kconfig)")
    QMAKE_CXXFLAGS += $$eyotSystemInclude($$KF6_INCDIR/KConfigCore) $$eyotSystemInclude($$KF6_INCDIR/KConfig)
    LIBS += -L$$DEP_LIBDIR -lKF6ConfigCore
    DEFINES += EYOT_HAVE_KCONFIG
    EYOT_FEATURES += kconfig
}

!eyot_no_pipewire:exists($$PIPEWIRE_INCDIR/pipewire/pipewire.h):exists($$SPA_INCDIR/spa/utils/defs.h) {
    QMAKE_CXXFLAGS += $$eyotSystemInclude($$PIPEWIRE_INCDIR) $$eyotSystemInclude($$SPA_INCDIR)
    LIBS += -L$$DEP_LIBDIR -lpipewire-0.3
    DEFINES += EYOT_HAVE_PIPEWIRE
    EYOT_FEATURES += pipewire
}

!eyot_no_pulseaudioqt:exists($$PULSEAUDIOQT_INCDIR/PulseAudioQt/context.h) {
    QMAKE_CXXFLAGS += $$eyotSystemInclude($$PULSEAUDIOQT_INCDIR)
    LIBS += -L$$DEP_LIBDIR -lKF6PulseAudioQt
    DEFINES += EYOT_HAVE_PULSEAUDIOQT
    EYOT_FEATURES += pulseaudioqt
}

!build_pass: message("Eyot host dependencies: $$EYOT_FEATURES")
