#include "daScript/misc/platform.h"

#include "daScript/ast/ast.h"
#include "daScript/ast/dyn_modules.h"
#include "daScript/misc/sysos.h"
#include "daScript/misc/das_root.h"

#if !defined(DAS_NO_FILEIO)
#include <filesystem>
#endif
#include "ast_infer_type.h"
#include "daScript/ast/ast_serializer.h"
#include "daScript/ast/ast_expressions.h"
#include "ast_gc_report.h"
#include "ast_escape_analysis.h"
#include "daScript/ast/ast_cfg.h"
#include "ast_bound_check_elision.h"
#include "ast_compile_modules.h"
#include "ast_parse.h"
#include "daScript/misc/job_que.h"
#include "daScript/misc/das_common.h"
#include "daScript/simulate/simulate.h"
#include "daScript/simulate/aot_builtin.h"
#include "daScript/simulate/aot_builtin_string.h"
#include "daScript/simulate/aot_builtin_uriparser.h"
#include "daScript/misc/env_cfg.h"
#include "daScript/simulate/fs_file_info.h"
#include "daScript/das_project_specific.h"

#include "../parser/parser_state.h"

typedef void * yyscan_t;
union YYSTYPE;

#define YY_EXTRA_TYPE das::DasParserState *

#define YY_NO_UNISTD_H
#include "../parser/lex.yy.h"
#include "../parser/lex2.yy.h"
#include "devirtualize.h"

void das_yybegin(const char * str, uint32_t len, yyscan_t yyscanner);
int das_yyparse(yyscan_t yyscanner);

void das2_yybegin(const char * str, uint32_t len, yyscan_t yyscanner);
int das2_yyparse(yyscan_t yyscanner);

// get_file_access lives in the compiler lib: when given a pak it compiles the
// project-config .das (compileDaScript), so it must sit on the compiler side.
// The project-specific override stays in HAL (project_specific_file_info.cpp),
// reached here via get_project_specific_file_access().
DAS_CC_API das::smart_ptr<das::FileAccess> get_file_access( char * pak ) {
    if ( auto specific = das::get_project_specific_file_access() )
        return specific(pak);
#if !DAS_NO_FILEIO
    if ( pak && *pak ) {
        das::ModuleGroup dummyLibGroup;
        das::TextWriter tout;
        auto access = das::make_smart<das::FsFileAccess>();
        auto program = das::compileDaScript(pak, access, tout, dummyLibGroup);
        return das::make_smart<das::FsFileAccess>(pak, program);
    } else {
        return das::make_smart<das::FsFileAccess>();
    }
#else
    DAS_FATAL_ERROR(
        "daslang is configured with DAS_NO_FILEIO. However file access is not specified."
        "set_project_specific_fs_callbacks or link-time dependency needs to be specified."
    )
    return nullptr;
#endif
}

namespace das {

    static recursive_mutex g_commentReadersMutex;

    void applyPostRewriteMacros ( Program * program ) {
        program->library.foreach([&](Module * mod) -> bool {
            for ( const auto & pm : mod->postRewriteMacros ) {
                pm->apply(program, program->thisModule.get());
            }
            return true;
        }, "*");
    }

    void applyPostCompileMacros ( Program * program ) {
        // macro modules live in the global module list, not in program->library - the same
        // reason Program::lint reaches global lint macros through Module::foreach
        Module::foreach([&](Module * mod) -> bool {
            for ( const auto & pm : mod->postCompileMacros ) {
                pm->apply(program, program->thisModule.get());
            }
            return true;
        });
    }

    // defined in ast_module.cpp (runtime); appends a parsed builtin module's content
    bool appendBuiltinModuleContent ( Module * target, ProgramPtr program, const string & modName );

    bool compileBuiltinModule ( Module * module, const string & modName, const unsigned char * const str, unsigned int str_len ) {
        TextWriter issues;
        auto access = make_smart<FileAccess>();
        auto fileInfo = make_unique<TextFileInfo>((char *) str, uint32_t(str_len), false);
        access->setFileInfo(modName, das::move(fileInfo));
        ModuleGroup dummyLibGroup;
        auto program = parseDaScript(modName, "", access, issues, dummyLibGroup, true);
        module->ownFileInfo = access->letGoOfFileInfo(modName);
        DAS_ASSERTF(module->ownFileInfo,"something went wrong and FileInfo for builtin module can not be obtained");
        auto result = appendBuiltinModuleContent(module, program, modName);
        program->thisModule->module_gc_root->gc_dump_to_thread_root();
        return result;
    }

    bool isUtf8Text ( const char * src, uint32_t length ) {
        if ( length>=3  ) {
            auto usrc = (const uint8_t *)src;
            if ( usrc[0]==0xef && usrc[1]==0xbb && usrc[2]==0xbf) {
                return true;
            }
        }
        return false;
    }

    __forceinline bool isalphaE ( int ch ) {
        return (ch>='a' && ch<='z') || (ch>='A' && ch<='Z');
    }

    __forceinline bool isalnumE ( int ch ) {
        return (ch>='0' && ch<='9') || (ch>='a' && ch<='z') || (ch>='A' && ch<='Z');
    }

    __forceinline bool isspaceE ( int ch ) {
        return ch==' ' || (ch>='\t' && ch<='\r');
    }

    struct ChainGuard {
        ChainGuard ( vector<FileInfo *> & c, FileInfo * fi ) : chain(c) {
            chain.push_back(fi);
        }
        ~ChainGuard() {
            chain.pop_back();
        }
        vector<FileInfo *> & chain;
    };

    static void scanRequires ( FileInfo * fi, const FileAccessPtr & access, string& modName, vector<RequireRecord> & req, vector<FileInfo *> & chain, das_set<FileInfo *> & collected, bool * visibleEverywhere ) {
        ChainGuard guard(chain,fi);
        const char * src = nullptr;
        uint32_t length = 0;
        fi->getSourceAndLength(src, length);
        if ( isUtf8Text(src,length) ) { // skip utf8 byte order mark
            src += 3;
            length -= 3;
        }
        string incModName;
        const char * src_end = src + length;
        bool wb = true;
        char lastSig = 0;   // last significant (non-space) character — '(' means a following `module` is `with (module ...)`, not a declaration
        int32_t line = 1;
        while ( src < src_end ) {
            if ( src[0]=='\n' ) {
                line ++;
            }
            if ( src[0]=='"' ) {
                src ++;
                while ( src < src_end && src[0]!='"' ) {
                    if ( src[0]=='\n' )
                        line ++;
                    if ( src[0]=='\\' && src+1<src_end ) {
                        // Skip the escaped character so that \" inside a string literal does not terminate the string (likewise \\, \n, etc.).
                        if ( src[1]=='\n' ) line ++;
                        src += 2;
                    } else {
                        src ++;
                    }
                }
                if ( src < src_end ) src ++;
                wb = true;
                continue;
            } else if ( src[0]=='\'' ) {
                src ++;
                while ( src < src_end && src[0]!='\'' ) {
                    if ( src[0]=='\n' )
                        line ++;
                    if ( src[0]=='\\' && src+1<src_end ) {
                        if ( src[1]=='\n' ) line ++;
                        src += 2;
                    } else {
                        src ++;
                    }
                }
                if ( src < src_end ) src ++;
                wb = true;
                continue;
            } else if ( src[0]=='/' && src[1]=='/' ) {
                auto eol = (const char *) memchr(src, '\n', size_t(src_end - src));
                src = eol ? eol : src_end;
                if ( src < src_end && src[0]=='\n' )
                    line ++;
                src ++;
                wb = true;
                continue;
            } else if ( src[0]=='/' && src[1]=='*' ) {
                int depth = 0;
                while ( src < src_end ) {
                    if ( src[0]=='\n' )
                        line ++;
                    if ( src[0]=='/' && src[1]=='*' ) {
                        depth ++;
                        src += 2;
                    } else if ( src[0]=='*' && src[1]=='/' ) {
                        if ( --depth==0 ) break;
                        src += 2;
                    } else {
                        src ++;
                    }
                }
                src +=2;
                wb = true;
                continue;
            } else if (wb) {
                auto incInfo = fi;
                if ( access->parseCustomRequire(src, src_end, incInfo, access, req, chain) ) {
                    if ( incInfo != fi && incInfo ) {
                        if ( collected.find(incInfo)==collected.end() ) {
                            collected.insert(incInfo);
                            scanRequires(incInfo, access, incModName, req, chain, collected, nullptr);
                        }
                    }
                    continue;
                } else if ( ((src+8)<src_end) && (src[0]=='r' || src[0]=='i' || src[0]=='m') ) {   // need space for 'require ' || 'include '
                    bool isReq = memcmp(src, "require", 7)==0;
                    bool isInc = !isReq && (memcmp(src, "include", 7)==0);
                    bool isMod = !isReq && !isInc && (memcmp(src, "module", 6)==0);
                    if ( isReq || isInc ) {
                        src += 7;
                        if ( isspaceE(src[0]) || (isReq && src[0]=='[') ) {
                            while ( src < src_end && isspaceE(src[0]) ) {
                                src ++;
                            }
                            if ( src >= src_end ) {
                                continue;
                            }
                            // Optional require `require ?guard target`: parse the guard module name.
                            // When the guard module is unavailable, skip this require entirely (no
                            // dependency collected, no error). Only `require` is guarded, not `include`.
                            string reqGuard;
                            bool hasReqGuard = false;
                            if ( isReq && src[0]=='?' ) {
                                hasReqGuard = true;
                                src ++; // skip '?'
                                while ( src < src_end && (src[0]==' ' || src[0]=='\t') ) {
                                    src ++;
                                }
                                if ( src < src_end && src[0]=='!' ) {
                                    reqGuard += *src ++;
                                    while ( src < src_end && (src[0]==' ' || src[0]=='\t') ) {
                                        src ++;
                                    }
                                }
                                while ( src < src_end && (isalnumE(src[0]) || src[0]=='_' || src[0]=='/' || src[0]=='.' || src[0]=='%') ) {
                                    reqGuard += *src ++;
                                }
                                while ( src < src_end && (src[0]==' ' || src[0]=='\t') ) {
                                    src ++;
                                }
                                if ( src >= src_end ) {
                                    continue;
                                }
                            }
                            auto guardTaken = [&]() {
                                return !hasReqGuard || requireGuardAvailable(access, fi->name, reqGuard);
                            };
                            auto publicFollows = [&]() {
                                while ( src < src_end && isspaceE(src[0]) ) {    // the parser reads tokens: any whitespace before `public`
                                    src ++;
                                }
                                return src + 6 < src_end && memcmp(src, "public", 6) == 0;
                            };
                            if ( isReq && src[0]=='[' ) {
                                // src/ast/ARCHITECTURE_MODULE_SCAN.md#module-scan-manifest
                                src ++;
                                while ( src < src_end && isspaceE(src[0]) ) {    // the parser reads tokens, so a newline inside the brackets is nothing
                                    src ++;
                                }
                                string group;
                                while ( src < src_end && (isalnumE(src[0]) || src[0]=='_') ) {
                                    group += *src ++;
                                }
                                while ( src < src_end && isspaceE(src[0]) ) {
                                    src ++;
                                }
                                if ( src < src_end && src[0]==']' && !group.empty() && guardTaken() ) {
                                    src ++;
                                    bool isPublic = publicFollows();
                                    for ( const auto & member : getModuleGroupMembers(group) ) {
                                        if ( !requireGuardAvailable(access, fi->name, member.guard) ) continue;
                                        req.push_back({member.member, line, chain, isPublic});
                                    }
                                }
                                continue;
                            }
                            if ( src[0]=='_' || isalphaE(src[0]) || src[0] == '%' || src[0] == '.' || src[0]=='/' ) {
                                string mod;
                                mod += *src++;
                                while ( src < src_end && (isalnumE(src[0]) || src[0]=='_' || src[0]=='.' || src[0]=='/') ) {
                                    mod += *src ++;
                                }
                                if ( isReq ) {
                                    if ( !guardTaken() ) {
                                        continue;
                                    }
                                    bool isPublic = publicFollows();
                                    req.push_back({mod, line, chain, isPublic});
                                } else if ( isInc ) {
                                    string incFileName = access->getIncludeFileName(fi->name,mod);
                                    auto info = access->getFileInfo(incFileName);
                                    if ( info ) {
                                        if ( collected.find(info)==collected.end() ) {
                                            collected.insert(info);
                                            scanRequires(info, access, incModName, req, chain, collected, nullptr);
                                        }
                                    }
                                }
                                continue;
                            } else {
                                wb = true;
                                goto nextChar;
                            }
                        } else {
                            wb = false;
                            goto nextChar;
                        }
                    } else if ( isMod ) {
                        if ( lastSig=='(' ) { // `with (module foo)` resolution scope — not a module declaration
                            goto nextChar;
                        }
                        src += 6;
                        if ( isspaceE(src[0]) ) {
                            while ( src < src_end && isspaceE(src[0]) ) {
                                if ( src[0]=='\n' )
                                    line ++;
                                src ++;
                            }
                            if ( src >= src_end ) {
                                continue;
                            }
                            if ( src[0]=='_' || isalphaE(src[0]) ) {
                                string mod;
                                mod += *src++;
                                while ( src < src_end && (isalnumE(src[0]) || src[0]=='_') ) {
                                    mod += *src ++;
                                }
                                if ( !mod.empty() ) {
                                    modName = mod; // override default module name
                                }
                                // src/ast/ARCHITECTURE_COMPILE_MODULES.md#comment-readers
                                auto skipSpace = [&]() {
                                    while ( src < src_end && isspaceE(src[0]) ) {
                                        if ( src[0]=='\n' ) line ++;
                                        src ++;
                                    }
                                };
                                auto takeWord = [&]( const char * word ) {
                                    skipSpace();
                                    auto n = strlen(word);
                                    if ( src + n > src_end || memcmp(src, word, n) != 0 ) return false;
                                    if ( src + n < src_end && (isalnumE(src[n]) || src[n]=='_') ) return false;
                                    src += n;
                                    return true;
                                };
                                takeWord("shared");
                                if ( !takeWord("public") ) takeWord("private");
                                skipSpace();
                                if ( src < src_end && src[0]=='!' ) {
                                    src ++;
                                    if ( takeWord("inscope") && visibleEverywhere ) *visibleEverywhere = true;
                                }
                                wb = true;
                                continue;
                            } else {
                                wb = true;
                                goto nextChar;
                            }
                        } else {
                            wb = false;
                            goto nextChar;
                        }

                    } else {
                        goto nextChar;
                    }
                }
            }
        nextChar:
            wb = src[0]!='_' && (wb ? !isalnumE(src[0]) : !isalphaE(src[0]));
            if ( !isspaceE(src[0]) ) lastSig = src[0];
            src ++;
            if ( !wb ) {
                while ( src < src_end && (src[0]=='_' || isalphaE(src[0])) ) {
                    lastSig = src[0];
                    src ++;
                }
            } else {
                while ( src < src_end && (src[0]==' ' || src[0]=='\t') ) {
                    src ++;
                }
            }
        }
    }

    void getAllRequireReq ( FileInfo * fi, const FileAccessPtr & access, string& modName, vector<RequireRecord> & req, vector<FileInfo *> & chain, das_set<FileInfo *> & collected ) {
        scanRequires(fi, access, modName, req, chain, collected, nullptr);
    }

    vector<RequireRecord> getAllRequire ( FileInfo * fi, string &modName, vector<FileInfo *> & chain, const FileAccessPtr & access,
            bool * visibleEverywhere ) {
        das_set<FileInfo *> collected;
        vector<RequireRecord> req;
        scanRequires(fi, access, modName, req, chain, collected, visibleEverywhere);
        return req;
    }

