#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Tests install.sh and uninstall.sh in a sandbox: a temporary HOME and XDG
# directories, a stand-in for the host binary, and the real eyotctl and
# packaging projects. Nothing outside the sandbox is touched: systemctl is
# replaced by a recorder, and the session bus is a private one (or none).
#
#   packaging/test-install.sh [--activation] [--keep]
#
#   --activation  also check that the installed D-Bus service file starts the
#                 island: a private bus whose only service directory is the
#                 sandbox's ~/.local/share/dbus-1/services 
#                 (run it in a throwaway user account or a virtual machine)
#   --keep        keep the sandbox
#
# Requires: bash, a C compiler, qmake6, make, dbus-daemon, dbus-send, python3
# with PyGObject (for --activation).

set -u

repo=$(cd "$(dirname "$0")/.." && pwd)
activation=0
keep=0
for arg in "$@"; do
    case "$arg" in
        --activation) activation=1 ;;
        --keep) keep=1 ;;
        -h|--help) sed -n '4,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "test-install.sh: unknown option $arg" >&2; exit 2 ;;
    esac
done

box=$(mktemp -d "${TMPDIR:-/tmp}/eyot-install-test.XXXXXX") || exit 2
bus_pid=""
cleanup() {
    [ -n "$bus_pid" ] && kill "$bus_pid" 2>/dev/null
    pkill -TERM -f "$box/" 2>/dev/null
    if [ "$keep" = 1 ]; then echo "sandbox kept: $box"; else rm -rf -- "$box"; fi
}
trap cleanup EXIT

