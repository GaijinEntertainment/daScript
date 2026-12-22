#pragma once

namespace das {

    void callCompilationCallback(const string & moduleName, const string & fileName, const string & status);

    struct CompilationCallbackGuard {
        CompilationCallbackGuard(const string & _moduleName, const string & _fileName, const string & _prefix = "compilation")
        : moduleName(_moduleName), fileName(_fileName), prefix(_prefix) {
            callCompilationCallback(moduleName, fileName, prefix + " start");
        }
        CompilationCallbackGuard(const CompilationCallbackGuard &) = delete;
        CompilationCallbackGuard & operator = (const CompilationCallbackGuard &) = delete;
        CompilationCallbackGuard(CompilationCallbackGuard &&) = delete;
        CompilationCallbackGuard & operator = (CompilationCallbackGuard &&) = delete;
        ~CompilationCallbackGuard() {
            callCompilationCallback(moduleName, fileName, prefix + " end");
        }
        string moduleName;
        string fileName;
        string prefix;
    };

    vector<RequireRecord> getAllRequire ( FileInfo * fi, string & modName, vector<FileInfo *> & chain, const FileAccessPtr & access,
        bool * visibleEverywhere = nullptr );
    ProgramPtr parseDaScriptEx ( const string & fileName, const string & moduleName, const FileAccessPtr & access,
        TextWriter & logs, ModuleGroup & libGroup, bool exportAll, bool isDep, CodeOfPolicies policies, bool inferAfterParse,
        const ModuleCacheStream & stream = ModuleCacheStream(), const ProgramPtr & prepared = nullptr,
        bool deferNestingMacroModule = false );
    bool aotModuleHasName ( ProgramPtr program, const ModuleInfo & mod );
    bool canShareModule ( ProgramPtr program );
    void addNewModules ( ModuleGroup & libGroup, ProgramPtr program );
    void recordCompiledModule ( AstSerializer * write, const FileAccessPtr & access, const string & fileName,
        const ProgramPtr & program, Module * module );
    bool isBuiltinModulePresent ( const string & name );
    bool isPlainIdentifier ( const string & name );
}