    bool addRequirements(const string & fileName, ModuleGroup & libGroup, Module * mod, int32_t line, const FileAccessPtr & access,
            vector<RequireRecord> & notAllowed, vector<FileInfo*> & chain, TextWriter * log, int tab ) {
        if ( !access->isModuleAllowed(mod->name, fileName) ) {
            notAllowed.push_back({mod->name, line, chain});
            if ( log ) {
                *log << string(tab,'\t') << "dependency " << mod->name << " - NOT ALLOWED\n";
            }
            return false;
        } else {
            if ( log ) {
                *log << string(tab,'\t') << "add dependency " << mod->name << "\n";
            }
            if ( libGroup.addModule(mod) ) {
                tab ++;
                for ( auto & dep : ordered(mod->requireModule,
                                           [](const auto &m1, const auto &m2) {
                                               return m1->name < m2->name;
                                           }) ) {
                    chain.push_back(dep.first->getFileInfo());
                    if ( !addRequirements(fileName, libGroup, dep.first, line, access, notAllowed, chain, log, tab) ) {
                        chain.pop_back();
                        return false;
                    }
                    chain.pop_back();
                }
                tab --;
            }
            return true;
        }
    }

    string getDasRoot ( void );

    static string daslibFile ( const FileAccessPtr & access, const string & name ) {
        string rootPath = getDasRoot() + "/daslib/" + name + ".das";
        if ( !access ) return rootPath;
        string fileName = access->getModuleInfo("daslib/" + name, "").fileName;
        return fileName.empty() || !access->getFileInfo(fileName) ? rootPath : fileName;
    }

    static string get_builtin_path ( const FileAccessPtr & access ) {
        return daslibFile(access, "builtin");
    }

    static bool isSameFileAnySpelling ( const FileAccessPtr & access, const string & a, const string & b ) {
        if ( access->isSameFileName(a, b) ) return true;
        return normalizeFileName(a.c_str()) == normalizeFileName(b.c_str());
    }

    bool getPrerequisits ( const string & fileName,
                          const FileAccessPtr & access,
                          string &modName,
                          vector<ModuleInfo> & req,
                          vector<MissingRecord> & missing,
                          vector<RequireRecord> & circular,
                          vector<RequireRecord> & notAllowed,
                          vector<FileInfo *> & chain,
                          das_set<string> & dependencies,
                          das_hash_map<string, NamelessModuleReq> & namelessReq,
                          vector<NamelessMismatch> & namelessMismatches,
                          ModuleGroup & libGroup,
                          TextWriter * log,
                          int tab,
                          bool allowPromoted,
                          const string & reqNameHint,
                          int32_t reqLineHint ) {
        if ( auto fi = access->getFileInfo(fileName) ) {
            ChainGuard guard(chain,fi);
            if ( log ) {
                *log << string(tab,'\t') << "in " << fileName << "\n";
            }
            vector<RequireRecord> ownReq = getAllRequire(fi, modName, chain, access);
            for ( auto & modRec : ownReq ) {
                string mod = modRec.name;
                if ( log ) {
                    *log << string(tab,'\t') << "require " << mod << "\n";
                }
                if ( !access->canBeRequired(mod, fileName, modRec.isPublic) )
                {
                    RequireRecord denied {mod, modRec.line, chain};
                    denied.isPublic = modRec.isPublic;
                    denied.cantBeRequired = true;
                    notAllowed.push_back(denied);
                    if ( log ) {
                        *log << string(tab,'\t') << "from " << fileName << " require " << mod << " - CAN'T BE REQUIRED\n";
                    }
                    return false;
                }
                auto info = access->getModuleInfo(mod, fileName);
                auto module = Module::requireEx(mod, allowPromoted, modRec.name, info.fileName);
                if ( !module ) {
                    if ( !info.moduleName.empty() ) {
                        mod = info.moduleName;
                        if ( log ) {
                            *log << string(tab,'\t') << " resolved as " << mod << "\n";
                        }
                    }
                    module = Module::requireEx(mod, allowPromoted, modRec.name, info.fileName); // try native with that name AGAIN (promoted?)
                    if ( !module ) {
                        // src/ast/ARCHITECTURE_MODULE_SCAN.md#module-scan-manifest
                        if ( auto loader = getDeferredModuleLoader(); loader && loader(mod) ) {
                            module = Module::requireEx(mod, allowPromoted, modRec.name, info.fileName);
                            if ( log && module ) {
                                *log << string(tab,'\t') << " loaded deferred shared module " << mod << "\n";
                            }
                        }
                    }
                    if ( !module ) {
                        auto it_r = find_if(req.begin(), req.end(), [&] ( const ModuleInfo & reqM ) {
                            return reqM.moduleName == mod;
                        });
                        if ( it_r==req.end() ) {
                            if ( dependencies.find(mod) != dependencies.end() ) {
                                // circular dependency
                                if ( log ) {
                                    *log << string(tab,'\t') << "from " << fileName << " require " << modRec.name << " - CIRCULAR DEPENDENCY\n";
                                }
                                circular.push_back({modRec.name, modRec.line, chain, modRec.isPublic});
                                return false;
                            }
                            dependencies.insert(mod);
                            // module file name
                            if ( info.moduleName.empty() ) {
                                // request can't be translated to module name
                                if ( log ) {
                                    *log << string(tab,'\t') << "from " << fileName << " require " << modRec.name << " - MODULE INFO NOT FOUND\n";
                                }
                                missing.push_back({modRec.name, modRec.line, chain, MissingHint::ModuleInfoNotFound});
                                dependencies.erase(mod);
                                return false;
                            }
                            string fileModName;
                            if ( !getPrerequisits(info.fileName, access, fileModName, req, missing, circular, notAllowed, chain, dependencies,
                                                  namelessReq, namelessMismatches, libGroup, log, tab + 1, allowPromoted, modRec.name, modRec.line) ) {
                                dependencies.erase(mod);
                                return false;
                            }
                            if ( !fileModName.empty() ) {
                                if ( info.moduleName != fileModName ) {
                                    if ( log ) {
                                        *log << string(tab,'\t') << "from " << fileName << " require " << mod << " - MODULE INFO NOT FOUND; did you mean '" << fileModName << "'?\n";
                                    }
                                    missing.push_back({modRec.name, modRec.line, chain, MissingHint::WrongModuleName, mod, fileModName});
                                    dependencies.erase(mod);
                                    return false;
                                }
                                info.moduleName = fileModName;
                            } else {
                                string caseInsensitiveName = info.moduleName;
                                builtin_string_tolower_in_place(caseInsensitiveName.data());
                                auto prevMod = namelessReq.find(caseInsensitiveName);
                                if ( prevMod == namelessReq.end() ) {
                                    namelessReq[caseInsensitiveName] = NamelessModuleReq{mod, info.moduleName, info.fileName, fileName};
                                } else if ( prevMod->second.fileName != info.fileName ) {
                                    if ( log ) {
                                        *log << string(tab,'\t') << "from " << fileName << " require " << modRec.name << " - MODULE NAME CASE CONFLICT; "
                                             << prevMod->second.name << " vs " << modRec.name << " \n"
                                             << string(tab+1,'\t') << prevMod->second.name << " from " << prevMod->second.fromFile << "\n"
                                             << string(tab+1,'\t') << modRec.name << " from " << fileName << "\n";
                                    }
                                    namelessMismatches.push_back(NamelessMismatch{chain, modRec.line,
                                        modRec.name, info.fileName, fileName,
                                        prevMod->second.name, prevMod->second.fileName, prevMod->second.fromFile
                                    });
                                    dependencies.erase(mod);
                                    return false;
                                }
                            }
                            if ( log ) {
                                *log << string(tab,'\t') << "from " << fileName << " require " << mod
                                    << " - ok, new module " << info.moduleName << " at " << info.fileName << "\n";
                            }
                            info.requireName = modRec.name;
                            req.push_back(info);
                        } else {
                            if ( !isSameFileAnySpelling(access, it_r->fileName, info.fileName) ) {
                                if ( access->getFileInfo(info.fileName) ) {
                                    // same module name, different file name, both files exist
                                    if ( builtin_string_stricmp(it_r->fileName.c_str(), info.fileName.c_str()) == 0 ) {
                                        // same file names, different case - probably typo
                                         if ( log ) {
                                            *log << string(tab,'\t') << "from " << fileName << " require " << modRec.name << " - MODULE INFO NOT FOUND; did you mean '" << it_r->fileName << "'?\n";
                                        }
                                        missing.push_back({modRec.name, modRec.line, chain, MissingHint::ModuleInfoNotFound, it_r->fileName});
                                    } else {
                                        // different file names - most likely module name collision
                                        if ( log ) {
                                            *log << string(tab,'\t') << "from " << fileName << " require " << modRec.name << " - MODULE NAME COLLISION\n"
                                            << string(tab+1,'\t') << "requested from " << info.fileName << " and from " << it_r->fileName << "\n";
                                        }
                                        missing.push_back({modRec.name, modRec.line, chain, MissingHint::DuplicateModule, info.fileName, it_r->fileName});
                                    }
                                } else {
                                    // not found, suggest the one we have
                                    string caseInsensitiveName = info.moduleName;
                                    builtin_string_tolower_in_place(caseInsensitiveName.data());
                                    auto prevMod = namelessReq.find(caseInsensitiveName);
                                    const string & maybeName = prevMod != namelessReq.end() ? prevMod->second.fileName : it_r->fileName;
                                    if ( log ) {
                                        *log << string(tab,'\t') << "from " << fileName << " require " << modRec.name << " - MODULE INFO NOT FOUND; did you mean '" << maybeName << "'?\n";
                                    }
                                    missing.push_back({modRec.name, modRec.line, chain, MissingHint::ModuleInfoNotFound, maybeName});
                                }
                                return false;
                            } else {
                                if ( log ) {
                                    *log << string(tab,'\t') << "from " << fileName << " require " << mod << " - already required\n";
                                }
                            }
                        }
                    } else {
                        if ( log ) {
                            *log << string(tab,'\t') << "from " << fileName << " require " << mod << " - shared, ok\n";
                        }
                        if ( !addRequirements(fileName, libGroup, module, modRec.line, access, notAllowed, chain, log, tab) ) {
                            return false;
                        }
                    }
                } else {
                    if ( log ) {
                        *log << string(tab,'\t') << "from " << fileName << " require " << mod << " - ok\n";
                    }
                    if ( !access->isModuleAllowed(module->name, fileName) ) {
                        notAllowed.push_back({modRec.name, modRec.line, chain});
                        if ( log ) {
                            *log << string(tab,'\t') << "in " << fileName << " module " << modRec.name << " - NOT ALLOWED\n";
                        }
                        return false;
                    } else {
                        libGroup.addModule(module);
                    }
                }
            }
            return true;
        } else {
            if ( log ) {
                *log    << string(tab,'\t') << "in " << fileName << " - FILE NOT FOUND\n"
                        << string(tab+1,'\t') << "getDasRoot()='" << getDasRoot() << "'\n";
            }
            missing.push_back({!reqNameHint.empty() ? reqNameHint : fileName, !reqNameHint.empty() ? reqLineHint : 0, chain, MissingHint::FileNotFound});
            return false;
        }
    }

    // PARSER

    extern "C" int64_t ref_time_ticks ();
    extern "C" int get_time_usec (int64_t reft);
    extern "C" int64_t ref_time_delta_to_usec (int64_t reft);


    // deserialization may have left the active gc root pointing at (or the old program
    // owning) a module root that dies with the old program — repoint around the swap so
    // fallback parsing doesn't allocate through a stale root
    static void replaceProgramKeepGcRootValid ( ProgramPtr & program ) {
        gc_root::gc_get_active_root() = &gc_root::gc_get_thread_root();
        program = make_smart<Program>();
        gc_root::gc_get_active_root() = program->thisModule->module_gc_root.get();
    }

    // module-cache stream magic: one header at the head of the whole storage. Lets a new
    // reader reject a cache written by a different protocol/version cleanly, instead of
    // desyncing on a layout difference mid-record.
    static constexpr uint32_t SER_MODULE_STREAM_MAGIC = 0x4D534144u;    // 'DASM'
    // sanity bound on a record's dependency count: real programs register
    // far fewer inputs; anything past this reads as stream corruption
    static constexpr uint32_t SER_MAX_MACRO_DEPS = 4096u;
    static constexpr uint64_t FNV64A_SEED = 14695981039346656037ull;   // any nonzero constant serves: size (-1 absent vs 0 empty) already separates the states

    bool isBuiltinModulePresent ( const string & name ) {
        // allowPromoted: pairs with the `require ?guard` check, which also accepts shared das
        // modules compiled earlier in the process
        return Module::requireEx(name, true) != nullptr || guardModuleAvailable(name);
    }

    void pinModuleCacheDependency ( Program * program, const string & path ) {
        int64_t size = -1;
        uint64_t hash = 0;
        statAndHashFileDependency(path, size, hash);
        for ( auto & dep : program->moduleCacheDependencies ) {
            if ( get<0>(dep) == path && !get<3>(dep) ) {
                get<1>(dep) = size;
                get<2>(dep) = hash;
                return;
            }
        }
        program->moduleCacheDependencies.emplace_back(path, size, hash, false);
    }

    static bool readWholeFile ( const string & path, vector<uint8_t> & bytes ) {
#if !defined(DAS_NO_FILEIO)
        FILE * f = das_fopen_utf8(path.c_str(), "rb");
        if ( !f ) return false;
        fseek(f, 0, SEEK_END);
        long fsize = ftell(f);
        fseek(f, 0, SEEK_SET);
        bool ok = fsize >= 0;
        if ( ok ) {
            bytes.resize(size_t(fsize));
            ok = !fsize || fread(bytes.data(), 1, size_t(fsize), f) == size_t(fsize);
        }
        fclose(f);
        return ok;
#else
        return false;
#endif
    }

    void statAndHashFileDependency ( const string & path, int64_t & size, uint64_t & hash ) {
        size = -1;
        hash = 0;
        if ( path.compare(0, 4, "env:") == 0 ) {
            if ( const char * v = das_getenv(path.c_str() + 4) ) {
                size = int64_t(strlen(v));
                hash = size ? hash_block64((const uint8_t *) v, size_t(size)) : FNV64A_SEED;
            }
            return;
        }
        if ( path.compare(0, 4, "arg:") == 0 ) {
            string occurrences = commandLineArgumentOccurrences(path.substr(4));
            if ( !occurrences.empty() ) {
                size = int64_t(occurrences.size());
                hash = hash_block64((const uint8_t *) occurrences.data(), occurrences.size());
            }
            return;
        }
        if ( path.compare(0, 7, "module:") == 0 ) {
            if ( isBuiltinModulePresent(path.substr(7)) ) {
                size = 1;
                hash = FNV64A_SEED;
            }
            return;
        }
        vector<uint8_t> bytes;
        if ( readWholeFile(path, bytes) ) {
            size = int64_t(bytes.size());
            hash = bytes.empty() ? FNV64A_SEED : hash_block64(bytes.data(), bytes.size());
        }
    }

    static void stampModuleSource ( const char * src, uint32_t len, int64_t & size, uint64_t & hash ) {
        size = src ? int64_t(len) : -1;
        hash = (src && len) ? hash_block64((const uint8_t *) src, size_t(len)) : FNV64A_SEED;
    }

    static void stampModuleSource ( const FileAccessPtr & access, const string & fileName, int64_t & size, uint64_t & hash ) {
        const char * src = nullptr;
        uint32_t len = 0;
        if ( FileInfo * fi = access->getFileInfo(fileName) ) fi->getSourceAndLength(src, len);
        stampModuleSource(src, len, size, hash);
    }

    bool detectGen2Syntax ( const char * text, uint32_t length, bool& value );

    // the parse derives version_2_syntax from the source (`options gen2`); the record carries the
    // derived value, so the compare must see the same derivation
    static void deriveSourcePolicies ( const FileAccessPtr & access, const string & fileName, CodeOfPolicies & policies ) {
        if ( FileInfo * fi = access->getFileInfo(fileName) ) {
            const char * src = nullptr;
            uint32_t len = 0;
            fi->getSourceAndLength(src, len);
            bool gen2 = policies.version_2_syntax;
            detectGen2Syntax(src, len, gen2);
            policies.version_2_syntax = gen2;
        }
    }

