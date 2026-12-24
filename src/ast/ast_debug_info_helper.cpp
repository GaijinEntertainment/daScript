#include "daScript/misc/platform.h"

#include "daScript/ast/ast.h"
#include "daScript/ast/ast_expressions.h"
#include "daScript/ast/ast_visitor.h"
#include "daScript/simulate/hash.h"

namespace das {

    class CollectLocalVariables : public Visitor {
    public:
        virtual bool canVisitStructureFieldInit ( Structure * ) override { return false; }
        virtual bool canVisitArgumentInit ( Function * , const VariablePtr &, Expression * ) override { return false; }
        virtual bool canVisitQuoteSubexpression ( ExprQuote * ) override { return false; }
        virtual void preVisit ( ExprLet * expr ) override {
            for ( const auto & var : expr->variables) {
                locals.push_back(make_tuple(var,expr->visibility,bool(var->type->ref)));
            }
        }
        virtual void preVisitFor ( ExprFor * expr, const VariablePtr & var, bool ) override {
            locals.push_back(make_tuple(var,expr->visibility,bool(var->type->ref)));
        }
    public:
        vector<tuple<VariablePtr,LineInfo,bool>> locals;
    };

    // numbers the FINAL tree in dense preorder; a local's interval opens after its own
    // init subtree and closes with its scope
    class FramePositionStamp : public Visitor {
    public:
        FramePositionStamp ( das_hash_map<Variable *, FramePosInterval> & vfp,
                daslang_dense_map<const Expression *, uint32_t> & efp )
            : intervals(vfp), positions(efp) {}
        virtual bool canVisitQuoteSubexpression ( ExprQuote * ) override { return false; }
        virtual void preVisitExpression ( Expression * expr ) override {
            Visitor::preVisitExpression(expr);
            pos ++;
            positions.insert_or_assign(expr, pos);
        }
        virtual void preVisit ( ExprBlock * block ) override {
            Visitor::preVisit(block);
            scopes.emplace_back();
        }
        virtual ExpressionPtr visitBlockExpression ( ExprBlock * block, Expression * expr ) override {
            scopes.back().stmtEnd.push_back(pos);
            return Visitor::visitBlockExpression(block, expr);
        }
        virtual ExpressionPtr visit ( ExprBlock * block ) override {
            auto & ends = scopes.back().stmtEnd;
            for ( auto v : scopes.back().vars ) {
                auto idx = v->stackDeathIndex;
                intervals[v].close = ( idx && idx<=ends.size() ) ? ends[idx-1] : pos;
            }
            scopes.pop_back();
            return Visitor::visit(block);
        }
        virtual void preVisit ( ExprLet * let ) override {
            Visitor::preVisit(let);
            lv.preVisit(let);
        }
        virtual void preVisitFor ( ExprFor * expr, const VariablePtr & var, bool last ) override {
            Visitor::preVisitFor(expr,var,last);
            lv.preVisitFor(expr,var,last);
        }
        virtual void preVisitLet ( ExprLet * let, const VariablePtr & var, bool last ) override {
            Visitor::preVisitLet(let,var,last);
            // a no-init declaration opens right here; visitLetInit below moves the open
            // point past the init for initialized ones
            intervals[var].open = pos;
            if ( !scopes.empty() ) scopes.back().vars.push_back(var);
            bodyVars.push_back(var);
        }
        virtual ExpressionPtr visitLetInit ( ExprLet * let, const VariablePtr & var, Expression * that ) override {
            intervals[var].open = pos;
            return Visitor::visitLetInit(let,var,that);
        }
        virtual void preVisitForBody ( ExprFor * expr, Expression * body ) override {
            Visitor::preVisitForBody(expr,body);
            for ( auto & var : expr->iteratorVariables ) {
                intervals[var].open = pos;
                bodyVars.push_back(var);
            }
        }
        virtual ExpressionPtr visit ( ExprFor * expr ) override {
            for ( auto & var : expr->iteratorVariables ) intervals[var].close = pos;
            return Visitor::visit(expr);
        }
        virtual void preVisit ( ExprLabel * expr ) override {
            Visitor::preVisit(expr);
            sawLabel = true;    // a goto can enter an interval past its open point
        }
    public:
        das_hash_map<Variable *, FramePosInterval> & intervals;
        daslang_dense_map<const Expression *, uint32_t> & positions;
        struct Scope { vector<Variable *> vars; vector<uint32_t> stmtEnd; };
        vector<Scope> scopes;
        vector<Variable *> bodyVars;
        CollectLocalVariables lv;
        uint32_t pos = 0;
        bool sawLabel = false;
    };

