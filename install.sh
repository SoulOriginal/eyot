#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds Eyot and installs it for the current user. No root, no sudo, no
# password.
#
# Usage: ./install.sh [OPTIONS]
#
# Options:
#   --prefix DIR      install under DIR (default: ~/.local)
#   --build-dir DIR   build directory (default: build/ in the source tree)
#   --jobs N          parallel build jobs (default: the number of CPUs)
#   --no-autostart    do not start the island at login
#   --systemd         install and enable the optional systemd user unit
#                     (restarts the island if it crashes) instead of the
#                     autostart entry
#   --no-build        install what the build directory already contains
#   --no-plasmoid     do not install the panel widget (installed with
#                     kpackagetool6 when it is available)
#   --dry-run         check the dependencies and print what would be done,
#                     without building or changing anything
#   -h, --help        show this help
#
# Installed files (per-user prefix): ~/.local/bin/eyot and eyotctl, the D-Bus
# service file in ~/.local/share/dbus-1/services (the island starts on the
# first API call), the launcher with its "Settings" action, the icon, and the
# autostart entry in ~/.config/autostart. The list of installed files is kept
# in PREFIX/share/eyot/install-manifest, which uninstall.sh reads. The panel
# widget (plasmoid/) goes to PREFIX/share/plasma/plasmoids through
# kpackagetool6.

set -u
set -o pipefail

repo=$(cd "$(dirname "$0")" && pwd)
project="$repo/eyot.pro"
prefix="${HOME:?HOME is not set}/.local"
build_dir="$repo/build"
jobs=""
autostart=1
systemd=0
build=1
plasmoid=1
dry_run=0

say() { printf '%s\n' "$*"; }
warn() { printf 'install.sh: warning: %s\n' "$*" >&2; }
die() { printf 'install.sh: %s\n' "$*" >&2; exit 1; }
run() {
    if [ "$dry_run" = 1 ]; then
        printf '  would run:'
        printf ' %q' "$@"
        printf '\n'
    else
        "$@"
    fi
}

usage() { sed -n '4,30p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        --prefix) [ $# -ge 2 ] || die "--prefix needs a directory"; prefix=$2; shift ;;
        --prefix=*) prefix=${1#*=} ;;
        --build-dir) [ $# -ge 2 ] || die "--build-dir needs a directory"; build_dir=$2; shift ;;
        --build-dir=*) build_dir=${1#*=} ;;
        --project) [ $# -ge 2 ] || die "--project needs a .pro file"; project=$2; shift ;;
        --project=*) project=${1#*=} ;;
        --jobs) [ $# -ge 2 ] || die "--jobs needs a number"; jobs=$2; shift ;;
        --jobs=*) jobs=${1#*=} ;;
        --no-autostart) autostart=0 ;;
        --systemd) systemd=1 ;;
        --no-build) build=0 ;;
        --no-plasmoid) plasmoid=0 ;;
        --dry-run) dry_run=1 ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown option $1 (see --help)" ;;
    esac
    shift
done

# --- sanity -----------------------------------------------------------------------

if [ "$(id -u)" = 0 ]; then
    die "Eyot installs for one user and needs no root. Run ./install.sh as yourself, without sudo."
fi