    // src/ast/ARCHITECTURE.md#module-cache-read
    static vector<string> collectRequireNames ( FileInfo * fi, const FileAccessPtr & access ) {
        vector<string> names;
        if ( fi ) {
            string modName;
            vector<FileInfo *> chain;
            for ( auto & rec : getAllRequire(fi, modName, chain, access) ) names.push_back(rec.name);
        }
        sort(names.begin(), names.end());
        return names;
    }

    static vector<RequireDecl> parsedRequireDecls ( const ProgramPtr & program ) {
        vector<RequireDecl> decls;
        for ( const auto & decl : program->allRequireDecl ) {
            if ( get<4>(decl).fileInfo ) decls.push_back({get<1>(decl), get<3>(decl)});
        }
        return decls;
    }

    // src/ast/ARCHITECTURE_COMPILE_MODULES.md#cache-prefix
    void recordCompiledModule ( AstSerializer * write, const FileAccessPtr & access, const string & fileName,
            const ProgramPtr & program, Module * module ) {
        int64_t size = -1;
        uint64_t hash = 0;
        stampModuleSource(access, fileName, size, hash);
        write->parsedModules.push_back({fileName, hash, size, program, module, collectRequireNames(access->getFileInfo(fileName), access),
            parsedRequireDecls(program)});
    }

    struct ModuleRecordHeader {
        uint64_t saved_hash = 0;
        int64_t saved_size = -1;
        string saved_filename{};
        uint8_t saved_flags = 0;
        uint64_t payload_size = 0;
        uint32_t depCount = 0;
        decltype(Program::moduleCacheDependencies) savedDeps;
        uint32_t reqCount = 0;
        vector<string> savedReq;
        uint32_t declCount = 0;
        vector<RequireDecl> savedDecls;
    };

    static bool readModuleRecordHeader ( AstSerializer & reader, ModuleRecordHeader & header ) {
        return reader.trySerialize([&](AstSerializer & serializer) {
            serializer << header.saved_hash;
            serializer << header.saved_size;
            serializer.serializeTemp(header.saved_filename);
            serializer << header.saved_flags;
            // dependencies (Program::moduleCacheDependencies) ride the
            // record header, not the payload: they must be validated BEFORE
            // the payload is trusted
            serializer << header.depCount;
            if ( header.depCount <= SER_MAX_MACRO_DEPS ) {
                header.savedDeps.resize(header.depCount);
                for ( auto & dep : header.savedDeps ) {
                    serializer.serializeTemp(get<0>(dep));
                    serializer << get<1>(dep);
                    serializer << get<2>(dep);
                    serializer << get<3>(dep);
                }
            }
            serializer << header.reqCount;
            if ( header.depCount <= SER_MAX_MACRO_DEPS && header.reqCount <= SER_MAX_MACRO_DEPS ) {
                header.savedReq.resize(header.reqCount);
                for ( auto & req : header.savedReq ) {
                    serializer.serializeTemp(req);
                }
                serializer << header.declCount;
                if ( header.declCount <= SER_MAX_MACRO_DEPS ) {
                    header.savedDecls.resize(header.declCount);
                    for ( auto & decl : header.savedDecls ) {
                        serializer.serializeTemp(decl.name);
                        serializer << decl.isPublic;
                    }
                }
            }
            serializer.serialize(header.payload_size);
        }) && header.depCount <= SER_MAX_MACRO_DEPS && header.reqCount <= SER_MAX_MACRO_DEPS && header.declCount <= SER_MAX_MACRO_DEPS;
    }

    bool trySerializeProgramModule (
            ProgramPtr          & program,
            const FileAccessPtr & access,
            const string        & fileName,
            ModuleGroup         & libGroup,
            TextWriter & logs,
            const ModuleCacheStream & stream ) {
        auto [serializer_read, serializer_write] = stream;

        if ( serializer_read == nullptr || serializer_read->seenNewModule ) {
            return false;
        }

        // The serializer module owns the exception boundary. This parser module is
        // also built in configurations where exception handling is disabled.

        // stream header: checked once, and only when this serializer starts at the head of
        // the storage (a persistent serializer appends several compiles into one stream -
        // later compiles begin mid-stream, past the header)
        if ( !serializer_read->checkedStreamHeader ) {
            serializer_read->checkedStreamHeader = true;
            if ( serializer_read->buffer->bufferPos == 0 ) {
                uint32_t magic = 0, version = 0;
                if ( !serializer_read->trySerialize([&](AstSerializer & serializer) {
                    serializer << magic;
                    serializer << version;
                }) || magic != SER_MODULE_STREAM_MAGIC || version != AstSerializer::getVersion() ) {
                    serializer_read->seenNewModule = true;
                    serializer_read->failed = true;
                    serializer_read->cutoffFile = fileName;
                    serializer_read->cutoffReason = "stale or foreign module cache stream";
                    if ( !serializer_read->quietCache ) logs << "ser: read failed (stale or foreign module cache stream)\n";
                    return false;
                }
            }
        }

        int64_t file_size = -1;
        uint64_t file_hash = 0;
        stampModuleSource(access, fileName, file_size, file_hash);
        ModuleRecordHeader header;
        auto & [saved_hash, saved_size, saved_filename, saved_flags, payload_size, depCount, savedDeps,
            reqCount, savedReq, declCount, savedDecls] = header;
        if ( !readModuleRecordHeader(*serializer_read, header) ) {
            serializer_read->seenNewModule = true;
            serializer_read->failed = depCount > SER_MAX_MACRO_DEPS || reqCount > SER_MAX_MACRO_DEPS || declCount > SER_MAX_MACRO_DEPS;
            if ( !serializer_read->quietCache ) logs << "ser: read failed '" << fileName << "'\n";
            return false;
        }

        // Compare compile-time inputs by CONTENT (size + hash), not mtime:
        // apps rewrite their sidecar byte-identically on exit, and that
        // must not churn the cache.
        for ( auto & dep : savedDeps ) {
            int64_t depSize = -1;
            uint64_t depHash = 0;
            bool isSource = get<3>(dep);
            if ( isSource ) {
                stampModuleSource(access, get<0>(dep), depSize, depHash);
            } else {
                statAndHashFileDependency(get<0>(dep), depSize, depHash);
            }
            if ( depSize != get<1>(dep) || depHash != get<2>(dep) ) {
                serializer_read->seenNewModule = true;
                serializer_read->failed = true;
                serializer_read->cutoffFile = fileName;
                serializer_read->cutoffReason = isSource
                    ? "included source '" + get<0>(dep) + "' changed"
                    : "macro dependency '" + get<0>(dep) + "' changed";
                if ( !serializer_read->quietCache ) {
                    logs << "ser: " << (isSource ? "included source"
                        : "macro dependency") << " changed '"
                         << get<0>(dep) << "'\n";
                }
                return false;
            }
        }
        // a file the access cannot produce stamps size -1, so it never matches a record
        if ( saved_filename != fileName || file_size < 0 || file_size != saved_size || file_hash != saved_hash ) {
            // a CHANGED (or added/removed) module invalidates everything after it - das
            // modules depend on earlier ones (macros), so this stays the prefix cutoff
            serializer_read->seenNewModule = true;
            serializer_read->failed = true;
            serializer_read->cutoffFile = fileName;
            serializer_read->cutoffReason = saved_filename != fileName ? "module order changed" : "file changed";
            if ( !serializer_read->quietCache ) {
                if (saved_filename != fileName) {
                    logs << "ser: file name mismatch. Expected '" << saved_filename << "', got '" << fileName << "'\n";
                } else {
                    logs << "ser: file content changed. Expected size " << saved_size << " hash " << saved_hash
                         << ", got size " << file_size << " hash " << file_hash << "\n";
                }
            }
            return false;
        }
        // src/ast/ARCHITECTURE.md#module-cache-read
        {
            auto currentReq = collectRequireNames(access->getFileInfo(fileName), access);
            sort(savedReq.begin(), savedReq.end());
            if ( currentReq != savedReq ) {
                serializer_read->seenNewModule = true;
                serializer_read->failed = true;
                serializer_read->cutoffFile = fileName;
                serializer_read->cutoffReason = "require set changed";
                if ( !serializer_read->quietCache ) {
                    logs << "ser: require set changed '" << fileName << "': " << savedReq.size() << " recorded, " << currentReq.size() << " now\n";
                }
                return false;
            }
        }
        for ( const auto & decl : savedDecls ) {
            if ( !access->canBeRequired(decl.name, fileName, decl.isPublic) ) {
                serializer_read->seenNewModule = true;
                serializer_read->failed = true;
                serializer_read->cutoffFile = fileName;
                serializer_read->cutoffReason = "project rejects require '" + decl.name + "'";
                if ( !serializer_read->quietCache ) logs << "ser: project rejects require '" << decl.name << "' in '" << fileName << "'\n";
                return false;
            }
        }

        size_t payload_start = serializer_read->buffer->bufferPos;
        // a marked record is never served - src/ast/ARCHITECTURE.md#module-cache-read
        if ( (saved_flags & 1) != 0 ) {
            if ( payload_size != 0 && uint64_t(payload_size) <= uint64_t(serializer_read->buffer->buffer.size() - payload_start) ) {
                serializer_read->buffer->bufferPos = payload_start + size_t(payload_size);
                serializer_read->resumedModules ++;
                // the per-record tables a payload read clears at its end: the header put this
                // record's file name in the string table, and the next record's header indexes
                // its own table from empty
                serializer_read->clearNodeIds();
                if ( !serializer_read->quietCache ) logs << "ser: reparsing in place '" << fileName << "' (registers at compile time)\n";
            } else {
                serializer_read->seenNewModule = true;
                serializer_read->failed = true;
                serializer_read->cutoffFile = fileName;
                serializer_read->cutoffReason = "registers at compile time, record length unusable";
                if ( !serializer_read->quietCache ) logs << "ser: read failed '" << fileName << "' (registers at compile time, record length unusable)\n";
            }
            return false;
        }
        // no per-module logging on the happy path - the standalone sink has no level
        // threshold, so a line here prints once per warm module; the verdict line and the
        // failure branches below carry everything a human needs
        deriveSourcePolicies(access, fileName, program->policies);
        serializer_read->readingRecord ++;
#if DAS_SERIALIZE_PROFILE
        auto profT0 = ref_time_ticks();
#endif
        bool read_ok = serializer_read->trySerialize([&](AstSerializer & serializer) {
            serializer.thisModuleGroup = &libGroup;
            serializer.fileAccess = access.get();
            serializer.serializeProgram(program, libGroup);
        });
        if ( program->thisModule ) serializer_read->collectFileInfo(program->thisModule->cachedFileInfos);
#if DAS_SERIALIZE_PROFILE
        serializer_read->profRecords.push_back({fileName, 0, payload_size, get_time_usec(profT0)});
#endif
        serializer_read->readingRecord --;

        if ( read_ok && !program->failed() && !serializer_read->failed ) {
            serializer_read->servedModules ++;
            program->thisModuleGroup = &libGroup;
            // the stream is rewritten every run from parsedModules, so a kept record's deps
            // must round-trip through the deserialized program or the next write drops them
            program->moduleCacheDependencies = das::move(savedDeps);
            if ( serializer_write != nullptr ) {
                serializer_write->parsedModules.push_back({fileName, file_hash, file_size, program, program->thisModule.get(), das::move(savedReq),
                    das::move(savedDecls)});
            }
            return true;
        }

        // a policy mismatch is repaired by the writeback, so it is not builtin drift
        bool policyMismatch = serializer_read->policyMismatch;
        serializer_read->policyMismatch = false;
        if ( !serializer_read->quietCache ) {
            if ( policyMismatch ) {
                logs << "ser: compile policies changed at '" << fileName << "' - the record was written by a compile with different policies\n";
            } else if ( !read_ok ) {
                logs << "ser: read failed '" << fileName << "'\n";
            } else if ( program->failed() ) {
                logs << "ser: program failed '" << fileName << "'\n";
            } else {
                logs << "ser: serialization failed. Internal issue.\n";
            }
        }
        replaceProgramKeepGcRootValid(program);

        // the record failed but the FILE is unchanged (header matched) - environment drift
        // (e.g. a lazily populated builtin like dasbind, whose registrations only exist
        // after its registrar module compiles) or a corrupt record. Reparsing the unchanged
        // file reproduces the write-run state, registrations included, so later records
        // stay valid: skip to the record end and keep serving them. A zero length (writer's
        // storage could not backpatch) or an out-of-range one keeps the legacy cutoff.
        // overflow-safe bound: payload_size is stream data - a wrapped sum must not pass
        if ( payload_size != 0 && uint64_t(payload_size) <= uint64_t(serializer_read->buffer->buffer.size() - payload_start) ) {
            serializer_read->resumedCorrupt ++;
            serializer_read->buffer->bufferPos = payload_start + size_t(payload_size);
            serializer_read->failed = false;            // per-record failure; the stream is still aligned
            // the throwing failure flavor sets seenNewModule too - clear it, or every later
            // record (still valid: the file is UNCHANGED) reparses instead of serving
            serializer_read->seenNewModule = false;
            serializer_read->resumedModules ++;
            if ( !serializer_read->quietCache ) logs << "ser: reparsing in place '" << fileName << "'\n";
            return false;
        }
        if ( policyMismatch ) {
            serializer_read->cutoffFile = fileName;
            serializer_read->cutoffReason = "compile policies changed";
        }
        serializer_read->seenNewModule = true;
        serializer_read->failed = true;
        return false;
    }

    struct ModuleRecordIndex {
        das_hash_map<string, pair<const uint8_t *, const uint8_t *>> records;
        vector<uint8_t> prefix;
        void add ( const uint8_t * data, uint64_t size ) {
            SerializationStorageVector storage;
            storage.buffer.assign(data, data + size);
            AstSerializer reader(&storage, false);
            uint32_t magic = 0, version = 0;
            if ( !reader.trySerialize([&](AstSerializer & serializer) {
                serializer << magic;
                serializer << version;
            }) || magic != SER_MODULE_STREAM_MAGIC || version != AstSerializer::getVersion() ) return;
            prefix.assign(data, data + storage.bufferPos);
            while ( storage.bufferPos < storage.buffer.size() ) {
                size_t recordStart = storage.bufferPos;
                ModuleRecordHeader header;
                if ( !readModuleRecordHeader(reader, header) ) return;
                size_t payloadStart = storage.bufferPos;
                if ( header.payload_size == 0 || header.payload_size > uint64_t(storage.buffer.size() - payloadStart) ) return;
                storage.bufferPos = payloadStart + size_t(header.payload_size);
                records.emplace(header.saved_filename, make_pair(data + recordStart, data + storage.bufferPos));
                reader.clearNodeIds();
            }
        }
        bool find ( const string & fileName, vector<uint8_t> & out ) const {
            auto it = records.find(fileName);
            if ( it == records.end() ) return false;
            out = prefix;
            out.insert(out.end(), it->second.first, it->second.second);
            return true;
        }
    };

    static mutex & embeddedRecordsMutex() {
        static mutex m;
        return m;
    }

    static vector<pair<const uint8_t *, uint64_t>> & pendingEmbeddedStreams() {
        static vector<pair<const uint8_t *, uint64_t>> streams;
        return streams;
    }

    extern "C" DAS_CC_API void das_aot_register_module_stream ( const void * data, uint64_t size ) {
        lock_guard<mutex> guard(embeddedRecordsMutex());
        pendingEmbeddedStreams().emplace_back((const uint8_t *) data, size);
    }

    static bool embeddedRecord ( const string & fileName, vector<uint8_t> & bytes ) {
        static ModuleRecordIndex index;
        lock_guard<mutex> guard(embeddedRecordsMutex());
        for ( auto & stream : pendingEmbeddedStreams() ) index.add(stream.first, stream.second);
        pendingEmbeddedStreams().clear();
        return index.find(fileName, bytes);
    }

