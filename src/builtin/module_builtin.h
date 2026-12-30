#pragma once

#include "daScript/ast/ast.h"

namespace das {
    inline TypeDeclPtr makeJsonPrintFlags() {
        auto ft = new TypeDecl(Type::tBitfield, cppBindingLineInfo());
        ft->alias = "json_print_flags";
        ft->argNames = { "human_readable", "omit_defaults" };
        return ft;
    }

    class Module_BuiltIn : public Module {
    public:
        DAS_COLD Module_BuiltIn();
        virtual ~Module_BuiltIn();
    protected:
        DAS_COLD void addRuntime(ModuleLibrary & lib);
        void addRuntimeSort(ModuleLibrary & lib);
        void addVectorTypes(ModuleLibrary & lib);
        DAS_COLD void addVectorCtor(ModuleLibrary & lib);
        void addArrayTypes(ModuleLibrary & lib);
        void addTime(ModuleLibrary & lib);
        void addMiscTypes(ModuleLibrary & lib);
        virtual ModuleAotType aotRequire ( TextWriter &tw ) const override {
            tw << "#include \"daScript/simulate/bin_serializer.h\"\n";
            tw << "#include \"daScript/simulate/runtime_profile.h\"\n";
            tw << "#include \"daScript/misc/performance_time.h\"\n";
            return ModuleAotType::cpp;
        }
    };
}
