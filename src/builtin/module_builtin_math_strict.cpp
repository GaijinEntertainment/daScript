#include "daScript/misc/platform.h"

#include "module_builtin.h"

#include "daScript/simulate/simulate_nodes.h"
#include "daScript/ast/ast_interop.h"
#include "daScript/ast/ast_policy_types.h"
#include "daScript/ast/ast_simulate.h"
#include "daScript/ast/ast_handle.h"
#include "daScript/simulate/aot_builtin_strict_math.h"

namespace das {

    template <typename SIG> using StrictFn = SIG *;

    static string twinName ( const char * name ) { return string(STRICT_MATH_PREFIX) + name; }

    template <typename FuncArgT, typename FuncT, FuncT fn>
    static void addStrict ( Module & mod, const ModuleLibrary & lib, const char * name, const char * cppName,
            SideEffects seFlags = SideEffects::none ) {
        addExternInlineEx<FuncArgT, FuncT, fn>(mod, lib, twinName(name).c_str(), seFlags, cppName)->privateFunction = true;
    }

    template <typename FuncT, FuncT fn>
    static void addStrictRef ( Module & mod, const ModuleLibrary & lib, const char * name, const char * cppName ) {
        addExtern<FuncT, fn, SimNode_ExtFuncCallAndCopyOrMove>(mod, lib, twinName(name).c_str(), SideEffects::none,
            cppName)->privateFunction = true;
    }

#define ADD_STRICT(SIG, FN, NAME) \
    addStrict<SIG, StrictFn<SIG>, &strict::FN>(mod, lib, NAME, "das::strict::" #FN);
#define ADD_STRICT_REF(SIG, FN, NAME) \
    addStrictRef<StrictFn<SIG>, &strict::FN>(mod, lib, NAME, "das::strict::" #FN);
#define ADD_STRICT_VEC(SIG, NAME, TEMPLATE, ...) \
    addStrict<SIG, decltype(&strict::TEMPLATE<__VA_ARGS__>), &strict::TEMPLATE<__VA_ARGS__>>(mod, lib, NAME, \
        "das::strict::" #TEMPLATE "<" #__VA_ARGS__ ">");

    template <typename VT>
    static void addStrictVector ( Module & mod, const ModuleLibrary & lib, const string & type ) {
        auto cpp = [&]( const char * shape, const char * fn ) {
            return "das::strict::" + string(shape) + "<" + type + (fn ? string(",das::strict::") + fn : "") + ">";
        };
        #define ADD_LANES(SIG, NAME, SHAPE, FN) \
            addStrict<SIG, decltype(&strict::SHAPE<VT,strict::FN>), &strict::SHAPE<VT,strict::FN>>(mod, lib, NAME, cpp(#SHAPE, #FN).c_str());
        #define ADD_MAP1(NAME) ADD_LANES(VT(VT), #NAME, map1, NAME)
        #define ADD_MAP2(NAME) ADD_LANES(VT(VT,VT), #NAME, map2, NAME)
        DAS_STRICT_MATH_FN1(ADD_MAP1)
        DAS_STRICT_MATH_FN2(ADD_MAP2)
        ADD_LANES(VT(VT,VT,VT), "mad", map3, mad)
        ADD_LANES(VT(VT,VT,VT), "lerp", map3, lerp)
        ADD_LANES(VT(VT,VT,VT), "smoothstep", map3, smoothstep_lane)
        ADD_LANES(float(VT), "hadd", reduce, hadd)
        ADD_LANES(float(VT), "hmin", reduce, hmin)
        ADD_LANES(float(VT), "hmax", reduce, hmax)
        ADD_LANES(float(VT), "length", reduce, length)
        ADD_LANES(float(VT), "length_sq", reduce, length_sq)
        ADD_LANES(float(VT), "inv_length", reduce, inv_length)
        ADD_LANES(float(VT), "inv_length_sq", reduce, inv_length_sq)
        ADD_LANES(float(VT,VT), "dot", reduce2, dot)
        ADD_LANES(float(VT,VT), "distance", reduce2, distance)
        ADD_LANES(float(VT,VT), "distance_sq", reduce2, distance_sq)
        ADD_LANES(float(VT,VT), "inv_distance", reduce2, inv_distance)
        ADD_LANES(float(VT,VT), "inv_distance_sq", reduce2, inv_distance_sq)
        ADD_LANES(VT(VT), "normalize", whole1, normalize)
        ADD_LANES(VT(VT), "fast_normalize", whole1, fast_normalize)
        #undef ADD_MAP2
        #undef ADD_MAP1
        #undef ADD_LANES
        addStrict<VT(VT,float,VT), decltype(&strict::mad_scalar<VT>), &strict::mad_scalar<VT>>(mod, lib, "mad",
            cpp("mad_scalar", nullptr).c_str());
        addStrict<VT(VT,VT,float), decltype(&strict::lerp_scalar<VT>), &strict::lerp_scalar<VT>>(mod, lib, "lerp",
            cpp("lerp_scalar", nullptr).c_str());
    }

    void addStrictMath ( Module & mod, const ModuleLibrary & lib ) {
        #define ADD_SCALAR1(NAME) ADD_STRICT(float(float), NAME, #NAME) ADD_STRICT(double(double), NAME, #NAME)
        #define ADD_SCALAR2(NAME) ADD_STRICT(float(float,float), NAME, #NAME) ADD_STRICT(double(double,double), NAME, #NAME)
        DAS_STRICT_MATH_FN1(ADD_SCALAR1)
        DAS_STRICT_MATH_FN2(ADD_SCALAR2)
        #undef ADD_SCALAR2
        #undef ADD_SCALAR1
        ADD_STRICT(float(float,float,float), mad, "mad")
        ADD_STRICT(double(double,double,double), mad, "mad")
        ADD_STRICT(float(float,float,float), lerp, "lerp")
        ADD_STRICT(double(double,double,double), lerp, "lerp")
        ADD_STRICT(float(float,float,float), smoothstep, "smoothstep")
        addStrict<void(float,float &,float &), void (*)(float,float &,float &), &strict::sincos>(mod, lib,
            "sincos", "das::strict::sincos", SideEffects::modifyArgument);
        addStrict<void(double,double &,double &), void (*)(double,double &,double &), &strict::sincos>(mod, lib,
            "sincos", "das::strict::sincos", SideEffects::modifyArgument);
        addStrictVector<float2>(mod, lib, "float2");
        addStrictVector<float3>(mod, lib, "float3");
        addStrictVector<float4>(mod, lib, "float4");
        addStrictVector<vfloat8>(mod, lib, "vfloat8");
        addStrictVector<vfloat16>(mod, lib, "vfloat16");
        addStrict<float3(float3,float3), vec4f (*)(vec4f,vec4f), &strict::vec_cross>(mod, lib, "cross", "das::strict::vec_cross");
        ADD_STRICT_VEC(float2(float2,float2), "reflect", vec_reflect, float2)
        ADD_STRICT_VEC(float3(float3,float3), "reflect", vec_reflect, float3)
        ADD_STRICT_VEC(float2(float2,float2,float), "refract", vec_refract, float2)
        ADD_STRICT_VEC(float3(float3,float3,float), "refract", vec_refract, float3)
        ADD_STRICT_REF(float4x4(const float4x4 &,const float4x4 &), matrix_mul, "*")
        ADD_STRICT_REF(float3x4(const float3x4 &,const float3x4 &), matrix_mul, "*")
        ADD_STRICT_REF(float3x3(const float3x3 &,const float3x3 &), matrix_mul, "*")
        ADD_STRICT(float4(const float4x4 &,float4), matrix_mul, "*")
        ADD_STRICT(float3(const float3x4 &,float3), matrix_mul, "*")
        ADD_STRICT(float3(const float3x3 &,float3), matrix_mul, "*")
        ADD_STRICT(float3(const float3x4 &,float3), matrix_rotate, "rotate")
        ADD_STRICT(float(const float4x4 &), matrix_determinant, "determinant")
        ADD_STRICT(float(const float3x4 &), matrix_determinant, "determinant")
        ADD_STRICT(float(const float3x3 &), matrix_determinant, "determinant")
        ADD_STRICT_REF(float4x4(const float4x4 &), matrix_inverse, "inverse")
        ADD_STRICT_REF(float3x4(const float3x4 &), matrix_inverse, "inverse")
        ADD_STRICT_REF(float3x4(const float3x4 &), matrix_orthonormal_inverse, "orthonormal_inverse")
        ADD_STRICT_REF(float4x4(float,float,float,float), matrix_persp_forward, "persp_forward")
        ADD_STRICT_REF(float4x4(float,float,float,float), matrix_persp_reverse, "persp_reverse")
        ADD_STRICT_REF(float4x4(float3,float3,float3), matrix_look_at, "look_at")
        ADD_STRICT_REF(float4x4(float3,float4,float3), matrix_compose, "compose")
        addStrict<void(const float4x4 &,float3 &,float4 &,float3 &), decltype(&strict::matrix_decompose), &strict::matrix_decompose>(
            mod, lib, "decompose", "das::strict::matrix_decompose", SideEffects::modifyArgument);
        ADD_STRICT(float4(float3,float3), quat_from_unit_arc, "quat_from_unit_arc")
        ADD_STRICT(float4(float3,float), quat_from_unit_vec_ang, "quat_from_unit_vec_ang")
        ADD_STRICT(float4(float3), quat_from_euler, "quat_from_euler")
        ADD_STRICT(float4(float,float,float), quat_from_euler, "quat_from_euler")
        ADD_STRICT(float3(float4), euler_from_quat, "euler_from_quat")
        ADD_STRICT(float4(const float3x3 &), quat_from_matrix, "quat")
        ADD_STRICT(float4(const float3x4 &), quat_from_matrix, "quat")
        ADD_STRICT(float4(const float4x4 &), quat_from_matrix, "quat")
        ADD_STRICT(float4(float4,float4), quat_mul, "quat_mul")
        ADD_STRICT(float3(float4,float3), quat_mul_vec, "quat_mul_vec")
        ADD_STRICT(float4(float,float4,float4), quat_slerp, "quat_slerp")
    }

#undef ADD_STRICT_VEC
#undef ADD_STRICT_REF
#undef ADD_STRICT
}