    void DebugInfoHelper::logMemInfo ( TextWriter & tw ) {
        tw << "DEBUG INFO IS:\n";
        tw << "\tStructInfo " << (int(smn2s.size() * sizeof(StructInfo))) << " = " << int(smn2s.size()) << " x " << int(sizeof(StructInfo)) << "\n";
        tw << "\tTypeInfo " << (int(tmn2t.size()*sizeof(TypeInfo))) <<  " = " << int(tmn2t.size()) << " x " << int(sizeof(TypeInfo)) << "\n";
        tw << "\tVarInfo " << (int(vmn2v.size()*sizeof(VarInfo))) << " = " << int(vmn2v.size()) << " x " << int(sizeof(VarInfo)) << "\n";
        tw << "\tFuncInfo " << (int(fmn2f.size()*sizeof(FuncInfo))) << " = " << int(fmn2f.size()) << " x " << int(sizeof(FuncInfo)) << "\n";
        tw << "\tEnumInfo " << (int(emn2e.size()*sizeof(EnumInfo))) << " = " << int(emn2e.size()) << " x " << int(sizeof(EnumInfo)) << "\n";
        tw << "\tSTRINGS " << debugInfo->stringBytes << "\n";
        tw << "TOTAL " << debugInfo->bytesAllocated() << "\n";
    }

    void DebugInfoHelper::appendGlobalVariables ( FuncInfo * info, const FunctionPtr & body ) {
        info->globalCount = uint32_t(body->useGlobalVariables.size());
        info->globals = (VarInfo **) debugInfo->allocate(sizeof(VarInfo *) * info->globalCount);
        uint32_t i = 0;
        for ( auto var : body->useGlobalVariables ) {
            info->globals[i] = makeVariableDebugInfo(*var);
            i ++;
        }
    }

    void DebugInfoHelper::stampFramePositions ( FuncInfo * info, ExpressionPtr body, uint32_t spaceId ) {
        // this function's consumers (its own appendLocalVariables + per-block appends
        // during its simulate) all run before the next stamp - no need to keep the rest
        varFramePos.clear();
        exprFramePos.clear();
        framePosStamping = true;
        currentSpaceId = spaceId;
        FramePositionStamp stamp(varFramePos, exprFramePos);
        body->visit(stamp);
        if ( stamp.sawLabel ) {
            // a labeled body (generator lowering) admits jumps into intervals - keep every
            // local conservatively always-live rather than gating on entry order. belt only:
            // today's lowering erases generator lets into capture fields, so no test can
            // reach this valve - it guards future label-emitting transforms
            for ( auto v : stamp.bodyVars ) varFramePos[v] = { 0u, ~0u };
        }
        appendLocalVariables(info, stamp.lv.locals);
    }

    FuncInfo * DebugInfoHelper::makeBlockDebugInfo ( const ExprMakeBlock * expr, bool debuggerOrGC ) {
        auto blk = static_cast<ExprBlock *>(expr->block);
        auto info = makeInvokeableTypeDebugInfo(blk->makeBlockType(), blk->at, debuggerOrGC);
        if ( debuggerOrGC ) {
            info->spaceId = currentSpaceId;
            appendLocalVariables(info, (Expression *)expr);
        }
        return info;
    }

    void DebugInfoHelper::collectFramePositions ( ExpressionPtr body, daslang_dense_map<const Expression *, uint32_t> & positions ) {
        das_hash_map<Variable *, FramePosInterval> intervals;
        FramePositionStamp stamp(intervals, positions);
        body->visit(stamp);
    }

    void DebugInfoHelper::stampSimNode ( const Expression * expr, LineInfo & nodeAt ) {
        if ( !framePosStamping ) return;
        auto it = exprFramePos.lookup(expr);
        if ( !it ) return;
        nodeAt.last_line = LINEINFO_FRAME_POS_TAG | currentSpaceId;
        nodeAt.last_column = *it;
    }

