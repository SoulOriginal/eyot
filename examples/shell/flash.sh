#!/bin/sh
# SPDX-License-Identifier: MIT
#
# Short heads-ups that leave by themselves, through eyotctl.
#
# Needs: eyotctl (installed with Eyot). Works in any POSIX shell.
# Try:   sh flash.sh

# A one-off confirmation, for example after copying something.
eyotctl flash --icon edit-copy --title "Copied to clipboard" --duration 1.5 >/dev/null

# A level that changes quickly: with the same mergeKey every flash updates the
# one on screen instead of queueing a new one.
for level in 40 45 50 55 60; do
    printf '{"mergeKey": "example.level", "icon": "audio-volume-medium", "title": "Volume", "progress": %s}\n' \
        "0.$level" | eyotctl flash --json - --duration 1.5 >/dev/null
    sleep "${DELAY:-0.2}"
done
