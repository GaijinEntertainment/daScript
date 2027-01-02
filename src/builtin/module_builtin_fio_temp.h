#pragma once

#include <filesystem>
#include <random>

namespace das {
    std::filesystem::path create_temp_path (
        const char * prefix, const char * ext, bool directory,
        std::mt19937 & gen, std::error_code & ec );
}