    void DebugInfoHelper::appendLocalVariables ( FuncInfo * info, ExpressionPtr body ) {
        CollectLocalVariables lv;
        body->visit(lv);
        appendLocalVariables(info, lv.locals);
    }

    void DebugInfoHelper::appendLocalVariables ( FuncInfo * info, const vector<tuple<VariablePtr,LineInfo,bool>> & locals ) {
        info->localCount = uint32_t(locals.size());
        info->locals = (LocalVariableInfo **) debugInfo->allocate(sizeof(VarInfo *) * info->localCount);
        uint32_t i = 0;
        for ( auto & var_vis : locals ) {
            auto var = get<0>(var_vis);
            LocalVariableInfo * lvar = (LocalVariableInfo *) debugInfo->allocate(sizeof(LocalVariableInfo));
            info->locals[i] = lvar;
            makeTypeInfo(lvar, var->type);
            if ( get<2>(var_vis) ) lvar->flags |= TypeInfo::flag_ref;
            lvar->name = debugInfo->allocateCachedName(var->name);
            lvar->stackTop = var->stackTop;
            lvar->visibility = get<1>(var_vis);
            lvar->localFlags = 0;
            lvar->cmres = var->aliasCMRES;
            auto ivIt = varFramePos.find(var);
            if ( ivIt != varFramePos.end() ) {
                lvar->openPos = ivIt->second.open;
                lvar->closePos = ivIt->second.close;
            } else {
                // untracked - conservatively always live. no suite reaches this arm today
                // (instrumented run: 0 hits); belt for producers the stamp never visited
                lvar->openPos = 0;
                lvar->closePos = ~0u;
            }
            i ++ ;
        }
    }

    AnnotationArgumentInfo * DebugInfoHelper::makeAnnotationArguments ( const AnnotationArgumentList & list, uint32_t & count ) {
        count = 0;
        if ( list.empty() ) return nullptr;
        auto args = (AnnotationArgumentInfo *) debugInfo->allocate(uint32_t(sizeof(AnnotationArgumentInfo) * list.size()));
        for ( const auto & arg : list ) {
            switch ( arg.type ) {
            case Type::tBool: case Type::tInt: case Type::tInt64: case Type::tUInt64: case Type::tFloat: case Type::tString:
                break;
            default:
                continue;   // nested aList args only exist during parsing
            }
            auto & ai = args[count++];
            ai.type = arg.type;
            ai.name = debugInfo->allocateCachedName(arg.name);
            ai.sValue = arg.type==Type::tString ? debugInfo->allocateCachedName(arg.sValue) : nullptr;
            memcpy(&ai.ulValue, &arg.ulValue, sizeof(ai.ulValue));
        }
        return count ? args : nullptr;
    }

    AnnotationInfo * DebugInfoHelper::makeAnnotationList ( const AnnotationList & list, uint32_t & count ) {
        count = 0;
        if ( list.empty() ) return nullptr;
        auto anns = (AnnotationInfo *) debugInfo->allocate(uint32_t(sizeof(AnnotationInfo) * list.size()));
        for ( const auto & decl : list ) {
            if ( !decl->annotation ) continue;
            auto & ai = anns[count++];
            ai.name = debugInfo->allocateCachedName(decl->annotation->name);
            ai.module_name = debugInfo->allocateCachedName(decl->annotation->module ? decl->annotation->module->name : "");
            ai.arguments = makeAnnotationArguments(decl->arguments, ai.count);
            ai.resolved = nullptr;
        }
        return count ? anns : nullptr;
    }

