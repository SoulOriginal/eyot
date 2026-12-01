#!/bin/sh
# SPDX-License-Identifier: MIT
#
# A short heads-up with gdbus only (no eyotctl).
#
# Needs: gdbus (from GLib). Works in bash, zsh and other POSIX shells.
# Try:   sh gdbus-flash.sh

gdbus call --session --dest io.github.eyotisland.Eyot \
    --object-path /io/github/eyotisland/Eyot \
    --method io.github.eyotisland.Eyot1.Flash \
    "{'icon': <'network-wireless'>, 'title': <'Connected'>, 'subtitle': <'Home network'>,
      'duration': <2.0>}"
