#include "daScript/misc/platform.h"

#include "daScript/ast/ast.h"
#include "daScript/simulate/fs_file_info.h"
#include "daScript/das_project_specific.h"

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
