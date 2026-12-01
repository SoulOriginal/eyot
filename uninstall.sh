#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Removes a per-user installation of Eyot. No root, no sudo.
#
# Usage: ./uninstall.sh [OPTIONS]
#
# Options:
#   --prefix DIR   the prefix it was installed under (default: ~/.local)
#   --purge        also remove the settings and presets (~/.config/eyot) and
#                  the cache (~/.cache/eyot)
#   --dry-run      print what would be done, without changing anything
#   -h, --help     show this help
#
# Steps: ask the installed eyot to restore the Plasma OSD setting if Eyot had
# replaced the on-screen display (eyot --restore-osd), stop the running
# island, remove the installed files (the list in
# PREFIX/share/eyot/install-manifest, plus the known names) and
# ~/.local/state/eyot, and the panel widget (kpackagetool6). Settings are kept
# unless --purge is given.

set -u
set -o pipefail

prefix="${HOME:?HOME is not set}/.local"
purge=0
dry_run=0

say() { printf '%s\n' "$*"; }
warn() { printf 'uninstall.sh: warning: %s\n' "$*" >&2; }
die() { printf 'uninstall.sh: %s\n' "$*" >&2; exit 1; }

usage() { sed -n '4,21p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        --prefix) [ $# -ge 2 ] || die "--prefix needs a directory"; prefix=$2; shift ;;
        --prefix=*) prefix=${1#*=} ;;
        --purge) purge=1 ;;
        --dry-run) dry_run=1 ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown option $1 (see --help)" ;;
    esac
    shift
done

if [ "$(id -u)" = 0 ]; then
    die "Eyot is installed per user. Run ./uninstall.sh as that user, without sudo."
fi

