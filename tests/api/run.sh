#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# API tests on a private session bus.
#
#   tests/api/run.sh [OPTIONS] HOST        test the host binary HOST (eyot)
#   tests/api/run.sh [OPTIONS] --mock      test against the contract mock
#
# Options:
#   --eyotctl PATH   eyotctl to test (default: next to HOST, or ../eyotctl/eyotctl
#                    of a build tree; with --mock it must be given or found in
#                    the build directory given with --build-dir)
#   --suite LIST     comma-separated: api, cli, examples, stress (default: api,
#                    cli, examples; stress also runs alone, see test_stress.py)
#   -k PATTERN       only tests whose name matches PATTERN (unittest -k)
#   --keep           keep the temporary directory with the logs
#   -v, --verbose    print every test and the host log
#
# The bus is our own dbus-daemon started with tests/dbus/session.conf: no
# service directories, so no D-Bus activation. The session bus of the
# desktop is never used, and neither is dbus-run-session. The host runs with
# QT_QPA_PLATFORM=offscreen, EYOT_DEBUG=1, no Wayland or X11 display, no
# system bus, and HOME and the XDG directories in a temporary directory, so
# it cannot touch the user's settings or session.
#
# Requires: bash, dbus-daemon, dbus-send, python3 with PyGObject (Gio).

set -u

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)

host=""
mock=0
eyotctl=""
suites="api,cli,examples"
pattern=""
keep=0
verbose=0

usage() {
    sed -n '4,21p' "$0" | sed 's/^# \{0,1\}//'
}

die() {
    echo "run.sh: $*" >&2
    exit 2
}

while [ $# -gt 0 ]; do
    case "$1" in
        --mock) mock=1 ;;
        --eyotctl) [ $# -ge 2 ] || die "--eyotctl needs a path"; eyotctl=$2; shift ;;
        --eyotctl=*) eyotctl=${1#*=} ;;
        --suite) [ $# -ge 2 ] || die "--suite needs a list"; suites=$2; shift ;;
        --suite=*) suites=${1#*=} ;;
        -k) [ $# -ge 2 ] || die "-k needs a pattern"; pattern=$2; shift ;;
        --keep) keep=1 ;;
        -v|--verbose) verbose=1 ;;
        -h|--help) usage; exit 0 ;;
        -*) die "unknown option $1 (see --help)" ;;
        *) [ -z "$host" ] || die "only one HOST may be given"; host=$1 ;;
    esac
    shift
done

if [ "$mock" = 1 ]; then
    [ -z "$host" ] || die "give either HOST or --mock"
    host_cmd=(python3 "$here/mock/mockhost.py")
else
    [ -n "$host" ] || { usage >&2; exit 2; }
    [ -x "$host" ] || die "$host is not an executable file"
    host=$(cd "$(dirname "$host")" && pwd)/$(basename "$host")
    host_cmd=("$host")
    if [ -z "$eyotctl" ]; then
        for candidate in "$(dirname "$host")/eyotctl" "$(dirname "$host")/../eyotctl/eyotctl"; do
            if [ -x "$candidate" ]; then
                eyotctl=$candidate
                break
            fi
        done
    fi
fi
if [ -n "$eyotctl" ]; then
    [ -x "$eyotctl" ] || die "$eyotctl is not an executable file"
    eyotctl=$(cd "$(dirname "$eyotctl")" && pwd)/$(basename "$eyotctl")
fi

for tool in dbus-daemon dbus-send python3; do
    command -v "$tool" >/dev/null 2>&1 || die "$tool is required"
done
python3 -c 'import gi; gi.require_version("Gio", "2.0"); from gi.repository import Gio' 2>/dev/null \
    || die "python3 with PyGObject (Gio) is required (Arch: python-gobject, Debian: python3-gi)"

modules=()
IFS=',' read -r -a wanted <<< "$suites"
for suite in "${wanted[@]}"; do
    case "$suite" in
        api) modules+=(test_api) ;;
        stress) modules+=(test_stress) ;;
        cli|examples)
            if [ -z "$eyotctl" ]; then
                echo "run.sh: no eyotctl found; skipping the $suite tests (use --eyotctl PATH)" >&2
                continue
            fi
            if [ "$suite" = cli ]; then modules+=(test_eyotctl); else modules+=(test_examples); fi
            ;;
        *) die "unknown suite $suite (api, cli, examples, stress)" ;;
    esac
