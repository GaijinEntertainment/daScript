#include <doctest/doctest.h>
#include <cstring>
#include "daScript/daScript.h"
#include "daScript/ast/ast_hot_reload.h"

using namespace das;

namespace {
    const char * EVENTS = "hot_reload_probe/hr_probe_events.das";
    const char * COMMON = "hot_reload_probe/hr_probe_common.das";
    const char * USER = "hot_reload_probe/hr_probe_user.das";
    const char * LONER = "hot_reload_probe/hr_probe_loner.das";

    class VersionedFileAccess : public FsFileAccess {
    public:
        void setSource ( const string & fileName, const string & text ) {
            texts.push_back(make_unique<string>(text));
            auto & kept = *texts.back();
            setFileInfo(fileName, make_unique<TextFileInfo>(kept.c_str(), uint32_t(kept.size()), false));
            versions[fileName] ++;
        }
        int64_t getFileMtime ( const string & fileName ) const override {
            auto it = versions.find(fileName);
            return it == versions.end() ? -1 : it->second;
        }
        int64_t getFileSize ( const string & fileName ) const override {
            return getFileMtime(fileName) < 0 ? -1 : 1;
        }
        das_safe_map<string, int64_t> versions;
        vector<unique_ptr<string>> texts;
    };

    string eventsSource ( int version ) {
        return "options gen2\nmodule hr_probe_events shared public\n\n"
            "struct ProbeEvent {\n    id : int\n}\n\n"
            "def probe_version() : int {\n    return " + to_string(version) + "\n}\n";
    }

    void setupProject ( VersionedFileAccess & access ) {
        access.setSource(EVENTS, eventsSource(1));
        access.setSource(COMMON, "options gen2\nmodule hr_probe_common shared public\n\nrequire hr_probe_events public\n\n"
            "def probe_id(e : ProbeEvent) : int {\n    return e.id + probe_version()\n}\n");
        access.setSource(USER, "options gen2\n\nrequire hr_probe_common\n\n"
            "[export]\ndef main() : int {\n    return probe_id(ProbeEvent(id = 10))\n}\n");
        access.setSource(LONER, "options gen2\n\n[export]\ndef main() : int {\n    return 1\n}\n");
    }

    int compileAndRun ( const FileAccessPtr & access, HotReload & reload, const string & script ) {
        TextWriter tout;
        ModuleGroup group;
        auto program = compileDaScript(script, access, tout, group);
        reload.add(script, group, access);
        REQUIRE(program);
        INFO(tout.str());
        REQUIRE(!program->failed());
        Context ctx(program->getContextStackSize());
        REQUIRE(program->simulate(ctx, tout));
        auto fnMain = ctx.findFunction("main");
        REQUIRE(fnMain);
        return cast<int32_t>::to(ctx.evalWithCatch(fnMain, nullptr));
    }

    bool contains ( const vector<string> & names, const char * name ) {
        return find(names.begin(), names.end(), string(name)) != names.end();
    }

    void evictProbe () {
        das_set<string> files;
        files.insert(EVENTS);
        Module::ClearSharedModules(files);
    }

    bool isShared ( const char * name ) {
        return Module::requireEx(name, true) != nullptr;
    }
}

TEST_CASE("hot reload returns the scripts that require an edited shared module and evicts it") {
    auto access = make_smart<VersionedFileAccess>();
    setupProject(*access);
    HotReload reload;
    CHECK(compileAndRun(access, reload, USER) == 11);
    CHECK(compileAndRun(access, reload, LONER) == 1);
    auto files = reload.files();
    CHECK(contains(files, EVENTS));
    CHECK(contains(files, COMMON));
    CHECK(reload.reload(access).empty());
    CHECK(isShared("hr_probe_events"));

    access->setSource(EVENTS, eventsSource(2));
    auto scripts = reload.reload(access);
    REQUIRE(scripts.size() == 1);
    CHECK(scripts[0] == USER);
    CHECK(!isShared("hr_probe_events"));
    CHECK(!isShared("hr_probe_common"));
    for ( auto & script : scripts ) {
        CHECK(compileAndRun(access, reload, script) == 12);
    }
    CHECK(reload.reload(access).empty());
    evictProbe();
}

TEST_CASE("hot reload returns only the script whose own file changed, and evicts nothing") {
    auto access = make_smart<VersionedFileAccess>();
    setupProject(*access);
    HotReload reload;
    CHECK(compileAndRun(access, reload, USER) == 11);
    CHECK(compileAndRun(access, reload, LONER) == 1);
    access->setSource(LONER, "options gen2\n\n[export]\ndef main() : int {\n    return 2\n}\n");
    auto scripts = reload.reload(access);
    REQUIRE(scripts.size() == 1);
    CHECK(scripts[0] == LONER);
    CHECK(isShared("hr_probe_events"));
    CHECK(compileAndRun(access, reload, LONER) == 2);
    evictProbe();
}

TEST_CASE("hot reload of named files returns their scripts and evicts them even when nothing on disk moved") {
    auto access = make_smart<VersionedFileAccess>();
    setupProject(*access);
    HotReload reload;
    CHECK(compileAndRun(access, reload, USER) == 11);
    CHECK(compileAndRun(access, reload, LONER) == 1);
    auto scripts = reload.reload(access, {EVENTS});
    REQUIRE(scripts.size() == 1);
    CHECK(scripts[0] == USER);
    CHECK(!isShared("hr_probe_events"));
    CHECK(reload.reload(access).empty());
    CHECK(reload.reload(access, {"hot_reload_probe/not_watched.das"}).empty());
    scripts = reload.reload(access, {COMMON, LONER});
    REQUIRE(scripts.size() == 2);
    CHECK(contains(scripts, USER));
    CHECK(contains(scripts, LONER));
    CHECK(compileAndRun(access, reload, USER) == 11);
    evictProbe();
}
