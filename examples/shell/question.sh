#!/bin/sh
# SPDX-License-Identifier: MIT
#
# Ask a question with buttons and wait for the answer, through eyotctl.
#
# Needs: eyotctl (installed with Eyot). Works in any POSIX shell.
# Try:   sh question.sh
#
# "show --wait" prints the id, then one line with the outcome:
#   action ID      a button was pressed (the activity is still shown)
#   closed REASON  the activity left without an answer (expired, dismissed...)

id=example.question

output=$(eyotctl show --id "$id" --title "Deploy to staging?" \
    --subtitle "Build 1.4.2 passed all tests" --icon cloud-upload \
    --priority high --alert --timeout 2m \
    --action deploy:Deploy:cloud-upload --action later:Later --wait)
rc=$?
outcome=$(printf '%s\n' "$output" | tail -n 1)

case "$outcome" in
    "action deploy")
        echo "deploying"
        # The answer is in: replace the buttons with the result.
        eyotctl end "$id" --status success --subtitle "Deployment started" --dismiss-after 3
        ;;
    "action later")
        echo "postponed"
        eyotctl end "$id" --status cancelled --dismiss-after 0
        ;;
    "closed "*)
        echo "no answer (${outcome#closed })"
        ;;
    *)
        echo "the island is not available (exit status $rc)" >&2
        exit 1
        ;;
esac
