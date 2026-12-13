#include "TPFastCore.h"
#include <filesystem>
#include <system_error>
extern "C" unsigned long long TPFastDirectorySize(const char *path) {
    if (!path) return 0;
    std::error_code ec;
    std::filesystem::path root(path);
    if (std::filesystem::is_regular_file(root, ec)) return (unsigned long long)std::filesystem::file_size(root, ec);
    unsigned long long total = 0;
    for (auto it = std::filesystem::recursive_directory_iterator(root, std::filesystem::directory_options::skip_permission_denied, ec);
         !ec && it != std::filesystem::recursive_directory_iterator(); it.increment(ec)) {
        if (it->is_regular_file(ec)) total += (unsigned long long)it->file_size(ec);
    }
    return total;
}
