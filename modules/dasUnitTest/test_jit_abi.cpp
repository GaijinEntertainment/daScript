#include "daScript/misc/platform.h"

#include "daScript/ast/ast_interop.h"
#include "daScript/ast/ast_handle.h"

#include "module_unitTest.h"
#include "unitTest.h"

AbiCtorId abi_ctor_id ( int32_t v ) { return AbiCtorId(uint32_t(v)); }
int32_t abi_ctor_id_value ( AbiCtorId id ) { return int32_t(id.value); }
AbiCopyId abi_copy_id ( int32_t v ) { return AbiCopyId(uint32_t(v)); }
int32_t abi_copy_id_value ( AbiCopyId id ) { return int32_t(id.value); }
AbiTiny abi_tiny ( das::float3 a ) { return AbiTiny{uint32_t(a.x)}; }
int32_t abi_tiny_value ( AbiTiny t ) { return int32_t(t.value); }
AbiTinyF abi_tiny_f ( das::float3 a ) { return AbiTinyF{uint32_t(a.x)}; }
int32_t abi_tiny_f_value ( AbiTinyF t ) { return int32_t(t.value); }
AbiFloat4 abi_float4 ( float k ) { return AbiFloat4(k, k + 1.0f, k + 2.0f, k + 3.0f); }
float abi_float4_sum ( AbiFloat4 a ) { return a.x + 2.0f * a.y + 3.0f * a.z + 4.0f * a.w; }
AbiQuat abi_quat ( float k ) { return AbiQuat{v_make_vec4f(k, k + 1.0f, k + 2.0f, k + 3.0f)}; }
float abi_quat_sum ( AbiQuat q ) {
    return v_extract_x(q.value) + 2.0f * v_extract_y(q.value) + 3.0f * v_extract_z(q.value) + 4.0f * v_extract_w(q.value);
}

AbiRotor abi_rotor ( das::float4 v ) { return AbiRotor{v_ldu(&v.x)}; }
das::float4 abi_rotor_value ( AbiRotor r ) {
    das::float4 v;
    v_stu(&v.x, r.value);
    return v;
}
AbiRotor abi_rotor_mul ( AbiRotor a, AbiRotor b ) {
    das::float4 l = abi_rotor_value(a), r = abi_rotor_value(b);
    return abi_rotor(das::float4(
        l.w * r.x + l.x * r.w + l.y * r.z - l.z * r.y,
        l.w * r.y - l.x * r.z + l.y * r.w + l.z * r.x,
        l.w * r.z + l.x * r.y - l.y * r.x + l.z * r.w,
        l.w * r.w - l.x * r.x - l.y * r.y - l.z * r.z));
}
AbiRotor abi_rotor_conjugate ( AbiRotor a ) {
    das::float4 v = abi_rotor_value(a);
    return abi_rotor(das::float4(-v.x, -v.y, -v.z, v.w));
}
bool abi_rotor_equ ( AbiRotor a, AbiRotor b ) { return abi_rotor_value(a).w == abi_rotor_value(b).w; }
bool abi_rotor_less ( AbiRotor a, AbiRotor b ) {
    das::float4 l = abi_rotor_value(a), r = abi_rotor_value(b);
    return l.x < r.x && l.y < r.y;
}
bool abi_rotor_gequ ( AbiRotor a, AbiRotor b ) {
    das::float4 l = abi_rotor_value(a), r = abi_rotor_value(b);
    return l.x >= r.x && l.y >= r.y;
}
void abi_rotor_andand ( AbiRotor & a, AbiRotor b ) { a = abi_rotor_mul(a, b); }
bool abi_bool_and_rotor ( bool a, AbiRotor ) { return !a; }
bool abi_bool_or_rotor ( bool a, AbiRotor ) { return !a; }

MAKE_TYPE_FACTORY(AbiRotor, AbiRotor);
MAKE_TYPE_FACTORY(AbiCtorId, AbiCtorId);
MAKE_TYPE_FACTORY(AbiCopyId, AbiCopyId);
MAKE_TYPE_FACTORY(AbiTiny, AbiTiny);
MAKE_TYPE_FACTORY(AbiTinyF, AbiTinyF);

namespace das {
    template <typename TT>
    struct AbiFloat4Alias {
        static TypeDeclPtr make ( const ModuleLibrary & lib, const char * name ) {
            auto t = new TypeDecl(Type::tFloat4, cppBindingLineInfo(lib.getThisModule(), name));
            t->alias = name;
            t->aotAlias = true;
            return t;
        }
    };
    template <> struct typeFactory<AbiFloat4> {
        static TypeDeclPtr make ( const ModuleLibrary & lib ) { return AbiFloat4Alias<AbiFloat4>::make(lib, "AbiFloat4"); }
    };
    template <> struct typeName<AbiFloat4> { constexpr static const char * name() { return "AbiFloat4"; } };
    template <> struct typeFactory<AbiQuat> {
        static TypeDeclPtr make ( const ModuleLibrary & lib ) { return AbiFloat4Alias<AbiQuat>::make(lib, "AbiQuat"); }
    };
    template <> struct typeName<AbiQuat> { constexpr static const char * name() { return "AbiQuat"; } };
}

