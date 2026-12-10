#pragma once

namespace  das {
    typedef SimNode * (*PolicyNodeMaker) ( Context & context, const LineInfo & at );

    template <typename SimT>
    SimNode * makePolicyNode ( Context & context, const LineInfo & at ) {
        return context.code->makeNode<SimT>(at);
    }

    class DAS_API BuiltInFnNode : public BuiltInFunction {
    public:
        PolicyNodeMaker nodeMaker;
        BuiltInFnNode(PolicyNodeMaker maker, const char * fn, BuiltinArgMaker argMaker,
            const ModuleLibrary & lib, const char * cppName, bool policyBased);
        virtual SimNode * makeSimNode ( Context & context, const vector<ExpressionPtr> & ) override;
    };

    template <typename SimT, typename RetT, typename ...Args>
    __forceinline BuiltInFnNode * makeBuiltInFn ( const char * fn, const ModuleLibrary & lib, const char * cppName = nullptr, bool policyBased = true ) {
        return new BuiltInFnNode(&makePolicyNode<SimT>, fn, &makeBuiltinArgs<RetT,Args...>, lib, cppName, policyBased);
    }

    template  <typename SimT, typename RetT, typename ...Args>
    class BuiltInFn : public BuiltInFunction {
    public:
        __forceinline BuiltInFn(const char * fn, const ModuleLibrary & lib, const char * cna = nullptr, bool pbas = true)
        : BuiltInFunction(fn,cna) {
            this->policyBased = pbas;
            construct(makeBuiltinArgs<RetT,Args...>(lib));
        }
        virtual SimNode * makeSimNode ( Context & context, const vector<ExpressionPtr> & ) override {
            return context.code->makeNode<SimT>(at);
        }
    };

    template <typename TT>
    FunctionPtr divisionMayRaise ( FunctionPtr fn ) {
        switch ( Type(ToBasicType<TT>::type) ) {
            case Type::tFloat: case Type::tFloat2: case Type::tFloat3: case Type::tFloat4:
            case Type::tDouble: case Type::tFloat16: case Type::tHalf2: case Type::tHalf3: case Type::tHalf4: case Type::tHalf8:
            case Type::tVFloat8: case Type::tVFloat16:
                return fn;
            default:
                return fn->setMayRaise();
        }
    }

    // basic operations
    template <typename TT, typename PT = TT>
    void addFunctionBasic(Module & mod, const ModuleLibrary & lib) {
        //                                     policy               ret   arg1 arg2    name
        mod.addFunction( (makeBuiltInFn<Sim_Equ<PT>,         bool, const TT,  const TT>("==",     lib, "Equ")) );
        mod.addFunction( (makeBuiltInFn<Sim_NotEqu<PT>,      bool, const TT,  const TT>("!=",     lib, "NotEqu")) );
    }

    // basic operations
    template <typename TT, typename QQ>
    void addFunctionBasicEx(Module & mod, const ModuleLibrary & lib) {
        //                                     policy               ret   arg1 arg2    name
        mod.addFunction( (makeBuiltInFn<Sim_Equ<TT>,         bool, const TT,  const QQ>("==",     lib, "Equ")) );
        mod.addFunction( (makeBuiltInFn<Sim_NotEqu<TT>,      bool, const TT,  const QQ>("!=",     lib, "NotEqu")) );
        mod.addFunction( (makeBuiltInFn<Sim_Equ<TT>,         bool, const QQ,  const TT>("==",     lib, "Equ")) );
        mod.addFunction( (makeBuiltInFn<Sim_NotEqu<TT>,      bool, const QQ,  const TT>("!=",     lib, "NotEqu")) );
    }

