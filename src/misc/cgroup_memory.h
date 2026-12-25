#pragma once

#include "job_que_cpu_budget.h"

#include <string.h>

namespace das {
namespace detail {

// the number after `key` at the start of a line; 0 = no such line
inline long long read_keyed_ll ( const std::string & path, const char * key ) {
    FILE * f = fopen(path.c_str(), "r");
    if ( !f ) return 0;
    char line[256];
    size_t length = strlen(key);
    long long value = 0;
    while ( fgets(line, sizeof(line), f) ) {
        if ( strncmp(line, key, length)==0 ) {
            value = atoll(line + length);
            break;
        }
    }
    fclose(f);
    return value;
}

// 0 = no limit; a limit all used up leaves 1
inline long long cgroup_dir_available ( const std::string & dir, const char * limitFile, const char * usedFile, const char * cacheKey ) {
    long long limit = read_cgroup_ll(dir + limitFile);
    if ( limit <= 0 ) return 0;
    long long used = read_cgroup_ll(dir + usedFile) - read_keyed_ll(dir + "/memory.stat", cacheKey);
    if ( used <= 0 ) return limit;
    return used < limit ? limit - used : 1;
}

// src/misc/ARCHITECTURE.md#available-memory
inline long long cgroup_available_memory ( const std::string & cgroupRoot, const std::string & selfCgroup, long long available ) {
    auto take = [&]( long long left ) { if ( left > 0 && left < available ) available = left; };
    std::string v2 = self_cgroup_path(selfCgroup, "");
    if ( !v2.empty() ) {
        each_cgroup_dir(cgroupRoot, v2, [&]( const std::string & dir ) {
            take(cgroup_dir_available(dir, "/memory.max", "/memory.current", "inactive_file "));
        });
    }
    each_cgroup_dir(cgroupRoot + "/memory", self_cgroup_path(selfCgroup, "memory"), [&]( const std::string & dir ) {
        take(cgroup_dir_available(dir, "/memory.limit_in_bytes", "/memory.usage_in_bytes", "total_inactive_file "));
    });
    return available;
}

}
}
