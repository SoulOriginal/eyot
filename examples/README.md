<!-- SPDX-License-Identifier: MIT -->
# Eyot examples

Small, complete programs that put their own content into the Eyot island through its D-Bus API
([docs/api.md](../docs/api.md)). They are MIT-licensed: copy them into your own project, whatever
its licence.

| Scenario | Shell with `eyotctl` | Shell with `gdbus` | Python |
|---|---|---|---|
| A long process with progress | [shell/progress.sh](shell/progress.sh) | [shell/gdbus-progress.sh](shell/gdbus-progress.sh) | [python/progress.py](python/progress.py) |
| A question with buttons, waiting for the answer | [shell/question.sh](shell/question.sh) | none (see below) | [python/question.py](python/question.py) |
| A short heads-up that leaves by itself | [shell/flash.sh](shell/flash.sh) | [shell/gdbus-flash.sh](shell/gdbus-flash.sh) | [python/flash.py](python/flash.py) |

## What they need

- Shell with `eyotctl`: `eyotctl`, which is installed together with Eyot. Any POSIX shell
  (sh, bash, zsh, dash).
- Shell with `gdbus`: `gdbus` from GLib, present on most Linux desktops. Any POSIX shell.
- Python: Python 3 and PyGObject (GLib's Gio bindings): package `python-gobject` on Arch and
  Manjaro, `python3-gi` on Debian and Ubuntu, `python3-gobject` on Fedora and openSUSE. The
  scripts share the tiny client in [python/island.py](python/island.py); run them from that
  directory, or copy `island.py` next to your script.

Run any of them while Eyot is installed; the island starts by itself on the first call (D-Bus
activation). Without the island, the scripts say so and carry on with their work.

`STEPS` and `DELAY` in the environment shorten the simulated work of the progress examples, for
example `STEPS=5 DELAY=0.2 sh shell/progress.sh`.

## Things they show

- Stable ids with your own prefix (`example.progress`): running a script twice replaces its
  activity instead of adding a second one.
- Always end what you start, with a status: the progress examples end with `success`, or with
  `cancelled` when they are interrupted.
- Tokens for separate processes. Every `eyotctl` or `gdbus` call is a new D-Bus connection.
  `eyotctl` stores a token for each activity it creates, so later calls may change it; the
  `gdbus` example passes its own random token.
- One connection for signals. Button presses (`ActionInvoked`) and closing
  (`ActivityClosed`) are sent only to the activity's owner and token holders. A process that
  wants them has to stay connected: `eyotctl show --wait` does that for shell scripts, and the
  Python examples keep their connection open. `gdbus monitor` cannot see these signals, so there
  is no `gdbus` version of the question.
- `bound` in long-running programs: the Python examples set it, so their activity disappears
  if the script dies without ending it. `eyotctl` never sets it, since it exits right after each
  call.
- `mergeKey` for quickly changing values (flash examples): each new flash updates the one on
  screen instead of queueing behind it.
