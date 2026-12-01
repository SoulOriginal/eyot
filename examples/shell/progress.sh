#!/bin/sh
# SPDX-License-Identifier: MIT
#
# A long process with progress, through eyotctl.
#
# Needs: eyotctl (installed with Eyot). Works in any POSIX shell.
# Try:   sh progress.sh            (STEPS and DELAY change the simulated work)
#
# The activity has a stable id with our own prefix, so running the script
# twice simply replaces it. eyotctl stores a token for the id, so every
# "update" (a new process each time) may change the activity.

id=example.progress
steps=${STEPS:-20}
delay=${DELAY:-0.5}

# Carry on without the island: eyotctl exits with 3 when it is not available.
island() {
    eyotctl "$@" >/dev/null || [ $? -eq 3 ]
}

# Whatever happens, end the activity: a cross when interrupted.
finish() {
    rc=$?
    trap - EXIT INT TERM
    if [ "$rc" -eq 0 ]; then
        island end "$id" --status success --subtitle "All $steps files copied" --dismiss-after 3
    else
        island end "$id" --status cancelled --subtitle "Stopped" --dismiss-after 3
    fi
    exit "$rc"
}
trap finish EXIT
trap 'exit 130' INT TERM

island show --id "$id" --kind progress --title "Copying photos" \
    --subtitle "Preparing" --icon folder-pictures --progress 0

i=0
while [ "$i" -lt "$steps" ]; do
    sleep "$delay"          # the real work would go here
    i=$((i + 1))
    island update "$id" --progress "$((i * 100 / steps))%" --subtitle "File $i of $steps"
done
echo "done"