template <typename TT>
struct AbiIdAnnotation final : ManagedValueAnnotation<TT> {
    AbiIdAnnotation ( ModuleLibrary & mlib, const char * name ) : ManagedValueAnnotation<TT>(mlib, name, name) {}
    virtual bool isLocal() const override { return true; }
    virtual bool hasNonTrivialCtor() const override { return false; }
    virtual bool canBePlacedInContainer() const override { return true; }
};

void Module_UnitTest::addJitAbiTest ( ModuleLibrary & lib ) {
    addAnnotation(new AbiIdAnnotation<AbiCtorId>(lib, "AbiCtorId"));
    addAnnotation(new AbiIdAnnotation<AbiCopyId>(lib, "AbiCopyId"));
    addAnnotation(new AbiIdAnnotation<AbiTiny>(lib, "AbiTiny"));
    addAnnotation(new AbiIdAnnotation<AbiTinyF>(lib, "AbiTinyF"));
    addAnnotation(new AbiIdAnnotation<AbiRotor>(lib, "AbiRotor"));
    addExtern<DAS_BIND_FUN(abi_rotor)>(*this, lib, "abi_rotor", SideEffects::none, "abi_rotor")->arg("v");
    addExtern<DAS_BIND_FUN(abi_rotor_value)>(*this, lib, "abi_rotor_value", SideEffects::none, "abi_rotor_value")->arg("r");
    addExtern<DAS_BIND_FUN(abi_rotor_mul)>(*this, lib, "*", SideEffects::none, "abi_rotor_mul")->args({"a", "b"});
    addExtern<DAS_BIND_FUN(abi_rotor_conjugate)>(*this, lib, "-", SideEffects::none, "abi_rotor_conjugate")->arg("a");
    addExtern<DAS_BIND_FUN(abi_rotor_equ)>(*this, lib, "==", SideEffects::none, "abi_rotor_equ")->args({"a", "b"});
    addExtern<DAS_BIND_FUN(abi_rotor_less)>(*this, lib, "<", SideEffects::none, "abi_rotor_less")->args({"a", "b"});
    addExtern<DAS_BIND_FUN(abi_rotor_gequ)>(*this, lib, ">=", SideEffects::none, "abi_rotor_gequ")->args({"a", "b"});
    addExtern<DAS_BIND_FUN(abi_rotor_andand)>(*this, lib, "&&=", SideEffects::modifyArgument, "abi_rotor_andand")->args({"a", "b"});
    addExtern<DAS_BIND_FUN(abi_bool_and_rotor)>(*this, lib, "&&", SideEffects::none, "abi_bool_and_rotor")->args({"a", "b"});
    addExtern<DAS_BIND_FUN(abi_bool_or_rotor)>(*this, lib, "||", SideEffects::none, "abi_bool_or_rotor")->args({"a", "b"});
    addExtern<DAS_BIND_FUN(abi_ctor_id)>(*this, lib, "abi_ctor_id", SideEffects::none, "abi_ctor_id")->arg("v");
    addExtern<DAS_BIND_FUN(abi_ctor_id_value)>(*this, lib, "abi_value", SideEffects::none, "abi_ctor_id_value")->arg("id");
    addExtern<DAS_BIND_FUN(abi_copy_id)>(*this, lib, "abi_copy_id", SideEffects::none, "abi_copy_id")->arg("v");
    addExtern<DAS_BIND_FUN(abi_copy_id_value)>(*this, lib, "abi_value", SideEffects::none, "abi_copy_id_value")->arg("id");
    addExtern<DAS_BIND_FUN(abi_tiny)>(*this, lib, "abi_tiny", SideEffects::none, "abi_tiny")->arg("a");
    addExtern<DAS_BIND_FUN(abi_tiny_value)>(*this, lib, "abi_value", SideEffects::none, "abi_tiny_value")->arg("t");
    addExtern<DAS_BIND_FUN(abi_tiny_f)>(*this, lib, "abi_tiny_f", SideEffects::none, "abi_tiny_f")->arg("a");
    addExtern<DAS_BIND_FUN(abi_tiny_f_value)>(*this, lib, "abi_value", SideEffects::none, "abi_tiny_f_value")->arg("t");
    addExtern<DAS_BIND_FUN(abi_float4)>(*this, lib, "abi_float4", SideEffects::none, "abi_float4")->arg("k");
    addExtern<DAS_BIND_FUN(abi_float4_sum)>(*this, lib, "abi_float4_sum", SideEffects::none, "abi_float4_sum")->arg("a");
    addExtern<DAS_BIND_FUN(abi_quat)>(*this, lib, "abi_quat", SideEffects::none, "abi_quat")->arg("k");
    addExtern<DAS_BIND_FUN(abi_quat_sum)>(*this, lib, "abi_quat_sum", SideEffects::none, "abi_quat_sum")->arg("q");
}
