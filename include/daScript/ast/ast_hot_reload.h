#pragma once

#include "daScript/ast/ast.h"

namespace das {

    class DAS_API HotReload {
    public:
        HotReload();
        ~HotReload();
        void add ( const string & fileName, const ModuleGroup & libGroup, const FileAccessPtr & access );
        vector<string> reload ( const FileAccessPtr & access );
        vector<string> reload ( const FileAccessPtr & access, const vector<string> & changedFiles );
        vector<string> files () const;
    private:
        struct Impl;
        unique_ptr<Impl> impl;
    };
}