    EnumInfo * DebugInfoHelper::makeEnumDebugInfo ( const Enumeration & en ) {
        auto mangledName = en.getMangledName();
        auto it = emn2e.find(mangledName);
        if ( it!=emn2e.end() ) return it->second;
        EnumInfo * eni = debugInfo->makeNode<EnumInfo>();
        eni->name = debugInfo->allocateCachedName(en.name);
        eni->module_name = debugInfo->allocateCachedName(en.module->name);
        eni->count = uint32_t(en.list.size());
        eni->flags = 0;
        if ( en.baseType==Type::tUInt8 || en.baseType==Type::tUInt16
                || en.baseType==Type::tUInt || en.baseType==Type::tUInt64 ) {
            eni->flags |= EnumInfo::flag_unsigned;
        }
        eni->fields = (EnumValueInfo **) debugInfo->allocate(sizeof(EnumValueInfo *) * eni->count);
        uint32_t i = 0;
        for ( auto & ev : en.list ) {
            eni->fields[i] = (EnumValueInfo *) debugInfo->allocate(sizeof(EnumValueInfo));
            eni->fields[i]->name = debugInfo->allocateCachedName(ev.name);
            eni->fields[i]->value = !ev.value ? -1 : getConstExprIntOrUInt(ev.value);
            i ++;
        }
        eni->annotations = makeAnnotationList(en.annotations, eni->annotation_count);
        eni->hash = hash_blockz64((uint8_t *)mangledName.c_str());
        emn2e[mangledName] = eni;
        return eni;
    }

    FuncInfo * DebugInfoHelper::makeFunctionDebugInfo ( const Function & fn, bool unique ) {
        return makeFunctionDebugInfo(fn, fn.getMangledName(), unique);
    }

    FuncInfo * DebugInfoHelper::makeFunctionDebugInfo ( const Function & fn, const string & mangledName, bool unique ) {
        FuncInfo ** cached = nullptr;
        if ( !unique ) {
            cached = &fmn2f[mangledName];
            if ( *cached ) return *cached;
        }
        FuncInfo * fni = debugInfo->makeNode<FuncInfo>();
        if ( cached ) *cached = fni;
        fni->name = debugInfo->allocateCachedName(fn.name);
        if ( fn.builtIn ) {
            auto bfn = (BuiltInFunction *) &fn;
            fni->cppName = debugInfo->allocateCachedName(bfn->cppName);
        } else {
            fni->cppName = nullptr;
        }
        fni->stackSize = fn.totalStackSize;
        fni->count = (uint32_t) fn.arguments.size();
        fni->fields = (VarInfo **) debugInfo->allocate(sizeof(VarInfo *) * fni->count);
        for ( uint32_t i=0, is=fni->count; i!=is; ++i ) {
            fni->fields[i] = makeVariableDebugInfo(*fn.arguments[i]);
        }
        fni->flags = 0;
        if ( fn.init || fn.macroInit ) {
            fni->flags |= FuncInfo::flag_init;
            if ( fn.lateInit ) fni->flags |= FuncInfo::flag_late_init;
        }
        if ( fn.shutdown ) {
            fni->flags |= FuncInfo::flag_shutdown;
            if ( fn.lateShutdown ) fni->flags |= FuncInfo::flag_late_shutdown;
        }
        if ( fn.builtIn ) fni->flags |= FuncInfo::flag_builtin;
        if ( fn.privateFunction ) fni->flags |= FuncInfo::flag_private;
        fni->result = makeTypeInfo(nullptr, fn.result);
        fni->locals = nullptr;
        fni->localCount = 0;
        fni->spaceId = 0;
        fni->annotations = makeAnnotationList(fn.annotations, fni->annotation_count);
        fni->hash = hash_blockz64((uint8_t *)mangledName.c_str());
        return fni;
    }

    FuncInfo * DebugInfoHelper::makeInvokeableTypeDebugInfo ( const TypeDeclPtr & blk, const LineInfo & at, bool unique ) {
        gc_local<Function> fakeFuncPtr(new Function());
        Function & fakeFunc = *fakeFuncPtr;
        fakeFunc.name = "invoke " + blk->describe();
        fakeFunc.at = at;
        gc_local<TypeDecl> voidType(new TypeDecl(Type::tVoid, at));
        fakeFunc.result = blk->firstType ? blk->firstType : (TypeDecl*)voidType;
        fakeFunc.totalStackSize = sizeof(Prologue);
        for ( size_t ai=0, ais=blk->argTypes.size(); ai!=ais; ++ ai ) {
            auto argV = new Variable();
            argV->at = at;
            argV->name = blk->argNames.empty() ? ("arg_" + to_string(ai)) : blk->argNames[ai];
            argV->type = blk->argTypes[ai];
            fakeFunc.arguments.push_back(argV);
        }
        return makeFunctionDebugInfo(fakeFunc, unique);
    }

