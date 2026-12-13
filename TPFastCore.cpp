#include "TPFastCore.h"
#include <dirent.h>
#include <sys/stat.h>
#include <string>
static unsigned long long scan(const std::string &path) {
    struct stat st;
    if (lstat(path.c_str(), &st) != 0) return 0;
    if (S_ISREG(st.st_mode)) return (unsigned long long)st.st_size;
    if (!S_ISDIR(st.st_mode)) return 0;
    unsigned long long total = 0;
    DIR *dir = opendir(path.c_str());
    if (!dir) return 0;
    while (dirent *entry = readdir(dir)) {
        std::string name = entry->d_name;
        if (name == "." || name == "..") continue;
        total += scan(path + "/" + name);
    }
    closedir(dir);
    return total;
}
extern "C" unsigned long long TPFastDirectorySize(const char *path) {
    return path ? scan(path) : 0;
}