    // built-in boolean types
    template <typename TT>
    void addFunctionBoolean(Module & mod, const ModuleLibrary & lib) {
        //                                     policy               ret   arg1 arg2    name
        mod.addFunction( (makeBuiltInFn<Sim_BoolNot<TT>,     TT,   TT>("!",      lib, "BoolNot")) );
        mod.addFunction( (makeBuiltInFn<Sim_BoolAnd,         TT,   TT,  TT>("&&",     lib, "BoolAnd")) );
        mod.addFunction( (makeBuiltInFn<Sim_BoolOr,          TT,   TT,  TT>("||",     lib, "BoolOr")) );
        mod.addFunction( (makeBuiltInFn<Sim_BoolXor<TT>,     TT,   TT,  TT>("^^",     lib, "BoolXor")) );
        mod.addFunction( (makeBuiltInFn<Sim_SetBoolAnd,      void, TT&, TT>("&&=",    lib, "SetBoolAnd"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (makeBuiltInFn<Sim_SetBoolOr,       void, TT&, TT>("||=",    lib, "SetBoorOr"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (makeBuiltInFn<Sim_SetBoolXor<TT>,  void, TT&, TT>("^^=",    lib, "SetBoolXor"))
                        ->setSideEffects(SideEffects::modifyArgument) );
    }

    // ordered types
    template <typename TT>
    void addFunctionOrdered(Module & mod, const ModuleLibrary & lib) {
        //                                     policy              ret   arg1 arg2    name
        mod.addFunction( (makeBuiltInFn<Sim_GtEqu<TT>,      bool, TT,  TT>(">=",     lib, "GtEqu")) );
        mod.addFunction( (makeBuiltInFn<Sim_LessEqu<TT>,    bool, TT,  TT>("<=",     lib, "LessEqu")) );
        mod.addFunction( (makeBuiltInFn<Sim_Gt<TT>,         bool, TT,  TT>(">",      lib, "Gt")) );
        mod.addFunction( (makeBuiltInFn<Sim_Less<TT>,       bool, TT,  TT>("<",      lib, "Less")) );
    }

    // concatination types
    template <typename TT>
    void addFunctionConcat(Module & mod, const ModuleLibrary & lib) {
        //                                     policy              ret   arg1 arg2    name
        mod.addFunction( (makeBuiltInFn<Sim_Add<TT>,        TT,   TT,  TT>("+",      lib, "Add")) );
        mod.addFunction( (makeBuiltInFn<Sim_SetAdd<TT>,     void, TT&, TT>("+=",     lib, "SetAdd"))
                        ->setSideEffects(SideEffects::modifyArgument) );
    }

    // group by add
    template <typename TT>
    void addFunctionGroupByAdd(Module & mod, const ModuleLibrary & lib) {
        addFunctionConcat<TT>(mod,lib);
        //                                     policy              ret   arg1 arg2    name
        mod.addFunction( (makeBuiltInFn<Sim_Unp<TT>,        TT,   TT>("+",      lib, "Unp")) );
        mod.addFunction( (makeBuiltInFn<Sim_Unm<TT>,        TT,   TT>("-",      lib, "Unm")) );
        mod.addFunction( (makeBuiltInFn<Sim_Sub<TT>,        TT,   TT,  TT>("-",      lib, "Sub")) );
        mod.addFunction( (makeBuiltInFn<Sim_SetSub<TT>,     void, TT&, TT>("-=",     lib, "SetSub"))
                        ->setSideEffects(SideEffects::modifyArgument) );
    }

    // numeric types
    template <typename TT>
    void addFunctionNumeric(Module & mod, const ModuleLibrary & lib) {
        addFunctionGroupByAdd<TT>(mod,lib);
        //                                     policy           ret   arg1 arg2    name
        mod.addFunction( (makeBuiltInFn<Sim_Mul<TT>,     TT,   TT,  TT>("*",      lib, "Mul")) );
        mod.addFunction( divisionMayRaise<TT>(makeBuiltInFn<Sim_Div<TT>,     TT,   TT,  TT>("/",      lib, "Div")) );
        mod.addFunction( (makeBuiltInFn<Sim_SetMul<TT>,  void, TT&, TT>("*=",     lib, "SetMul"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( divisionMayRaise<TT>((makeBuiltInFn<Sim_SetDiv<TT>,  void, TT&, TT>("/=",     lib, "SetDiv"))
                        ->setSideEffects(SideEffects::modifyArgument)) );
    }

    // numeric types
    template <typename TT>
    void addFunctionNumericWithMod(Module & mod, const ModuleLibrary & lib) {
        addFunctionNumeric<TT>(mod, lib);
        //                                     policy       ret   arg1 arg2    name
        mod.addFunction( divisionMayRaise<TT>(makeBuiltInFn<Sim_Mod<TT>, TT,   TT,  TT>("%",      lib, "Mod")) );
        mod.addFunction( divisionMayRaise<TT>((makeBuiltInFn<Sim_SetMod<TT>,  void, TT&, TT>("%=",     lib, "SetMod"))
                        ->setSideEffects(SideEffects::modifyArgument)) );
    }

    // vector-scalar combinations
    template <typename TT, typename TTS>
    void addFunctionVecNumeric(Module & mod, const ModuleLibrary & lib) {
        //                                     policy               ret   arg1 arg2    name
        mod.addFunction( (makeBuiltInFn<Sim_MulScalVec<TT>,  TT,   TTS, TT>("*",    lib, "MulScalVec")) );
        mod.addFunction( divisionMayRaise<TT>(makeBuiltInFn<Sim_DivScalVec<TT>,  TT,   TTS, TT>("/",    lib, "DivScalVec")) );
        mod.addFunction( (makeBuiltInFn<Sim_MulVecScal<TT>,  TT,   TT,  TTS>("*",    lib, "MulVecScal")) );
        mod.addFunction( divisionMayRaise<TT>(makeBuiltInFn<Sim_DivVecScal<TT>,  TT,   TT,  TTS>("/",    lib, "DivVecScal")) );
        mod.addFunction( (makeBuiltInFn<Sim_SetMulScal<TT>,  void, TT&, TTS>("*=",  lib, "SetMulScal"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( divisionMayRaise<TT>((makeBuiltInFn<Sim_SetDivScal<TT>,  void, TT&, TTS>("/=",  lib, "SetDivScal"))
                        ->setSideEffects(SideEffects::modifyArgument)) );
    }

    // inc-dec
    template <typename TT>
    void addFunctionIncDec(Module & mod, const ModuleLibrary & lib) {
        //                                     policy              ret   arg1         name
        mod.addFunction( (makeBuiltInFn<Sim_Inc<TT>,        TT,   TT&>("++",     lib, "Inc"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (makeBuiltInFn<Sim_Dec<TT>,        TT,   TT&>("--",     lib, "Dec"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (makeBuiltInFn<Sim_IncPost<TT>,    TT,   TT&>("+++",    lib, "IncPost"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (makeBuiltInFn<Sim_DecPost<TT>,    TT,   TT&>("---",    lib, "DecPost"))
                        ->setSideEffects(SideEffects::modifyArgument) );
    }

    // built-in numeric types
    template <typename TT,typename PT = TT>
    void addFunctionBitLogic(Module & mod, const ModuleLibrary & lib) {
        //                                     policy              ret   arg1 arg2    name
        mod.addFunction( (makeBuiltInFn<Sim_BinNot<PT>,     TT,   TT>("~",      lib, "BinNot")) );
        mod.addFunction( (makeBuiltInFn<Sim_BinAnd<PT>,     TT,   TT,  TT>("&",      lib, "BinAnd")) );
        mod.addFunction( (makeBuiltInFn<Sim_BinOr<PT>,      TT,   TT,  TT>("|",      lib, "BinOr")) );
        mod.addFunction( (makeBuiltInFn<Sim_BinXor<PT>,     TT,   TT,  TT>("^",      lib, "BinXor")) );
        mod.addFunction( (makeBuiltInFn<Sim_SetBinAnd<PT>,  void, TT&, TT>("&=",     lib, "SetBinAnd"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (makeBuiltInFn<Sim_SetBinOr<PT>,   void, TT&, TT>("|=",     lib, "SetBinOr"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (makeBuiltInFn<Sim_SetBinXor<PT>,  void, TT&, TT>("^=",     lib, "SetBinXor"))
                        ->setSideEffects(SideEffects::modifyArgument) );
    }

    // built-in numeric types
    template <typename TT,typename PT = TT>
    void addFunctionBit(Module & mod, const ModuleLibrary & lib) {
        addFunctionBitLogic<TT,PT>(mod,lib);
        //                                     policy              ret   arg1 arg2    name
        mod.addFunction( (makeBuiltInFn<Sim_BinShl<PT>,     TT,   TT,  TT>("<<",     lib, "BinShl")) );
        mod.addFunction( (makeBuiltInFn<Sim_BinShr<PT>,     TT,   TT,  TT>(">>",     lib, "BinShr")) );
        mod.addFunction( (makeBuiltInFn<Sim_BinRotl<PT>,    TT,   TT,  TT>("<<<",    lib, "BinRotl")) );
        mod.addFunction( (makeBuiltInFn<Sim_BinRotr<PT>,    TT,   TT,  TT>(">>>",    lib, "BinRotr")) );
        mod.addFunction( (makeBuiltInFn<Sim_SetBinShl<PT>,  void, TT&, TT>("<<=",    lib, "SetBinShl"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (makeBuiltInFn<Sim_SetBinShr<PT>,  void, TT&, TT>(">>=",    lib, "SetBinShr"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (makeBuiltInFn<Sim_SetBinRotl<PT>,  void, TT&, TT>("<<<=",  lib, "SetBinRotl"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (makeBuiltInFn<Sim_SetBinRotr<PT>,  void, TT&, TT>(">>>=",  lib, "SetBinRotr"))
                        ->setSideEffects(SideEffects::modifyArgument) );
    }
}