    // src/simulate/ARCHITECTURE.md#json-default-omission
    static bool describeStructDefault ( VarInfo * vi, const Structure & st, const Expression * init ) {
        if ( init->rtti_isCall() ) {
            auto call = static_cast<const ExprCall *>(init);
            return call->func && call->func->generated && call->arguments.empty()
                && call->func->result->structType && call->func->name == call->func->result->structType->name;
        }
        if ( !init->rtti_isMakeStruct() ) return false;
        auto mk = static_cast<const ExprMakeStruct *>(init);
        if ( mk->block || mk->structs.size() > 1 || !mk->usedInitializer ) return false;
        if ( mk->constructor && (!mk->constructor->generated || !mk->constructor->arguments.empty()) ) return false;
        if ( mk->structs.empty() ) return true;
        uint8_t mask[sizeof(vi->value)] = {};
        for ( auto & member : *mk->structs[0] ) {
            uint32_t index = 0;
            while ( index < st.fields.size() && member->name != st.fields[index].name ) ++index;
            if ( index == st.fields.size() || index >= sizeof(mask) * 8 ) return false;
            mask[index / 8] |= uint8_t(1u << (index % 8));
        }
        memcpy(&vi->value, mask, sizeof(mask));
        return true;
    }

    // src/simulate/ARCHITECTURE.md#json-default-omission
    template <typename VarT>
    static VarInfo * makeVarInfo ( DebugInfoHelper & helper, const string & mangledName, const VarT & var, uint32_t offset ) {
        auto & cached = helper.vmn2v[mangledName];
        if ( cached ) return cached;
        auto & debugInfo = helper.debugInfo;
        VarInfo * vi = debugInfo->makeNode<VarInfo>();
        cached = vi;
        helper.makeTypeInfo(vi, var.type);
        vi->name = debugInfo->allocateCachedName(var.name);
        vi->offset = offset;
        vi->annotation_arguments = helper.makeAnnotationArguments(var.annotation, vi->annotation_argument_count);
        vi->value = v_zero();
        if ( var.init && var.init->constexpression ) {
            if ( var.init->rtti_isStringConstant() ) {
                auto sval = static_cast<ExprConstString*>(var.init);
                vi->sValue = debugInfo->allocateCachedName(sval->text);
            } else if ( var.init->rtti_isConstant() ) {
                auto cval = static_cast<ExprConst*>(var.init);
                vi->value = cval->value;
            }
            if ( var.init->rtti_isConstant() || var.init->rtti_isStringConstant() )
                vi->flags |= TypeInfo::flag_hasInitValue;
        }
        if constexpr ( std::is_same_v<VarT, Structure::FieldDeclaration> ) {
            if ( !var.init ) {
                vi->flags |= TypeInfo::flag_defaultZero;
            } else if ( vi->type == Type::tStructure && !vi->dimSize && describeStructDefault(vi, *var.type->structType, var.init) ) {
                vi->flags |= TypeInfo::flag_defaultStruct;
            }
        }
        vi->hash = hash_blockz64((uint8_t *)mangledName.c_str());
        return vi;
    }

