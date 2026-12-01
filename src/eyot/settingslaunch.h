// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

namespace Eyot {

// `eyot --settings`: replaces this process with the settings window
// program, `eyot-settings` next to this executable (in a build tree: settings/eyot-settings;
// else from PATH). Extra arguments are passed
// on. Returns only on failure, with an exit status.
int execSettings(int argc, char **argv);

} // namespace Eyot
