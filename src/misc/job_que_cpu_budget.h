#pragma once

#include <stdio.h>
#include <stdlib.h>
#include <string>
#include <initializer_list>

namespace das {
namespace detail {

// src/misc/ARCHITECTURE.md#cpu-budget
inline int cgroup_quota_lanes ( long long quota, long long period ) {
    if ( quota <= 0 || period <= 0 ) return 0;
    long long lanes = quota / period;
    return lanes < 1 ? 1 : int(lanes);
}

inline int cgroup_v2_cpu_max_lanes ( const std::string & path ) {
    FILE * f = fopen(path.c_str(), "r");
    if ( !f ) return 0;
    char quota[32] = {};
    long long period = 0;
    int got = fscanf(f, "%31s %lld", quota, &period);
    fclose(f);
    if ( got != 2 || std::string(quota) == "max" ) return 0;
    return cgroup_quota_lanes(atoll(quota), period);
}

inline long long read_cgroup_ll ( const std::string & path ) {
    FILE * f = fopen(path.c_str(), "r");
    if ( !f ) return 0;
    long long v = 0;
    int got = fscanf(f, "%lld", &v);
    fclose(f);
    return got == 1 ? v : 0;
}

inline int min_lanes ( int a, int b ) {
    if ( a <= 0 ) return b;
    if ( b <= 0 ) return a;
    return a < b ? a : b;
}

// the process's group in the v1 hierarchy of `controller`, or the v2 one for ""; empty = it names none
inline std::string self_cgroup_path ( const std::string & selfCgroup, const std::string & controller ) {
    FILE * f = fopen(selfCgroup.c_str(), "r");
    if ( !f ) return "";
    std::string path;
    char line[4096];
    while ( path.empty() && fgets(line, sizeof(line), f) ) {
        std::string s(line);
        while ( !s.empty() && (s.back() == '\n' || s.back() == '\r') ) s.pop_back();
        size_t first = s.find(':');
        size_t second = first == std::string::npos ? first : s.find(':', first + 1);
        if ( second == std::string::npos ) continue;
        std::string controllers = "," + s.substr(first + 1, second - first - 1) + ",";
        bool mine = controller.empty() ? s.compare(0, 3, "0::") == 0 : controllers.find("," + controller + ",") != std::string::npos;
        if ( mine ) path = s.substr(second + 1);
    }
    fclose(f);
    return path;
}

// the directory of `group` under the hierarchy's `mount`, then each one above it, `mount` last
template <typename Visit>
inline void each_cgroup_dir ( const std::string & mount, std::string group, Visit && visit ) {
    for ( ;; ) {
        while ( !group.empty() && group.back() == '/' ) group.pop_back();
        visit(mount + group);
        if ( group.empty() ) break;
        group.resize(group.rfind('/') + 1);
    }
}

// src/misc/ARCHITECTURE.md#cpu-budget
inline int cgroup_cpu_lanes ( const std::string & cgroupRoot, const std::string & selfCgroup ) {
    int lanes = 0;
    std::string v2 = self_cgroup_path(selfCgroup, "");
    if ( !v2.empty() ) {
        each_cgroup_dir(cgroupRoot, v2, [&]( const std::string & dir ) {
            lanes = min_lanes(lanes, cgroup_v2_cpu_max_lanes(dir + "/cpu.max"));
        });
    }
    if ( lanes ) return lanes;
    std::string v1 = self_cgroup_path(selfCgroup, "cpu");
    for ( const char * mount : { "/cpu", "/cpu,cpuacct" } ) {
        each_cgroup_dir(cgroupRoot + mount, v1, [&]( const std::string & dir ) {
            lanes = min_lanes(lanes, cgroup_quota_lanes(read_cgroup_ll(dir + "/cpu.cfs_quota_us"),
                read_cgroup_ll(dir + "/cpu.cfs_period_us")));
        });
    }
    return lanes;
}

inline int cpu_budget ( int online, int affinity, int cgroupLanes ) {
    int budget = min_lanes(min_lanes(online, affinity), cgroupLanes);
    return budget < 1 ? 1 : budget;
}

}
}