done
[ ${#modules[@]} -gt 0 ] || die "nothing to run"

work=$(mktemp -d "${TMPDIR:-/tmp}/eyot-api.XXXXXX") || die "cannot create a temporary directory"
bus_pid=""
host_pid=""

cleanup() {
    if [ -n "$host_pid" ] && kill -0 "$host_pid" 2>/dev/null; then
        kill -TERM "$host_pid" 2>/dev/null
        for _ in $(seq 50); do kill -0 "$host_pid" 2>/dev/null || break; sleep 0.1; done
        kill -KILL "$host_pid" 2>/dev/null
    fi
    [ -n "$bus_pid" ] && kill -TERM "$bus_pid" 2>/dev/null
    if [ "$keep" = 1 ]; then
        echo "run.sh: logs kept in $work"
    else
        rm -rf "$work"
    fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

mkdir -p "$work/home" "$work/config" "$work/state" "$work/cache" "$work/data" "$work/runtime"
chmod 700 "$work/runtime"

# Our own bus. --print-address/--print-pid write to the given descriptors.
dbus-daemon --config-file="$repo/tests/dbus/session.conf" --fork \
    --print-address=3 --print-pid=4 3>"$work/bus.address" 4>"$work/bus.pid" \
    || die "cannot start dbus-daemon"
address=$(head -n 1 "$work/bus.address")
bus_pid=$(head -n 1 "$work/bus.pid")
[ -n "$address" ] && [ -n "$bus_pid" ] || die "dbus-daemon printed no address"

# The isolated environment shared by the host, eyotctl and the tests.
unset WAYLAND_DISPLAY WAYLAND_SOCKET DISPLAY XAUTHORITY SESSION_MANAGER DBUS_STARTER_ADDRESS DBUS_STARTER_BUS_TYPE
export DBUS_SESSION_BUS_ADDRESS="$address"
export DBUS_SYSTEM_BUS_ADDRESS="unix:path=$work/no-system-bus"
export HOME="$work/home"
export XDG_CONFIG_HOME="$work/config"
export XDG_STATE_HOME="$work/state"
export XDG_CACHE_HOME="$work/cache"
export XDG_DATA_HOME="$work/data"
export XDG_RUNTIME_DIR="$work/runtime"
export QT_QPA_PLATFORM=offscreen
export EYOT_DEBUG=1
export LC_ALL=C.UTF-8
# PyGObject on newer Pythons warns about deprecated asyncio APIs it uses.
export PYTHONWARNINGS="ignore::DeprecationWarning"
export PYTHONDONTWRITEBYTECODE=1
export EYOT_TEST_REPO="$repo"
export EYOT_TEST_WORKDIR="$work"
export EYOTCTL="$eyotctl"
EYOT_TEST_HOST_CMD=$(python3 -c 'import json, sys; print(json.dumps(sys.argv[1:]))' "${host_cmd[@]}")
export EYOT_TEST_HOST_CMD

"${host_cmd[@]}" >"$work/host.log" 2>&1 &
host_pid=$!

has_owner() {
    dbus-send --bus="$address" --print-reply=literal --dest=org.freedesktop.DBus /org/freedesktop/DBus \
        org.freedesktop.DBus.NameHasOwner string:io.github.eyotisland.Eyot 2>/dev/null | grep -q true
}
for _ in $(seq 150); do
    has_owner && break
    kill -0 "$host_pid" 2>/dev/null || break
    sleep 0.1
done
if ! has_owner; then
    echo "run.sh: the host did not take the bus name io.github.eyotisland.Eyot within 15 s" >&2
    echo "----- host log -----" >&2
    cat "$work/host.log" >&2
    exit 1
fi

unittest_args=()
[ "$verbose" = 1 ] && unittest_args+=(-v)
[ -n "$pattern" ] && unittest_args+=(-k "$pattern")
(cd "$here" && python3 -m unittest "${unittest_args[@]}" "${modules[@]}")
status=$?

if ! kill -0 "$host_pid" 2>/dev/null; then
    echo "run.sh: FAIL: the host is no longer running" >&2
    status=1
    host_pid=""
else
    kill -TERM "$host_pid"
    for _ in $(seq 50); do kill -0 "$host_pid" 2>/dev/null || break; sleep 0.1; done
    if kill -0 "$host_pid" 2>/dev/null; then
        echo "run.sh: FAIL: the host did not exit within 5 s of SIGTERM" >&2
        status=1
    else
        wait "$host_pid"
        host_status=$?
        host_pid=""
        if [ "$host_status" != 0 ]; then
            echo "run.sh: FAIL: the host exited with status $host_status after SIGTERM" >&2
            status=1
        fi
    fi
fi

if [ "$status" != 0 ] || [ "$verbose" = 1 ]; then
    echo "----- host log ($work/host.log) -----"
    tail -n 200 "$work/host.log"
fi
if [ "$status" = 0 ]; then
    echo "run.sh: all API tests passed (${modules[*]})"
else
    echo "run.sh: API tests FAILED" >&2
fi
exit "$status"