expand_path() {
    case "$1" in
        "~") printf '%s' "$HOME" ;;
        "~/"*) printf '%s/%s' "$HOME" "${1#\~/}" ;;
        /*) printf '%s' "$1" ;;
        *) printf '%s/%s' "$(pwd)" "$1" ;;
    esac
}
prefix=$(expand_path "$prefix")
prefix=${prefix%/}
build_dir=$(expand_path "$build_dir")
project=$(expand_path "$project")
case "$prefix" in
    *'"'*|*'\'*|*'$'*|*'`'*|*$'\n'*) die "the prefix may not contain \", \\, \$, \` or line breaks: $prefix" ;;
esac
[ -n "$prefix" ] && [ "$prefix" != / ] || die "refusing to install into /"
case "$jobs" in
    "") jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2) ;;
    *[!0-9]*|0) die "--jobs needs a positive number" ;;
esac
if [ "$systemd" = 1 ]; then
    autostart=0
fi

config_home=${XDG_CONFIG_HOME:-$HOME/.config}
data_dir="$prefix/share"
plasmoid_id=io.github.eyotisland.panel
manifest="$data_dir/eyot/install-manifest"

# --- dependencies ---------------------------------------------------------------

distro=""
if [ -r /etc/os-release ]; then
    distro=$(. /etc/os-release; printf '%s %s' "${ID:-}" "${ID_LIKE:-}")
fi
hint_for() {
    # $1: what is missing (qt, qtdecl, layershell, kwindowsystem, kconfig, kirigami, build)
    case " $distro " in
        *" arch "*|*" manjaro "*|*" endeavouros "*)
            case "$1" in
                qt) say "qt6-base" ;; qtdecl) say "qt6-declarative" ;; layershell) say "layer-shell-qt" ;;
                kwindowsystem) say "kwindowsystem" ;; kconfig) say "kconfig" ;; kirigami) say "kirigami" ;;
                build) say "base-devel" ;;
            esac ;;
        *" debian "*|*" ubuntu "*)
            case "$1" in
                qt) say "qt6-base-dev qt6-base-dev-tools" ;; qtdecl) say "qt6-declarative-dev" ;;
                layershell) say "liblayershellqtinterface-dev" ;; kwindowsystem) say "libkf6windowsystem-dev" ;;
                kconfig) say "libkf6config-dev" ;; kirigami) say "qml6-module-org-kde-kirigami" ;;
                build) say "build-essential" ;;
            esac ;;
        *" fedora "*)
            case "$1" in
                qt) say "qt6-qtbase-devel" ;; qtdecl) say "qt6-qtdeclarative-devel" ;;
                layershell) say "layer-shell-qt-devel" ;; kwindowsystem) say "kf6-kwindowsystem-devel" ;;
                kconfig) say "kf6-kconfig-devel" ;; kirigami) say "kf6-kirigami" ;; build) say "gcc-c++ make" ;;
            esac ;;
        *" opensuse"*|*" suse "*)
            case "$1" in
                qt) say "qt6-base-devel" ;; qtdecl) say "qt6-declarative-devel" ;;
                layershell) say "layer-shell-qt6-devel" ;; kwindowsystem) say "kf6-kwindowsystem-devel" ;;
                kconfig) say "kf6-kconfig-devel" ;; kirigami) say "kf6-kirigami" ;; build) say "gcc-c++ make" ;;
            esac ;;
    esac
}

missing=()
missing_packages=()
need() {
    # need KEY "description"
    missing+=("$2")
    local pkg
    pkg=$(hint_for "$1")
    [ -n "$pkg" ] && missing_packages+=("$pkg")
}

qmake=""
for candidate in "${QMAKE:-}" qmake6 qmake-qt6 /usr/lib/qt6/bin/qmake qmake; do
    [ -n "$candidate" ] || continue
    if command -v "$candidate" >/dev/null 2>&1; then
        version=$("$candidate" -query QT_VERSION 2>/dev/null || true)
        case "$version" in
            6.*) qmake=$(command -v "$candidate"); break ;;
        esac
    fi
done

qt_version=""
if [ -z "$qmake" ]; then
    need qt "qmake for Qt 6 (qmake6)"
else
    qt_version=$("$qmake" -query QT_VERSION)
    if [ "$(printf '%s\n%s\n' 6.11 "$qt_version" | sort -V | head -n 1)" != 6.11 ]; then
        need qt "Qt 6.11 or newer (found Qt $qt_version)"
    fi
    headers=$("$qmake" -query QT_INSTALL_HEADERS)
    for module in QtCore QtGui QtDBus; do
        [ -d "$headers/$module" ] || need qt "the Qt module $module (development files)"
    done
    for module in QtQml QtQuick; do
        [ -d "$headers/$module" ] || need qtdecl "the Qt module $module (development files)"
    done
fi
command -v make >/dev/null 2>&1 || need build "make"
if ! command -v g++ >/dev/null 2>&1 && ! command -v clang++ >/dev/null 2>&1 && ! command -v c++ >/dev/null 2>&1; then
    need build "a C++ compiler (g++ or clang++)"
fi

find_header() {
    local dir
    for dir in ${EYOT_INCLUDE_DIRS:-} "$prefix/include" /usr/local/include /usr/include; do
        [ -e "$dir/$1" ] && return 0
    done
    return 1
}
find_header LayerShellQt/window.h || need layershell "LayerShellQt (development files)"
find_header KF6/KWindowSystem/kwindoweffects.h || need kwindowsystem "KF6 WindowSystem (development files)"
find_header KF6/KConfigCore/kconfig.h || need kconfig "KF6 Config (development files)"

if [ ${#missing[@]} -gt 0 ]; then
    {
        echo "install.sh: these build dependencies are missing:"
        for m in "${missing[@]}"; do echo "  - $m"; done
        if [ ${#missing_packages[@]} -gt 0 ]; then
            # shellcheck disable=SC2207
            packages=($(printf '%s\n' "${missing_packages[@]}" | tr ' ' '\n' | sort -u))
            echo "Packages that provide them on this system (names may differ):"
            echo "  ${packages[*]}"
        fi
        echo "Headers in another place: set EYOT_INCLUDE_DIRS (checked here) and pass the"
        echo "include paths to qmake as described in the README."
    } >&2
    exit 1
fi

# Runtime pieces that are not needed for the build: warn only.
if [ -n "$qmake" ]; then
    qml_dir=$("$qmake" -query QT_INSTALL_QML)
    if [ ! -d "$qml_dir/org/kde/kirigami" ]; then
        package=$(hint_for kirigami)
        warn "Kirigami is not installed; the settings window needs it${package:+ (package: $package)}"
    fi
fi
if [ "${XDG_SESSION_TYPE:-}" = x11 ]; then
    warn "this is an X11 session; the island runs only in a Plasma Wayland session"
fi

say "Eyot: Qt $qt_version, prefix $prefix"

# --- build --------------------------------------------------------------------------

qmake_args=("PREFIX=$prefix")
[ "$autostart" = 0 ] && qmake_args+=("CONFIG+=eyot_no_autostart")
[ "$systemd" = 1 ] && qmake_args+=("CONFIG+=eyot_systemd")

if [ "$build" = 1 ]; then
    [ -f "$project" ] || die "no project file $project"
    say "Building in $build_dir"
    run mkdir -p "$build_dir"
    if [ "$dry_run" = 1 ]; then
        run "$qmake" -r "${qmake_args[@]}" "$project"
        run make -j"$jobs"
    else
        # -r: regenerate the Makefiles of all subprojects, so that a changed
        # prefix or option always applies.
        (cd "$build_dir" && "$qmake" -r "${qmake_args[@]}" "$project") || die "qmake failed; see the messages above"
        make -C "$build_dir" -j"$jobs" || die "the build failed; see the messages above"
    fi
else
    [ -f "$build_dir/Makefile" ] || die "nothing is built in $build_dir (run without --no-build)"
fi

# --- install ------------------------------------------------------------------------

remove_file() {
    # Removes a file that a previous installation put there.
    if [ "$(basename "$1")" = eyot.service ] && [ "$dry_run" = 0 ] && command -v systemctl >/dev/null 2>&1; then
        systemctl --user disable eyot.service >/dev/null 2>&1 || true
    fi
    run rm -f -- "$1"
}

if [ "$dry_run" = 1 ]; then
    say "Would install (and record in $manifest):"
    say "  $prefix/bin/eyot"
    say "  $prefix/bin/eyot-settings"
    say "  $prefix/bin/eyotctl"
    say "  $data_dir/dbus-1/services/io.github.eyotisland.Eyot.service"
    say "  $data_dir/applications/io.github.eyotisland.Eyot.desktop"
    say "  $data_dir/applications/io.github.eyotisland.Eyot.Settings.desktop"
    say "  $data_dir/icons/hicolor/scalable/apps/io.github.eyotisland.Eyot.svg"
    [ "$autostart" = 1 ] && say "  $config_home/autostart/io.github.eyotisland.Eyot.desktop"
    [ "$systemd" = 1 ] && say "  $config_home/systemd/user/eyot.service (enabled)"
    [ "$plasmoid" = 1 ] && command -v kpackagetool6 >/dev/null 2>&1 \
        && say "  $data_dir/plasma/plasmoids/$plasmoid_id (the panel widget, with kpackagetool6)"
    say "  and any other file that \"make install\" lists"
    say "Would reload the configuration of the session bus."
    exit 0
fi

stage=$(mktemp -d "${TMPDIR:-/tmp}/eyot-install.XXXXXX") || die "cannot create a temporary directory"
trap 'rm -rf -- "$stage"' EXIT
make -C "$build_dir" install INSTALL_ROOT="$stage" >"$stage.log" 2>&1 || {
    cat "$stage.log" >&2
    rm -f -- "$stage.log"
    die "make install failed"
}
rm -f -- "$stage.log"

files=()
while IFS= read -r -d '' path; do
    files+=("${path#"$stage"}")
done < <(find "$stage" \( -type f -o -type l \) -print0 | sort -z)
[ ${#files[@]} -gt 0 ] || die "make install produced no files"
grep -q "/bin/eyot$" < <(printf '%s\n' "${files[@]}") || warn "the build installs no eyot binary"

for path in "${files[@]}"; do
    case "$path" in
        "$prefix"/*|"$config_home"/*) ;;
        *) die "make install wants to write $path, outside $prefix and $config_home; refusing" ;;
    esac
done

# Files of a previous installation that this one does not have any more
# (for example the autostart entry after --no-autostart).
if [ -f "$manifest" ]; then
    while IFS= read -r old; do
        [ -n "$old" ] || continue
        case "$old" in "$prefix"/*|"$config_home"/*) ;; *) continue ;; esac
        if ! printf '%s\n' "${files[@]}" | grep -Fxq -- "$old" && [ "$old" != "$manifest" ]; then
            [ -e "$old" ] || [ -L "$old" ] || continue
            say "Removing $old (no longer installed)"
            remove_file "$old"
        fi
    done < "$manifest"
fi

say "Installing ${#files[@]} files"
for path in "${files[@]}"; do
    mkdir -p -- "$(dirname "$path")" || die "cannot create $(dirname "$path")"
    # Copy next to the target, then rename: a running eyot keeps its binary.
    tmp="$path.eyot-new.$$"
    cp -P --preserve=mode -- "$stage$path" "$tmp" && mv -f -- "$tmp" "$path" || {
        rm -f -- "$tmp"
        die "cannot install $path"
    }
    say "  $path"
done
mkdir -p -- "$(dirname "$manifest")"
printf '%s\n' "${files[@]}" "$manifest" > "$manifest.eyot-new.$$" && mv -f -- "$manifest.eyot-new.$$" "$manifest" \
    || die "cannot write $manifest"

if [ "$systemd" = 1 ]; then
    if command -v systemctl >/dev/null 2>&1 && systemctl --user daemon-reload 2>/dev/null; then
        systemctl --user enable eyot.service || warn "could not enable eyot.service"
    else
        warn "systemd user instance not reachable; enable it later with: systemctl --user enable eyot.service"
    fi
fi

# The panel widget: a package of the shell, installed and upgraded by
# its own tool into the same prefix. Optional: the island works without it.
plasmoid_done=0
if [ "$plasmoid" = 1 ]; then
    if command -v kpackagetool6 >/dev/null 2>&1; then
        plasmoid_root="$data_dir/plasma/plasmoids"
        mkdir -p -- "$plasmoid_root" || die "cannot create $plasmoid_root"
        if [ -d "$plasmoid_root/$plasmoid_id" ]; then action=--upgrade; else action=--install; fi
        if kpackagetool6 --type Plasma/Applet --packageroot "$plasmoid_root" "$action" "$repo/plasmoid" >/dev/null; then
            say "  $plasmoid_root/$plasmoid_id (panel widget)"
            plasmoid_done=1
        else
            warn "kpackagetool6 could not install the panel widget"
        fi
    else
        warn "kpackagetool6 not found; the panel widget is not installed (the island works without it)"
    fi
fi

# dbus-broker reads new service files only on a reload; dbus-daemon watches
# the directories itself. Either way this is harmless.
if [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] && command -v dbus-send >/dev/null 2>&1; then
    dbus-send --session --type=method_call --dest=org.freedesktop.DBus /org/freedesktop/DBus \
        org.freedesktop.DBus.ReloadConfig >/dev/null 2>&1 || true
fi

# --- what next ------------------------------------------------------------------------

case ":${PATH:-}:" in
    *":$prefix/bin:"*) ;;
    *) warn "$prefix/bin is not in your PATH; add it to use eyotctl from a shell" ;;
esac
case "$prefix" in
    "$HOME/.local"|/usr) ;;
    *) case ":${XDG_DATA_DIRS:-/usr/local/share:/usr/share}:" in
           *":$data_dir:"*) ;;
           *) warn "the session bus does not look in $data_dir/dbus-1/services; D-Bus activation needs $data_dir in XDG_DATA_DIRS" ;;
       esac ;;
esac

pid=""
if [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] && command -v dbus-send >/dev/null 2>&1; then
    pid=$(dbus-send --session --print-reply=literal --dest=org.freedesktop.DBus /org/freedesktop/DBus \
        org.freedesktop.DBus.GetConnectionUnixProcessID string:io.github.eyotisland.Eyot 2>/dev/null \
        | awk '{ print $2 }')
fi
say ""
say "Eyot is installed."
if [ -n "$pid" ]; then
    say "An island is running (process $pid); it keeps the old version until it restarts."
else
    if [ "$autostart" = 1 ] || [ "$systemd" = 1 ]; then
        say "It starts at your next login, and on the first API call before that. Try:"
    else
        say "It starts on the first API call. Try:"
    fi
    say "  eyotctl flash --title \"Hello from Eyot\""
fi
if [ "$plasmoid_done" = 1 ]; then
    say "To keep the island in a panel, add the widget \"Eyot Island\" to the panel (right-click the"
    say "panel, Add Widgets). A widget that was already in a panel uses the new version after the"
    say "next login, or after: systemctl --user restart plasma-plasmashell"
fi
say "Remove it with: $repo/uninstall.sh"