    StructInfo * DebugInfoHelper::makeStructureDebugInfo ( const Structure & st ) {
        DAS_VERIFYF(!st.isTemplate,"cannot make debug info for template structure %s", st.name.c_str());
        string mangledName = st.getMangledName();
        auto it = smn2s.find(mangledName);
        if ( it!=smn2s.end() ) return it->second;
        StructInfo * sti = debugInfo->makeNode<StructInfo>();
        smn2s[mangledName] = sti;
        sti->name = debugInfo->allocateCachedName(st.name);
        sti->flags = 0;
        if ( st.isClass ) sti->flags |= StructInfo::flag_class;
        if ( st.isLambda ) sti->flags |= StructInfo::flag_lambda;
        gc_local<TypeDecl> tdecl(new TypeDecl((Structure *)&st));
        auto gcf = tdecl->gcFlags();
        if ( gcf & TypeDecl::gcFlag_heap ) sti->flags |= StructInfo::flag_heapGC;
        if ( gcf & TypeDecl::gcFlag_stringHeap ) sti->flags |= StructInfo::flag_stringHeapGC;
        sti->count = (uint32_t) st.fields.size();
        sti->size = st.getSizeOf();
        sti->fields = (VarInfo **) debugInfo->allocate( sizeof(VarInfo *) * sti->count );
        string fieldPrefix = mangledName + " field ";
        for ( uint32_t i=0, is=sti->count; i!=is; ++i ) {
            auto & var = st.fields[i];
            VarInfo * vi = makeVarInfo(*this, fieldPrefix + var.name, var, var.offset);
            if (var.privateField) {
                vi->flags |= TypeInfo::flag_private;
            }
            if (var.classMethod) {
                vi->flags |= TypeInfo::flag_classMethod;
            }
            sti->fields[i] = vi;
        }
        sti->firstGcField = sti->count;
        if ( sti->count && (sti->flags & (StructInfo::flag_heapGC | StructInfo::flag_stringHeapGC))) {
            int32_t prev = -1;
            for ( uint32_t i=0, is=sti->count; i!=is; ++i ) {
                das::VarInfo * var = sti->fields[i];
                if (var->flags & (TypeInfo::flag_heapGC | TypeInfo::flag_stringHeapGC)) {
                    if ( prev == -1 ) {
                        sti->firstGcField = i;
                    } else {
                        sti->fields[prev]->nextGcField = i;
                    }
                    prev = i;
                }
            }
            if (prev != -1)
                sti->fields[prev]->nextGcField = sti->count;
        }
        sti->init_mnh = 0;
        if ( st.module ) {
            sti->module_name = debugInfo->allocateCachedName(st.module->name);
            if ( auto init = st.findInitializer() ) {
                sti->init_mnh = init->getMangledNameHash();
                if ( !init->generated ) sti->flags |= StructInfo::flag_preserveFields;
            }
        }
        if ( !sti->init_mnh && st.hasAnyInitializers() ) sti->flags |= StructInfo::flag_preserveFields;
        sti->annotations = makeAnnotationList(st.annotations, sti->annotation_count);
        sti->hash = hash_blockz64((uint8_t *)mangledName.c_str());
        return sti;
    }

