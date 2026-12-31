#include "daScript/misc/platform.h"

#include "module_builtin.h"

#include "daScript/simulate/simulate_nodes.h"
#include "daScript/ast/ast_interop.h"
#include "daScript/ast/ast_policy_types.h"
#include "daScript/ast/ast_simulate.h"
#include "daScript/ast/ast_handle.h"
#include "daScript/simulate/sim_policy.h"
#include "daScript/simulate/aot_builtin_math.h"
#include "daScript/simulate/simulate_visit_op.h"
#include "daScript/misc/performance_time.h"

namespace das {
#define MATH_BIND(SIG, TT, FN, NAME) \
            addExternInlineEx<SIG,DAS_BIND_FUN(SimPolicy<TT>::FN)>(*this, lib, NAME, \
                SideEffects::none, "SimPolicy<" #TT ">::" #FN)
#define ADD_MATH_EX(SIG, TT, FN, NAME, ...) MATH_BIND(SIG, TT, FN, NAME)->args({__VA_ARGS__});
// src/ast/ARCHITECTURE_STRICT_MATH.md#strict-covers
#define ADD_MATH_STRICT_FN(SIG, FN, STRICT, NAME) \
            withStrictNode<DAS_BIND_FUN(STRICT)>(addExternInlineEx<SIG,DAS_BIND_FUN(FN)>(*this, lib, NAME, SideEffects::none, #FN))
#define ADD_MATH_STRICT_EX(SIG, TT, FN, NAME, ...) \
            ADD_MATH_STRICT_FN(SIG, SimPolicy<TT>::FN, SimPolicy<TT>::Strict##FN, NAME)->args({__VA_ARGS__});
#define ADD_MATH_FN1(TT, FN, NAME) ADD_MATH_EX(TT(TT), TT, FN, NAME, "x")
#define ADD_MATH_FN2(TT, FN, NAME) ADD_MATH_EX(TT(TT,TT), TT, FN, NAME, "x", "y")
#define ADD_MATH_FN3(TT, FN, NAME, A, B, C) ADD_MATH_EX(TT(TT,TT,TT), TT, FN, NAME, A, B, C)
#define ADD_MATH_TRIG(TT) \
            ADD_MATH_STRICT_EX(TT(TT), TT, Sin, "sin", "x") \
            ADD_MATH_STRICT_EX(TT(TT), TT, Cos, "cos", "x") \
            ADD_MATH_STRICT_EX(TT(TT), TT, Tan, "tan", "x")
#define ADD_MATH_POW(TT) \
            ADD_MATH_FN1(TT, Exp, "exp") \
            ADD_MATH_FN1(TT, Log, "log") \
            ADD_MATH_FN1(TT, Exp2, "exp2") \
            ADD_MATH_FN1(TT, Log2, "log2") \
            ADD_MATH_FN1(TT, Rcp, "rcp") \
            ADD_MATH_FN1(TT, RcpEst, "rcp_est") \
            ADD_MATH_FN2(TT, Pow, "pow")
#define ADD_MATH_ROUNDING(TT) \
            ADD_MATH_FN1(TT, Floor, "floor") \
            ADD_MATH_FN1(TT, Ceil, "ceil") \
            ADD_MATH_FN1(TT, Fract, "fract") \
            ADD_MATH_FN1(TT, Round, "round") \
            ADD_MATH_FN1(TT, Sat, "saturate")
#define ADD_MATH_COMMON(TT) \
            ADD_MATH_ROUNDING(TT) \
            ADD_MATH_FN1(TT, Sqrt, "sqrt") \
            ADD_MATH_FN1(TT, RSqrt, "rsqrt") \
            ADD_MATH_FN1(TT, RSqrtEst, "rsqrt_est")

#define ADD_MATH_TYPED(TT) \
            ADD_MATH_FN2(TT, Min, "min") \
            ADD_MATH_FN2(TT, Max, "max") \
            ADD_MATH_FN3(TT, Clamp, "clamp", "t", "a", "b") \
            ADD_MATH_FN1(TT, Abs, "abs") \
            ADD_MATH_FN1(TT, Sign, "sign")
#define ADD_MATH_MAD(TT) \
            ADD_MATH_FN3(TT, Mad, "mad", "a", "b", "c")
#define ADD_MATH_MAD_SCALAR(TT, ST) ADD_MATH_EX(TT(TT,ST,TT), TT, MadS, "mad", "a", "b", "c")
#define ADD_MATH_STRICT_MAD(TT) ADD_MATH_STRICT_EX(TT(TT,TT,TT), TT, Mad, "mad", "a", "b", "c")
#define ADD_MATH_STRICT_MAD_SCALAR(TT) ADD_MATH_STRICT_EX(TT(TT,float,TT), TT, MadS, "mad", "a", "b", "c")
#define ADD_MATH_TO_INT_FN(RT, TT, FN, NAME) ADD_MATH_EX(RT(TT), TT, FN, NAME, "x")
#define ADD_MATH_TO_INT(RT, TT) \
            ADD_MATH_TO_INT_FN(RT, TT, Floori, "floori") \
            ADD_MATH_TO_INT_FN(RT, TT, Ceili, "ceili") \
            ADD_MATH_TO_INT_FN(RT, TT, Roundi, "roundi") \
            ADD_MATH_TO_INT_FN(RT, TT, Trunci, "trunci")

    template <typename VecT, int RowC>
    class MatrixAnnotation : public ManagedStructureAnnotation<Matrix<VecT,RowC>> {
        enum { ColC = sizeof(VecT) / sizeof(float) };
    public:
        MatrixAnnotation(ModuleLibrary & lib) :
            ManagedStructureAnnotation<Matrix<VecT,RowC>>( "float" + to_string(ColC) + "x" + to_string(RowC), lib,
                 "float" + to_string(ColC) + "x" + to_string(RowC)) {
            const char * fieldNames [] = {"x","y","z","w"};
            for ( int r=0; r!=RowC; ++r ) {
                this->addFieldEx(fieldNames[r], "m[" + to_string(r) + "]", r*ColC*sizeof(float),
                    new TypeDecl(TypeDecl::getVectorType(Type::tFloat, ColC), cppBindingLineInfo()));
            }
        }
        virtual bool isIndexable ( const TypeDeclPtr & decl ) const override {
            return decl->isIndex();
        }
        static char * jitAtInt ( void * pMat, int32_t row, Context * context, LineInfoArg * at ) {
            auto & mat = *(Matrix<VecT,RowC> *)pMat;
            if ( uint32_t(row)>=RowC ) context->throw_error_at(at, "matrix index out of range %d", row);
            return (char *) &mat.m[uint32_t(row)];
        }
        static char * jitAtUInt ( void * pMat, uint32_t row, Context * context, LineInfoArg * at ) {
            auto & mat = *(Matrix<VecT,RowC> *)pMat;
            if ( row>=RowC ) context->throw_error_at(at, "matrix index out of range %u", row);
            return (char *) &mat.m[row];
        }
        virtual JitTarget jitGetAt ( Type indexType ) const override {
            switch ( indexType ) {
            case Type::tInt:    return jit_target<&jitAtInt>();
            case Type::tUInt:   return jit_target<&jitAtUInt>();
            default:            return {};
            }
        }
        virtual TypeDeclPtr makeIndexType ( ExpressionPtr, ExpressionPtr idx ) const override {
            auto decl = idx->type;
            if ( !decl->isIndex() ) return nullptr;
            auto bt = TypeDecl::getVectorType(Type::tFloat, ColC);
            auto pt = new TypeDecl(bt, idx->at);
            pt->ref = true;
            return pt;
        }
        virtual bool constIndexLayout ( uint32_t & stride, uint32_t & count ) const override {
            stride = sizeof(float)*ColC;
            count = RowC;
            return true;
        }
        virtual SimNode * simulateGetAt ( Context & context, const LineInfo & at, const TypeDeclPtr &,
                                         SimNode * rv, SimNode * idx, uint32_t ofs, bool /*isConst*/ ) const override {
            return context.code->makeNode<SimNode_At>(at, rv, idx,
                                                      uint32_t(sizeof(float)*ColC), ofs, RowC, "matrix[index]");
        }
        virtual SimNode * simulateGetAtR2V ( Context & context, const LineInfo & at, const TypeDeclPtr & readType,
                                            SimNode * rv, SimNode * idx, uint32_t ofs, bool /*isConst*/ ) const override {
            return context.code->makeValueNode<SimNode_AtR2V>(readType->baseType, at, rv, idx,
                                                              uint32_t(sizeof(float)*ColC), ofs, RowC, "matrix[index]");
        }
        virtual bool isRawPod() const override {
            return true;
        }
        virtual bool isPod() const override {
            return true;
        }
    };

    typedef MatrixAnnotation<float4,4> float4x4_ann;
    typedef MatrixAnnotation<float3,4> float3x4_ann;
    typedef MatrixAnnotation<float3,3> float3x3_ann;


    DAS_SIMNODE_CLASSES_BEGIN
    template <typename MatT>
    struct SimNode_MatrixCtor : SimNode_CallBase {
        SimNode_MatrixCtor(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(MatrixCtor);
            V_CALL();
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            auto cmres = cmresEval->evalPtr(context);
            memset ( cmres, 0, sizeof(MatT) );
            return cast<void *>::from(cmres);
        }
    };
    DAS_SIMNODE_CLASSES_END

    template <int r, int c>
    __forceinline void matrix_identity ( float * mat ) {
        for ( int y=0; y!=r; ++y ) {
            for ( int x=0; x!=c; ++x ) {
                *mat++ = x==y ? 1.0f : 0.0f;
            }
        }
    }

    float4x4 float4x4_from_float34 ( const float3x4 & mat ) {
        mat44f res;
        v_mat44_make_from_43ca(res, (const float*)&mat);
        return reinterpret_cast<float4x4&>(res);
    }

    float3x3 float3x3_from_float44 ( const float4x4 & mat ) {
        float3x3 res;
        res.m[0] = vec4f(mat.m[0]);
        res.m[1] = vec4f(mat.m[1]);
        res.m[2] = vec4f(mat.m[2]);
        return res;
    }

    float3x3 float3x3_from_float34 ( const float3x4 & mat ) {
        float3x3 res;
        res.m[0] = vec4f(mat.m[0]);
        res.m[1] = vec4f(mat.m[1]);
        res.m[2] = vec4f(mat.m[2]);
        return res;
    }

    float3x4 float3x4_from_float44 ( const float4x4 & mat ) {
        float3x4 res;
        res.m[0] = vec4f(mat.m[0]);
        res.m[1] = vec4f(mat.m[1]);
        res.m[2] = vec4f(mat.m[2]);
        res.m[3] = vec4f(mat.m[3]);
        return res;
    }

    void float4x4_identity ( float4x4 & mat ) {
        matrix_identity<4,4>((float*)&mat);
    }

    void float3x4_identity ( float3x4 & mat ) {
        matrix_identity<4,3>((float*)&mat);
    }

    void float3x3_identity ( float3x3 & mat ) {
        matrix_identity<3,3>((float*)&mat);
    }

    float3x3 float3x3_neg ( const float3x3 & mat ) {
        float3x3 res;
        res.m[0] = v_neg(mat.m[0]);
        res.m[1] = v_neg(mat.m[1]);
        res.m[2] = v_neg(mat.m[2]);
        return res;
    }

    template <vec4f (VECTORCALL *det)(mat33f_cref m)>
    __forceinline float float3x3_det_with ( const float3x3 & a ) {
        mat33f va;  va.col0 = a.m[0]; va.col1 = a.m[1]; va.col2 = a.m[2];
        return v_extract_x(det(va));
    }

    float float3x3_det ( const float3x3 & a ) { return float3x3_det_with<v_mat33_det>(a); }

    float3x4 float3x4_neg ( const float3x4 & mat ) {
        float3x4 res;
        res.m[0] = v_neg(mat.m[0]);
        res.m[1] = v_neg(mat.m[1]);
        res.m[2] = v_neg(mat.m[2]);
        res.m[3] = v_neg(mat.m[3]);
        return res;
    }

    template <vec4f (VECTORCALL *det)(mat44f_cref m)>
    __forceinline float float4x4_det_with(const float4x4 &a) {
        mat44f va;
        memcpy(&va,&a,sizeof(float4x4));
        return v_extract_x(det(va));
    }

    float float4x4_det(const float4x4 &a) { return float4x4_det_with<v_mat44_det>(a); }

    float4x4 float4x4_identity_m ( void ) {
        float4x4 mat;
        matrix_identity<4,4>((float*)&mat);
        return mat;
    }

    float3x4 float3x4_identity_m ( void ) {
        float3x4 mat;
        matrix_identity<4,3>((float*)&mat);
        return mat;
    }

    float3x3 float3x3_identity_m ( void ) {
        float3x3 mat;
        matrix_identity<3,3>((float*)&mat);
        return mat;
    }

    float4x4 float4x4_translation(float3 xyz) {
        float4x4 mat;
        matrix_identity<4,4>((float*)&mat);
        mat.m[3].x = xyz.x;
        mat.m[3].y = xyz.y;
        mat.m[3].z = xyz.z;
        return mat;
    }

    template <void (VECTORCALL *mul)(mat44f & dest, mat44f_cref m1, mat44f_cref m2)>
    __forceinline float4x4 float4x4_mul_with(const float4x4 &a, const float4x4 &b) {
        mat44f va,vb,res;
        memcpy(&va,&a,sizeof(float4x4));
        memcpy(&vb,&b,sizeof(float4x4));
        mul(res,va,vb);
        return reinterpret_cast<float4x4&>(res);
    }

    float4x4 float4x4_mul(const float4x4 &a, const float4x4 &b) { return float4x4_mul_with<v_mat44_mul>(a, b); }

    template <vec3f (VECTORCALL *mul_vec3)(mat33f_cref m, vec3f v)>
    __forceinline float3x3 float3x3_mul_with(const float3x3 &a, const float3x3 &b) {
        float3x3 res;
        mat33f va;  va.col0 = a.m[0]; va.col1 = a.m[1]; va.col2 = a.m[2];
        vec4f c0 = mul_vec3(va, b.m[0]);
        vec4f c1 = mul_vec3(va, b.m[1]);
        vec4f c2 = mul_vec3(va, b.m[2]);
        res.m[0] = c0;
        res.m[1] = c1;
        res.m[2] = c2;
        return res;
    }

    float3x3 float3x3_mul(const float3x3 &a, const float3x3 &b) { return float3x3_mul_with<v_mat33_mul_vec3>(a, b); }

    float4x4 float4x4_transpose ( const float4x4 & src ) {
        mat44f res;
        memcpy ( &res, &src, sizeof(float4x4) );
        v_mat44_transpose(res.col0, res.col1, res.col2, res.col3);
        return reinterpret_cast<float4x4&>(res);
    }

    float4x4 float4x4_neg( const float4x4 & src) {
        mat44f res;
        res.col0 = v_neg(src.m[0]);
        res.col1 = v_neg(src.m[1]);
        res.col2 = v_neg(src.m[2]);
        res.col3 = v_neg(src.m[3]);
        return reinterpret_cast<float4x4&>(res);
    }

    template <void (VECTORCALL *inverse)(mat44f & dest, mat44f_cref m)>
    __forceinline float4x4 float4x4_inverse_with( const float4x4 & src) {
        mat44f mat, invMat;
        memcpy(&mat, &src, sizeof(float4x4));
        inverse(invMat, mat);
        return reinterpret_cast<float4x4&>(invMat);
    }

    float4x4 float4x4_inverse( const float4x4 & src) { return float4x4_inverse_with<v_mat44_inverse>(src); }

    static float3x3 float3x3_inverse_with ( void (VECTORCALL *inverse)(mat33f & dest, mat33f_cref m), const float3x3 & src ) {
        mat33f mat, invMat;
        mat.col0 = src.m[0];
        mat.col1 = src.m[1];
        mat.col2 = src.m[2];
        inverse(invMat, mat);
        float3x3 res;
        res.m[0] = invMat.col0;
        res.m[1] = invMat.col1;
        res.m[2] = invMat.col2;
        return res;
    }

    float3x3 float3x3_inverse( const float3x3 & src) { return float3x3_inverse_with(&v_mat33_inverse, src); }

    float3x3 float3x3_orthonormal_inverse( const float3x3 & src) {
        return float3x3_inverse_with(&v_mat33_orthonormal_inverse, src);
    }

    float4x4 float4x4_persp_forward(float wk, float hk, float zn, float zf) {
        mat44f mat;
        v_mat44_make_persp_forward(mat, wk, hk, zn, zf);
        return reinterpret_cast<float4x4&>(mat);
    }

    float4x4 float4x4_persp_reverse(float wk, float hk, float zn, float zf) {
        mat44f mat;
        v_mat44_make_persp_reverse(mat, wk, hk, zn, zf);
        return reinterpret_cast<float4x4&>(mat);
    }

    template <void (VECTORCALL *look_at)(mat44f & dest, vec4f eye, vec4f at, vec4f up)>
    __forceinline float4x4 float4x4_look_at_with(float3 eye, float3 at, float3 up) {
        mat44f mat;
        look_at(mat, eye, at, up);
        v_mat44_make_affine(mat);
        return reinterpret_cast<float4x4&>(mat);
    }

    float4x4 float4x4_look_at(float3 eye, float3 at, float3 up) {
        return float4x4_look_at_with<v_mat44_make_look_at>(eye, at, up);
    }

    template <void (VECTORCALL *compose)(mat44f & dest, vec4f pos, quat4f rot, vec4f scale)>
    __forceinline float4x4 float4x4_compose_with(float3 pos, float4 rot, float3 scale) {
        mat44f mat;
        compose(mat, pos, rot, scale);
        return reinterpret_cast<float4x4&>(mat);
    }

    float4x4 float4x4_compose(float3 pos, float4 rot, float3 scale) {
        return float4x4_compose_with<v_mat44_compose>(pos, rot, scale);
    }

    template <void (VECTORCALL *decompose)(mat44f_cref tm, vec3f & pos, quat4f & rot, vec4f & scl)>
    __forceinline void float4x4_decompose_with(const float4x4 & mat, float3 & pos, float4 & rot, float3 & scale) {
        mat44f gmat;
        memcpy(&gmat, &mat, sizeof(float4x4));
        vec3f gpos;
        quat4f grot;
        vec4f gscale;
        decompose(gmat, gpos, grot, gscale);
        pos = gpos;
        rot = grot;
        scale = gscale;
    }

    void float4x4_decompose(const float4x4 & mat, float3 & pos, float4 & rot, float3 & scale) {
        float4x4_decompose_with<v_mat4_decompose>(mat, pos, rot, scale);
    }

    template <quat4f (VECTORCALL *from_unit_arc)(vec3f v0, vec3f v1)>
    __forceinline float4 quat_from_unit_arc_with(float3 v0, float3 v1) {
        return from_unit_arc(vec_loadu3(&v0.x), vec_loadu3(&v1.x));
    }

    float4 quat_from_unit_arc(float3 v0, float3 v1) { return quat_from_unit_arc_with<v_quat_from_unit_arc>(v0, v1); }

    template <quat4f (VECTORCALL *from_unit_vec_ang)(vec3f v, vec4f ang)>
    __forceinline float4 quat_from_unit_vec_ang_with(float3 v, float ang) {
        return from_unit_vec_ang(vec_loadu3(&v.x), v_splats(ang));
    }

    float4 quat_from_unit_vec_ang(float3 v, float ang) {
        return quat_from_unit_vec_ang_with<v_quat_from_unit_vec_ang>(v, ang);
    }

    template <quat4f (VECTORCALL *from_euler)(vec3f angles)>
    __forceinline float4 quat_from_euler_vec_with(float3 v) {
        return from_euler(vec_loadu3(&v.x));
    }

    float4 quat_from_euler_vec(float3 v) { return quat_from_euler_vec_with<v_quat_from_euler>(v); }

    template <quat4f (VECTORCALL *from_euler)(vec3f angles)>
    __forceinline float4 quat_from_euler_with(float x, float y, float z) {
        return from_euler(v_make_vec4f(x, y, z, 0.f));
    }

    float4 quat_from_euler(float x, float y, float z) { return quat_from_euler_with<v_quat_from_euler>(x, y, z); }

    template <vec3f (VECTORCALL *euler_from_quat)(quat4f quat)>
    __forceinline float3 euler_from_quat_vec_with(float4 v) {
        return euler_from_quat(v);
    }

    float3 euler_from_quat_vec(float4 v) { return euler_from_quat_vec_with<v_euler_from_quat>(v); }

    template <quat4f (VECTORCALL *from_mat33)(mat33f_cref m)>
    __forceinline float4 quat_from_float3x3_with(const float3x3 & a) {
        mat33f va;  va.col0 = a.m[0]; va.col1 = a.m[1]; va.col2 = a.m[2];
        return from_mat33(va);
    }

    float4 quat_from_float3x3(const float3x3 & a) { return quat_from_float3x3_with<v_quat_from_mat33>(a); }

    template <quat4f (VECTORCALL *from_mat43)(mat44f_cref m)>
    __forceinline float4 quat_from_float3x4_with(const float3x4 & a) {
        mat44f tm;
        v_mat44_make_from_43cu_unsafe(tm, &a.m[0].x);
        return from_mat43(tm);
    }

    float4 quat_from_float3x4(const float3x4 & a) { return quat_from_float3x4_with<v_quat_from_mat43>(a); }

    template <quat4f (VECTORCALL *from_mat43)(mat44f_cref m)>
    __forceinline float4 quat_from_float4x4_with(const float4x4 & a) {
        mat44f va;
        memcpy(&va,&a,sizeof(float4x4));
        return from_mat43(va);
    }

    float4 quat_from_float4x4(const float4x4 & a) { return quat_from_float4x4_with<v_quat_from_mat43>(a); }

    template <quat4f (VECTORCALL *mul)(quat4f q1, quat4f q2)>
    __forceinline float4 quat_mul_with(float4 q1, float4 q2) {
        return mul(q1, q2);
    }

    float4 quat_mul(float4 q1, float4 q2) { return quat_mul_with<v_quat_mul_quat>(q1, q2); }

    template <vec3f (VECTORCALL *mul_vec3)(quat4f q, vec3f v)>
    __forceinline float3 quat_mul_vec_with(float4 q, float3 v) {
        return mul_vec3(q, v);
    }

    float3 quat_mul_vec(float4 q, float3 v) { return quat_mul_vec_with<v_quat_mul_vec3>(q, v); }

    float4 quat_conjugate(float4 q) {
        return v_quat_conjugate(q);
    }

    template <quat4f (VECTORCALL *slerp)(vec4f t, quat4f a, quat4f b)>
    __forceinline float4 quat_slerp_with(float t, float4 a, float4 b) {
        return slerp(v_splats(t), a, b);
    }

    float4 quat_slerp(float t, float4 a, float4 b) { return quat_slerp_with<v_quat_slerp>(t, a, b); }

    template  <typename SimT, typename RetT>
    class MatrixCTorFn : public BuiltInFunction {
    public:
        __forceinline MatrixCTorFn(const char * fn, const ModuleLibrary & lib, const char * cna = nullptr, bool pbas = true)
        : BuiltInFunction(fn,cna) {
            this->policyBased = pbas;
            this->builtinLinkName = ImplWrapCall<true, NeedVectorWrap<RetT(*)()>::value, RetT(*)(), &ctorFn>::get_builtin_link_name();
            construct(makeBuiltinArgs<RetT>(lib));
        }
        virtual SimNode * makeSimNode ( Context & context, const vector<ExpressionPtr> & ) override {
            return context.code->makeNode<SimT>(at);
        }
        static RetT ctorFn() {
            RetT res;
            memset(&res, 0, sizeof(RetT));
            return res;
        }
        virtual void * getBuiltinAddress() const override {
            constexpr bool IS_CMRES = true;
            return ImplWrapCall<IS_CMRES, NeedVectorWrap<RetT(*)()>::value, RetT(*)(), &ctorFn>::get_builtin_address();
        }
    };

    // src/builtin/ARCHITECTURE.md#c-library-addresses
    template <typename FuncT>
    static void jitCallsCLibrary ( Module & mod, FuncT fn, const char * mangledName ) {
        auto bound = mod.findFunction("@math::" + string(mangledName));
        DAS_VERIFYF(bound, "math has no %s", mangledName);
        static_cast<ExternalFn *>(bound)->builtinAddress = (void *) fn;
    }

    class Module_Math : public Module {
    public:
        DAS_COLD Module_Math() : Module("math") {
            DAS_PROFILE_SECTION("Module_Math");
            ModuleLibrary lib(this);
            lib.addBuiltInModule();
            // constants
            addConstant(*this,"PI",(float)M_PI);
            addConstant(*this,"DBL_PI",(double)M_PI);
            addConstant(*this,"FLT_EPSILON",FLT_EPSILON);
            addConstant(*this,"DBL_EPSILON",DBL_EPSILON);
            // trigonometry functions
            ADD_MATH_TRIG(float)
            ADD_MATH_TRIG(float2)
            ADD_MATH_TRIG(float3)
            ADD_MATH_TRIG(float4)
            // exp functions
            ADD_MATH_POW(float)
            ADD_MATH_POW(float2)
            ADD_MATH_POW(float3)
            ADD_MATH_POW(float4)
            // op3
            ADD_MATH_STRICT_MAD(float)
            ADD_MATH_FN3(float, Lerp, "lerp", "a", "b", "t")
            ADD_MATH_STRICT_MAD(float2)
            ADD_MATH_FN3(float2, Lerp, "lerp", "a", "b", "t")
            ADD_MATH_STRICT_MAD(float3)
            ADD_MATH_FN3(float3, Lerp, "lerp", "a", "b", "t")
            ADD_MATH_STRICT_MAD(float4)
            ADD_MATH_FN3(float4, Lerp, "lerp", "a", "b", "t")
            ADD_MATH_FN2(float2, PowEst, "pow_est")
            ADD_MATH_FN2(float3, PowEst, "pow_est")
            ADD_MATH_FN2(float4, PowEst, "pow_est")
            ADD_MATH_STRICT_MAD_SCALAR(float2)
            ADD_MATH_STRICT_MAD_SCALAR(float3)
            ADD_MATH_STRICT_MAD_SCALAR(float4)
            // op3i - int
            ADD_MATH_MAD(int32_t)
            ADD_MATH_MAD(int2)
            ADD_MATH_MAD(int3)
            ADD_MATH_MAD(int4)
            ADD_MATH_MAD_SCALAR(int2, int)
            ADD_MATH_MAD_SCALAR(int3, int)
            ADD_MATH_MAD_SCALAR(int4, int)
            // op3i - uint
            ADD_MATH_MAD(uint32_t)
            ADD_MATH_MAD(uint2)
            ADD_MATH_MAD(uint3)
            ADD_MATH_MAD(uint4)
            ADD_MATH_MAD_SCALAR(uint2, uint32_t)
            ADD_MATH_MAD_SCALAR(uint3, uint32_t)
            ADD_MATH_MAD_SCALAR(uint4, uint32_t)
            // and double
            ADD_MATH_STRICT_MAD(double)
            ADD_MATH_FN3(double, Lerp, "lerp", "a", "b", "t")
            // double common (sqrt/rsqrt/rcp already registered as externs below)
            ADD_MATH_ROUNDING(double)
            //common
            ADD_MATH_COMMON(float)
            ADD_MATH_COMMON(float2)
            ADD_MATH_COMMON(float3)
            ADD_MATH_COMMON(float4)
            ADD_MATH_TYPED(int32_t)
            ADD_MATH_TYPED(int2)
            ADD_MATH_TYPED(int3)
            ADD_MATH_TYPED(int4)
            ADD_MATH_TYPED(uint32_t)
            ADD_MATH_TYPED(uint2)
            ADD_MATH_TYPED(uint3)
            ADD_MATH_TYPED(uint4)
            ADD_MATH_TYPED(float)
            ADD_MATH_TYPED(float2)
            ADD_MATH_TYPED(float3)
            ADD_MATH_TYPED(float4)
            ADD_MATH_TYPED(double)
            ADD_MATH_TYPED(int64_t)
            ADD_MATH_TYPED(uint64_t)
            addExternInline<DAS_BIND_FUN(uint32_hash)>(*this, lib, "uint32_hash", SideEffects::none, "uint32_hash")->arg("seed");
            addExternInline<DAS_BIND_FUN(uint_noise1D)>(*this, lib, "uint_noise_1D", SideEffects::none, "uint_noise1D")->args({"position","seed"});
            addExternInline<DAS_BIND_FUN(uint_noise2D_int2)>(*this, lib, "uint_noise_2D", SideEffects::none, "uint_noise2D_int2")->args({"position","seed"});
            addExternInline<DAS_BIND_FUN(uint_noise3D_int3)>(*this, lib, "uint_noise_3D", SideEffects::none, "uint_noise3D_int3")->args({"position","seed"});
            addExternInlineEx<float(float2,float2),DAS_BIND_FUN(dot2)>(*this, lib, "dot", SideEffects::none, "dot2")->args({"x","y"});
            ADD_MATH_STRICT_FN(float(float3,float3), dot3, strict_dot3, "dot")->args({"x","y"});
            addExternInlineEx<float(float4,float4),DAS_BIND_FUN(dot4)>(*this, lib, "dot", SideEffects::none, "dot4")->args({"x","y"});
            addExternInlineEx<float(float2),DAS_BIND_FUN(hmin2)>(*this, lib, "hmin", SideEffects::none, "hmin2")->arg("a");
            addExternInlineEx<float(float3),DAS_BIND_FUN(hmin3)>(*this, lib, "hmin", SideEffects::none, "hmin3")->arg("a");
            addExternInlineEx<float(float4),DAS_BIND_FUN(hmin4)>(*this, lib, "hmin", SideEffects::none, "hmin4")->arg("a");
            addExternInlineEx<float(float2),DAS_BIND_FUN(hmax2)>(*this, lib, "hmax", SideEffects::none, "hmax2")->arg("a");
            addExternInlineEx<float(float3),DAS_BIND_FUN(hmax3)>(*this, lib, "hmax", SideEffects::none, "hmax3")->arg("a");
            addExternInlineEx<float(float4),DAS_BIND_FUN(hmax4)>(*this, lib, "hmax", SideEffects::none, "hmax4")->arg("a");
            addExternInlineEx<float(float2),DAS_BIND_FUN(hadd2)>(*this, lib, "hadd", SideEffects::none, "hadd2")->arg("a");
            addExternInlineEx<float(float3),DAS_BIND_FUN(hadd3)>(*this, lib, "hadd", SideEffects::none, "hadd3")->arg("a");
            ADD_MATH_STRICT_FN(float(float4), hadd4, strict_hadd4, "hadd")->arg("a");
            addExternInlineEx<float3(float3,float3),DAS_BIND_FUN(cross3)>(*this, lib, "cross", SideEffects::none, "cross3")->args({"x","y"});
            addExternInlineEx<float2(float2),DAS_BIND_FUN(normalize2)>(*this, lib, "fast_normalize", SideEffects::none, "normalize2")->arg("x");
            ADD_MATH_STRICT_FN(float3(float3), normalize3, strict_normalize3, "fast_normalize")->arg("x");
            addExternInlineEx<float4(float4),DAS_BIND_FUN(normalize4)>(*this, lib, "fast_normalize", SideEffects::none, "normalize4")->arg("x");
            addExternInlineEx<float2(float2),DAS_BIND_FUN(safe_normalize2)>(*this, lib, "normalize", SideEffects::none, "safe_normalize2")->arg("x");
            ADD_MATH_STRICT_FN(float3(float3), safe_normalize3, strict_safe_normalize3, "normalize")->arg("x");
            ADD_MATH_STRICT_FN(float4(float4), safe_normalize4, strict_safe_normalize4, "normalize")->arg("x");
            addExternInlineEx<float(float2),DAS_BIND_FUN(length2)>(*this, lib, "length", SideEffects::none, "length2")->arg("x");
            ADD_MATH_STRICT_FN(float(float3), length3, strict_length3, "length")->arg("x");
            addExternInlineEx<float(float4),DAS_BIND_FUN(length4)>(*this, lib, "length", SideEffects::none, "length4")->arg("x");
            addExternInlineEx<float(float2),DAS_BIND_FUN(invlength2)>(*this, lib, "inv_length", SideEffects::none,"invlength2")->arg("x");
            ADD_MATH_STRICT_FN(float(float3), invlength3, strict_invlength3, "inv_length")->arg("x");
            addExternInlineEx<float(float4),DAS_BIND_FUN(invlength4)>(*this, lib, "inv_length", SideEffects::none,"invlength4")->arg("x");
            addExternInlineEx<float(float2),DAS_BIND_FUN(invlengthSq2)>(*this, lib, "inv_length_sq", SideEffects::none, "invlengthSq2")->arg("x");
            ADD_MATH_STRICT_FN(float(float3), invlengthSq3, strict_invlengthSq3, "inv_length_sq")->arg("x");
            addExternInlineEx<float(float4),DAS_BIND_FUN(invlengthSq4)>(*this, lib, "inv_length_sq", SideEffects::none, "invlengthSq4")->arg("x");
            addExternInlineEx<float(float2),DAS_BIND_FUN(lengthSq2)>(*this, lib, "length_sq", SideEffects::none, "lengthSq2")->arg("x");
            ADD_MATH_STRICT_FN(float(float3), lengthSq3, strict_lengthSq3, "length_sq")->arg("x");
            addExternInlineEx<float(float4),DAS_BIND_FUN(lengthSq4)>(*this, lib, "length_sq", SideEffects::none, "lengthSq4")->arg("x");
            addExternInlineEx<float(float2,float2),DAS_BIND_FUN(distance2)>(*this, lib, "distance", SideEffects::none, "distance2")->args({"x","y"});
            addExternInlineEx<float(float2,float2),DAS_BIND_FUN(distanceSq2)>(*this, lib, "distance_sq", SideEffects::none, "distanceSq2")->args({"x","y"});
            addExternInlineEx<float(float2,float2),DAS_BIND_FUN(invdistance2)>(*this, lib, "inv_distance", SideEffects::none, "invdistance2")->args({"x","y"});
            addExternInlineEx<float(float2,float2),DAS_BIND_FUN(invdistanceSq2)>(*this, lib, "inv_distance_sq", SideEffects::none, "invdistanceSq2")->args({"x","y"});
            ADD_MATH_STRICT_FN(float(float3,float3), distance3, strict_distance3, "distance")->args({"x","y"});
            ADD_MATH_STRICT_FN(float(float3,float3), distanceSq3, strict_distanceSq3, "distance_sq")->args({"x","y"});
            ADD_MATH_STRICT_FN(float(float3,float3), invdistance3, strict_invdistance3, "inv_distance")->args({"x","y"});
            ADD_MATH_STRICT_FN(float(float3,float3), invdistanceSq3, strict_invdistanceSq3, "inv_distance_sq")->args({"x","y"});
            addExternInlineEx<float(float4,float4),DAS_BIND_FUN(distance4)>(*this, lib, "distance", SideEffects::none, "distance4")->args({"x","y"});
            addExternInlineEx<float(float4,float4),DAS_BIND_FUN(distanceSq4)>(*this, lib, "distance_sq", SideEffects::none, "distanceSq4")->args({"x","y"});
            addExternInlineEx<float(float4,float4),DAS_BIND_FUN(invdistance4)>(*this, lib, "inv_distance", SideEffects::none, "invdistance4")->args({"x","y"});
            addExternInlineEx<float(float4,float4),DAS_BIND_FUN(invdistanceSq4)>(*this, lib, "inv_distance_sq", SideEffects::none, "invdistanceSq4")->args({"x","y"});
            addExternInlineEx<float2(float2,float2,float),DAS_BIND_FUN(lerp_vec_float)>(*this, lib, "lerp", SideEffects::none, "lerp_vec_float")->args({"a", "b", "t"});
            addExternInlineEx<float3(float3,float3,float),DAS_BIND_FUN(lerp_vec_float)>(*this, lib, "lerp", SideEffects::none, "lerp_vec_float")->args({"a", "b", "t"});
            addExternInlineEx<float4(float4,float4,float),DAS_BIND_FUN(lerp_vec_float)>(*this, lib, "lerp", SideEffects::none, "lerp_vec_float")->args({"a", "b", "t"});
            addExternInlineEx<float(float,float),DAS_BIND_FUN(step_float)>(*this, lib, "step", SideEffects::none, "step_float")->args({"edge","x"});
            addExternInlineEx<float2(float2,float2),DAS_BIND_FUN(step_vec)>(*this, lib, "step", SideEffects::none, "step_vec")->args({"edge","x"});
            addExternInlineEx<float3(float3,float3),DAS_BIND_FUN(step_vec)>(*this, lib, "step", SideEffects::none, "step_vec")->args({"edge","x"});
            addExternInlineEx<float4(float4,float4),DAS_BIND_FUN(step_vec)>(*this, lib, "step", SideEffects::none, "step_vec")->args({"edge","x"});
            addExternInlineEx<float(float,float,float),DAS_BIND_FUN(smoothstep_float)>(*this, lib, "smoothstep", SideEffects::none, "smoothstep_float")->args({"edge0","edge1","x"});
            addExternInlineEx<float2(float2,float2,float2),DAS_BIND_FUN(smoothstep_vec)>(*this, lib, "smoothstep", SideEffects::none, "smoothstep_vec")->args({"edge0","edge1","x"});
            addExternInlineEx<float3(float3,float3,float3),DAS_BIND_FUN(smoothstep_vec)>(*this, lib, "smoothstep", SideEffects::none, "smoothstep_vec")->args({"edge0","edge1","x"});
            addExternInlineEx<float4(float4,float4,float4),DAS_BIND_FUN(smoothstep_vec)>(*this, lib, "smoothstep", SideEffects::none, "smoothstep_vec")->args({"edge0","edge1","x"});
            addExternInlineEx<float(float),DAS_BIND_FUN(radians_float)>(*this, lib, "radians", SideEffects::none, "radians_float")->arg("deg");
            addExternInlineEx<float2(float2),DAS_BIND_FUN(radians_vec)>(*this, lib, "radians", SideEffects::none, "radians_vec")->arg("deg");
            addExternInlineEx<float3(float3),DAS_BIND_FUN(radians_vec)>(*this, lib, "radians", SideEffects::none, "radians_vec")->arg("deg");
            addExternInlineEx<float4(float4),DAS_BIND_FUN(radians_vec)>(*this, lib, "radians", SideEffects::none, "radians_vec")->arg("deg");
            addExternInlineEx<float(float),DAS_BIND_FUN(degrees_float)>(*this, lib, "degrees", SideEffects::none, "degrees_float")->arg("rad");
            addExternInlineEx<float2(float2),DAS_BIND_FUN(degrees_vec)>(*this, lib, "degrees", SideEffects::none, "degrees_vec")->arg("rad");
            addExternInlineEx<float3(float3),DAS_BIND_FUN(degrees_vec)>(*this, lib, "degrees", SideEffects::none, "degrees_vec")->arg("rad");
            addExternInlineEx<float4(float4),DAS_BIND_FUN(degrees_vec)>(*this, lib, "degrees", SideEffects::none, "degrees_vec")->arg("rad");

            // unique float functions
            addExternInline<DAS_BIND_FUN(fisnan)>(*this, lib, "is_nan", SideEffects::none, "fisnan")->arg("x");
            addExternInline<DAS_BIND_FUN(fisfinite)>(*this, lib, "is_finite", SideEffects::none, "fisfinite")->arg("x");
            //double functions
            addExternInline<DAS_BIND_FUN(disnan)>(*this, lib, "is_nan", SideEffects::none, "disnan")->arg("x");
            addExternInline<DAS_BIND_FUN(disfinite)>(*this, lib, "is_finite", SideEffects::none, "disfinite")->arg("x");
            addExternInline<DAS_BIND_FUN(dsqrt)>(*this, lib, "sqrt",   SideEffects::none, "dsqrt")->arg("x");
            addExternInline<DAS_BIND_FUN(dexp)>(*this, lib, "exp",     SideEffects::none, "dexp")->arg("x");
            addExternInline<DAS_BIND_FUN(drcp)>(*this, lib, "rcp",     SideEffects::none, "drcp")->arg("x");
            addExternInline<DAS_BIND_FUN(dlog)>(*this, lib, "log",     SideEffects::none, "dlog")->arg("x");
            addExternInline<DAS_BIND_FUN(dpow)>(*this, lib, "pow",     SideEffects::none, "dpow")->args({"x","y"});
            addExternInline<DAS_BIND_FUN(dexp2)>(*this, lib, "exp2",   SideEffects::none, "dexp2")->arg("x");
            addExternInline<DAS_BIND_FUN(dlog2)>(*this, lib, "log2",   SideEffects::none, "dlog2")->arg("x");
            addExternInline<DAS_BIND_FUN(dsin)>(*this, lib, "sin",     SideEffects::none, "dsin")->arg("x");
            addExternInline<DAS_BIND_FUN(dcos)>(*this, lib, "cos",     SideEffects::none, "dcos")->arg("x");
            addExternInline<DAS_BIND_FUN(dasin)>(*this, lib, "asin",   SideEffects::none, "dasin")->arg("x");
            addExternInline<DAS_BIND_FUN(dacos)>(*this, lib, "acos",   SideEffects::none, "dacos")->arg("x");
            addExternInline<DAS_BIND_FUN(dsafe_asin)>(*this, lib, "safe_asin",   SideEffects::none, "dsafe_asin")->arg("x");
            addExternInline<DAS_BIND_FUN(dsafe_acos)>(*this, lib, "safe_acos",   SideEffects::none, "dsafe_acos")->arg("x");
            addExternInline<DAS_BIND_FUN(dtan)>(*this, lib, "tan",     SideEffects::none, "dtan")->arg("x");
            addExternInline<DAS_BIND_FUN(datan)>(*this, lib, "atan",   SideEffects::none, "datan")->arg("x");
            addExternInline<DAS_BIND_FUN(datan2)>(*this, lib, "atan2", SideEffects::none, "datan2")->args({"y","x"});
            addExternInline<DAS_BIND_FUN(dsinh)>(*this, lib, "sinh", SideEffects::none, "dsinh")->arg("x");
            addExternInline<DAS_BIND_FUN(dcosh)>(*this, lib, "cosh", SideEffects::none, "dcosh")->arg("x");
            addExternInline<DAS_BIND_FUN(dtanh)>(*this, lib, "tanh", SideEffects::none, "dtanh")->arg("x");
            addExternInline<DAS_BIND_FUN(dasinh)>(*this, lib, "asinh", SideEffects::none, "dasinh")->arg("x");
            addExternInline<DAS_BIND_FUN(dacosh)>(*this, lib, "acosh", SideEffects::none, "dacosh")->arg("x");
            addExternInline<DAS_BIND_FUN(datanh)>(*this, lib, "atanh", SideEffects::none, "datanh")->arg("x");
            addExternInline<DAS_BIND_FUN(dlog10)>(*this, lib, "log10", SideEffects::none, "dlog10")->arg("x");
            addExternInline<DAS_BIND_FUN(dlog1p)>(*this, lib, "log1p", SideEffects::none, "dlog1p")->arg("x");
            addExternInline<DAS_BIND_FUN(dexpm1)>(*this, lib, "expm1", SideEffects::none, "dexpm1")->arg("x");
            addExternInline<DAS_BIND_FUN(dcbrt)>(*this, lib, "cbrt", SideEffects::none, "dcbrt")->arg("x");
            addExternInline<DAS_BIND_FUN(dtrunc)>(*this, lib, "trunc", SideEffects::none, "dtrunc")->arg("x");
            addExternInline<DAS_BIND_FUN(dhypot)>(*this, lib, "hypot", SideEffects::none, "dhypot")->args({"x","y"});
            addExternInline<DAS_BIND_FUN(dfmod)>(*this, lib, "fmod", SideEffects::none, "dfmod")->args({"x","y"});
            addExternInline<DAS_BIND_FUN(dremainder)>(*this, lib, "remainder", SideEffects::none, "dremainder")->args({"x","y"});
            withStrictNode<DAS_BIND_FUN(strict_sincos)>(addExternInline<DAS_BIND_FUN(sincosF)>(*this, lib, "sincos",
                SideEffects::modifyArgument, "sincosF"))->args({"x","s","c"});
            addExternInline<DAS_BIND_FUN(sincosD)>(*this, lib, "sincos", SideEffects::modifyArgument, "sincosD")->args({"x","s","c"});
            addExternInline<DAS_BIND_FUN(fexp_std)>(*this, lib, "exp_std", SideEffects::none, "fexp_std")->arg("x");
            addExternInline<DAS_BIND_FUN(fexp_est)>(*this, lib, "exp_est", SideEffects::none, "fexp_est")->arg("x");
            // too big for intrinsic
            addExternInline<DAS_BIND_FUN(fasin)>(*this, lib, "asin", SideEffects::none, "fasin")->arg("x");
            addExternInline<DAS_BIND_FUN(facos)>(*this, lib, "acos", SideEffects::none, "facos")->arg("x");
            addExternInline<DAS_BIND_FUN(fsafe_asin)>(*this, lib, "safe_asin", SideEffects::none, "fsafe_asin")->arg("x");
            addExternInline<DAS_BIND_FUN(fsafe_acos)>(*this, lib, "safe_acos", SideEffects::none, "fsafe_acos")->arg("x");
            addExternInline<DAS_BIND_FUN(fatan)>(*this, lib, "atan", SideEffects::none, "fatan")->arg("x");
            withStrictNode<DAS_BIND_FUN(strict_fatan_est)>(addExternInline<DAS_BIND_FUN(fatan_est)>(*this, lib, "atan_est", SideEffects::none, "fatan_est"))->arg("x");
            addExternInline<DAS_BIND_FUN(fatan2)>(*this, lib, "atan2", SideEffects::none, "fatan2")->args({"y","x"});
            withStrictNode<DAS_BIND_FUN(strict_fatan2_est)>(addExternInline<DAS_BIND_FUN(fatan2_est)>(*this, lib, "atan2_est", SideEffects::none, "fatan2_est"))->args({"y","x"});
            addExternInline<DAS_BIND_FUN(fsinh)>(*this, lib, "sinh", SideEffects::none, "fsinh")->arg("x");
            addExternInline<DAS_BIND_FUN(fcosh)>(*this, lib, "cosh", SideEffects::none, "fcosh")->arg("x");
            addExternInline<DAS_BIND_FUN(ftanh)>(*this, lib, "tanh", SideEffects::none, "ftanh")->arg("x");
            addExternInline<DAS_BIND_FUN(fasinh)>(*this, lib, "asinh", SideEffects::none, "fasinh")->arg("x");
            addExternInline<DAS_BIND_FUN(facosh)>(*this, lib, "acosh", SideEffects::none, "facosh")->arg("x");
            addExternInline<DAS_BIND_FUN(fatanh)>(*this, lib, "atanh", SideEffects::none, "fatanh")->arg("x");
            addExternInline<DAS_BIND_FUN(flog10)>(*this, lib, "log10", SideEffects::none, "flog10")->arg("x");
            addExternInline<DAS_BIND_FUN(flog1p)>(*this, lib, "log1p", SideEffects::none, "flog1p")->arg("x");
            addExternInline<DAS_BIND_FUN(fexpm1)>(*this, lib, "expm1", SideEffects::none, "fexpm1")->arg("x");
            addExternInline<DAS_BIND_FUN(fcbrt)>(*this, lib, "cbrt", SideEffects::none, "fcbrt")->arg("x");
            addExternInline<DAS_BIND_FUN(ftrunc)>(*this, lib, "trunc", SideEffects::none, "ftrunc")->arg("x");
            addExternInline<DAS_BIND_FUN(fhypot)>(*this, lib, "hypot", SideEffects::none, "fhypot")->args({"x","y"});
            addExternInline<DAS_BIND_FUN(ffmod)>(*this, lib, "fmod", SideEffects::none, "ffmod")->args({"x","y"});
            addExternInline<DAS_BIND_FUN(fremainder)>(*this, lib, "remainder", SideEffects::none, "fremainder")->args({"x","y"});
            ADD_MATH_STRICT_FN(float2(float2), vasin, strict_asin, "asin")->arg("x");
            ADD_MATH_STRICT_FN(float3(float3), vasin, strict_asin, "asin")->arg("x");
            ADD_MATH_STRICT_FN(float4(float4), vasin, strict_asin, "asin")->arg("x");
            ADD_MATH_STRICT_FN(float2(float2), vacos, strict_acos, "acos")->arg("x");
            ADD_MATH_STRICT_FN(float3(float3), vacos, strict_acos, "acos")->arg("x");
            ADD_MATH_STRICT_FN(float4(float4), vacos, strict_acos, "acos")->arg("x");
            ADD_MATH_STRICT_FN(float2(float2), vsafe_asin, strict_safe_asin, "safe_asin")->arg("x");
            ADD_MATH_STRICT_FN(float3(float3), vsafe_asin, strict_safe_asin, "safe_asin")->arg("x");
            ADD_MATH_STRICT_FN(float4(float4), vsafe_asin, strict_safe_asin, "safe_asin")->arg("x");
            ADD_MATH_STRICT_FN(float2(float2), vsafe_acos, strict_safe_acos, "safe_acos")->arg("x");
            ADD_MATH_STRICT_FN(float3(float3), vsafe_acos, strict_safe_acos, "safe_acos")->arg("x");
            ADD_MATH_STRICT_FN(float4(float4), vsafe_acos, strict_safe_acos, "safe_acos")->arg("x");
            ADD_MATH_STRICT_FN(float2(float2), vatan, strict_atan, "atan")->arg("x");
            ADD_MATH_STRICT_FN(float3(float3), vatan, strict_atan, "atan")->arg("x");
            ADD_MATH_STRICT_FN(float4(float4), vatan, strict_atan, "atan")->arg("x");
            ADD_MATH_STRICT_FN(float2(float2), vatan_est, strict_atan_est, "atan_est")->arg("x");
            ADD_MATH_STRICT_FN(float3(float3), vatan_est, strict_atan_est, "atan_est")->arg("x");
            ADD_MATH_STRICT_FN(float4(float4), vatan_est, strict_atan_est, "atan_est")->arg("x");
            ADD_MATH_STRICT_FN(float2(float2,float2), vatan2, strict_atan2, "atan2")->args({"y","x"});
            ADD_MATH_STRICT_FN(float3(float3,float3), vatan2, strict_atan2, "atan2")->args({"y","x"});
            ADD_MATH_STRICT_FN(float4(float4,float4), vatan2, strict_atan2, "atan2")->args({"y","x"});
            ADD_MATH_STRICT_FN(float2(float2,float2), vatan2_est, strict_atan2_est, "atan2_est")->args({"y","x"});
            ADD_MATH_STRICT_FN(float3(float3,float3), vatan2_est, strict_atan2_est, "atan2_est")->args({"y","x"});
            ADD_MATH_STRICT_FN(float4(float4,float4), vatan2_est, strict_atan2_est, "atan2_est")->args({"y","x"});
            addExternInlineEx<float2(float2),DAS_BIND_FUN(vsinh)>(*this, lib, "sinh", SideEffects::none, "vsinh")->arg("x");
            addExternInlineEx<float3(float3),DAS_BIND_FUN(vsinh)>(*this, lib, "sinh", SideEffects::none, "vsinh")->arg("x");
            addExternInlineEx<float4(float4),DAS_BIND_FUN(vsinh)>(*this, lib, "sinh", SideEffects::none, "vsinh")->arg("x");
            addExternInlineEx<float2(float2),DAS_BIND_FUN(vcosh)>(*this, lib, "cosh", SideEffects::none, "vcosh")->arg("x");
            addExternInlineEx<float3(float3),DAS_BIND_FUN(vcosh)>(*this, lib, "cosh", SideEffects::none, "vcosh")->arg("x");
            addExternInlineEx<float4(float4),DAS_BIND_FUN(vcosh)>(*this, lib, "cosh", SideEffects::none, "vcosh")->arg("x");
            ADD_MATH_STRICT_FN(float2(float2), vtanh, strict_tanh, "tanh")->arg("x");
            ADD_MATH_STRICT_FN(float3(float3), vtanh, strict_tanh, "tanh")->arg("x");
            ADD_MATH_STRICT_FN(float4(float4), vtanh, strict_tanh, "tanh")->arg("x");
            addExternInlineEx<float2(float2),DAS_BIND_FUN(vasinh)>(*this, lib, "asinh", SideEffects::none, "vasinh")->arg("x");
            addExternInlineEx<float3(float3),DAS_BIND_FUN(vasinh)>(*this, lib, "asinh", SideEffects::none, "vasinh")->arg("x");
            addExternInlineEx<float4(float4),DAS_BIND_FUN(vasinh)>(*this, lib, "asinh", SideEffects::none, "vasinh")->arg("x");
            addExternInlineEx<float2(float2),DAS_BIND_FUN(vacosh)>(*this, lib, "acosh", SideEffects::none, "vacosh")->arg("x");
            addExternInlineEx<float3(float3),DAS_BIND_FUN(vacosh)>(*this, lib, "acosh", SideEffects::none, "vacosh")->arg("x");
            addExternInlineEx<float4(float4),DAS_BIND_FUN(vacosh)>(*this, lib, "acosh", SideEffects::none, "vacosh")->arg("x");
            addExternInlineEx<float2(float2),DAS_BIND_FUN(vatanh)>(*this, lib, "atanh", SideEffects::none, "vatanh")->arg("x");
            addExternInlineEx<float3(float3),DAS_BIND_FUN(vatanh)>(*this, lib, "atanh", SideEffects::none, "vatanh")->arg("x");
            addExternInlineEx<float4(float4),DAS_BIND_FUN(vatanh)>(*this, lib, "atanh", SideEffects::none, "vatanh")->arg("x");
            addExternInlineEx<float2(float2),DAS_BIND_FUN(vlog10)>(*this, lib, "log10", SideEffects::none, "vlog10")->arg("x");
            addExternInlineEx<float3(float3),DAS_BIND_FUN(vlog10)>(*this, lib, "log10", SideEffects::none, "vlog10")->arg("x");
            addExternInlineEx<float4(float4),DAS_BIND_FUN(vlog10)>(*this, lib, "log10", SideEffects::none, "vlog10")->arg("x");
            addExternInlineEx<float2(float2),DAS_BIND_FUN(vlog1p)>(*this, lib, "log1p", SideEffects::none, "vlog1p")->arg("x");
            addExternInlineEx<float3(float3),DAS_BIND_FUN(vlog1p)>(*this, lib, "log1p", SideEffects::none, "vlog1p")->arg("x");
            addExternInlineEx<float4(float4),DAS_BIND_FUN(vlog1p)>(*this, lib, "log1p", SideEffects::none, "vlog1p")->arg("x");
            addExternInlineEx<float2(float2),DAS_BIND_FUN(vexpm1)>(*this, lib, "expm1", SideEffects::none, "vexpm1")->arg("x");
            addExternInlineEx<float3(float3),DAS_BIND_FUN(vexpm1)>(*this, lib, "expm1", SideEffects::none, "vexpm1")->arg("x");
            addExternInlineEx<float4(float4),DAS_BIND_FUN(vexpm1)>(*this, lib, "expm1", SideEffects::none, "vexpm1")->arg("x");
            addExternInlineEx<float2(float2),DAS_BIND_FUN(vcbrt)>(*this, lib, "cbrt", SideEffects::none, "vcbrt")->arg("x");
            addExternInlineEx<float3(float3),DAS_BIND_FUN(vcbrt)>(*this, lib, "cbrt", SideEffects::none, "vcbrt")->arg("x");
            addExternInlineEx<float4(float4),DAS_BIND_FUN(vcbrt)>(*this, lib, "cbrt", SideEffects::none, "vcbrt")->arg("x");
            addExternInlineEx<float2(float2),DAS_BIND_FUN(vtrunc)>(*this, lib, "trunc", SideEffects::none, "vtrunc")->arg("x");
            addExternInlineEx<float3(float3),DAS_BIND_FUN(vtrunc)>(*this, lib, "trunc", SideEffects::none, "vtrunc")->arg("x");
            addExternInlineEx<float4(float4),DAS_BIND_FUN(vtrunc)>(*this, lib, "trunc", SideEffects::none, "vtrunc")->arg("x");
            addExternInlineEx<float2(float2,float2),DAS_BIND_FUN(vhypot)>(*this, lib, "hypot", SideEffects::none, "vhypot")->args({"x","y"});
            addExternInlineEx<float3(float3,float3),DAS_BIND_FUN(vhypot)>(*this, lib, "hypot", SideEffects::none, "vhypot")->args({"x","y"});
            addExternInlineEx<float4(float4,float4),DAS_BIND_FUN(vhypot)>(*this, lib, "hypot", SideEffects::none, "vhypot")->args({"x","y"});
            addExternInlineEx<float2(float2,float2),DAS_BIND_FUN(vfmod)>(*this, lib, "fmod", SideEffects::none, "vfmod")->args({"x","y"});
            addExternInlineEx<float3(float3,float3),DAS_BIND_FUN(vfmod)>(*this, lib, "fmod", SideEffects::none, "vfmod")->args({"x","y"});
            addExternInlineEx<float4(float4,float4),DAS_BIND_FUN(vfmod)>(*this, lib, "fmod", SideEffects::none, "vfmod")->args({"x","y"});
            addExternInlineEx<float2(float2,float2),DAS_BIND_FUN(vremainder)>(*this, lib, "remainder", SideEffects::none, "vremainder")->args({"x","y"});
            addExternInlineEx<float3(float3,float3),DAS_BIND_FUN(vremainder)>(*this, lib, "remainder", SideEffects::none, "vremainder")->args({"x","y"});
            addExternInlineEx<float4(float4,float4),DAS_BIND_FUN(vremainder)>(*this, lib, "remainder", SideEffects::none, "vremainder")->args({"x","y"});
#define WIDE_BIND(NAME, ...) \
            addExternInline<decltype(&__VA_ARGS__), __VA_ARGS__>(*this, lib, NAME, SideEffects::none, #__VA_ARGS__)
#define ADD_WIDE_FN(WT, WRAPPER, FN, NAME, ...) WIDE_BIND(NAME, WRAPPER<WT,FN>)->args({__VA_ARGS__});
#define ADD_WIDE_STRICT_FN(WT, WRAPPER, FN, STRICT, NAME, ...) \
            withStrictNode<decltype(&WRAPPER<WT,STRICT>), WRAPPER<WT,STRICT>>( \
                WIDE_BIND(NAME, WRAPPER<WT,FN>))->args({__VA_ARGS__});
#define ADD_WIDE_FN1(WTO, WFROM, WRAPPER, FN, NAME, ...) WIDE_BIND(NAME, WRAPPER<WTO,WFROM,FN>)->args({__VA_ARGS__});
#define ADD_WIDE_STRICT_FN1(WT, FN, STRICT, NAME, ...) \
            withStrictNode<decltype(&wide_map1<WT,WT,STRICT>), wide_map1<WT,WT,STRICT>>( \
                WIDE_BIND(NAME, wide_map1<WT,WT,FN>))->args({__VA_ARGS__});
#define ADD_WIDE_PLAIN(WT, FN, NAME, ...) WIDE_BIND(NAME, FN<WT>)->args({__VA_ARGS__});
#define ADD_WIDE_COMMON(WT, QT) \
            ADD_WIDE_FN(WT, wide_map2, SimPolicy<QT>::Min,   "min",   "x", "y") \
            ADD_WIDE_FN(WT, wide_map2, SimPolicy<QT>::Max,   "max",   "x", "y") \
            ADD_WIDE_FN(WT, wide_map3, SimPolicy<QT>::Clamp, "clamp", "t", "a", "b") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<QT>::Abs,   "abs",   "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<QT>::Sign,  "sign",  "x")
#define ADD_WIDE_INT(WT, QT) \
            ADD_WIDE_COMMON(WT, QT) \
            ADD_WIDE_FN(WT, wide_map3, SimPolicy<QT>::Mad,   "mad",   "a", "b", "c") \
            ADD_WIDE_FN(WT, wide_map_scalar_b, SimPolicy<QT>::MadS, "mad", "a", "b", "c")
#define ADD_WIDE_FLOAT(WT) \
            ADD_WIDE_COMMON(WT, float4) \
            ADD_WIDE_STRICT_FN(WT, wide_map3, SimPolicy<float4>::Mad, SimPolicy<float4>::StrictMad, \
                "mad", "a", "b", "c") \
            ADD_WIDE_STRICT_FN(WT, wide_map_scalar_b, SimPolicy<float4>::MadS, SimPolicy<float4>::StrictMadS, \
                "mad", "a", "b", "c") \
            ADD_WIDE_STRICT_FN1(WT, SimPolicy<float4>::Sin, SimPolicy<float4>::StrictSin, "sin", "x") \
            ADD_WIDE_STRICT_FN1(WT, SimPolicy<float4>::Cos, SimPolicy<float4>::StrictCos, "cos", "x") \
            ADD_WIDE_STRICT_FN1(WT, SimPolicy<float4>::Tan, SimPolicy<float4>::StrictTan, "tan", "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<float4>::Exp,      "exp",       "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<float4>::Log,      "log",       "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<float4>::Exp2,     "exp2",      "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<float4>::Log2,     "log2",      "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<float4>::Rcp,      "rcp",       "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<float4>::RcpEst,   "rcp_est",   "x") \
            ADD_WIDE_FN(WT, wide_map2, SimPolicy<float4>::Pow,      "pow",       "x", "y") \
            ADD_WIDE_FN(WT, wide_map2, SimPolicy<float4>::PowEst,   "pow_est",   "x", "y") \
            ADD_WIDE_FN(WT, wide_map3, SimPolicy<float4>::Lerp,     "lerp",      "a", "b", "t") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<float4>::Floor,    "floor",     "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<float4>::Ceil,     "ceil",      "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<float4>::Fract,    "fract",     "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<float4>::Round,    "round",     "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<float4>::Sqrt,     "sqrt",      "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<float4>::RSqrt,    "rsqrt",     "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<float4>::RSqrtEst, "rsqrt_est", "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, SimPolicy<float4>::Sat,      "saturate",  "x") \
            ADD_WIDE_FN(WT, wide_map2, step_vec,       "step",       "edge", "x") \
            ADD_WIDE_FN(WT, wide_map3, smoothstep_vec, "smoothstep", "edge0", "edge1", "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, radians_vec,    "radians",    "deg") \
            ADD_WIDE_FN1(WT, WT, wide_map1, degrees_vec,    "degrees",    "rad") \
            ADD_WIDE_STRICT_FN1(WT, vasin, strict_asin, "asin", "x") \
            ADD_WIDE_STRICT_FN1(WT, vacos, strict_acos, "acos", "x") \
            ADD_WIDE_STRICT_FN1(WT, vsafe_asin, strict_safe_asin, "safe_asin", "x") \
            ADD_WIDE_STRICT_FN1(WT, vsafe_acos, strict_safe_acos, "safe_acos", "x") \
            ADD_WIDE_STRICT_FN1(WT, vatan, strict_atan, "atan", "x") \
            ADD_WIDE_STRICT_FN1(WT, vatan_est, strict_atan_est, "atan_est", "x") \
            ADD_WIDE_STRICT_FN(WT, wide_map2, vatan2, strict_atan2, "atan2", "y", "x") \
            ADD_WIDE_STRICT_FN(WT, wide_map2, vatan2_est, strict_atan2_est, "atan2_est", "y", "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, vsinh,          "sinh",       "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, vcosh,          "cosh",       "x") \
            ADD_WIDE_STRICT_FN1(WT, vtanh, strict_tanh, "tanh", "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, vasinh,         "asinh",      "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, vacosh,         "acosh",      "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, vatanh,         "atanh",      "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, vlog10,         "log10",      "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, vlog1p,         "log1p",      "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, vexpm1,         "expm1",      "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, vcbrt,          "cbrt",       "x") \
            ADD_WIDE_FN1(WT, WT, wide_map1, vtrunc,         "trunc",      "x") \
            ADD_WIDE_FN(WT, wide_map2, vhypot,         "hypot",      "x", "y") \
            ADD_WIDE_FN(WT, wide_map2, vfmod,          "fmod",       "x", "y") \
            ADD_WIDE_FN(WT, wide_map2, vremainder,     "remainder",  "x", "y") \
            ADD_WIDE_PLAIN(WT, wide_lerp_scalar,     "lerp",            "a", "b", "t") \
            ADD_WIDE_PLAIN(WT, wide_dot,             "dot",             "x", "y") \
            withStrictNode<decltype(&strict_wide_hadd<WT>), strict_wide_hadd<WT>>( \
                WIDE_BIND("hadd", wide_hadd<WT>))->arg("a"); \
            ADD_WIDE_PLAIN(WT, wide_hmin,            "hmin",            "a") \
            ADD_WIDE_PLAIN(WT, wide_hmax,            "hmax",            "a") \
            ADD_WIDE_PLAIN(WT, wide_length,          "length",          "x") \
            ADD_WIDE_PLAIN(WT, wide_length_sq,       "length_sq",       "x") \
            ADD_WIDE_PLAIN(WT, wide_inv_length,      "inv_length",      "x") \
            ADD_WIDE_PLAIN(WT, wide_inv_length_sq,   "inv_length_sq",   "x") \
            ADD_WIDE_PLAIN(WT, wide_distance,        "distance",        "x", "y") \
            ADD_WIDE_PLAIN(WT, wide_distance_sq,     "distance_sq",     "x", "y") \
            ADD_WIDE_PLAIN(WT, wide_inv_distance,    "inv_distance",    "x", "y") \
            ADD_WIDE_PLAIN(WT, wide_inv_distance_sq, "inv_distance_sq", "x", "y") \
            ADD_WIDE_PLAIN(WT, wide_normalize,       "normalize",       "x") \
            ADD_WIDE_PLAIN(WT, wide_fast_normalize,  "fast_normalize",  "x")
            ADD_WIDE_FLOAT(vfloat8)
            ADD_WIDE_FLOAT(vfloat16)
#define ADD_WIDE_ROUNDING(WTO, WFROM) \
            ADD_WIDE_FN1(WTO, WFROM, wide_map1, SimPolicy<float4>::Floori, "floori", "x") \
            ADD_WIDE_FN1(WTO, WFROM, wide_map1, SimPolicy<float4>::Ceili,  "ceili",  "x") \
            ADD_WIDE_FN1(WTO, WFROM, wide_map1, SimPolicy<float4>::Roundi, "roundi", "x") \
            ADD_WIDE_FN1(WTO, WFROM, wide_map1, SimPolicy<float4>::Trunci, "trunci", "x")
            ADD_WIDE_ROUNDING(vint8, vfloat8)
            ADD_WIDE_ROUNDING(vint16, vfloat16)
#undef ADD_WIDE_ROUNDING
            ADD_WIDE_INT(vint8, int4)
            ADD_WIDE_INT(vint16, int4)
            ADD_WIDE_INT(vuint8, uint4)
            ADD_WIDE_INT(vuint16, uint4)
#define ADD_SVEC_ABS(VT, ET) \
            addExternInline<DAS_BIND_FUN((das_sv_abs<VT,ET>))>(*this, lib, "abs", SideEffects::none, "das_sv_abs<" #VT "," #ET ">")->args({"x"});
            ADD_SVEC_ABS(byte2, int8_t)
            ADD_SVEC_ABS(byte3, int8_t)
            ADD_SVEC_ABS(byte4, int8_t)
            ADD_SVEC_ABS(byte8, int8_t)
            ADD_SVEC_ABS(byte16, int8_t)
            ADD_SVEC_ABS(byte32, int8_t)
            ADD_SVEC_ABS(byte64, int8_t)
            ADD_SVEC_ABS(short2, int16_t)
            ADD_SVEC_ABS(short3, int16_t)
            ADD_SVEC_ABS(short4, int16_t)
            ADD_SVEC_ABS(short8, int16_t)
            ADD_SVEC_ABS(short16, int16_t)
            ADD_SVEC_ABS(short32, int16_t)
#undef ADD_SVEC_ABS
#undef ADD_WIDE_FLOAT
#undef ADD_WIDE_COMMON
#undef ADD_WIDE_PLAIN
#undef ADD_WIDE_STRICT_FN1
#undef ADD_WIDE_FN1
#undef ADD_WIDE_INT
#undef ADD_WIDE_STRICT_FN
#undef ADD_WIDE_FN

            ADD_MATH_STRICT_FN(float3(float3,float3), reflect, strict_reflect3, "reflect")->args({"v","n"});
            addExternInlineEx<float2(float2,float2),DAS_BIND_FUN(reflect2)>(*this, lib, "reflect",
                SideEffects::none, "reflect2")->args({"v","n"});
            ADD_MATH_STRICT_FN(float3(float3,float3,float), refract, strict_refract3, "refract")->args({"v","n","nint"});
            addExternInlineEx<float2(float2,float2,float),DAS_BIND_FUN(refract2)>(*this, lib, "refract",
                SideEffects::none, "refract2")->args({"v","n","nint"});
            ADD_MATH_TO_INT(int, float)
            ADD_MATH_TO_INT(int, double)
            ADD_MATH_TO_INT(int2, float2)
            ADD_MATH_TO_INT(int3, float3)
            ADD_MATH_TO_INT(int4, float4)
#if !(defined(_MSC_VER) && defined(_M_IX86))
            jitCallsCLibrary<float(*)(float)>(*this, expf, "exp Cf");
            jitCallsCLibrary<float(*)(float)>(*this, exp2f, "exp2 Cf");
            jitCallsCLibrary<float(*)(float)>(*this, log2f, "log2 Cf");
            jitCallsCLibrary<float(*)(float)>(*this, sinhf, "sinh Cf");
            jitCallsCLibrary<float(*)(float)>(*this, coshf, "cosh Cf");
            jitCallsCLibrary<float(*)(float)>(*this, tanhf, "tanh Cf");
            jitCallsCLibrary<float(*)(float,float)>(*this, powf, "pow Cf Cf");
            jitCallsCLibrary<double(*)(double)>(*this, exp, "exp Cd");
            jitCallsCLibrary<double(*)(double)>(*this, exp2, "exp2 Cd");
            jitCallsCLibrary<double(*)(double)>(*this, log, "log Cd");
            jitCallsCLibrary<double(*)(double)>(*this, log2, "log2 Cd");
            jitCallsCLibrary<double(*)(double)>(*this, sin, "sin Cd");
            jitCallsCLibrary<double(*)(double)>(*this, cos, "cos Cd");
            jitCallsCLibrary<double(*)(double)>(*this, tan, "tan Cd");
            jitCallsCLibrary<double(*)(double)>(*this, sinh, "sinh Cd");
            jitCallsCLibrary<double(*)(double)>(*this, cosh, "cosh Cd");
            jitCallsCLibrary<double(*)(double)>(*this, tanh, "tanh Cd");
            jitCallsCLibrary<double(*)(double,double)>(*this, pow, "pow Cd Cd");
#endif
            // structure annotations
            addAnnotation(new float4x4_ann(lib));
            addAnnotation(new float3x4_ann(lib));
            addAnnotation(new float3x3_ann(lib));
            // Matrix containers live in math, so bind them before any consumer loads.
            // Letting a dependent module create them changes math's cumulative hash
            // between eager and deferred module loading and invalidates valid caches.
            makeType<vector<float3x3>>(lib);
            makeType<vector<float3x4>>(lib);
            makeType<vector<float4x4>>(lib);
            // c-tor
            addFunction ( new MatrixCTorFn< SimNode_MatrixCtor<float3x3>,float3x3 >("float3x3",lib) );
            addFunction ( new MatrixCTorFn< SimNode_MatrixCtor<float3x4>,float3x4 >("float3x4",lib) );
            addFunction ( new MatrixCTorFn< SimNode_MatrixCtor<float4x4>,float4x4 >("float4x4",lib) );
            // 4x4
            addExtern<DAS_BIND_FUN(float4x4_from_float34), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "float4x4",
                SideEffects::none,"float4x4_from_float34");
            addExternInline<DAS_BIND_FUN(float4x4_identity)>(*this, lib, "identity",
                SideEffects::modifyArgument, "float4x4_identity")->arg("x");
            addExtern<DAS_BIND_FUN(float4x4_identity_m), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "identity4x4",
                SideEffects::none,"float4x4_identity_m");
            addExtern<DAS_BIND_FUN(float4x4_translation), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "translation",
                 SideEffects::none, "float4x4_translation")->arg("xyz");
            addExtern<DAS_BIND_FUN(float4x4_transpose), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "transpose",
                SideEffects::none, "float4x4_transpose")->arg("x");
            addExtern<DAS_BIND_FUN(float4x4_persp_forward), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "persp_forward",
                SideEffects::none, "float4x4_persp_forward")->args({"wk", "hk", "zn", "zf"});
            addExtern<DAS_BIND_FUN(float4x4_persp_reverse), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "persp_reverse",
                SideEffects::none, "float4x4_persp_reverse")->args({"wk", "hk", "zn", "zf"});
            withStrictNode<DAS_BIND_FUN(float4x4_look_at_with<v_mat44_make_look_at_strict>), SimNode_ExtFuncCallAndCopyOrMove>(
                addExtern<DAS_BIND_FUN(float4x4_look_at), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "look_at",
                    SideEffects::none, "float4x4_look_at"))->args({"eye", "at", "up"});
            withStrictNode<DAS_BIND_FUN(float4x4_compose_with<v_mat44_compose_unfused>), SimNode_ExtFuncCallAndCopyOrMove>(
                addExtern<DAS_BIND_FUN(float4x4_compose), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "compose",
                    SideEffects::none, "float4x4_compose"))->args({"pos", "rot", "scale"});
            withStrictNode<DAS_BIND_FUN(float4x4_mul_with<v_mat44_mul_unfused>), SimNode_ExtFuncCallAndCopyOrMove>(
                addExtern<DAS_BIND_FUN(float4x4_mul), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "*",
                    SideEffects::none,"float4x4_mul"))->args({"x", "y"});
            withStrictNode<DAS_BIND_FUN(float4x4_decompose_with<v_mat4_decompose_strict>)>(
                addExternInline<DAS_BIND_FUN(float4x4_decompose)>(*this, lib, "decompose",
                    SideEffects::modifyArgument, "float4x4_decompose"))->args({"mat","pos","rot","scale"});
            addExternInline<DAS_BIND_FUN(float4x4_equ)>(*this, lib, "==",
                SideEffects::none, "float4x4_equ")->args({"x","y"});
            addExternInline<DAS_BIND_FUN(float4x4_nequ)>(*this, lib, "!=",
                SideEffects::none, "float4x4_nequ")->args({"x","y"});
            addExtern<DAS_BIND_FUN(float4x4_neg), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "-",
                SideEffects::none,"float4x4_neg")->arg("x");
            // 3x4
            addExtern<DAS_BIND_FUN(float3x4_from_float44), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "float3x4",
                SideEffects::none,"float3x4_from_float44");
            addExternInline<DAS_BIND_FUN(float3x4_identity)>(*this, lib, "identity",
                SideEffects::modifyArgument,"float3x4_identity")->arg("x");
            addExtern<DAS_BIND_FUN(float3x4_identity_m), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "identity3x4",
                SideEffects::none,"float3x4_identity_m");
            withStrictNode<DAS_BIND_FUN(float3x4_mul_with<v_mat44_mul43_unfused>), SimNode_ExtFuncCallAndCopyOrMove>(
                addExtern<DAS_BIND_FUN(float3x4_mul), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "*",
                    SideEffects::none,"float3x4_mul"))->args({"x","y"});
            withStrictNode<DAS_BIND_FUN(float3x4_mul_vec3_with<v_mat44_mul_vec3p_unfused>)>(
                addExternInline<DAS_BIND_FUN(float3x4_mul_vec3p)>(*this, lib, "*",
                    SideEffects::none,"float3x4_mul_vec3p"))->args({"x","y"});
            withStrictNode<DAS_BIND_FUN(float4x4_mul_vec4_with<v_mat44_mul_vec4_unfused>)>(
                addExternInline<DAS_BIND_FUN(float4x4_mul_vec4)>(*this, lib, "*",
                    SideEffects::none,"float4x4_mul_vec4"))->args({"x","y"});
            withStrictNode<DAS_BIND_FUN(float4x4_det_with<v_mat44_det_unfused>)>(
                addExternInline<DAS_BIND_FUN(float4x4_det)>(*this, lib, "determinant",
                    SideEffects::none,"float4x4_det"))->arg("x");
            withStrictNode<DAS_BIND_FUN(float3x4_inverse_with<v_mat44_inverse43_strict>), SimNode_ExtFuncCallAndCopyOrMove>(
                addExtern<DAS_BIND_FUN(float3x4_inverse), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib,
                    "inverse", SideEffects::none, "float3x4_inverse"))->arg("x");
            withStrictNode<DAS_BIND_FUN(float4x4_inverse_with<v_mat44_inverse_unfused>), SimNode_ExtFuncCallAndCopyOrMove>(
                addExtern<DAS_BIND_FUN(float4x4_inverse), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib,
                    "inverse", SideEffects::none, "float4x4_inverse"))->arg("m");
            addExtern<DAS_BIND_FUN(float3x3_orthonormal_inverse), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib,
                "orthonormal_inverse", SideEffects::none, "float3x3_orthonormal_inverse")->arg("m");
            withStrictNode<DAS_BIND_FUN(float3x4_inverse_with<v_mat44_orthonormal_inverse43_unfused>), SimNode_ExtFuncCallAndCopyOrMove>(
                addExtern<DAS_BIND_FUN(float3x4_orthonormal_inverse), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib,
                    "orthonormal_inverse", SideEffects::none, "float3x4_orthonormal_inverse"))->arg("m");
            withStrictNode<DAS_BIND_FUN(float3x4_mul_vec3_with<v_mat44_mul_vec3v_unfused>)>(
                addExternInline<DAS_BIND_FUN(rotate)>(*this, lib, "rotate",
                    SideEffects::none, "rotate"))->args({"x","y"});
            addExternInline<DAS_BIND_FUN(float3x4_equ)>(*this, lib, "==",
                SideEffects::none, "float3x4_equ")->args({"x","y"});
            addExternInline<DAS_BIND_FUN(float3x4_nequ)>(*this, lib, "!=",
                SideEffects::none, "float3x4_nequ")->args({"x","y"});
            addExtern<DAS_BIND_FUN(float3x4_neg), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "-",
                SideEffects::none,"float3x4_neg")->arg("x");
            withStrictNode<DAS_BIND_FUN(float3x4_det_with<v_mat44_det43_strict>)>(
                addExternInline<DAS_BIND_FUN(float3x4_det)>(*this, lib, "determinant",
                    SideEffects::none,"float3x4_det"))->arg("x");
            // quat
            withStrictNode<DAS_BIND_FUN(quat_from_unit_arc_with<v_quat_from_unit_arc_strict>)>(
                addExternInline<DAS_BIND_FUN(quat_from_unit_arc)>(*this, lib, "quat_from_unit_arc",
                    SideEffects::none, "quat_from_unit_arc"))->args({"v0","v1"});
            withStrictNode<DAS_BIND_FUN(quat_from_unit_vec_ang_with<v_quat_from_unit_vec_ang_unfused>)>(
                addExternInline<DAS_BIND_FUN(quat_from_unit_vec_ang)>(*this, lib, "quat_from_unit_vec_ang",
                    SideEffects::none, "quat_from_unit_vec_ang"))->args({"v","ang"});
            withStrictNode<DAS_BIND_FUN(quat_from_euler_vec_with<v_quat_from_euler_unfused>)>(
                addExternInline<DAS_BIND_FUN(quat_from_euler_vec)>(*this, lib, "quat_from_euler",
                    SideEffects::none, "quat_from_euler_vec"))->args({"angles"});
            withStrictNode<DAS_BIND_FUN(quat_from_euler_with<v_quat_from_euler_unfused>)>(
                addExternInline<DAS_BIND_FUN(quat_from_euler)>(*this, lib, "quat_from_euler",
                    SideEffects::none, "quat_from_euler"))->args({"x", "y", "z"});
            withStrictNode<DAS_BIND_FUN(euler_from_quat_vec_with<v_euler_from_quat_unfused>)>(
                addExternInline<DAS_BIND_FUN(euler_from_quat_vec)>(*this, lib, "euler_from_quat",
                    SideEffects::none, "euler_from_quat_vec"))->args({"angles"});
            withStrictNode<DAS_BIND_FUN(quat_from_float3x3_with<v_quat_from_mat33_strict>)>(
                addExternInline<DAS_BIND_FUN(quat_from_float3x3)>(*this, lib, "quat",
                    SideEffects::none, "quat_from_float3x3"))->arg("m");
            withStrictNode<DAS_BIND_FUN(quat_from_float3x4_with<v_quat_from_mat43_strict>)>(
                addExternInline<DAS_BIND_FUN(quat_from_float3x4)>(*this, lib, "quat",
                    SideEffects::none, "quat_from_float3x4"))->arg("m");
            withStrictNode<DAS_BIND_FUN(quat_from_float4x4_with<v_quat_from_mat43_strict>)>(
                addExternInline<DAS_BIND_FUN(quat_from_float4x4)>(*this, lib, "quat",
                    SideEffects::none, "quat_from_float4x4"))->arg("m");
            withStrictNode<DAS_BIND_FUN(quat_mul_with<v_quat_mul_quat_unfused>)>(
                addExternInline<DAS_BIND_FUN(quat_mul)>(*this, lib, "quat_mul",
                    SideEffects::none, "quat_mul"))->args({"q1","q2"});
            withStrictNode<DAS_BIND_FUN(quat_mul_vec_with<v_quat_mul_vec3_unfused>)>(
                addExternInline<DAS_BIND_FUN(quat_mul_vec)>(*this, lib, "quat_mul_vec",
                    SideEffects::none, "quat_mul_vec"))->args({"q","v"});
            addExternInline<DAS_BIND_FUN(quat_conjugate)>(*this, lib, "quat_conjugate",
                SideEffects::none, "quat_conjugate")->arg("q");
            withStrictNode<DAS_BIND_FUN(quat_slerp_with<v_quat_slerp_strict>)>(
                addExternInline<DAS_BIND_FUN(quat_slerp)>(*this, lib, "quat_slerp",
                    SideEffects::none, "quat_slerp"))->args({"t", "a", "b"});
            // 3x3
            addExtern<DAS_BIND_FUN(float3x3_from_float44), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "float3x3",
                SideEffects::none,"float3x3_from_float44");
            addExtern<DAS_BIND_FUN(float3x3_from_float34), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "float3x3",
                SideEffects::none,"float3x3_from_float34");
            addExternInline<DAS_BIND_FUN(float3x3_identity)>(*this, lib, "identity",
                SideEffects::modifyArgument,"float3x3_identity")->arg("x");
            addExtern<DAS_BIND_FUN(float3x3_identity_m), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "identity3x3",
                SideEffects::none,"float3x3_identity_m");
            withStrictNode<DAS_BIND_FUN(float3x3_mul_with<v_mat33_mul_vec3_unfused>), SimNode_ExtFuncCallAndCopyOrMove>(
                addExtern<DAS_BIND_FUN(float3x3_mul), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "*",
                    SideEffects::none,"float3x3_mul"))->args({"x", "y"});
            withStrictNode<DAS_BIND_FUN(float3x3_mul_vec3_with<v_mat33_mul_vec3_unfused>)>(
                addExternInline<DAS_BIND_FUN(float3x3_mul_vec3)>(*this, lib, "*",
                    SideEffects::none,"float3x3_mul_vec3"))->args({"x","y"});
            addExternInline<DAS_BIND_FUN(float3x3_equ)>(*this, lib, "==",
                SideEffects::none, "float3x3_equ")->args({"x","y"});
            addExternInline<DAS_BIND_FUN(float3x3_nequ)>(*this, lib, "!=",
                SideEffects::none, "float3x3_nequ")->args({"x","y"});
            addExtern<DAS_BIND_FUN(float3x3_neg), SimNode_ExtFuncCallAndCopyOrMove>(*this, lib, "-",
                SideEffects::none,"float3x3_neg")->arg("x");
            withStrictNode<DAS_BIND_FUN(float3x3_det_with<v_mat33_det_strict>)>(
                addExternInline<DAS_BIND_FUN(float3x3_det)>(*this, lib, "determinant",
                    SideEffects::none,"float3x3_det"))->arg("x");
            // packing
            addExternInline<DAS_BIND_FUN(pack_float_to_byte)>(*this, lib, "pack_float_to_byte",
                SideEffects::none,"pack_float_to_byte")->arg("x");
            addExternInline<DAS_BIND_FUN(unpack_byte_to_float)>(*this, lib, "unpack_byte_to_float",
                SideEffects::none,"unpack_byte_to_float")->arg("x");
            // and check everything
            verifyAotReady();
        }
        virtual ModuleAotType aotRequire ( TextWriter & tw ) const override {
            tw << "#include \"daScript/simulate/aot_builtin_math.h\"\n";
            return ModuleAotType::cpp;
        }
    };
}

REGISTER_MODULE_IN_NAMESPACE(Module_Math,das);

IMPLEMENT_EXTERNAL_TYPE_FACTORY(float4x4, das::float4x4)
IMPLEMENT_EXTERNAL_TYPE_FACTORY(float3x4, das::float3x4)
IMPLEMENT_EXTERNAL_TYPE_FACTORY(float3x3, das::float3x3)
