#include "daScript/daScript.h"
#include "daScript/ast/ast_serializer.h"
#include "daScript/das_project_specific.h"
#include "daScript/misc/sysos.h"
#include "daScript/simulate/fs_file_info.h"

#include <cstdio>
#include <cstring>

using namespace das;

namespace {
    int failures = 0;

    void fail ( const string & what ) {
        failures ++;
        printf("FAILED: %s\n", what.c_str());
    }

    class HostContext : public Context {
    public:
        HostContext ( uint32_t stackSize ) : Context(stackSize) {}
        HostContext ( const Context & ctx, uint32_t category ) : Context(ctx, category) {}
        void to_out ( const LineInfo *, int level, const char * message ) override {
            if ( level >= LogLevel::warning ) {
                fail(string("logged: ") + (message ? message : ""));
            } else if ( message ) {
                printf("%s", message);
            }
        }
    };

    Context * newContext ( int stackSize ) {
        return new HostContext(uint32_t(stackSize));
    }

    Context * cloneContext ( Context * ctx, uint32_t category ) {
        return new HostContext(*ctx, category);
    }

    struct Mount {
        const char * alias;
        const char * name;
        string dir;
    };

    struct Script {
        const char * name;
        const char * text;
    };

    const char ENGINE[] = R"(
options gen2
module engine shared public

def clamp_index(values : array<auto(TT)>; index : int) : int {
    if (empty(values)) {
        panic("no values")
    }
    return index < 0 ? 0 : index >= length(values) ? length(values) - 1 : index
}
)";

    class Module_Engine : public Module {
    public:
        Module_Engine() : Module("engine") {
            compileBuiltinModule(this, "engine.das", (const unsigned char *) ENGINE, uint32_t(strlen(ENGINE)));
        }
    };

    const Script SCRIPTS[] = {
        { "%game/common.das", R"(
options gen2
module common shared public

require daslib/strings_boost
require math

struct Unit {
    name : string
    hp : int
}

def damage(var unit : Unit; amount : int) {
    if (amount < 0) {
        panic("negative damage")
    }
    unit.hp = max(unit.hp - amount, 0)
}

def describe(units : array<Unit>) : string {
    return join([for (u in units); "{u.name}:{u.hp}"], ",")
}
)" },
        { "%game/battle.das", R"(
options gen2
require game/common
require engine
require math

[export]
def run() : bool {
    var units : array<Unit>
    for (i in range(40)) {
        units |> push(Unit(name = "u{i}", hp = i * 10))
    }
    var sum = 0
    for (u in units) {
        damage(u, 25)
        sum += u.hp
    }
    var byName : table<string; int>
    for (u in units) {
        byName |> insert(u.name, u.hp)
    }
    let v = normalize(float3(3.0, 0.0, 4.0))
    units |> resize(3)
    return sum == 6845 && length(byName) == 40 && clamp_index(units, 7) == 2 && abs(v.x - 0.6) < 0.001 && describe(units) == "u0:0,u1:0,u2:0"
}
)" },
        { "%game/panic.das", R"(
options gen2
require game/common

def private hit(var unit : Unit; amounts : array<int>) {
    amounts |> each_amount() $(a) {
        damage(unit, a)
    }
}

def private each_amount(amounts : array<int>; blk : block<(a : int) : void>) {
    for (a in amounts) {
        invoke(blk, a)
    }
}

[export]
def run() : bool {
    var caught = 0
    for (i in range(100)) {
        var unit = Unit(name = "target", hp = 10)
        try {
            hit(unit, [1, 2, -1, 4])
        } recover {
            caught += unit.hp
        }
    }
    return caught == 700
}
)" },
        { "%game/files.das", R"(
options gen2
require daslib/fio

[export]
def run() : bool {
    return !stat("/no_das_root/x.das").is_valid
}
)" },
        { "%game/broken.das", R"(
options gen2
module broken shared public

def answer() : int {
    return "text"
}
)" },
        { "%game/requires_broken.das", R"(
options gen2
require game/broken
)" },
        { "%game/circle.das", R"(
options gen2
module circle shared public
require game/circle_back
)" },
        { "%game/circle_back.das", R"(
options gen2
module circle_back shared public
require game/circle
)" },
    };

    int liveAccesses = 0;

    class VirtualFileAccess : public FileAccess {
    public:
        ~VirtualFileAccess() override { liveAccesses --; }
        VirtualFileAccess ( const string & root ) {
            liveAccesses ++;
            mounts.push_back({"daslib", "%daslib", root + "/daslib"});
            mounts.push_back({"asm", "%dasAsm", root + "/modules/dasAsm/asm"});
            mounts.push_back({"game", "%game", ""});
        }
        ModuleInfo getModuleInfo ( const string & req, const string & ) const override {
            string path = req;
            for ( auto & ch : path ) {
                if ( ch == '.' ) ch = '/';
            }
            auto last = path.find_last_of('/');
            ModuleInfo info;
            info.moduleName = last == string::npos ? path : path.substr(last + 1);
            info.fileName = path + ".das";
            for ( const auto & mount : mounts ) {
                string prefix = string(mount.alias) + "/";
                if ( path.compare(0, prefix.size(), prefix) == 0 ) {
                    info.fileName = string(mount.name) + "/" + path.substr(prefix.size()) + ".das";
                    info.importName = info.moduleName;
                }
            }
            return info;
        }
    protected:
        FileInfo * getNewFileInfo ( const string & fileName ) override {
            for ( const auto & script : SCRIPTS ) {
                if ( fileName == script.name ) {
                    return setFileInfo(fileName, make_unique<TextFileInfo>(script.text, uint32_t(strlen(script.text)), false));
                }
            }
            for ( const auto & mount : mounts ) {
                string prefix = string(mount.name) + "/";
                if ( !mount.dir.empty() && fileName.compare(0, prefix.size(), prefix) == 0 ) {
                    if ( auto info = readFile(fileName, mount.dir + "/" + fileName.substr(prefix.size())) ) return info;
                }
            }
            fail("no file " + fileName);
            return nullptr;
        }
    private:
        FileInfo * readFile ( const string & fileName, const string & path ) {
            FILE * f = fopen(path.c_str(), "rb");
            if ( !f ) return nullptr;
            fseek(f, 0, SEEK_END);
            auto size = uint32_t(ftell(f));
            fseek(f, 0, SEEK_SET);
            auto text = (char *) das_aligned_alloc16(size + 1);
            auto got = uint32_t(fread(text, 1, size, f));
            fclose(f);
            text[got] = 0;
            return setFileInfo(fileName, make_unique<TextFileInfo>(text, got, true));
        }
        vector<Mount> mounts;
    };

    enum class Mode { interpreter, jit, savedJit };

    const char * modeName ( Mode mode ) {
        switch ( mode ) {
            case Mode::interpreter: return " (interpreter)";
            case Mode::jit:         return " (jit)";
            default:                return " (saved jit)";
        }
    }

    CodeOfPolicies hostPolicies ( Mode mode ) {
        CodeOfPolicies policies;
        policies.aot = false;
        policies.fail_on_lack_of_aot_export = true;
        policies.no_global_variables = true;
        policies.no_aliasing = true;
        policies.very_safe_context = true;
        policies.strict_unsafe_delete = true;
        policies.threadlock_context = true;
        policies.stack = 4096;
        policies.max_heap_allocated = 20ull << 20;
        policies.max_string_heap_allocated = 20ull << 20;
        if ( mode != Mode::interpreter ) {
            policies.jit_enabled = true;
            policies.jit_self = true;
            policies.jit_dll_mode = mode == Mode::savedJit;
            policies.jit_output_path = "virtual_host_jit";
            policies.macro_context_collect = true;
            policies.jit_driver = "%dasAsm/just_in_time_x64_asm.das";
        }
        return policies;
    }

    struct StreamStorage : SerializationStorage {
        vector<uint8_t> stream;
        size_t streamPos = 0;
        size_t writingSize () const override { return stream.size(); }
        void write ( const void * data, size_t size ) override {
            auto bytes = (const uint8_t *) data;
            stream.insert(stream.end(), bytes, bytes + size);
        }
        bool readOverflow ( void * data, size_t size ) override {
            auto to = (uint8_t *) data;
            while ( size ) {
                if ( bufferPos == buffer.size() ) {
                    size_t window = min(size_t(64), stream.size() - streamPos);
                    if ( !window ) return false;
                    buffer.assign(stream.begin() + streamPos, stream.begin() + streamPos + window);
                    streamPos += window;
                    bufferPos = 0;
                }
                size_t part = min(size, buffer.size() - bufferPos);
                memcpy(to, buffer.data() + bufferPos, part);
                bufferPos += part;
                to += part;
                size -= part;
            }
            return true;
        }
    };

    void runFromStream ( const string & root, const char * name ) {
        string title = string(name) + " (from a stream)";
        gc_guard guard;
        TextWriter logs;
        ModuleGroup group;
        auto access = make_smart<VirtualFileAccess>(root);
        auto program = compileDaScript(name, access, logs, group, hostPolicies(Mode::interpreter));
        if ( program->failed() ) return fail(title + " does not compile\n" + logs.str());
        StreamStorage storage;
        {
            AstSerializer writer(&storage, true);
            program->serialize(writer);
        }
        AstSerializer reader(&storage, false);
        ModuleGroup readGroup;
        reader.thisModuleGroup = &readGroup;
        auto read = make_smart<Program>();
        if ( !reader.serializeScript(read) ) return fail(title + " is not read back");
        read->thisModuleGroup = &readGroup;
        {
            HostContext ctx(read->getContextStackSize());
            if ( !read->simulate(ctx, logs) ) {
                fail(title + " does not simulate\n" + logs.str());
            } else {
                auto fn = ctx.findFunction("run");
                if ( fn && cast<bool>::to(ctx.evalWithCatch(fn, nullptr)) && !ctx.getException() ) printf("passed: %s\n", title.c_str());
                else fail(title + " answers false");
            }
        }
        read.reset();
        readGroup.reset();
        reader.moduleLibrary = nullptr;
    }

    void reportFailedScript ( const string & root, const char * name, const char * errorFile ) {
        string title = string(name) + " (errors)";
        int before = liveAccesses;
        TextWriter logs;
        ModuleGroup group;
        FileAccessPtr access = make_smart<VirtualFileAccess>(root);
        auto program = compileDaScript(name, access, logs, group, hostPolicies(Mode::interpreter));
        access.reset();
        if ( !program->failed() ) return fail(title + " compiles");
        if ( liveAccesses != before + 1 ) return fail(title + ": the failed program does not hold the files of its errors");
        TextWriter report;
        for ( auto & err : program->errors ) {
            report << reportError(err.at, err.what, err.extra, err.fixme, err.cerr);
        }
        if ( report.str().find(errorFile) == string::npos ) return fail(title + " do not name " + errorFile + "\n" + report.str());
        printf("passed: %s\n", title.c_str());
    }

    void runScript ( const string & root, const char * name, Mode mode ) {
        string title = string(name) + modeName(mode);
        TextWriter logs;
        ModuleGroup group;
        auto access = make_smart<VirtualFileAccess>(root);
        auto program = compileDaScript(name, access, logs, group, hostPolicies(mode));
        if ( program->failed() ) {
            for ( auto & err : program->errors ) {
                logs << reportError(err.at, err.what, err.extra, err.fixme, err.cerr);
            }
            return fail(title + " does not compile\n" + logs.str());
        }
        HostContext ctx(program->getContextStackSize());
        if ( !program->simulate(ctx, logs) ) {
            for ( auto & err : program->errors ) {
                logs << reportError(err.at, err.what, err.extra, err.fixme, err.cerr);
            }
            return fail(title + " does not simulate\n" + logs.str());
        }
        auto fn = ctx.findFunction("run");
        if ( !fn ) return fail(title + " has no function run");
        if ( (mode != Mode::interpreter) != (fn->code && fn->code->rtti_node_isJit()) ) return fail(title + " runs in the wrong mode\n" + logs.str());
        bool passed = cast<bool>::to(ctx.evalWithCatch(fn, nullptr));
        if ( auto ex = ctx.getException() ) return fail(title + " panics: " + ex);
        if ( !passed ) return fail(title + " answers false");
        printf("passed: %s\n", title.c_str());
    }
}

int main ( int argc, char ** argv ) {
    if ( argc != 2 ) {
        printf("usage: virtual_host <daslang root>\n");
        return 2;
    }
    set_project_specific_ctx_callbacks(newContext, cloneContext);
    setDasRoot("/no_das_root");
    NEED_ALL_DEFAULT_MODULES;
    new Module_Engine();
    Module::Initialize();
    for ( const char * name : { "%game/battle.das", "%game/panic.das", "%game/files.das" } ) {
        runScript(argv[1], name, Mode::interpreter);
#if defined(DAS_ARCH_X64) && !defined(DAS_NO_FILEIO)
        runScript(argv[1], name, Mode::jit);
        runScript(argv[1], name, Mode::savedJit);
        runScript(argv[1], name, Mode::savedJit);
#endif
    }
    runFromStream(argv[1], "%game/battle.das");
    reportFailedScript(argv[1], "%game/requires_broken.das", "%game/broken.das");
    reportFailedScript(argv[1], "%game/circle.das", "%game/circle_back.das");
    FsFileAccess disk;
    if ( disk.getFileInfo("/no_das_root/x.das") ) fail("a file on no disk opens");
    Module::Shutdown();
    return failures ? 1 : 0;
}