    TypeInfo * DebugInfoHelper::makeTypeInfo ( TypeInfo * info, const TypeDeclPtr & type ) {
        if ( info ) {
            auto shared = makeTypeInfo(nullptr, type);
            if ( shared->hash ) {
                *info = *shared;
                if ( collectTypeDecls ) t2typeDecl[info] = type;
                return info;
            }
        }
        // runtime TypeInfo stays flattened forever (FIXED_ARRAY_REWORK.md): chain dims emit
        // straight into info->dim; element fields read through elemType, whole-type semantics
        // (size, quals, gc, names) stay on the chain head
        vector<int32_t> dims;
        const TypeDecl * elemType = type;
        // tDistinct erases to its underlying type here, same boundary as the fixed-array flatten -
        // runtime TypeInfo (interpreter, JIT, fusion, RTTI) never observes a distinct type
        while ( elemType->baseType==Type::tFixedArray || elemType->baseType==Type::tDistinct ) {
            if ( elemType->baseType==Type::tFixedArray ) dims.push_back(elemType->fixedDim);
            DAS_ASSERTF(elemType->firstType, "tFixedArray/tDistinct chain without an element");
            elemType = elemType->firstType;
        }
        string mangledName = type->getMangledName();
        if ( info==nullptr ) {
            auto it = tmn2t.find(mangledName);
            if ( it!=tmn2t.end() ) return it->second;
            info = debugInfo->makeNode<TypeInfo>();
            info->hash = 0;
            tmn2t[mangledName] = info;
        }
        info->type = elemType->baseType;
        info->dimSize = (uint32_t) dims.size();
        if ( info->dimSize ) {
            info->dim = (uint32_t *) debugInfo->allocate(sizeof(uint32_t) * info->dimSize );
            for ( uint32_t i=0, is=info->dimSize; i!=is; ++i ) {
                info->dim[i] = dims[i];
            }
        }
        if ( elemType->baseType==Type::tStructure  ) {
            info->structType = makeStructureDebugInfo(*elemType->structType);
        } else if ( elemType->isEnumT() ) {
            info->enumType = elemType->enumType ? makeEnumDebugInfo(*elemType->enumType) : nullptr;
        } else if ( elemType->annotation ) {
            auto ann = (AnnotationInfo *) debugInfo->allocate(sizeof(AnnotationInfo));
            ann->name = debugInfo->allocateCachedName(elemType->annotation->name);
            ann->module_name = debugInfo->allocateCachedName(elemType->annotation->module ? elemType->annotation->module->name : "");
            ann->arguments = nullptr;
            ann->count = 0;
            ann->resolved = nullptr;
            info->annotation_info = ann;
        } else {
            info->annotation_info = nullptr;
        }
        info->flags = 0;
        if (type->ref) {
            info->flags |= TypeInfo::flag_ref;
            info->flags |= TypeInfo::flag_refValue;
        }
        if (type->isRefType()) {
            info->flags |= TypeInfo::flag_refType;
            info->flags &= ~TypeInfo::flag_ref;
        }
        if (type->getArgumentSlots()!=1)
            info->flags |= TypeInfo::flag_wideValue;
        if (type->canCopy())
            info->flags |= TypeInfo::flag_canCopy;
        if (type->isPod())
            info->flags |= TypeInfo::flag_isPod;
        if (type->isConst())
            info->flags |= TypeInfo::flag_isConst;
        if (type->temporary)
            info->flags |= TypeInfo::flag_isTemp;
        if (type->implicit)
            info->flags |= TypeInfo::flag_isImplicit;
        if (type->isRawPod())
            info->flags |= TypeInfo::flag_isRawPod;
        if (elemType->smartPtr) {
            info->flags |= TypeInfo::flag_isSmartPtr;
            if ( elemType->smartPtrNative )
                info->flags |= TypeInfo::flag_isSmartPtrNative;
        }
        auto gcf = type->gcFlags();
        if ( gcf & TypeDecl::gcFlag_heap )
            info->flags |= TypeInfo::flag_heapGC;
        if ( gcf & TypeDecl::gcFlag_stringHeap )
            info->flags |= TypeInfo::flag_stringHeapGC;
        if ( elemType->firstType ) {
            info->firstType = makeTypeInfo(nullptr, elemType->firstType);
        } else if ( elemType->baseType==Type::tStructure && elemType->structType->parent!=nullptr ) {
            gc_local<TypeDecl> tdecl(new TypeDecl(elemType->structType->parent));
            info->firstType = makeTypeInfo(nullptr, tdecl);
        } else {
            info->firstType = nullptr;
        }
        if ( elemType->secondType ) {
            info->secondType = makeTypeInfo(nullptr, elemType->secondType);
        } else {
            info->secondType = nullptr;
        }
        info->argTypes = nullptr;
        info->argCount = uint32_t(elemType->argTypes.size());
        if ( info->argCount ) {
            info->argTypes = (TypeInfo **) debugInfo->allocate(sizeof(TypeInfo *) * info->argCount );
            for ( uint32_t i=0, is=info->argCount; i!=is; ++i ) {
                info->argTypes[i] = makeTypeInfo(nullptr, elemType->argTypes[i]);
            }
        }
        info->argNames = nullptr;
        auto argNamesCount = uint32_t(elemType->argNames.size());
        if ( collectTypeDecls ) t2typeDecl[info] = type;
        if ( argNamesCount ) {
            DAS_ASSERT(info->argCount == 0 || info->argCount == argNamesCount);
            info->argCount = argNamesCount;
            info->argNames = (const char **) debugInfo->allocate(sizeof(char *) * info->argCount );
            for ( uint32_t i=0, is=info->argCount; i!=is; ++i ) {
                info->argNames[i] = debugInfo->allocateCachedName(elemType->argNames[i]);
            }
        }
        uint64_t sizeOf64 = type->isAutoOrAlias() ? 0 : type->getSizeOf64();
        info->size = uint32_t(sizeOf64 <= 0x7fffffff ? sizeOf64 : 0x7fffffff);
        info->hash = hash_blockz64((uint8_t *)mangledName.c_str());
        debugInfo->lookup[info->hash] = info;
        return info;
    }

    VarInfo * DebugInfoHelper::makeVariableDebugInfo ( const Structure & st, const Structure::FieldDeclaration & var ) {
        return makeVarInfo(*this, st.getMangledName() + " field " + var.name, var, var.offset);
    }

    VarInfo * DebugInfoHelper::makeVariableDebugInfo ( const Variable & var ) {
        return makeVarInfo(*this, var.getMangledName(), var, 0);
    }

}
