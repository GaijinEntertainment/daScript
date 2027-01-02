#include "daScript/daScript.h"
#include "daScript/misc/sysos.h"
#include "daScript/simulate/aot_builtin_fio.h"

#include <chrono>
#include <cstdio>
#include <string>
#include <thread>

#ifdef _WIN32
#include <windows.h>
#else
#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>
#endif

using namespace das;

static void tick () {
    std::this_thread::sleep_for(std::chrono::milliseconds(10));
}

static int child ( const char * ready, const char * release ) {
    int inherited = 0;
#ifndef _WIN32
    // the parent's descriptors take the lowest free numbers, and 200
    for ( int fd = 3; fd < 1024; ++fd ) {
        if ( fcntl(fd, F_GETFD) != -1 ) ++inherited;
    }
#endif
    if ( fgetc(stdin) != EOF ) return 3;
    FILE * report = das_fopen_utf8(ready, "w");
    if ( !report ) return 4;
    fprintf(report, "%d\n", inherited);
    fclose(report);
    auto deadline = std::chrono::steady_clock::now()
        + std::chrono::seconds(10);
    while ( std::chrono::steady_clock::now() < deadline ) {
        if ( FILE * done = das_fopen_utf8(release, "r") ) {
            fclose(done);
            return 0;
        }
        tick();
    }
    return 5;
}

static bool check ( bool passed, const char * message ) {
    if ( !passed ) fprintf(stderr, "%s\n", message);
    return passed;
}

static bool test ( char * exe ) {
#ifdef _WIN32
    auto pid = GetCurrentProcessId();
#else
    auto pid = getpid();
#endif
    std::string prefix = "spawn-inheritance-" + std::to_string(pid);
    std::string path = prefix + ".file";
    std::string ready = prefix + ".ready";
    std::string release = prefix + ".release";
    FILE * file = das_fopen_utf8(path.c_str(), "w+");
    if ( !check(file != nullptr, "open parent file") ) return false;
#ifndef _WIN32
    int high = fcntl(fileno(file), F_DUPFD, 200);
    if ( !check(high >= 200, "duplicate parent descriptor") ) {
        fclose(file);
        das_remove_utf8(path.c_str());
        return false;
    }
    bool passed = check(flock(fileno(file), LOCK_EX | LOCK_NB) == 0,
        "lock parent file");
#else
    bool passed = true;
#endif
    Context context(4096);
    char * args[] = { exe, (char *)"--child", &ready[0], &release[0] };
    Array argv = {};
    argv.data = reinterpret_cast<char *>(args);
    argv.size = argv.capacity = 4;
    Array env = {};
    auto process = builtin_spawn_process(argv, "", env, &context, nullptr);
    passed &= check(process != nullptr, "spawn child");
    int inherited = -1;
    auto deadline = std::chrono::steady_clock::now()
        + std::chrono::seconds(10);
    while ( process && std::chrono::steady_clock::now() < deadline ) {
        if ( FILE * report = das_fopen_utf8(ready.c_str(), "r") ) {
            int read = fscanf(report, "%d", &inherited);
            fclose(report);
            if ( read == 1 ) break;
        }
        tick();
    }
    passed &= check(inherited == 0, "child inherits no extra descriptors");
    if ( process ) {
        passed &= check(builtin_process_poll(process, &context, nullptr)
            == (-2147483647 - 1), "child stays alive until released");
    }
    fclose(file);
#ifndef _WIN32
    close(high);
    FILE * probe = das_fopen_utf8(path.c_str(), "r+");
    passed &= check(probe != nullptr, "reopen parent file");
    if ( probe ) {
        passed &= check(flock(fileno(probe), LOCK_EX | LOCK_NB) == 0,
            "child does not retain parent lock");
        fclose(probe);
    }
#endif
    passed &= check(das_remove_utf8(path.c_str()),
        "remove parent file while child runs");
    FILE * done = das_fopen_utf8(release.c_str(), "w");
    passed &= check(done != nullptr, "release child");
    if ( done ) fclose(done);
    if ( process ) {
        passed &= check(builtin_process_wait(process, 5.0f, &context, nullptr)
            == 0, "child exits normally");
        builtin_close_process(process, &context, nullptr);
    }
    das_remove_utf8(path.c_str());
    das_remove_utf8(ready.c_str());
    das_remove_utf8(release.c_str());
    return passed;
}

int main ( int argc, char ** argv ) {
    if ( argc == 4 && std::string(argv[1]) == "--child" ) {
        return child(argv[2], argv[3]);
    }
    NEED_ALL_DEFAULT_MODULES;
    Module::Initialize();
    bool passed = test(argv[0]);
    Module::Shutdown();
    return passed ? 0 : 1;
}