    bool extractModuleCacheRecord ( const string & streamPath, const string & fileName, vector<uint8_t> & out ) {
        static das_hash_map<string, unique_ptr<pair<vector<uint8_t>, ModuleRecordIndex>>> files;
        lock_guard<mutex> guard(embeddedRecordsMutex());
        auto & file = files[streamPath];
        if ( !file ) {
            file = make_unique<pair<vector<uint8_t>, ModuleRecordIndex>>();
            if ( readWholeFile(streamPath, file->first) ) file->second.add(file->first.data(), file->first.size());
        }
        return file->second.find(fileName, out);
    }

    static void keepEmbeddedReader ( unique_ptr<AstSerializer> reader ) {
        static auto * readers = new vector<unique_ptr<AstSerializer>>();
        lock_guard<mutex> guard(embeddedRecordsMutex());
        readers->push_back(das::move(reader));
    }

    static bool requiresServedFromBinary ( Module * self ) {
        for ( auto & kv : self->requireModule ) {
            Module * m = kv.first;
            if ( !m || m == self || (m->builtIn && !m->promoted) || m->fileName.empty() ) continue;
            if ( !m->fromBinary ) return false;
        }
        return true;
    }

    static bool tryEmbeddedModuleRecord (
            ProgramPtr          & program,
            const FileAccessPtr & access,
            const string        & fileName,
            ModuleGroup         & libGroup,
            TextWriter & logs,
            const ModuleCacheStream & stream,
            AstSerializer * & served ) {
        bool commentReader = false;
        Module::foreach([&](Module * mod) -> bool {
            commentReader = commentReader || mod->commentReader;
            return !commentReader;
        });
        libGroup.foreach([&](Module * mod) {
            commentReader = commentReader || mod->commentReader;
            return !commentReader;
        }, "*");
        if ( commentReader ) return false;
        vector<uint8_t> bytes;
        if ( !embeddedRecord(fileName, bytes) ) return false;
        const CodeOfPolicies policies = program->policies;
        auto writeMark = stream.write ? stream.write->parsedModules.size() : 0;
        unique_ptr<AstSerializer> reader;
        bool ok = false;
        for ( int attempt = 0; attempt != 2 && !ok; ++attempt ) {
            if ( attempt && !reader->resumedCorrupt ) break;
            auto storage = make_unique<SerializationStorageVector>();
            storage->buffer = bytes;
            reader = make_unique<AstSerializer>(storage.get(), false);
            reader->quietCache = true;
            program->policies = policies;
            program->policies.module_cache = true;
            if ( attempt ) program->policies.threadlock_context = !policies.threadlock_context;
            ok = trySerializeProgramModule(program, access, fileName, libGroup, logs, ModuleCacheStream{reader.get(), stream.write});
            reader->moduleLibrary = nullptr;
            reader->buffer = nullptr;
        }
        if ( ok && !requiresServedFromBinary(program->thisModule.get()) ) {
            if ( stream.write ) stream.write->parsedModules.resize(writeMark);
            replaceProgramKeepGcRootValid(program);
            ok = false;
        }
        program->policies.module_cache = policies.module_cache;
        program->policies.threadlock_context = policies.threadlock_context;
        if ( ok ) {
            program->thisModule->fromBinary = true;
            served = reader.get();
            keepEmbeddedReader(das::move(reader));
        }
        return ok;
    }

    bool detectGen2Syntax ( const char * text, uint32_t length, bool& value ) {
        // we search for #gen2#, and return true if its there
        // we skip /* */ and // comments
        bool in_single_line_comment = false;
        bool in_multi_line_comment = false;
        bool in_string = false;
        for (uint32_t i = 0; i < length; ++i) {
            if (in_string) {
                if (text[i] == '\\' && i + 1 < length) {
                    ++i; // skip escaped character
                } else if (text[i] == '"') {
                    in_string = false;
                }
                continue;
            }
            if (in_single_line_comment) {
                if (text[i] == '\n') {
                    in_single_line_comment = false;
                }
                continue;
            }
            if (in_multi_line_comment) {
                if (text[i] == '*' && i + 1 < length && text[i + 1] == '/') {
                    in_multi_line_comment = false;
                    ++i;
                }
                continue;
            }
            if (text[i] == '"') {
                in_string = true;
                continue;
            }
            if (text[i] == '/' && i + 1 < length) {
                if (text[i + 1] == '/') {
                    in_single_line_comment = true;
                    ++i;
                    continue;
                } else if (text[i + 1] == '*') {
                    in_multi_line_comment = true;
                    ++i;
                    continue;
                }
            }
            // check for options\s*gen2
            if (text[i] == 'o' && i + 7 < length && text[i + 1] == 'p' && text[i + 2] == 't' && text[i + 3] == 'i' && text[i + 4] == 'o' && text[i + 5] == 'n' && text[i + 6] == 's' && isspace(text[i + 7]) ) {
                i += 7;
                while (i < length && isspace(text[i])) {
                    ++i;
                }
                if (i + 5 < length && text[i] == 'g' && text[i + 1] == 'e' && text[i + 2] == 'n' && text[i + 3] == '2' && !isalnum(text[i + 4]) && text[i + 4] != '_') {
                    i += 4;
                    while (i < length && (isspace(text[i]) || text[i] == '=') && text[i] != '\n' && text[i] != '\r') {
                        ++i;
                    }
                    value = !(i + 4 < length && text[i] == 'f' && text[i + 1] == 'a' && text[i + 2] == 'l' && text[i + 3] == 's' && text[i + 4] == 'e');
                    return true;
                }
            }
        }
        return false;
    }

    namespace {
        enum class PrereqOptions : uint32_t {
            none            = 0,
            log_require     = 1u << 0,
            log_compile_dag = 1u << 1,
        };

        PrereqOptions operator | ( PrereqOptions a, PrereqOptions b ) { return PrereqOptions(uint32_t(a) | uint32_t(b)); }
        bool hasOption ( PrereqOptions set, PrereqOptions option ) { return (uint32_t(set) & uint32_t(option)) != 0; }

        PrereqOptions prereqOptionByName ( const char * name, uint32_t length ) {
            static const pair<const char *, PrereqOptions> known[] = {
                { "log_require",     PrereqOptions::log_require },
                { "log_compile_dag", PrereqOptions::log_compile_dag },
            };
            for ( auto & option : known ) {
                if ( strlen(option.first) == length && strncmp(name, option.first, length) == 0 ) return option.second;
            }
            return PrereqOptions::none;
        }
    }

    // the options the prerequisite walk reads from the file's text, before the file is parsed
    static PrereqOptions detectPrereqOptions ( const char * text, uint32_t length ) {
        // search for `options <name>` outside of comments and strings
        auto found = PrereqOptions::none;
        bool in_single_line_comment = false;
        bool in_multi_line_comment = false;
        bool in_string = false;
        for (uint32_t i = 0; i < length; ++i) {
            if (in_string) {
                if (text[i] == '\\' && i + 1 < length) {
                    ++i;
                } else if (text[i] == '"') {
                    in_string = false;
                }
                continue;
            }
            if (in_single_line_comment) {
                if (text[i] == '\n') {
                    in_single_line_comment = false;
                }
                continue;
            }
            if (in_multi_line_comment) {
                if (text[i] == '*' && i + 1 < length && text[i + 1] == '/') {
                    in_multi_line_comment = false;
                    ++i;
                }
                continue;
            }
            if (text[i] == '"') {
                in_string = true;
                continue;
            }
            if (text[i] == '/' && i + 1 < length) {
                if (text[i + 1] == '/') {
                    in_single_line_comment = true;
                    ++i;
                    continue;
                } else if (text[i + 1] == '*') {
                    in_multi_line_comment = true;
                    ++i;
                    continue;
                }
            }
            // check for options\s+<name>
            if (text[i] == 'o' && i + 7 < length && text[i + 1] == 'p' && text[i + 2] == 't' && text[i + 3] == 'i' && text[i + 4] == 'o' && text[i + 5] == 'n' && text[i + 6] == 's' && isspace(text[i + 7]) ) {
                i += 7;
                while (i < length && isspace(text[i])) {
                    ++i;
                }
                auto nameStart = i;
                while (i < length && (isalnum(text[i]) || text[i] == '_')) {
                    ++i;
                }
                found = found | prereqOptionByName(text + nameStart, i - nameStart);
                --i;
            }
        }
        return found;
    }

    static PrereqOptions detectPrereqOptions ( const string & fileName, const FileAccessPtr & access ) {
        const char * src = nullptr;
        uint32_t len = 0;
        if ( auto fi = access->getFileInfo(fileName) ) fi->getSourceAndLength(src, len);
        return src ? detectPrereqOptions(src, len) : PrereqOptions::none;
    }

    // compileDaScript runs its top-level post-parse steps (deriveAliases/allocateStack/...)
    // on a transient gc_guard root; on exit this merges that scratch into the program's
    // module root, and drops the program's overload cache before the gc_guard sweeps the
    // rest. Only the top program sets prog; per-module parse uses ModuleGcFinalize instead.
    struct GcCollectOnExit {
        gc_guard & scope;
        Program * prog = nullptr;
        explicit GcCollectOnExit ( gc_guard & s ) : scope(s) {}
        ~GcCollectOnExit() {
            if ( prog ) {
                prog->functionLookups.clear();
                if ( prog->thisModule ) prog->thisModule->gc_collect(&scope.guard_root);
            }
        }
        GcCollectOnExit ( const GcCollectOnExit & ) = delete;
        GcCollectOnExit & operator = ( const GcCollectOnExit & ) = delete;
    };

    // parseDaScript runs with the module's own gc_root as the working/active root (via
    // gc_active_scope), so live nodes accumulate directly on module_gc_root and per-pass
    // swaps can replace it O(1). At scope exit this does the final collect+swap: walk the
    // live tree into a fresh root, repoint active to it, then drop the old root (its dtor
    // sweeps the remaining garbage). module_gc_root ends holding only the live survivors.
    struct ModuleGcFinalize {
        Program *   prog = nullptr;
        TextWriter * logs = nullptr;
        bool        remapTypes = false;
        explicit ModuleGcFinalize ( Program * p ) : prog(p) {}
        ~ModuleGcFinalize() {
            // thisModule is legitimately null while a deserialize is in flight: Program::serialize
            // releases it for the whole module-read loop and only restores it at the end, so an
            // exception unwinding out of that loop reaches here with no module to collect
            if ( prog && prog->thisModule ) {
                auto m = prog->thisModule.get();
                gc_root * oldRoot = m->module_gc_root.get();
                auto fresh = make_unique<gc_root>();
                TypeDeclRemap remap;
                if ( remapTypes && !prog->failed() ) fresh->typeRemap = &remap;
                m->gc_collect(oldRoot, fresh.get());   // live oldRoot -> fresh; garbage stays on oldRoot
                fresh->typeRemap = nullptr;
                if ( logs && gcStageReportEnabled() ) {
                    *logs << "=== gc survivors @ " << m->name << " : live="
                          << fresh->gc_count << " garbage=" << oldRoot->gc_count << " ===\n";
                    gcReportHistogram(*fresh, "live", *logs, 200);
                }
                gc_root * liveRoot = fresh.get();
                gc_root::gc_get_active_root() = liveRoot;   // repoint active before the move frees oldRoot
                m->module_gc_root = das::move(fresh);        // deletes oldRoot -> sweeps garbage
            }
            if ( prog ) prog->functionLookups.clear();
        }
        ModuleGcFinalize ( const ModuleGcFinalize & ) = delete;
        ModuleGcFinalize & operator = ( const ModuleGcFinalize & ) = delete;
    };

    // the CodeOfPolicies ABI canary (see the abi_stamp field): the host exe wrote the stamp with
    // ITS headers' layout; a mismatch means every later field would be read at wrong offsets, so
    // fail loud here instead of letting a stale host silently misread the policies (e.g. jit off)
    bool checkCodeOfPoliciesStamp ( const CodeOfPolicies & policies ) {
        return policies.abi_stamp == CodeOfPolicies::expected_abi_stamp();
    }

    void verifyCodeOfPoliciesStamp ( const CodeOfPolicies & policies ) {
        if ( checkCodeOfPoliciesStamp(policies) ) return;
        TextPrinter tp;
        tp << "FATAL: CodeOfPolicies ABI stamp mismatch - the host executable wrote 0x" << HEX
           << policies.abi_stamp << ", libDaScript expects 0x" << CodeOfPolicies::expected_abi_stamp() << DEC
           << "\nthe host executable (daslang.exe or an embedder) was built against different daScript"
           << " headers than this libDaScript - relink the host\n";
        tp.output();
        exit(1);
    }

    struct ModuleCompileTimes {
        int64_t     startTicks = ref_time_ticks();
        int64_t     macroStartTicks = 0;
        int64_t     parseUsec = 0;
        int64_t     inferUsec = 0;
        int64_t     optUsec = 0;
        int64_t     macroModUsec = 0;
    };

    struct ModuleCompileScope {
        CompilationCallbackGuard    callbackGuard;
        ProgramPtr                  program;
        // The module's own root is the working/active root for the whole compile, so live
        // nodes land on module_gc_root and per-pass collects can swap it O(1). The scope
        // restores the previous active root on exit without sweeping (the module owns it).
        gc_active_scope             gcScope;
        ModuleGcFinalize            gcFinalize;
        ReuseCacheGuard             reuseCache;
        ModuleCompileTimes          times;
        ModuleCompileScope ( const string & moduleName, const string & fileName, TextWriter & logs, ModuleGroup & libGroup,
                const CodeOfPolicies & policies, bool isDep, const ProgramPtr & prepared = nullptr )
            : callbackGuard(moduleName, fileName), program(prepared ? prepared : make_smart<Program>()),
              gcScope(program->thisModule->module_gc_root.get()), gcFinalize(program.get()) {
            times.macroStartTicks = libGroup.compileTimes.macroTicks;
            gcFinalize.logs = &logs;
            gcFinalize.remapTypes = isDep;
            program->library.renameModule(program->thisModule.get(), moduleName);
            program->inferPassesUsed = 0;  // reset once per module; inferTypesDirty accumulates across all inferTypes legs (incl. restartInfer)
            program->policies = policies;   // before the cache read: the reader compares the record's policies against this compile's
        }
    };

    // src/ast/ARCHITECTURE.md#require-after-walk - what a nested compile rebinds on the environment, put back on every exit
    struct CompileEnvScope {
        daScriptEnvironment *   env;
        ProgramPtr              program;
        CompileEnvScope ( daScriptEnvironment * e ) : env(e), program(e->g_Program) {}
        ~CompileEnvScope () {
            env->g_Program = program;
        }
    };

    static void bindCompilingProgram ( const ProgramPtr & program, const string & fileName, const string & moduleName,
            const FileAccessPtr & access, TextWriter & logs, ModuleGroup & libGroup, bool isDep, const CodeOfPolicies & policies ) {
        if ( program->access.get() != access.get() ) program->access = access;     // src/ast/ARCHITECTURE_COMPILE_MODULES.md#compile-workers
        program->compileLog = &logs;
        daScriptEnvironment::getBound()->g_Program = program;
        program->promoteToBuiltin = false;
        program->isCompiling = true;
        program->isDependency = isDep;
        program->needMacroModule = false;
        program->policies = policies;
        program->thisModuleGroup = &libGroup;
        program->thisModule->fileName = fileName;
        program->thisModuleName = program->thisModule->name;
        libGroup.foreach([&](Module * pm){
            program->library.addModule(pm);
            return true;
        },"*");
        if ( !isDep ) {
            for ( const auto & modName : access->getAutoRequiredModules() ) {
                if ( auto m = program->library.findModule(modName) ) {
                    program->thisModule->addDependency(m, false);
                }
            }
        }
    }

