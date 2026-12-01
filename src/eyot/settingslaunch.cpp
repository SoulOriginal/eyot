// SPDX-License-Identifier: GPL-3.0-or-later
#include "settingslaunch.h"

#include <cerrno>
#include <climits>
#include <cstdio>
#include <cstring>
#include <string>
#include <unistd.h>
#include <vector>

namespace Eyot {

int execSettings(int argc, char **argv)
{
    static const char kName[] = EYOT_HOST_BINARY "-settings";
    std::vector<char *> args;
    args.push_back(const_cast<char *>(kName));
    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--settings") != 0)
            args.push_back(argv[i]);
    }
    args.push_back(nullptr);

    char self[PATH_MAX];
    const ssize_t n = readlink("/proc/self/exe", self, sizeof self - 1);
    if (n > 0) {
        self[n] = '\0';
        const std::string self_s(self);
        const std::string dir = self_s.substr(0, self_s.rfind('/') + 1);
        // Installed: next to this executable; build tree: in the settings/ subdirectory.
        execv((dir + kName).c_str(), args.data());
        execv((dir + "settings/" + kName).c_str(), args.data());
    }
    execvp(kName, args.data());
    std::fprintf(stderr, EYOT_HOST_BINARY ": cannot start %s: %s\n", kName, std::strerror(errno));
    return 1;
}

} // namespace Eyot