case "$prefix" in
    "~") prefix=$HOME ;;
    "~/"*) prefix="$HOME/${prefix#\~/}" ;;
    /*) ;;
    *) prefix="$(pwd)/$prefix" ;;
esac
prefix=${prefix%/}
[ -n "$prefix" ] && [ "$prefix" != / ] || die "refusing to work on /"

config_home=${XDG_CONFIG_HOME:-$HOME/.config}
state_home=${XDG_STATE_HOME:-$HOME/.local/state}
cache_home=${XDG_CACHE_HOME:-$HOME/.cache}
bin="$prefix/bin/eyot"
manifest="$prefix/share/eyot/install-manifest"
unit="$config_home/systemd/user/eyot.service"
[ "$prefix" = "$HOME/.local" ] || unit="$prefix/lib/systemd/user/eyot.service"

act() {
    if [ "$dry_run" = 1 ]; then
        printf '  would run:'
        printf ' %q' "$@"
        printf '\n'
    else
        "$@"
    fi
}

# Only paths inside these roots are ever removed.
inside_roots() {
    case "$1" in
        "$prefix"/*|"$config_home"/*) return 0 ;;
    esac
    return 1
}

# --- 1. give back the Plasma OSD ------------------------------------------------------

if [ -x "$bin" ]; then
    say "Restoring the Plasma on-screen display setting (if Eyot changed it)"
    if [ "$dry_run" = 1 ]; then
        act "$bin" --restore-osd
    elif ! "$bin" --restore-osd; then
        warn "eyot --restore-osd failed. If volume and brightness pop-ups of Plasma stay off, turn them"
        warn "back on in System Settings, or run: kwriteconfig6 --file plasmarc --group OSD --key Enabled --delete"
    fi
elif [ -e "$state_home/eyot/osd-restore.json" ]; then
    warn "Eyot changed the Plasma OSD setting, and $bin is gone, so it cannot restore it."
    warn "Turn the pop-ups back on in System Settings, or run:"
    warn "  kwriteconfig6 --file plasmarc --group OSD --key Enabled --delete"
fi

# --- 2. stop the island ----------------------------------------------------------------

if [ -f "$unit" ] && command -v systemctl >/dev/null 2>&1; then
    say "Stopping and disabling the systemd user unit"
    act systemctl --user disable --now eyot.service >/dev/null 2>&1 || true
fi

is_our_process() {
    # The process runs an installed binary, the host or the settings window (also after it
    # was replaced: "(deleted)").
    local exe
    exe=$(readlink "/proc/$1/exe" 2>/dev/null) || return 1
    case "$exe" in
        "$bin"|"$bin (deleted)"|"$bin-settings"|"$bin-settings (deleted)") return 0 ;;
    esac
    return 1
}

pids=()
if [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] && command -v dbus-send >/dev/null 2>&1; then
    owner=$(dbus-send --session --print-reply=literal --dest=org.freedesktop.DBus /org/freedesktop/DBus \
        org.freedesktop.DBus.GetConnectionUnixProcessID string:io.github.eyotisland.Eyot 2>/dev/null \
        | awk '{ print $2 }')
    if [ -n "$owner" ] && is_our_process "$owner"; then
        pids+=("$owner")
    fi
fi
# Other processes of the installed binaries, such as an open settings window.
for proc in /proc/[0-9]*; do
    p=${proc#/proc/}
    [ -O "$proc" ] || continue
    is_our_process "$p" || continue
    printf '%s\n' "${pids[@]}" | grep -qx -- "$p" || pids+=("$p")
done

if [ ${#pids[@]} -gt 0 ]; then
    say "Stopping the running island (process ${pids[*]})"
    act kill -TERM "${pids[@]}" 2>/dev/null || true
    if [ "$dry_run" = 0 ]; then
        for _ in $(seq 50); do
            alive=0
            for p in "${pids[@]}"; do kill -0 "$p" 2>/dev/null && alive=1; done
            [ "$alive" = 0 ] && break
            sleep 0.1
        done
        [ "$alive" = 0 ] || warn "process ${pids[*]} did not stop within 5 seconds"
    fi
fi

# --- 3. remove the installed files ----------------------------------------------------

files=()
if [ -f "$manifest" ]; then
    while IFS= read -r path; do
        [ -n "$path" ] && files+=("$path")
    done < "$manifest"
fi
# The known names, in case the manifest is missing or incomplete, and the start-up files the
# settings window turned off by renaming them to *.disabled.
files+=(
    "$prefix/bin/eyot"
    "$prefix/bin/eyot-settings"
    "$prefix/bin/eyotctl"
    "$prefix/share/dbus-1/services/io.github.eyotisland.Eyot.service"
    "$prefix/share/dbus-1/services/io.github.eyotisland.Eyot.service.disabled"
    "$prefix/share/applications/io.github.eyotisland.Eyot.desktop"
    "$prefix/share/applications/io.github.eyotisland.Eyot.Settings.desktop"
    "$prefix/share/icons/hicolor/scalable/apps/io.github.eyotisland.Eyot.svg"
    "$config_home/autostart/io.github.eyotisland.Eyot.desktop"
    "$config_home/autostart/io.github.eyotisland.Eyot.desktop.disabled"
    "$unit"
    "$manifest"
)

removed=0
unit_removed=0
seen=" "
for path in "${files[@]}"; do
    case "$seen" in *" $path "*) continue ;; esac
    seen="$seen$path "
    inside_roots "$path" || { warn "skipping $path (outside $prefix and $config_home)"; continue; }
    if [ -f "$path" ] || [ -L "$path" ]; then
        say "Removing $path"
        act rm -f -- "$path"
        removed=$((removed + 1))
        [ "$path" = "$unit" ] && unit_removed=1
    fi
done
for dir in "$prefix/share/eyot"; do
    [ -d "$dir" ] && act rmdir -- "$dir" 2>/dev/null
done

# The panel widget, installed by install.sh with kpackagetool6.
plasmoid_id=io.github.eyotisland.panel
plasmoid_root="$prefix/share/plasma/plasmoids"
if [ -d "$plasmoid_root/$plasmoid_id" ]; then
    say "Removing the panel widget $plasmoid_root/$plasmoid_id"
    if command -v kpackagetool6 >/dev/null 2>&1; then
        act kpackagetool6 --type Plasma/Applet --packageroot "$plasmoid_root" --remove "$plasmoid_id" >/dev/null
    else
        act rm -rf -- "${plasmoid_root:?}/$plasmoid_id"
    fi
    removed=$((removed + 1))
fi

if [ -d "$state_home/eyot" ]; then
    say "Removing $state_home/eyot"
    act rm -rf -- "$state_home/eyot"
fi
if [ "$purge" = 1 ]; then
    for dir in "$config_home/eyot" "$cache_home/eyot"; do
        if [ -d "$dir" ]; then
            say "Removing $dir"
            act rm -rf -- "$dir"
        fi
    done
elif [ -d "$config_home/eyot" ]; then
    say "Keeping your settings in $config_home/eyot (remove them with --purge)"
fi

if [ "$unit_removed" = 1 ] && command -v systemctl >/dev/null 2>&1; then
    act systemctl --user daemon-reload >/dev/null 2>&1
fi
if [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] && command -v dbus-send >/dev/null 2>&1; then
    act dbus-send --session --type=method_call --dest=org.freedesktop.DBus /org/freedesktop/DBus \
        org.freedesktop.DBus.ReloadConfig >/dev/null 2>&1
fi

say ""
if [ "$dry_run" = 1 ]; then
    say "Dry run: nothing was changed."
elif [ "$removed" = 0 ]; then
    say "Eyot was not installed under $prefix; nothing to remove."
else
    say "Eyot is uninstalled."
fi
exit 0