    static void unbindCompilingProgram () {
        auto & bound = daScriptEnvironment::getBound()->g_Program;
        if ( bound ) bound->compileLog = nullptr;
        bound.reset();
    }

    static void inferAndFinalizeModule ( const ProgramPtr & program, const string & fileName, const string & moduleName,
            const FileAccessPtr & access, TextWriter & logs, ModuleGroup & libGroup, bool exportAll, bool isDep,
            const CodeOfPolicies & policies, ModuleCompileTimes & times, bool deferNestingMacroModule );

    ProgramPtr parseDaScriptEx ( const string & fileName,
                               const string & moduleName,
                              const FileAccessPtr & access,
                              TextWriter & logs,
                              ModuleGroup & libGroup,
                              bool exportAll,
                              bool isDep,
                              CodeOfPolicies policies,
                              bool inferAfterParse,
                              const ModuleCacheStream & stream,
                              const ProgramPtr & prepared,
                              bool deferNestingMacroModule ) {
        verifyCodeOfPoliciesStamp(policies);
        ModuleCompileScope scope(moduleName, fileName, logs, libGroup, policies, isDep, prepared);
        auto & program = scope.program;
        auto & times = scope.times;

        // src/ast/ARCHITECTURE.md#module-cache-read
        auto serializer_read = stream.read;
        uint64_t macroSim0 = serializer_read ? serializer_read->totMacroTime : 0;
        uint64_t finalize0 = serializer_read ? serializer_read->totFinalizeTime : 0;
        AstSerializer * servedFrom = serializer_read;
        if ( trySerializeProgramModule(program, access, fileName, libGroup, logs, stream)
                || tryEmbeddedModuleRecord(program, access, fileName, libGroup, logs, stream, servedFrom) ) {
            if ( servedFrom != serializer_read ) {
                macroSim0 = 0;
                finalize0 = 0;
            }
            serializer_read = servedFrom;
            program->access = access;   // the read replaced the program object
            auto readT = get_time_usec(times.startTicks);
            auto macroSimT = int64_t(serializer_read->totMacroTime - macroSim0);
            libGroup.compileTimes.cacheFinalize += int64_t(serializer_read->totFinalizeTime - finalize0);
            libGroup.compileTimes.cacheRead += readT;
            libGroup.compileTimes.cacheReadCount += 1;
            libGroup.compileTimes.cacheMacroSim += macroSimT;
            if ( policies.log_module_compile_time ) {
                logs << "cache read took " << (readT / 1000000.) << ", " << program->thisModule->name << " (" << fileName << ")";
                if ( macroSimT ) logs << " -- macro simulate " << (macroSimT / 1000000.);
                logs << "\n";
            }
            // src/ast/ARCHITECTURE_GC.md#type-remap
            scope.gcFinalize.prog = nullptr;
            return program;
        } else {
            // Serialization failed and the program changed, so set it for proper GC collection on exit.
            scope.gcFinalize.prog = program.get();
        }

        int err;
        bindCompilingProgram(program, fileName, moduleName, access, logs, libGroup, isDep, policies);
        DasParserState parserState;
        parserState.g_Access = access.get();
        parserState.g_Program = program;
        parserState.g_FileName = fileName;
        parserState.das_def_tab_size = daScriptEnvironment::getBound()->das_def_tab_size;
        parserState.das_gen2_make_syntax = policies.gen2_make_syntax;
        yyscan_t scanner = nullptr;
        int64_t file_size = -1;
        uint64_t file_hash = 0;
        if ( auto fi = access->getFileInfo(fileName) ) {
            callCompilationCallback(moduleName, fileName, "parse");
            parserState.g_FileAccessStack.push_back(fi);
            const char * src = nullptr;
            uint32_t len = 0;
            fi->getSourceAndLength(src,len);
            stampModuleSource(src, len, file_size, file_hash);
            bool gen2 = policies.version_2_syntax;
            detectGen2Syntax(src, len, gen2);
            program->policies.version_2_syntax = gen2;
            if ( gen2 ) {
                das2_yylex_init_extra(&parserState, &scanner);
            } else {
                das_yylex_init_extra(&parserState, &scanner);
            }
            if ( isUtf8Text(src, len) ) {
                if ( gen2 ) {
                    das2_yybegin(src + 3, len-3, scanner);
                } else {
                    das_yybegin(src + 3, len-3, scanner);
                }
            } else {
                if ( gen2 ) {
                    das2_yybegin(src, len, scanner);
                } else {
                    das_yybegin(src, len, scanner);
                }
            }
            // collect all unique comment readers
            set<CommentReader *> commentReaders;
            Module::foreach([&](Module * mod) -> bool {
                if ( mod->commentReader ) {
                    commentReaders.insert(mod->commentReader.get());
                }
                return true;
            });
            libGroup.foreach([&](Module * mod){
                if ( mod->commentReader ) {
                    commentReaders.insert(mod->commentReader.get());
                }
                return true;
            },"*");
            for ( auto cr : commentReaders ) {
                parserState.g_CommentReaders.push_back(cr);
            }
            // src/ast/ARCHITECTURE_COMPILE_MODULES.md#comment-readers
            unique_lock<recursive_mutex> readersLock(g_commentReadersMutex, std::defer_lock);
            if ( !commentReaders.empty() ) readersLock.lock();
            if ( gen2 ) {
                err = das2_yyparse(scanner);
                das2_yylex_destroy(scanner);
            } else {
                err = das_yyparse(scanner);
                das_yylex_destroy(scanner);
            }
        } else {
            program->error(fileName + " not found", "","",LineInfo(), CompilationError::lookup_file);
            program->isCompiling = false;
            unbindCompilingProgram();
            return program;
        }
        for ( const auto & inc : parserState.das_already_include ) {
            int64_t size = -1;
            uint64_t hash = 0;
            stampModuleSource(access, inc, size, hash);
            program->moduleCacheDependencies.emplace_back(inc, size, hash,
                true);
        }
        parserState = DasParserState();
        times.parseUsec = get_time_usec(times.startTicks);
        libGroup.compileTimes.parse += times.parseUsec;
        if ( err && !program->failed() ) {
            program->error("syntax error", "", "", LineInfo(), CompilationError::syntax_error);
        }
        if ( err || program->failed() ) {
            unbindCompilingProgram();
            sort(program->errors.begin(),program->errors.end());
            program->deduplicateErrors();
            program->isCompiling = false;
            return program;
        } else if ( !inferAfterParse ) {
            scope.gcFinalize.remapTypes = false;
            unbindCompilingProgram();
            program->isCompiling = false;
            return program;
        } else {
            inferAndFinalizeModule(program, fileName, moduleName, access, logs, libGroup, exportAll, isDep, policies, times, deferNestingMacroModule);
            auto serializer_write = stream.write;
            if ( serializer_write != nullptr && !program->failed() ) {    // a failed module is no record (a persistent stream's later writeback would carry it)
                serializer_write->parsedModules.push_back({fileName, file_hash, file_size, program, program->thisModule.get(),
                    collectRequireNames(access->getFileInfo(fileName), access), parsedRequireDecls(program)});
            }
            return program;
        }
    }

    static int32_t countUsedFunctions ( const Program * program ) {
        int32_t count = 0;
        program->library.foreach([&](Module * pm) -> bool {
            for ( auto & func : pm->functions.each() ) {
                if ( program->isUsed(func) && !func->builtIn && !func->isTemplate ) count ++;
            }
            return true;
        }, "*");
        return count;
    }

    static void inferModule ( const ProgramPtr & program, const string & fileName, const string & moduleName,
            const FileAccessPtr & access, TextWriter & logs, ModuleGroup & libGroup, const CodeOfPolicies & policies,
            ModuleCompileTimes & times ) {
        if ( program->options.getBoolOption("force_inscope_pod", policies.force_inscope_pod) ) {
            program->thisModule->allowPodInscope = access->isPodInScopeAllowed(program->thisModule->name, fileName);
        }
        program->thisModule->doNotAllowUnsafe = !access->canModuleBeUnsafe(program->thisModule->name, fileName);
        program->thisModule->aliasingAllowed = !program->options.getBoolOption("no_aliasing", true);
        if ( policies.solid_context || program->options.getBoolOption("solid_context",false) ) {
            program->thisModule->isSolidContext = true;
        }
        if ( program->options.getBoolOption("no_jit", false) ) {
            program->thisModule->functions.foreach([&](auto && fn) { fn->requestNoJit = true; });
            program->thisModule->generics.foreach([&](auto && fn) { fn->requestNoJit = true; });
        }
        gcStageReportDelta(moduleName.c_str(), fileName.c_str(), "parse", logs);
        gcCollectModuleRoot(program.get(), 0);
        callCompilationCallback(moduleName, fileName, "infer");
        // restartInfer: timer must be inside the label so each leg is timed independently.
        // The pre-edit form (timeI set ONCE before the label) over-counted the infer total on
        // patchAnnotations() restarts: get_time_usec(timeI) included all previous legs,
        // and we added it again each iteration.
        restartInfer:
        {
            auto timeI = ref_time_ticks();
            inferTypes(program.get(), logs, libGroup);
            if ( policies.macro_context_collect ) libGroup.collectMacroContexts();
            uint64_t inferLegT = get_time_usec(timeI);
            times.inferUsec += inferLegT;
            libGroup.compileTimes.infer += inferLegT;
        }
        if ( !program->failed() ) {
            program->buildAccessFlags(logs);    // this is used by the lint pass
            if ( program->patchAnnotations() ) {
                // A patchAnnotations() pass can both mutate the AST (astChanged) AND record a
                // deliberate error -- either a patch() returning false or a macro_error() raised
                // inside it. Re-inferring would clear program->errors at the top of the next infer
                // pass (inferTypes), silently dropping that error and letting a broken program
                // compile (this is exactly how a fail-closed shader bind guard once shipped a no-op
                // bind). So only restart infer when the patch pass stayed clean; otherwise fall
                // through and let the recorded error surface as a compile failure.
                if ( !program->failed() ) {
                    program->thisModule->functions.foreach([&](auto && fn) {
                        fn->notInferred();
                    });
                    goto restartInfer;
                }
            }
        }
        // src/ast/ARCHITECTURE.md#lint-before-rewrites
        if ( !program->failed() ) {
            program->lint(logs, libGroup);
        }
        if ( !program->failed() && program->getOptimize() && devirtualize(program->thisModule.get()) ) {
            program->buildAccessFlags(logs);
        }
        if ( !program->failed() && program->options.getBoolOption("no_aliasing", program->policies.no_aliasing) ) {
            program->checkAliases(logs);
        }
        if ( !program->failed() ) {
            uint64_t gcLastCount = gc_root::gc_get_active_root()->gc_count;
            while ( !program->failed() && program->patchInline() ) {
                gcLastCount = gcCollectModuleRoot(program.get(), gcLastCount);
                program->buildAccessFlags(logs);
            }
        }
        if ( !program->failed() ) {
            escapeAnalysis(program.get(), logs);
            // build the CFG once at this stable point and share it: the unsafe-index (bound-check
            // elision) pass reads it and only sets flags (no AST change), then the flow-sensitive
            // escape pass reads the same CFG before it inserts scope_free. one build, two consumers.
            bool needCfg = program->options.getBoolOption("bound_check_elision", false)
                        || program->options.getBoolOption("force_partial_escape_free", policies.force_partial_escape_free);
            ProgramCfg pcfg = needCfg ? buildProgramCfg(program.get()) : ProgramCfg();
            markNoBoundCheck(program.get(), needCfg ? &pcfg : nullptr, logs);
            if ( scopeFreeOptimization(program.get(), needCfg ? &pcfg : nullptr, logs) ) {
                inferTypesDirty(program.get(), logs, true);
                if ( program->failed() ) {
                    program->error("internal compiler error: escape free optimization infer to fail", "", "", LineInfo(), CompilationError::internal_pod_analysis_infer);
                }
            }
        }
        gcStageReportDelta(moduleName.c_str(), fileName.c_str(), "infer", logs);
        if ( !program->failed() ) {
            program->fixupAnnotations();
            if ( !program->failed() ) {
                bool hasUninferredInit = false;
                program->thisModule->globals.foreach([&](auto & gvar){
                    if ( gvar->init && !gvar->init->type ) hasUninferredInit = true;
                });
                if ( hasUninferredInit ) {
                    inferTypesDirty(program.get(), logs, true);
                }
            }
        }
    }

    static Structure * templateStructureIn ( TypeDecl * type ) {
        if ( !type ) return nullptr;
        if ( type->structType && type->structType->isTemplate ) return type->structType;
        if ( auto st = templateStructureIn(type->firstType) ) return st;
        if ( auto st = templateStructureIn(type->secondType) ) return st;
        for ( auto arg : type->argTypes ) {
            if ( auto st = templateStructureIn(arg) ) return st;
        }
        return nullptr;
    }

    static Structure * templateStructureInSignature ( Function * fn ) {
        auto named = templateStructureIn(fn->result);
        for ( auto & arg : fn->arguments ) {
            if ( !named ) named = templateStructureIn(arg->type);
        }
        return named;
    }

    static bool usesTemplateFunction ( Function * fn ) {
        for ( auto used : fn->useFunctions ) {
            if ( used->isTemplate ) return true;
        }
        return false;
    }

    static void retireGenericInstances ( Program * program ) {
        for ( bool changed = true; changed; ) {
            changed = false;
            for ( auto & fn : program->thisModule->functions.each() ) {
                if ( fn->isTemplate || !fn->fromGeneric ) continue;
                if ( templateStructureInSignature(fn) || usesTemplateFunction(fn) ) {
                    fn->isTemplate = true;
                    changed = true;
                }
            }
        }
    }

    static void reportTemplateFunctionUse ( Program * program ) {
        retireGenericInstances(program);
        for ( auto & fn : program->thisModule->functions.each() ) {
            if ( fn->isTemplate || fn->builtIn || !program->isUsed(fn) ) continue;
            for ( auto used : fn->useFunctions ) {
                if ( !used->isTemplate ) continue;
                program->error("function " + fn->describe() + " uses template function " + used->describe(),
                    "a template function is never compiled", "", fn->at, CompilationError::cant_address_template_function);
            }
            auto named = templateStructureInSignature(fn);
            if ( named ) {
                program->error("function " + fn->describe() + " names template structure " + named->name,
                    "a template structure is never compiled", "", fn->at, CompilationError::invalid_structure_template);
            }
        }
        for ( auto & var : program->thisModule->globals.each() ) {
            if ( !program->isUsed(var) ) continue;
            for ( auto used : var->useFunctions ) {
                if ( !used->isTemplate ) continue;
                program->error("global variable " + var->name + " uses template function " + used->describe(),
                    "a template function is never compiled", "", var->at, CompilationError::cant_address_template_function);
            }
            if ( auto named = templateStructureIn(var->type) ) {
                program->error("global variable " + var->name + " names template structure " + named->name,
                    "a template structure is never compiled", "", var->at, CompilationError::invalid_structure_template);
            }
        }
    }

