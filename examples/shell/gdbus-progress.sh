#!/bin/sh
# SPDX-License-Identifier: MIT
#
# A long process with progress, with gdbus only (no eyotctl).
#
# Needs: gdbus (from GLib, installed on most systems). Works in bash, zsh
# and other POSIX shells.
# Try:   sh gdbus-progress.sh
#
# Inside a{sv} every value is a GVariant in angle brackets. Every gdbus call is
# a new D-Bus connection, so the activity carries a token: a random secret
# that lets the later calls change it. The token is kept in a private file,
# so that running the script again (while the last run's activity is still
# on screen) replaces that activity instead of failing with NotOwner.

eyot1() {
    method=$1
    shift
    gdbus call --session --dest io.github.eyotisland.Eyot \
        --object-path /io/github/eyotisland/Eyot \
        --method "io.github.eyotisland.Eyot1.$method" "$@" >/dev/null
}

id=example.gdbus
steps=${STEPS:-10}
delay=${DELAY:-0.5}
token_file=${XDG_RUNTIME_DIR:-$HOME}/eyot-example-gdbus.token
token=$(cat "$token_file" 2>/dev/null)
if [ -z "$token" ]; then
    token=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
    (umask 077 && printf '%s\n' "$token" > "$token_file")
fi

if ! eyot1 Show "$id" "{'kind': <'progress'>, 'title': <'Rendering video'>,
        'icon': <'video-x-generic'>, 'progress': <0.0>, 'token': <'$token'>}"; then
    echo "could not show the activity (see above); rendering without it" >&2
fi

i=0
while [ "$i" -lt "$steps" ]; do
    sleep "$delay"
    i=$((i + 1))
    fraction=$(LC_ALL=C awk -v i="$i" -v n="$steps" 'BEGIN { printf "%.3f", i / n }')
    eyot1 Update "$id" "{'progress': <$fraction>, 'subtitle': <'Frame block $i of $steps'>,
        'token': <'$token'>}" 2>/dev/null
done

eyot1 End "$id" "{'status': <'success'>, 'dismissAfter': <3.0>, 'token': <'$token'>}" 2>/dev/null
echo "done"