failures=0
pass() { printf 'ok    %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; failures=$((failures + 1)); }
check() {
    # check "description" command...
    local what=$1
    shift
    if "$@"; then pass "$what"; else fail "$what"; fi
}

export HOME="$box/home"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_STATE_HOME="$HOME/.local/state"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_DATA_HOME="$HOME/.local/share"
export EYOT_TEST_MARKERS="$box/markers"
export DBUS_SESSION_BUS_ADDRESS="unix:path=$box/no-bus"
mkdir -p "$HOME" "$EYOT_TEST_MARKERS" "$box/fakebin" "$box/src/stub"
unset XDG_DATA_DIRS

# systemctl stand-in: records the calls.
cat > "$box/fakebin/systemctl" <<'EOF'
#!/bin/sh
echo "$*" >> "$EYOT_TEST_MARKERS/systemctl"
exit 0
EOF
chmod +x "$box/fakebin/systemctl"
export PATH="$box/fakebin:$PATH"

# Stand-in for the host: --restore-osd leaves a marker; otherwise it waits for
# SIGTERM, running the contract mock as its child when EYOT_TEST_RUN_MOCK is
# set (its own executable stays the installed path, as with the real host).
cat > "$box/src/stub/stub.c" <<'EOF'
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
static pid_t child;
static void stop(int sig) { if (child > 0) kill(child, SIGTERM); (void)sig; }
int main(int argc, char **argv)
{
    if (argc > 1 && strcmp(argv[1], "--restore-osd") == 0) {
        char path[4096];
        snprintf(path, sizeof path, "%s/restore-osd", getenv("EYOT_TEST_MARKERS"));
        FILE *f = fopen(path, "a");
        if (!f) return 1;
        fputs("restored\n", f);
        fclose(f);
        return 0;
    }
    signal(SIGTERM, stop);
    if (!getenv("EYOT_TEST_RUN_MOCK")) {
        pause();
        return 0;
    }
    child = fork();
    if (child == 0) {
        execlp("python3", "python3", MOCKHOST, (char *)NULL);
        _exit(127);
    }
    int status = 0;
    while (waitpid(child, &status, 0) < 0) {}
    return 0;
}
EOF
# A copy of the parts of the source tree that are built here, with a root
# project in place of the real one: a shadow build, as install.sh does it,
# that never writes into the real source tree.
(cd "$repo" && tar -cf - config.pri dbus src/eyotctl packaging tests/api/mock) | tar -C "$box/src" -xf - \
    || { echo "test-install.sh: cannot copy the sources" >&2; exit 2; }
mock="$box/src/tests/api/mock/mockhost.py"
cat > "$box/src/stub/stub.pro" <<EOF
TEMPLATE = app
TARGET = eyot
CONFIG -= qt app_bundle
CONFIG += console
SOURCES = stub.c
DEFINES += MOCKHOST=\\\\\\"$mock\\\\\\"
include(../config.pri)
include(../packaging/paths.pri)
target.path = \$\$BINDIR
INSTALLS += target
EOF
cat > "$box/src/root.pro" <<'EOF'
TEMPLATE = subdirs
SUBDIRS = src/eyotctl packaging stub
EOF

install_sh() { "$repo/install.sh" --project "$box/src/root.pro" --build-dir "$box/build" "$@"; }

L="$HOME/.local"
service="$L/share/dbus-1/services/io.github.eyotisland.Eyot.service"
launcher="$L/share/applications/io.github.eyotisland.Eyot.desktop"
settings_launcher="$L/share/applications/io.github.eyotisland.Eyot.Settings.desktop"
icon="$L/share/icons/hicolor/scalable/apps/io.github.eyotisland.Eyot.svg"
autostart="$XDG_CONFIG_HOME/autostart/io.github.eyotisland.Eyot.desktop"
unit="$XDG_CONFIG_HOME/systemd/user/eyot.service"
manifest="$L/share/eyot/install-manifest"

# --- dependency errors -------------------------------------------------------------------
cat > "$box/fakebin/qmake-old" <<'EOF'
#!/bin/sh
[ "$2" = QT_VERSION ] && echo 6.5.3 && exit 0
echo /nonexistent
EOF
chmod +x "$box/fakebin/qmake-old"
out=$(QMAKE="$box/fakebin/qmake-old" install_sh 2>&1)
check "old Qt is refused with a clear message" grep -q "Qt 6.11 or newer (found Qt 6.5.3)" <<< "$out"
check "nothing was installed after a dependency error" test ! -e "$L"

# --- dry run ----------------------------------------------------------------------------------
before=$(find "$HOME" | sort)
out=$(install_sh --dry-run 2>&1)
check "dry run succeeds" test $? = 0
check "dry run lists the service file" grep -q "io.github.eyotisland.Eyot.service" <<< "$out"
check "dry run changes nothing in HOME" test "$before" = "$(find "$HOME" | sort)"
check "dry run builds nothing" test ! -e "$box/build"

# --- install ------------------------------------------------------------------------------------
install_sh > "$box/install.log" 2>&1
check "install succeeds" test $? = 0 || cat "$box/install.log"
check "eyot installed and executable" test -x "$L/bin/eyot"
check "eyotctl installed and executable" test -x "$L/bin/eyotctl"
check "D-Bus service file installed" test -f "$service"
check "service file names the bus name" grep -qx "Name=io.github.eyotisland.Eyot" "$service"
check "service file runs the absolute path" grep -qx "Exec=\"$L/bin/eyot\"" "$service"
check "launcher installed" test -f "$launcher"
check "launcher has the Settings action" grep -q "^Exec=\"$L/bin/eyot\" --settings$" "$launcher"
check "settings launcher installed" test -f "$settings_launcher"
check "settings launcher opens the settings" grep -qx "Exec=\"$L/bin/eyot\" --settings" "$settings_launcher"
check "icon installed" test -f "$icon"
check "autostart entry installed" test -f "$autostart"
check "no systemd unit by default" test ! -e "$unit"
check "manifest written" test -f "$manifest"
for f in "$L/bin/eyot" "$L/bin/eyotctl" "$service" "$launcher" "$icon" "$autostart"; do
    check "manifest lists $(basename "$f")" grep -qxF "$f" "$manifest"
done
if command -v desktop-file-validate >/dev/null 2>&1; then
    check "launcher passes desktop-file-validate" desktop-file-validate "$launcher"
    check "autostart entry passes desktop-file-validate" desktop-file-validate "$autostart"
    check "settings launcher passes desktop-file-validate" desktop-file-validate "$settings_launcher"
fi
check "eyotctl runs" "$L/bin/eyotctl" --version
check "install output says what to do next" grep -q "eyotctl flash" "$box/install.log"
widget="$L/share/plasma/plasmoids/io.github.eyotisland.panel"
if command -v kpackagetool6 >/dev/null 2>&1; then
    check "panel widget installed with kpackagetool6" test -f "$widget/metadata.json"
    check "panel widget has its user interface" test -f "$widget/contents/ui/main.qml"
fi

install_sh > "$box/install2.log" 2>&1
check "a second install succeeds" test $? = 0
if command -v kpackagetool6 >/dev/null 2>&1; then
    check "a second install upgrades the panel widget" test -f "$widget/metadata.json"
fi

# --- variants -------------------------------------------------------------------------------------
install_sh --no-autostart > "$box/install3.log" 2>&1
check "install --no-autostart succeeds" test $? = 0
check "--no-autostart removes the old autostart entry" test ! -e "$autostart"
check "--no-autostart keeps the service file" test -f "$service"

install_sh --systemd > "$box/install4.log" 2>&1
check "install --systemd succeeds" test $? = 0
check "--systemd installs the unit" test -f "$unit"
check "the unit runs the absolute path" grep -qx "ExecStart=\"$L/bin/eyot\"" "$unit"
check "the unit is a D-Bus service" grep -qx "BusName=io.github.eyotisland.Eyot" "$unit"
check "--systemd routes activation through the unit" grep -qx "SystemdService=eyot.service" "$service"
check "--systemd enables the unit" grep -q -- "--user enable eyot.service" "$EYOT_TEST_MARKERS/systemctl"
check "--systemd leaves out autostart" test ! -e "$autostart"

install_sh > "$box/install5.log" 2>&1
check "back to the default install" test $? = 0
check "the unit is removed again" test ! -e "$unit"
check "the unit was disabled first" grep -q -- "--user disable eyot.service" "$EYOT_TEST_MARKERS/systemctl"
check "autostart is back" test -f "$autostart"
check "service file without SystemdService again" bash -c "! grep -q SystemdService '$service'"

# --- activation (throwaway account or VM) ----------------------------------------------------------------------
if [ "$activation" = 1 ]; then
    cat > "$box/bus.conf" <<EOF
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <listen>unix:tmpdir=/tmp</listen>
  <auth>EXTERNAL</auth>
  <servicedir>$L/share/dbus-1/services</servicedir>
  <policy context="default">
    <allow send_destination="*"/>
    <allow receive_sender="*"/>
    <allow own="*"/>
  </policy>
</busconfig>
EOF
    # Activated services inherit the bus's environment; the bus sets the address.
    unset DBUS_SESSION_BUS_ADDRESS
    out=$(EYOT_TEST_RUN_MOCK=1 dbus-daemon --config-file="$box/bus.conf" --fork --print-address=1 --print-pid=1)
    export DBUS_SESSION_BUS_ADDRESS=$(sed -n 1p <<< "$out")
    bus_pid=$(sed -n 2p <<< "$out")
    caps=$("$L/bin/eyotctl" caps 2>&1)
    check "the installed service file starts the island on the first call" grep -q "maxActions=3" <<< "$caps"
    # "[e]yot" and "[m]ockhost": the patterns must not match the shell that runs pgrep.
    check "the started island runs the installed binary" pgrep -f "$L/bin/[e]yot"
else
    "$L/bin/eyot" >/dev/null 2>&1 &
    sleep 0.5
fi
island_pids=$(pgrep -f "$L/bin/[e]yot"; pgrep -f "$box/src/tests/api/mock/[m]ockhost.py")
check "a stand-in island is running" test -n "$island_pids"

# --- uninstall ---------------------------------------------------------------------------------------
mkdir -p "$XDG_STATE_HOME/eyot/ctl" "$XDG_CONFIG_HOME/eyot/presets" "$XDG_CACHE_HOME/eyot"
echo token > "$XDG_STATE_HOME/eyot/ctl/x"
echo '{}' > "$XDG_CONFIG_HOME/eyot/settings.json"
echo cached > "$XDG_CACHE_HOME/eyot/art"
echo keep > "$L/share/applications/other-app.desktop"
# Start-up files turned off in the settings window.
cp "$autostart" "$autostart.disabled"
cp "$service" "$service.disabled"

before=$(find "$HOME" | sort)
out=$("$repo/uninstall.sh" --dry-run 2>&1)
check "uninstall dry run succeeds" test $? = 0
check "uninstall dry run changes nothing" test "$before" = "$(find "$HOME" | sort)"
check "uninstall dry run does not call restore-osd" test ! -e "$EYOT_TEST_MARKERS/restore-osd"

"$repo/uninstall.sh" > "$box/uninstall.log" 2>&1
check "uninstall succeeds" test $? = 0 || cat "$box/uninstall.log"
check "uninstall asked eyot to restore the OSD" test -s "$EYOT_TEST_MARKERS/restore-osd"
sleep 0.3
stopped() {
    local p
    for p in $island_pids; do kill -0 "$p" 2>/dev/null && return 1; done
    return 0
}
check "uninstall stopped the island" stopped
for f in "$L/bin/eyot" "$L/bin/eyotctl" "$service" "$launcher" "$settings_launcher" "$icon" "$autostart" \
         "$autostart.disabled" "$service.disabled" "$manifest"; do
    check "removed $(basename "$f")" test ! -e "$f"
done
check "removed the state directory" test ! -e "$XDG_STATE_HOME/eyot"
check "removed the panel widget" test ! -e "$widget"
check "kept the settings" test -f "$XDG_CONFIG_HOME/eyot/settings.json"
check "kept unrelated files" test -f "$L/share/applications/other-app.desktop"
check "says that the settings are kept" grep -q "Keeping your settings" "$box/uninstall.log"

"$repo/uninstall.sh" > "$box/uninstall2.log" 2>&1
check "a second uninstall is harmless" test $? = 0
check "a second uninstall says there is nothing to remove" grep -q "nothing to remove" "$box/uninstall2.log"

"$repo/uninstall.sh" --purge > "$box/uninstall3.log" 2>&1
check "--purge succeeds" test $? = 0
check "--purge removes the settings" test ! -e "$XDG_CONFIG_HOME/eyot"
check "--purge removes the cache" test ! -e "$XDG_CACHE_HOME/eyot"
check "--purge keeps unrelated files" test -f "$L/share/applications/other-app.desktop"

echo
if [ "$failures" = 0 ]; then
    echo "test-install.sh: all checks passed"
else
    echo "test-install.sh: $failures check(s) FAILED (logs in $box; use --keep to inspect)"
    exit 1
fi