    static void optimizeModule ( const ProgramPtr & program, const string & fileName, const string & moduleName,
            TextWriter & logs, ModuleGroup & libGroup, bool exportAll, const CodeOfPolicies & policies, ModuleCompileTimes & times ) {
        if ( !program->failed() ) {
            program->normalizeOptionTypes();
            if ( policies.macro_context_collect ) libGroup.collectMacroContexts();
            if (!program->failed() && !policies.no_fold_unsafe)
                program->foldUnsafe();
            program->astChanged();
            auto timeO = ref_time_ticks();
            if (!program->failed()) {
                if (program->getOptimize()) {
                    callCompilationCallback(moduleName, fileName, "optimize");
                    optimizeProgram(program.get(),logs,libGroup);
                } else {
                    program->buildAccessFlags(logs);
                }
            }
            if ( policies.macro_context_collect ) libGroup.collectMacroContexts();
            times.optUsec = get_time_usec(timeO);
            libGroup.compileTimes.opt += times.optUsec;
            gcStageReportDelta(moduleName.c_str(), fileName.c_str(), "optimize", logs);
            if (!program->failed())
                program->verifyAndFoldContracts();
            if (!program->failed()) {
                if ( program->thisModule->isModule || exportAll ) {
                    program->markModuleSymbolUse();
                    reportTemplateFunctionUse(program.get());
                } else {
                    program->markExecutableSymbolUse();
                    reportTemplateFunctionUse(program.get());
                    program->removeUnusedSymbols();
                }
            }
            if (!program->failed())
                program->deriveAliases(logs,true,true);
            if (!program->failed())
                program->allocateStack(logs,true,true);
            if (!program->failed())
                program->finalizeAnnotations();
            if (!program->failed())
                program->updateSemanticHash();
            gcStageReportDelta(moduleName.c_str(), fileName.c_str(), "finalize", logs);
            if ( policies.macro_context_collect ) libGroup.collectMacroContexts();
        }
        if (!program->failed()) {
            if (program->options.getBoolOption("log")) {
                logs << *program;
            }
        }
    }

    static void buildMacroModule ( const ProgramPtr & program, const string & fileName, const string & moduleName,
            TextWriter & logs, ModuleGroup & libGroup, ModuleCompileTimes & times, bool deferNesting ) {
        if ( !program->failed() ) {
            if ( program->needMacroModule ) {
                if ( !program->thisModule->isModule ) { // checking if its a module
                    program->error("Module " + fileName + " is not setup correctly for macros",
                        "module Module_Name is required", "", LineInfo(),
                            CompilationError::missing_module_name);
                }
                callCompilationCallback(moduleName, fileName, "macro_module");
                auto timeM = ref_time_ticks();
                if (!program->failed())
                    program->markMacroSymbolUse();
                if (!program->failed())
                    program->deriveAliases(logs,true,false);
                if (!program->failed())
                    program->allocateStack(logs,true,false);
                if (!program->failed() && !(deferNesting && program->thisModule->macroNestsCompile))
                    program->makeMacroModule(logs);
                times.macroModUsec = get_time_usec(timeM);
                libGroup.compileTimes.macroModules += times.macroModUsec;
            }
        }
    }

    static void inferAndFinalizeModule ( const ProgramPtr & program, const string & fileName, const string & moduleName,
            const FileAccessPtr & access, TextWriter & logs, ModuleGroup & libGroup, bool exportAll, bool isDep,
            const CodeOfPolicies & policies, ModuleCompileTimes & times, bool deferNestingMacroModule ) {
        inferModule(program, fileName, moduleName, access, logs, libGroup, policies, times);
        optimizeModule(program, fileName, moduleName, logs, libGroup, exportAll, policies, times);
        program->compileLog = nullptr;
        sort(program->errors.begin(), program->errors.end());
        program->deduplicateErrors();
        program->isCompiling = false;
        buildMacroModule(program, fileName, moduleName, logs, libGroup, times, deferNestingMacroModule);
        daScriptEnvironment::getBound()->g_Program.reset();
        if ( policies.macro_context_collect ) libGroup.collectMacroContexts();
        bool logModule = program->options.getBoolOption("log_module_compile_time",policies.log_module_compile_time);
        // For the entry module (isDep == false) the heaviest remaining work
        // (markExecutableSymbolUse / removeUnusedSymbols / deriveAliases / allocateStack)
        // runs in the caller's executable tail (finalizeCompiledProgram) AFTER this point,
        // so the per-module breakdown here would be misleadingly low. compileDaScript's
        // top-level summary covers the entry's full cost authoritatively.
        if ( logModule && isDep ) {
            auto dt = get_time_usec(times.startTicks) / 1000000.;
            auto macroDelta = ref_time_delta_to_usec(libGroup.compileTimes.macroTicks - times.macroStartTicks);
            logs << "compiler took " << dt << ", " << program->thisModule->name << " (" << fileName << ") -- " << countUsedFunctions(program.get()) << " functions\n"
                 << "\tparse    " << (times.parseUsec    / 1000000.) << "\n"
                 << "\tinfer    " << (times.inferUsec    / 1000000.) << " (" << program->inferPassesUsed << " passes)\n"
                 << "\toptimize " << (times.optUsec      / 1000000.) << "\n"
                 << "\tmacro (in infer) " << (macroDelta   / 1000000.) << "\n"
                 << "\tmacro mods " << (times.macroModUsec / 1000000.) << "\n"
            ;
        } else if ( program->options.getBoolOption("log_compile_time",policies.log_compile_time) ) {
            auto dt = get_time_usec(times.startTicks) / 1000000.;
            logs << "compiler took " << dt << ", " << fileName << "\n";
        }
    }

    static string builtModuleTitle ( Module * mod ) {
        return mod->name.empty() ? string("the main module") : "module '" + mod->name + "'";
    }

    // src/ast/ARCHITECTURE_BUILT.md#built-programs
    static void verifyBuiltOwnership ( Program * program ) {
        auto thisModule = program->thisModule.get();
        auto root = thisModule->module_gc_root.get();
        auto check = [&]( const gc_node * node, const char * kind, const string & name ) {
            if ( node->gc_owner == root ) return;
            program->error(string(kind) + " '" + name + "' was built outside the block of " + builtModuleTitle(thisModule),
                "build every node inside the block of the module that uses it", "", LineInfo(), CompilationError::invalid_module);
        };
        thisModule->functions.foreach([&](auto & fn) { check(fn, "function", fn->name); });
        thisModule->generics.foreach([&](auto & fn) { check(fn, "generic", fn->name); });
        thisModule->globals.foreach([&](auto & var) { check(var, "global", var->name); });
        thisModule->structures.foreach([&](auto & st) { check(st, "structure", st->name); });
        thisModule->enumerations.foreach([&](auto & en) { check(en, "enumeration", en->name); });
    }

    // src/ast/ARCHITECTURE_BUILT.md#built-programs
    static void connectBuiltRequires ( Program * program ) {
        auto thisModule = program->thisModule.get();
        vector<pair<Module *,bool>> required;
        for ( auto & it : thisModule->requireModule ) {
            auto mod = it.first;
            if ( mod->name.empty() || mod->name == "$" ) continue;
            if ( !mod->builtIn && program->thisModuleGroup->findModule(mod->name) != mod ) {
                program->error(builtModuleTitle(thisModule) + " requires module '" + mod->name + "', which is not in this program's module group",
                    "a module built by another make_program can not be required", "", LineInfo(), CompilationError::invalid_module_require);
            } else if ( mod->requireModule.find(thisModule) != mod->requireModule.end() ) {
                program->error(builtModuleTitle(thisModule) + " and module '" + mod->name + "' require each other",
                    "", "", LineInfo(), CompilationError::invalid_module_require);
            } else {
                required.emplace_back(mod, it.second);
            }
        }
        sort(required.begin(), required.end(), [](auto & a, auto & b) { return a.first->name < b.first->name; });
        for ( auto & [mod, pub] : required ) {
            program->library.addModule(mod);
            thisModule->addDependency(mod, pub);
            program->allRequireDecl.push_back(make_tuple(mod, mod->name, mod->fileName, pub, LineInfo()));
        }
    }

    static ProgramPtr buildDaScriptModuleEx ( const string & moduleName, const FileAccessPtr & access, TextWriter & logs,
            ModuleGroup & libGroup, bool isDep, CodeOfPolicies policies, const callable<void (Program *)> & fill ) {
        verifyCodeOfPoliciesStamp(policies);
        CompileEnvScope envScope(daScriptEnvironment::getBound());
        const string fileName;
        ModuleCompileScope scope(moduleName, fileName, logs, libGroup, policies, isDep);
        auto & program = scope.program;
        program->thisModule->isModule = isDep;
        bindCompilingProgram(program, fileName, moduleName, access, logs, libGroup, isDep, policies);
        callCompilationCallback(moduleName, fileName, "build");
        fill(program.get());
        if ( !program->failed() ) verifyBuiltOwnership(program.get());
        if ( !program->failed() ) connectBuiltRequires(program.get());
        scope.times.parseUsec = get_time_usec(scope.times.startTicks);
        libGroup.compileTimes.parse += scope.times.parseUsec;
        if ( program->failed() ) {
            unbindCompilingProgram();
            sort(program->errors.begin(),program->errors.end());
            program->deduplicateErrors();
            program->isCompiling = false;
            return program;
        }
        bool exportAll = isDep || policies.export_all;
        inferAndFinalizeModule(program, fileName, moduleName, access, logs, libGroup, exportAll, isDep, policies, scope.times, false);
        return program;
    }

    ProgramPtr parseDaScript ( const string & fileName, const string & moduleName,
                              const FileAccessPtr & access, TextWriter & logs, ModuleGroup & libGroup,
                              bool exportAll, bool isDep, CodeOfPolicies policies ) {
        return parseDaScriptEx(fileName, moduleName, access, logs, libGroup, exportAll, isDep, policies, true);
    }

    ProgramPtr parseDaScriptNoInfer ( const string & fileName, const string & moduleName,
                                     const FileAccessPtr & access, TextWriter & logs, ModuleGroup & libGroup,
                                     bool exportAll, bool isDep, CodeOfPolicies policies ) {
        return parseDaScriptEx(fileName, moduleName, access, logs, libGroup, exportAll, isDep, policies, false);
    }

    bool addExtraDependency(
        string modName,
        string modFile,
        vector<MissingRecord> & missing,
        vector<RequireRecord> & circular,
        vector<RequireRecord> & notAllowed,
        vector<ModuleInfo> & req,
        das_set<string> & dependencies,
        das_hash_map<string, NamelessModuleReq> & namelessReq,
        vector<NamelessMismatch> & namelessMismatches,
        const FileAccessPtr & access,
        ModuleGroup & libGroup,
        CodeOfPolicies policies,
        TextWriter * log = nullptr) {
        bool hasModule = false;
        for ( auto & mod : req ) {
            if ( mod.moduleName==modName) {
                hasModule = true;
                break;
            }
        }
        if ( !hasModule && !modFile.empty() ) {
            vector<FileInfo *> chain;
            TextWriter tw;
            // vector<ModuleInfo> new_reqs;
            const auto prev_mod = libGroup.getModules();
            auto prev_req = req;
            if ( !getPrerequisits(modFile, access, modName, req, missing, circular, notAllowed, chain,
                dependencies, namelessReq, namelessMismatches, libGroup, &tw, 1, !policies.ignore_shared_modules) ) {
                if ( log ) {
                    *log << "failed to add extra dependency " << modName << " from " << modFile << "\n";
                    *log << "module dependency graph:\n" << tw.str();
                }
                return false;
            }
            for (auto mod : libGroup.getModules()) {
                if (!count(prev_mod.begin(), prev_mod.end(), mod)) {
                    mod->fromExtraDependency = true;
                }
            }
            for (auto &reqR : req) {
                if (!count_if(prev_req.begin(), prev_req.end(), [&reqR](const ModuleInfo &mod) {
                    return mod.moduleName == reqR.moduleName;
                })) {
                    reqR.extraDepModule = true;
                }
            }
            // If the module was already promoted to the global list
            // by a prior compilation reuse it directly instead of
            // recompilation.  Without this, a second Module* with the
            // same nameHash ends up in the library and causes
            // a hash-collision crash in addModule.
            auto promotedMod = Module::requireEx(modName, true);
            if ( promotedMod && promotedMod->promoted && !policies.ignore_shared_modules ) {
                promotedMod->fromExtraDependency = true;
                libGroup.addModule(promotedMod);
                return true;
            }
            auto finfo = access->getFileInfo(modFile);
            ModuleInfo info;
            info.fileName = finfo->name;
            info.importName = "";
            info.moduleName = modName;
            info.extraDepModule = true;
            req.push_back(info);
        }
        return true;
    }

    bool aotModuleHasName ( ProgramPtr program, const ModuleInfo & mod ) {
        if ( bool no_aot = program->options.getBoolOption("no_aot",false); no_aot )
            return true;
        if ( !program->thisModule->name.empty() )
            return true;
        program->error("Module " + mod.moduleName + " is not setup correctly for AOT",
            "module " + mod.moduleName + " is required", "", LineInfo(),
                CompilationError::missing_module_name);
        return false;
    }

    void addNewModules ( ModuleGroup & libGroup, ProgramPtr program ) {
        program->thisModule->freeze();
        libGroup.addModule(program->thisModule.release());
        program->library.foreach([&](Module * pm) -> bool {
            if ( !pm->name.empty() && pm->name!="$" ) {
                if ( !libGroup.findModule(pm->name) ) {
                    libGroup.addModule(pm);
                }
            }
            return true;
        }, "*");
    }

    bool canShareModule ( ProgramPtr program ) {
        // Check if all dependencies are shared too
        bool regFromShar = false;
        for ( auto & reqM : program->thisModule->requireModule ) {
            if ( !reqM.first->builtIn ) {
                program->error("Shared module " + program->thisModule->name + " has incorrect dependency type.",
                    "Can't require " + reqM.first->name + " because its not shared", "", LineInfo(),
                        CompilationError::invalid_module_require);
                regFromShar = true;
            }
        }
        return !regFromShar;
    }

    void writebackModules ( ModuleGroup & libGroup, AstSerializer * serializer_write ) {
        // stream header once, at the head of the storage (a persistent serializer appends
        // several compiles into one stream - only the first one carries the header)
        if ( serializer_write->buffer->writingSize() == 0 ) {
            uint32_t magic = SER_MODULE_STREAM_MAGIC;
            uint32_t version = AstSerializer::getVersion();
            *serializer_write << magic;
            *serializer_write << version;
        }
        // from the cursor: a late walk (requireModuleNow) writes back mid-compile, and the host's
        // writeback at its end must not repeat those records
        for ( size_t pi = serializer_write->writtenModules; pi < serializer_write->parsedModules.size(); ++pi ) {
            auto & [fileName, fileHash, fileSize, program, thisModule, requireNames, requireDecls] = serializer_write->parsedModules[pi];
            *serializer_write << fileHash;
            *serializer_write << fileSize;
            *serializer_write << const_cast<string &>(fileName);
            uint8_t flags = thisModule->registersAtCompile ? 1 : 0;
            *serializer_write << flags;
            uint32_t depCount = uint32_t(program->moduleCacheDependencies.size());
            *serializer_write << depCount;
            for ( auto & dep : program->moduleCacheDependencies ) {
                *serializer_write << get<0>(dep);
                *serializer_write << get<1>(dep);
                *serializer_write << get<2>(dep);
                *serializer_write << get<3>(dep);
            }
            // src/ast/ARCHITECTURE.md#module-cache-read
            uint32_t reqCount = uint32_t(requireNames.size());
            *serializer_write << reqCount;
            for ( auto & req : requireNames ) {
                *serializer_write << req;
            }
            uint32_t declCount = uint32_t(requireDecls.size());
            *serializer_write << declCount;
            for ( auto & decl : requireDecls ) {
                *serializer_write << decl.name;
                *serializer_write << decl.isPublic;
            }
            // record length, backpatched after the payload: lets the reader skip a record
            // that fails to deserialize for an UNCHANGED file and keep serving later ones.
            // Fixed-width u64 on purpose - an adaptive size could not be patched in place.
            uint64_t payload_size = 0;
            size_t len_at = serializer_write->buffer->writingSize();
            serializer_write->serialize(payload_size);
            size_t payload_start = serializer_write->buffer->writingSize();
#if DAS_SERIALIZE_PROFILE
            AstSerializer::ProfRecord profRecord;
            profRecord.file = fileName;
            auto profT0 = ref_time_ticks();
#endif
            if ( thisModule->registersAtCompile ) {
                uint8_t unreadPayload = 0;
                *serializer_write << unreadPayload;
                serializer_write->writingReadyModules.insert(thisModule);
                serializer_write->clearNodeIds();
            } else if ( program->thisModule )  {
                // the program owns its module (entry script) - write as is, never mutate it
                serializer_write->serializeProgram(program, libGroup);
            } else {
                // module was moved into the group by addNewModules - reattach for the write
                program->thisModule.reset(thisModule);
                serializer_write->serializeProgram(program, libGroup);
                program->thisModule.release();
            }
            payload_size = uint64_t(serializer_write->buffer->writingSize() - payload_start);
            serializer_write->buffer->patch(len_at, &payload_size, sizeof(payload_size));
#if DAS_SERIALIZE_PROFILE
            profRecord.usec = get_time_usec(profT0);
            profRecord.payloadBytes = payload_size;
            profRecord.lengthWordBytes = uint64_t(payload_start - len_at);
            serializer_write->profRecords.push_back(profRecord);
#endif
        }
        serializer_write->writtenModules = serializer_write->parsedModules.size();
    }

    void addRttiRequireVariable ( ProgramPtr res, string fileName, const LineInfo & at ) {
        TextWriter ss;
        for ( const auto & arq : res->allRequireDecl ) {
            ss << get<1>(arq) << " ";
        }
        ss << fileName;
        auto rtti_require = new Variable();
        rtti_require->name = "__rtti_require";
        rtti_require->at = at;
        rtti_require->type = new TypeDecl(Type::tString, at);
        rtti_require->init = new ExprConstString(at, ss.str());
        rtti_require->init->type = new TypeDecl(Type::tString, at);
        rtti_require->private_variable = true;
        res->thisModule->addVariable(rtti_require);
        res->setUsed(rtti_require, true);
    }

    void reportChain ( TextWriter & tw, const vector<FileInfo *> & chain ) {
        bool first = true;
        for ( auto fi = chain.rbegin(); fi != chain.rend(); ++fi ) {
            if ( *fi ) {
                tw << "\t" << (first ? "from " : "required from ") << (*fi)->name << "\n";
            }
            first = false;
        }
    }

    ProgramPtr reportPrerequisitesErrors (
            const string & fileName,
            const vector<MissingRecord> & missing,
            const vector<RequireRecord> & circular,
            const vector<RequireRecord> & notAllowed,
            const vector<NamelessMismatch> & namelessMismatches,
            ModuleGroup & libGroup,
            CodeOfPolicies policies ) {
        auto program = make_smart<Program>();
        program->policies = policies;
        program->thisModuleGroup = &libGroup;
        TextWriter err;
        LineInfo at;
        bool first = true;
        auto anchorFirst = [&] ( const vector<FileInfo *> & chain, int32_t line, const string & name ) {
            if ( !first ) return;
            first = false;
            auto fi = find_if(chain.rbegin(), chain.rend(), [] ( FileInfo * f ) { return f != nullptr; });
            if ( fi == chain.rend() ) return;
            at.fileInfo = *fi;
            at.line = at.last_line = line;
            at.column = 8;
            at.last_column = at.column + (int)name.size();
        };
        bool anyNotFound = false;
        for ( auto & mis : missing ) {
            anchorFirst(mis.chain, mis.line, mis.name);
            switch ( mis.hintType ) {
                case MissingHint::FileNotFound: {
                    err << "missing prerequisite '" << mis.name << "'; file not found\n";
                    anyNotFound = true;
                    break;
                }
                case MissingHint::WrongModuleName: {
                    err << "wrong module name '" << mis.hintName << "'; did you mean '" << mis.hintName2 << "'?\n";
                    break;
                }
                case MissingHint::ModuleInfoNotFound: {
                    err << "missing prerequisite '" << mis.name << "'; module info not found";
                    if ( !mis.hintName.empty() ) {
                        err << ", did you mean '" << mis.hintName << "'?\n";
                    } else {
                        err << "\n";
                    }
                    break;
                }
                case MissingHint::DuplicateModule: {
                    err << "several modules with the same name '" << mis.name << "'\nnamely '" << mis.hintName << "' and '" << mis.hintName2 << "'\n";
                    break;
                }
                default: {
                    err << "missing prerequisite '" << mis.name << "'\n";
                    break;
                }
            }
            reportChain(err, mis.chain);
        }
        // A native module whose .shared_module failed to dlopen reports as "file not found",
        // which reads as a path typo. Name the load failures so the real cause is visible.
        if ( anyNotFound ) {
            auto pendingNote = describe_pending_dynamic_modules();
            if ( !pendingNote.empty() ) {
                err << "note: these dynamic modules failed to load - a missing module may live in one of them:\n" << pendingNote;
            }
        }
        for ( auto & mis : circular ) {
            anchorFirst(mis.chain, mis.line, mis.name);
            err << "circular dependency '" << mis.name << "'\n";
            reportChain(err, mis.chain);
        }
        for ( auto & mis : notAllowed ) {
            anchorFirst(mis.chain, mis.line, mis.name);
            if ( mis.cantBeRequired ) {
                err << "module '" << mis.name << "' can't be required here; the project's can_module_be_required hook rejects it\n";
            } else {
                err << "module not allowed '" << mis.name << "'\n";
            }
            reportChain(err, mis.chain);
        }
        for ( auto & nameless : namelessMismatches ) {
            anchorFirst(nameless.chain, nameless.line, nameless.name1);
            err << "module name case conflict: '" << nameless.name1 << "' vs '" << nameless.name2 << "'\n"
                << "'" << nameless.name1 << "' (" << nameless.fileName1 << ") from " << nameless.fromFile1 << "\n"
                << "'" << nameless.name2 << "' (" << nameless.fileName2 << ") from " << nameless.fromFile2 << "\n";
            reportChain(err, nameless.chain);
        }
        if ( err.str().empty() ) {
            err << "can't resolve the prerequisites of '" << fileName << "'\n";
        }
        program->error(err.str(), "", "", at,
                        CompilationError::lookup_module);
        return program;
    }

    void disableSerializationOnDebugger ( vector<ModuleInfo> & req, ModuleCacheStream & stream ) {
        auto & [serializer_read, serializer_write] = stream;
        if ( serializer_read == nullptr && serializer_write == nullptr )
            return;
        // the debugger installs into the environment: once daslib/debug is promoted
        // (first debugger compile), later programs don't list it in req — every compile
        // in this environment is under the debugger, so keep serialization off
        if ( auto dbg = Module::requireEx("debug", true) ) {
            if ( dbg->fileName.find("daslib/debug.das") != string::npos ) {
                LOG(LogLevel::warning) << "das: serialize: disabled, the debugger is installed in this environment ('" << dbg->fileName << "')\n";
                serializer_read = serializer_write = nullptr;
                return;
            }
        }
        for ( auto & mod : req ) {
            if ( mod.fileName.find("daslib/debug.das") != string::npos ) {
                LOG(LogLevel::warning) << "das: serialize: disabled, program requires the debugger ('" << mod.fileName << "')\n";
                serializer_read = serializer_write = nullptr;
                break;
            }
        }
    }

    bool verifyModuleNamesUnique ( const vector<ModuleInfo> & req, TextWriter & logs ) {
        das_hash_map<string, string> fullName;
        for ( auto & r : req ) {
            if ( fullName.find(r.moduleName) != fullName.end() ) {
                logs << "several modules with the same name '" << r.moduleName << "'\n" <<
                        "namely '" << r.fileName << "' and '" << fullName[r.moduleName] << "'\n";
                return false;
            }
            fullName[r.moduleName] = r.fileName;
        }
        return true;
    }

    static uint64_t normalizedPathHash(const string &path, const string &base) {
        auto urlBase = from_file_name(base.c_str());
        auto urlPath = from_file_name(path.c_str());
        urlBase.normalize();
        urlPath.normalize();

        auto urlRelPath = urlPath.removeBaseUri(urlBase);
        urlRelPath.normalize();

        auto relPath = (urlRelPath.status() != URI_SUCCESS ? urlPath : urlRelPath).toUnixFileName();
        return hash_blockz64(reinterpret_cast<const uint8_t *>(relPath.c_str()));
    }

    void logRequireDependencyGraph ( const string & fileName,
                                    const FileAccessPtr & access,
                                    string & modName,
                                    ModuleGroup & libGroup,
                                    TextWriter & logs ) {
        TextWriter tw;
        vector<ModuleInfo> req;
        vector<MissingRecord> missing;
        vector<RequireRecord> circular, notAllowed;
        vector<FileInfo *> chain;
        das_set<string> dependencies;
        das_hash_map<string, NamelessModuleReq> namelessReq;
        vector<NamelessMismatch> namelessMismatches;
        getPrerequisits(fileName, access, modName, req, missing, circular, notAllowed, chain, dependencies, namelessReq, namelessMismatches, libGroup, &tw, 1, false);
        logs << "module dependency graph:\n" << tw.str();
    }

    struct PrerequisiteWalk {
        vector<ModuleInfo>                          req;
        vector<MissingRecord>                       missing;
        vector<RequireRecord>                       circular;
        vector<RequireRecord>                       notAllowed;
        das_set<string>                             dependencies;
        das_hash_map<string, NamelessModuleReq>     namelessReq;
        vector<NamelessMismatch>                    namelessMismatches;
    };

    static const char * JIT_DRIVER_MODULE = "just_in_time";

    // src/ast/ARCHITECTURE_COMPILE_MODULES.md#program-extra-modules
    static bool isWalkedAfterScript ( const pair<string,string> & extraModule, const CodeOfPolicies & policies ) {
        return policies.jit_enabled && extraModule.first == JIT_DRIVER_MODULE;
    }

    static bool hostIsX64 () {
#ifdef DAS_ARCH_X64
        return true;
#else
        return false;
#endif
    }

    // src/ast/ARCHITECTURE_COMPILE_MODULES.md#jit-driver
    JitDriver getJitDriver ( const FileAccessPtr & access, const CodeOfPolicies & policies ) {
        JitDriver driver;
        if ( !policies.jit_enabled || !access ) return driver;
        for ( const auto & em : access->getExtraModules() ) {
            if ( em.first == JIT_DRIVER_MODULE ) {
                driver.moduleName = em.first;
                driver.fileName = em.second;
                driver.hostNamed = true;
                return driver;
            }
        }
        if ( policies.jit_driver.empty() ) return driver;
#if defined(DAS_NO_FILEIO)
        driver.error = "jit_driver: a JIT driver is a file, and this build has no file io";
#else
        if ( !access->getFileInfo(policies.jit_driver) ) {
            driver.error = "jit_driver: can't open the JIT driver '" + policies.jit_driver + "'";
            return driver;
        }
        driver.moduleName = std::filesystem::path(policies.jit_driver.c_str()).stem().generic_string().c_str();
        driver.fileName = policies.jit_driver;
#endif
        return driver;
    }

    // src/ast/ARCHITECTURE_COMPILE_MODULES.md#jit-driver
    JitDriver getDefaultJitDriver ( const FileAccessPtr & access, const CodeOfPolicies & policies ) {
        JitDriver driver;
        bool llvmOnly = policies.jit_exe_mode || policies.jit_emit_object;
        string asmDriver = hostIsX64() && !llvmOnly && access ? access->getModuleInfo("asm/just_in_time_x64_asm", "").fileName : "";
        if ( dasIsFile((getDasRoot() + "/lib/LLVM.dll").c_str()) ) {
            driver.moduleName = JIT_DRIVER_MODULE;
            driver.fileName = daslibFile(access, driver.moduleName);
        } else if ( !asmDriver.empty() ) {
            driver.moduleName = "just_in_time_x64_asm";
            driver.fileName = asmDriver;
        } else {
            driver.error = llvmOnly
                ? "an executable, a library and an object file are written by the LLVM JIT alone, and this build has no LLVM"
                : "this build has no JIT: no LLVM, and the x86-64 JIT of dasAsm is for an x86-64 host that has the dasAsm module";
        }
        return driver;
    }

    static bool scriptTookModuleName ( const PrerequisiteWalk & walk, const pair<string,string> & extraModule, const FileAccessPtr & access ) {
        auto fileInfo = access->getFileInfo(extraModule.second);
        if ( !fileInfo ) return false;
        for ( auto & mod : walk.req ) {
            if ( mod.moduleName == extraModule.first && mod.fileName != fileInfo->name ) return true;
        }
        return false;
    }

    static bool addExtraModule ( PrerequisiteWalk & walk, const FileAccessPtr & access, ModuleGroup & libGroup,
            const CodeOfPolicies & policies, const pair<string,string> & em, bool afterScript ) {
        if ( afterScript && scriptTookModuleName(walk, em, access) ) {
            ModuleInfo taken;
            taken.fileName = access->getFileInfo(em.second)->name;
            taken.moduleName = em.first;
            taken.extraDepModule = true;
            walk.req.push_back(taken);
            return true;
        }
        return addExtraDependency(em.first, em.second, walk.missing, walk.circular, walk.notAllowed, walk.req,
            walk.dependencies, walk.namelessReq, walk.namelessMismatches, access, libGroup, policies, nullptr);
    }

    // src/ast/ARCHITECTURE_COMPILE_MODULES.md#program-extra-modules
    static bool addExtraModules ( PrerequisiteWalk & walk, const FileAccessPtr & access, ModuleGroup & libGroup,
            const CodeOfPolicies & policies, bool afterScript ) {
        bool allGood = true;
        for ( const auto & em : access->getExtraModules() ) {
            if ( isWalkedAfterScript(em, policies) != afterScript ) continue;
            allGood = addExtraModule(walk, access, libGroup, policies, em, afterScript) && allGood;
        }
        return allGood;
    }

    static ProgramPtr addExtraModulesWalkedAfterScript ( const string & fileName, PrerequisiteWalk & walk, const FileAccessPtr & access,
            ModuleGroup & libGroup, const CodeOfPolicies & policies ) {
        auto driver = getJitDriver(access, policies);
        if ( !driver.error.empty() ) {
            auto res = make_smart<Program>();
            res->error(driver.error, "", "", LineInfo(), CompilationError::lookup_module);
            return res;
        }
        bool allGood = addExtraModules(walk, access, libGroup, policies, true);
        if ( !driver.fileName.empty() && !driver.hostNamed ) {
            allGood = addExtraModule(walk, access, libGroup, policies, {driver.moduleName, driver.fileName}, true) && allGood;
        }
        if ( allGood ) return nullptr;
        return reportPrerequisitesErrors(fileName, walk.missing, walk.circular, walk.notAllowed, walk.namelessMismatches, libGroup, policies);
    }

    static ProgramPtr addDefaultDependencies ( const string & fileName, PrerequisiteWalk & walk, const FileAccessPtr & access,
            TextWriter & logs, ModuleGroup & libGroup, const CodeOfPolicies & policies, bool withExtraModules ) {
        [[maybe_unused]] auto builtinModule = Module::require("$");
        DAS_ASSERTF(builtinModule, "Somehow `builtin` module is missing.");
        bool allGood = addExtraDependency("builtin", get_builtin_path(access), walk.missing, walk.circular, walk.notAllowed, walk.req,
            walk.dependencies, walk.namelessReq, walk.namelessMismatches, access, libGroup, policies, &logs);
        if ( !allGood ) {
            auto res = make_smart<Program>();
            res->error("internal error: failed to build builtin.das", logs.str(), "", LineInfo(), CompilationError::internal_module);
            return res;
        }
        if ( withExtraModules ) {
            allGood = addExtraModules(walk, access, libGroup, policies, false);
        }
        if ( !allGood ) {
            return reportPrerequisitesErrors(fileName, walk.missing, walk.circular, walk.notAllowed, walk.namelessMismatches, libGroup, policies);
        }
        return nullptr;
    }

    static ProgramPtr programWithErrors ( const vector<Error> & errors ) {
        auto res = make_smart<Program>();
        for ( auto & err : errors ) res->error(err.what, err.extra, err.fixme, err.at, err.cerr);
        return res;
    }

    static ProgramPtr checkModuleNamesUnique ( const vector<ModuleInfo> & req, TextWriter & logs ) {
        if ( verifyModuleNamesUnique(req, logs) ) return nullptr;
        auto res = make_smart<Program>();
        res->error("Several modules with invalid names", logs.str(), "", LineInfo(),
                   CompilationError::already_declared_module);
        return res;
    }

    ProgramPtr parseDaScriptWithPrerequisits ( const string & fileName,
                                              const FileAccessPtr & access,
                                              TextWriter & logs,
                                              ModuleGroup & libGroup,
                                              CodeOfPolicies policies ) {
        verifyCodeOfPoliciesStamp(policies);
        ReuseCacheGuard rcg;
        PrerequisiteWalk walk;
        vector<FileInfo *> chain;
        string modName;
        if ( auto failed = addDefaultDependencies(fileName, walk, access, logs, libGroup, policies, true) ) {
            return failed;
        }
        if ( !getPrerequisits(fileName, access, modName, walk.req, walk.missing, walk.circular, walk.notAllowed, chain,
                walk.dependencies, walk.namelessReq, walk.namelessMismatches, libGroup, nullptr, 1, !policies.ignore_shared_modules) ) {
            return reportPrerequisitesErrors(fileName, walk.missing, walk.circular, walk.notAllowed, walk.namelessMismatches, libGroup, policies);
        }
        if ( auto failed = addExtraModulesWalkedAfterScript(fileName, walk, access, libGroup, policies) ) {
            return failed;
        }
        if ( auto failed = checkModuleNamesUnique(walk.req, logs) ) {
            return failed;
        }
        auto errors = compileModules(walk.req, access, logs, libGroup, policies, false);
        if ( !errors.empty() ) return programWithErrors(errors);
        return parseDaScriptNoInfer(fileName, modName, access, logs, libGroup, policies.export_all, false, policies);
    }

    static recursive_mutex g_requireModuleNowMutex;

    static void logErrors ( const vector<Error> & errors, TextWriter & logs ) {
        for ( auto & err : errors ) {
            logs << err.at.describe() << ": " << err.what << "\n";
            if ( !err.extra.empty() ) logs << err.extra << "\n";
        }
    }

    // src/ast/ARCHITECTURE.md#require-after-walk
    Module * requireModuleNow ( const string & requireName, const FileAccessPtr & access, TextWriter & logs, CodeOfPolicies policies ) {
        lock_guard<recursive_mutex> guard(g_requireModuleNowMutex);
        verifyCodeOfPoliciesStamp(policies);
        policies.ignore_shared_modules = false;     // src/ast/ARCHITECTURE.md#require-after-walk
        auto env = daScriptEnvironment::getBound();
        // a relative target resolves against the file issuing the require, as a written require would
        auto info = access->getModuleInfo(requireName, env->g_Program ? env->g_Program->thisModule->fileName : string());
        string modName = info.moduleName.empty() ? requireName : info.moduleName;
        if ( auto mod = Module::requireEx(modName, true, requireName, info.fileName) ) return mod;
        if ( info.fileName.empty() ) {
            if ( auto loader = getDeferredModuleLoader(); loader && loader(modName) ) {
                return Module::requireEx(modName, true, requireName, info.fileName);
            }
            logs << "require_module_now: module '" << requireName << "' not found\n";
            return nullptr;
        }
        CompileEnvScope envScope(env);
        ModuleFileCache lateCache;
        if ( policies.module_cache ) {
            auto path = ModuleFileCache::embeddedPath(info.fileName, policies, false);
            lateCache.install(path, path, true);
        }
        ModuleCacheStream stream = lateCache.stream();
        Module * result = nullptr;
        {
            gc_guard compile_gc_scope;
            GcCollectOnExit compile_gc_collect(compile_gc_scope);
            ReuseCacheGuard rcg;
            ModuleGroup libGroup;
            PrerequisiteWalk walk;
            vector<FileInfo *> chain;
            string fileModName;
            bool ok = true;
            if ( auto failed = addDefaultDependencies(info.fileName, walk, access, logs, libGroup, policies, false) ) {
                logErrors(failed->errors, logs);
                ok = false;
            } else if ( !getPrerequisits(info.fileName, access, fileModName, walk.req, walk.missing, walk.circular, walk.notAllowed, chain,
                    walk.dependencies, walk.namelessReq, walk.namelessMismatches, libGroup, nullptr, 1, !policies.ignore_shared_modules) ) {
                logErrors(reportPrerequisitesErrors(info.fileName, walk.missing, walk.circular, walk.notAllowed, walk.namelessMismatches, libGroup, policies)->errors, logs);
                ok = false;
            } else if ( !verifyModuleNamesUnique(walk.req, logs) ) {
                ok = false;
            } else if ( !fileModName.empty() && fileModName != modName ) {
                logs << "require_module_now: '" << info.fileName << "' declares module '" << fileModName
                     << "' - a module required after the walk is named by its file, so it declares `module " << modName << "`\n";
                ok = false;
            }
            if ( ok ) {
                auto target = info;
                target.moduleName = modName;
                target.requireName = requireName;
                walk.req.push_back(target);
                disableSerializationOnDebugger(walk.req, stream);
                auto errors = compileModules(walk.req, access, logs, libGroup, policies, true, false, stream);
                auto mod = libGroup.findModule(modName);
                if ( !errors.empty() ) {
                    logErrors(errors, logs);
                } else if ( !mod || !mod->promoted ) {
                    logs << "require_module_now: module '" << requireName << "' is not shared - a module required after the walk needs `module " << modName << " shared`\n";
                } else {
                    result = mod;
                    if ( stream.write != nullptr
                        && (!stream.read || stream.read->failed || stream.read->resumedCorrupt != 0) ) {
                        writebackModules(libGroup, stream.write);
                    }
                }
            }
            lateCache.finish();
        }
        return result;
    }

    static void finalizeCompiledProgram ( const ProgramPtr & res, const string & fileName, const FileAccessPtr & access,
            TextWriter & logs, const CodeOfPolicies & policies ) {
        bool exportAll = policies.export_all;
        if ( !res->failed() ) {
            if ( res->options.getBoolOption("log_symbol_use") ) {
                res->markSymbolUse(false, false, false, nullptr, &logs);
            }
        }
        if ( policies.aot_module && (res->promoteToBuiltin || res->thisModule->isModule || exportAll) ) {
            if (!res->failed()) {
                if(exportAll)
                    res->markSymbolUse(false,true,true,nullptr);
                else
                    res->markModuleSymbolUse();
            }
            if (!res->failed() && !exportAll)
                res->removeUnusedSymbols();
            if (!res->failed())
                res->deriveAliases(logs,true,false);
            if (!res->failed())
                res->allocateStack(logs,true,false);
        } else {
            if (!res->failed())
                res->markExecutableSymbolUse();
            if (res->getDebugger())
                addRttiRequireVariable(res, fileName, LineInfo(access->getFileInfo(fileName), 1, 1, 1, 1));
            if (!res->failed() && !exportAll)
                res->removeUnusedSymbols();
            if (!res->failed())
                res->deriveAliases(logs,true,false);
            if (!res->failed())
                res->allocateStack(logs,true,false);
        }
        if ( !res->failed() ) {
            res->thisNamespace = "_anon_" + to_string(normalizedPathHash(fileName, getDasRoot()));
        }
    }

    // src/ast/ARCHITECTURE_BUILT.md#built-programs
    ProgramPtr requireDefaultModules ( const FileAccessPtr & access, TextWriter & logs, ModuleGroup & libGroup, CodeOfPolicies & policies ) {
        verifyCodeOfPoliciesStamp(policies);
        CompileEnvScope envScope(daScriptEnvironment::getBound());
        gc_guard require_gc_scope;
        GcCollectOnExit require_gc_collect(require_gc_scope);
        ReuseCacheGuard rcg;
        PrerequisiteWalk walk;
        if ( auto failed = addDefaultDependencies("", walk, access, logs, libGroup, policies, true) ) {
            return failed;
        }
        if ( auto failed = addExtraModulesWalkedAfterScript("", walk, access, libGroup, policies) ) {
            return failed;
        }
        if ( auto failed = checkModuleNamesUnique(walk.req, logs) ) {
            return failed;
        }
        auto errors = compileModules(walk.req, access, logs, libGroup, policies, true);
        return errors.empty() ? nullptr : programWithErrors(errors);
    }

    static const char * refuseBuiltModuleName ( const string & name, ModuleGroup & libGroup ) {
        if ( name.empty() ) return "a module needs a name";
        if ( !isPlainIdentifier(name) || name.find_first_not_of("_") == string::npos ) return "a module name is an identifier";
        for ( auto ch : name ) {
            if ( !isalnum(uint8_t(ch)) && ch != '_' ) return "a module name is an identifier";
        }
        if ( libGroup.findModule(name) || Module::require(name) || is_dynamic_module_deferred(name.c_str()) ) {
            return "a module with this name already exists";
        }
        return nullptr;
    }

    ProgramPtr buildDaScriptModule ( const string & moduleName, const FileAccessPtr & access, TextWriter & logs,
            ModuleGroup & libGroup, CodeOfPolicies & policies, const callable<void (Program *)> & fill ) {
        if ( auto why = refuseBuiltModuleName(moduleName, libGroup) ) {
            auto res = make_smart<Program>();
            res->error("can't build module '" + moduleName + "'", why, "", LineInfo(), CompilationError::invalid_module_name);
            return res;
        }
        auto program = buildDaScriptModuleEx(moduleName, access, logs, libGroup, true, policies, fill);
        policies.threadlock_context |= program->options.getBoolOption("threadlock_context", false);
        if ( !program->failed() ) {
            addNewModules(libGroup, program);
        }
        return program;
    }

    ProgramPtr buildDaScriptProgram ( const FileAccessPtr & access, TextWriter & logs, ModuleGroup & libGroup,
            CodeOfPolicies policies, const callable<void (Program *)> & fill ) {
        gc_guard build_gc_scope;
        GcCollectOnExit build_gc_collect(build_gc_scope);
        auto res = buildDaScriptModuleEx("", access, logs, libGroup, false, policies, fill);
        build_gc_collect.prog = res.get();
        finalizeCompiledProgram(res, "", access, logs, policies);
        if ( !res->failed() ) {
            applyPostCompileMacros(res.get());
        }
        return res;
    }

    bool simulateProgram ( const ProgramPtr & program, Context & context, TextWriter & logs, StackAllocator * sharedStack ) {
        return program->simulate(context, logs, sharedStack);
    }

    ProgramPtr compileDaScript ( const string & fileName,
                                const FileAccessPtr & access,
                                TextWriter & logs,
                                ModuleGroup & libGroup,
                                CodeOfPolicies policies,
                                ModuleCacheStream stream ) {
        verifyCodeOfPoliciesStamp(policies);
        DAS_ASSERTF(policies.no_init_check || (daScriptEnvironment::getBound() && daScriptEnvironment::getBound()->g_modulesInitialized),
            "compileDaScript on an environment that never called Module::Initialize(); "
            "call das::Module::Initialize() after registering modules in this environment.");
        CompileEnvScope envScope(daScriptEnvironment::getBound());
        gc_guard compile_gc_scope;
        GcCollectOnExit compile_gc_collect(compile_gc_scope);
        ReuseCacheGuard rcg;
        bool exportAll = policies.export_all;
        auto time0 = ref_time_ticks();
        libGroup.compileTimes = CompileTimeTotals();
        PrerequisiteWalk walk;
        vector<FileInfo *> chain;
        uint64_t preqT = 0;
        string modName;
        auto prereqOptions = detectPrereqOptions(fileName, access);
        if ( auto failed = addDefaultDependencies(fileName, walk, access, logs, libGroup, policies, true) ) {
            return failed;
        }
        if ( getPrerequisits(fileName, access, modName, walk.req, walk.missing, walk.circular, walk.notAllowed, chain,
                walk.dependencies, walk.namelessReq, walk.namelessMismatches, libGroup, nullptr, 1, !policies.ignore_shared_modules) ) {
            if ( auto failed = addExtraModulesWalkedAfterScript(fileName, walk, access, libGroup, policies) ) {
                return failed;
            }
            preqT = get_time_usec(time0);
            disableSerializationOnDebugger(walk.req, stream);
            if ( auto failed = checkModuleNamesUnique(walk.req, logs) ) {
                return failed;
            }
            for ( const auto & mod : walk.req) {
                if (mod.moduleName == modName) {
                    auto res = make_smart<Program>();
                    TextWriter err;
                    err << "Module '" << modName << "' required for another builtin module (probably debugger/profiler/jit is enabled). Disable conflicting builtin modules.\n";
                    res->error(err.str(), logs.str(), "", LineInfo(),
                               CompilationError::already_declared_module);
                    return res;
                }
            }
            // src/ast/ARCHITECTURE_SHARED.md#shared-promotion
            bool promoteShared = !policies.no_optimizations || policies.promote_shared_unoptimized;
            bool logDag = hasOption(prereqOptions, PrereqOptions::log_compile_dag);
            auto errors = compileModules(walk.req, access, logs, libGroup, policies, promoteShared, logDag, stream);
            if ( !errors.empty() ) return programWithErrors(errors);
            if ( stream.read && !policies.serialize_main_module ) stream.read->seenNewModule = true;
            auto res = parseDaScriptEx(fileName, modName, access, logs, libGroup, exportAll, false, policies, true, stream);
            compile_gc_collect.prog = res.get();
            // writeback all parsed modules from serializer_write.
            // Fires when the stream went stale (failed), or when a resumed record failed
            // the THROWING way (resumedCorrupt) - that stream is damaged and self-heals
            // here; drift-flavored resumes (dasbind) deliberately do not rewrite
            if ( stream.write != nullptr
                && (!stream.read || stream.read->failed || stream.read->resumedCorrupt != 0) ) {
                writebackModules(libGroup, stream.write);
            }
            finalizeCompiledProgram(res, fileName, access, logs, policies);
            if ( res->options.getBoolOption("log_require",false) ) {
                logRequireDependencyGraph(fileName, access, modName, libGroup, logs);
            }
            if ( !res->failed() ) {
                applyPostCompileMacros(res.get());
            }
            if ( res->options.getBoolOption("log_total_compile_time",policies.log_total_compile_time)
                 || res->options.getBoolOption("log_module_compile_time",policies.log_module_compile_time) ) {
                auto totT = get_time_usec(time0);
                logs << "total compile took " << (totT  / 1000000.) << ", " << fileName << " -- " << countUsedFunctions(res.get()) << " functions\n"
                     << "\trequire  " << (preqT    / 1000000.) << "\n"
                     << "\tcache read " << (libGroup.compileTimes.cacheRead / 1000000.) << " (" << libGroup.compileTimes.cacheReadCount << " modules, decode " << ((libGroup.compileTimes.cacheRead - libGroup.compileTimes.cacheFinalize) / 1000000.) << ", finalize " << (libGroup.compileTimes.cacheFinalize / 1000000.) << " of which macro simulate " << (libGroup.compileTimes.cacheMacroSim / 1000000.) << ")\n"
                     << "\tparse    " << (libGroup.compileTimes.parse / 1000000.) << "\n"
                     << "\tinfer    " << (libGroup.compileTimes.infer / 1000000.) << "\n"
                     << "\toptimize " << (libGroup.compileTimes.opt   / 1000000.) << "\n"
                     << "\tmacro (in infer) " << (ref_time_delta_to_usec(libGroup.compileTimes.macroTicks)  / 1000000.) << "\n"
                     << "\tmacro mods " << (libGroup.compileTimes.macroModules / 1000000.) << "\n"
                ;
            }
            return res;
        } else {
            auto res = reportPrerequisitesErrors(fileName, walk.missing, walk.circular, walk.notAllowed, walk.namelessMismatches, libGroup, policies);
            if ( hasOption(prereqOptions, PrereqOptions::log_require) ) {
                logRequireDependencyGraph(fileName, access, modName, libGroup, logs);
            }
            return res;
        }
    }
}
