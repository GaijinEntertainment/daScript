#include "daScript/misc/platform.h"
#include "daScript/ast/ast.h"
#include "daScript/ast/ast_generate.h"
#include "ast_generate_typed.h"
#include "ast_infer_type.h"
#include "ast_effects.h"
#include "daScript/ast/ast_visitor.h"

namespace das {

    bool InferTypes::finished() const { return !needRestart; }
    bool InferTypes::canVisitGlobalVariable ( Variable * var ) {
        if ( fatalAliasLoop ) return false;
        return verbose || debugInferFlag || !var->fullyInferred;
    }
    bool InferTypes::canVisitEnumeration ( Enumeration * ) { return !fatalAliasLoop; }

    uint64_t OverloadIndex::keyOf ( const TypeDecl * type ) {
        if ( type->baseType==Type::tStructure ) return uint64_t(uintptr_t(type->structType));
        if ( type->baseType==Type::anyArgument ) return 0;
        return uint64_t(type->baseType) + 1;
    }

    string InferTypes::generateNewLambdaName(const LineInfo &at) {
        string mod = thisModule->name;
        if (mod.empty())
            mod = "thismodule";
        return "_lambda_" + mod + "_" + to_string(at.line) + "_" + to_string(program->newLambdaIndex++);
    }
    string InferTypes::generateNewLocalFunctionName(const LineInfo &at) {
        string mod = thisModule->name;
        if (mod.empty())
            mod = "thismodule";
        return "_localfunction_" + mod + "_" + to_string(at.line) + "_" + to_string(program->newLambdaIndex++);
    }
    void InferTypes::pushVarStack() {
        varStack.push_back(local.size());
        assumeStack.push_back(assume.size());
        assumeTypeStack.push_back(assumeType.size());
    }
    void InferTypes::popVarStack() {
        assume.resize(assumeStack.back());
        assumeStack.pop_back();
        assumeType.resize(assumeTypeStack.back());
        assumeTypeStack.pop_back();
        local.resize(varStack.back());
        varStack.pop_back();
    }
    void InferTypes::error(const string &err, const string &extra, const string &fixme, const LineInfo &at, CompilationError cerr) const {
        if (verbose && func) {
            string ex = extra;
            if (!extra.empty())
                ex += "\n";
            ex += func->getLocationExtra();
            program->error(err, ex, fixme, at, cerr);
        } else {
            program->error(err, extra, fixme, at, cerr);
        }
    }
    bool InferTypes::rejectVoidVariantCase(const TypeDeclPtr &variantType, int index, const string &name, const LineInfo &at, CompilationError cerr) {
        if (!variantType->argTypes[index]->isVoid()) return false;
        error("variant case '" + name + "' has no value", "", "", at, cerr);
        return true;
    }

    void InferTypes::checkEmptyName(const string &name, const char *nodeKind, const LineInfo &at) {
        if (!name.empty()) return;
        string msg = string(nodeKind) + " has empty name";
        error(msg, "", "this is usually caused by a macro emitting an AST node without a name (e.g. $i(\"\") or `field := value` in a named-arg ctor)",
              at, CompilationError::invalid_empty_name);
    }
    void InferTypes::reportAstChanged() {
        needRestart = true;
        if (func)
            func->notInferred();
    }
    void InferTypes::reportFolding() {
        if (quietFolding) return;
        FoldingVisitor::reportFolding();
        needRestart = true;
        if (func)
            func->notInferred();
    }
    string InferTypes::describeType(const TypeDeclPtr &decl) const {
        return verbose ? decl->describe() : "";
    }
    string InferTypes::describeType(const TypeDecl *decl) const {
        return verbose ? decl->describe() : "";
    }
    string InferTypes::describeType(const TypeDeclPtr &decl, AliasDefs * aliasDefs) const {
        return verbose ? decl->describe(TypeDecl::DescribeExtra::yes, TypeDecl::DescribeContracts::yes,
                                        TypeDecl::DescribeModule::yes, aliasDefs) : "";
    }
    string InferTypes::describeFunction(const FunctionPtr &fun) const {
        return verbose ? fun->describe() : "";
    }
    string InferTypes::describeFunction(const Function *fun) const {
        return verbose ? fun->describe() : "";
    }
    ___noinline void InferTypes::typeError(const char *what, const TypeDecl *shown, const LineInfo &at, CompilationError cerr) const {
        if (shown) {
            error(string(what) + ": '" + describeType(shown) + "'", "", "", at, cerr);
        } else {
            error(what, "", "", at, cerr);
        }
    }

    ___noinline void InferTypes::malformedTypeError(const TypeDeclPtr &decl) const {
        string allNames = "\t";
        for (const auto &na : decl->argNames) {
            allNames += na + " ";
        }
        error("malformed type: '" + describeType(decl) + "'", allNames, "",
              decl->at, CompilationError::invalid_type);
    }

    ___noinline void InferTypes::templateStructureError(const TypeDeclPtr &decl) const {
        error("can't use template structure " + decl->structType->name + " without instantiation", "", "",
              decl->at, CompilationError::invalid_structure_template);
    }

    static bool takesNoBytes ( const TypeDecl * type ) {
        if ( type->baseType==Type::tTuple ) return type->argTypes.empty();
        return type->baseType==Type::tStructure && type->structType && type->structType->fields.empty();
    }

    // src/ast/ARCHITECTURE_INFER.md#instance-type-size
    void InferTypes::verifyType(const TypeDeclPtr &decl, bool allowExplicit, bool classMethod, bool allowTemplate) const {
        // TODO: enable and cleanup
        if (decl->isExplicit && !allowExplicit) {
            /*
            error("expression can't be explicit here " + describeType(decl), "", "",
                  decl->at,CompilationError::invalid_type);
            */
        }
        if (decl->baseType == Type::tFunction || decl->baseType == Type::tLambda || decl->baseType == Type::tBlock || decl->baseType == Type::tVariant ||
            decl->baseType == Type::tTuple) {
            if (decl->argNames.size() && decl->argNames.size() != decl->argTypes.size()) {
                malformedTypeError(decl);
            }
        }
        if (decl->baseType == Type::tVoid) {
            if (decl->ref) {
                typeError("can't declare a void reference", decl, decl->at, CompilationError::invalid_type);
            }
        } else if (decl->baseType == Type::tPointer) {
            if (auto ptrType = decl->firstType) {
                if (ptrType->ref) {
                    typeError("can't declare a pointer to a reference", decl, ptrType->at, CompilationError::invalid_type);
                }
                if (decl->smartPtr) {
                    if (ptrType->baseType != Type::tHandle) {
                        typeError("can't declare a smart pointer to anything other than annotation", decl, ptrType->at, CompilationError::invalid_type);
                    } else if (!ptrType->annotation->isSmart()) {
                        typeError("this annotation does not support smart pointers", decl, ptrType->at, CompilationError::invalid_annotation_type);
                    }
                }
                verifyType(ptrType, false, false, allowTemplate);
            } else {
                if (decl->smartPtr) {
                    typeError("can't declare a void smart pointer", nullptr, decl->at, CompilationError::invalid_type);
                }
            }
        } else if (decl->baseType == Type::tIterator) {
            if (auto ptrType = decl->firstType) {
                verifyType(ptrType, false, false, allowTemplate);
            }
        } else if (decl->baseType == Type::tFixedArray) {
            if (decl->fixedDim <= 0) {
                typeError("array dimension can't be 0 or less", decl, decl->at, CompilationError::invalid_array_dimension);
            } else {
                // master parity: the infer-time limit is the flattened ELEMENT COUNT, not bytes;
                // byte-size limits are enforced later by lint with site-specific errors
                uint64_t count = 1;
                for (auto t = decl; t->baseType == Type::tFixedArray && t->firstType; t = t->firstType) {
                    if (t->fixedDim > 0) count *= uint64_t(t->fixedDim);
                    if (count > 0x7fffffff) {
                        typeError("array is too big", decl, decl->at, CompilationError::exceeds_array);
                        break;
                    }
                }
            }
            if (auto elemType = decl->firstType) {
                if (elemType->ref) {
                    typeError("can't declare an array of references", elemType, elemType->at, CompilationError::invalid_array);
                }
                if (elemType->baseType == Type::tVoid) {
                    typeError("can't declare an array of void", decl, decl->at, CompilationError::invalid_array);
                }
                if (takesNoBytes(elemType)) {
                    typeError("can't have a fixed array of a type of size 0", decl, decl->at, CompilationError::invalid_array_type);
                }
                verifyType(elemType, false, false, allowTemplate);
            }
        } else if (decl->baseType == Type::tDistinct) {
            auto underlying = decl->firstType;
            if (!underlying) {
                typeError("distinct type is missing its underlying type", decl, decl->at, CompilationError::invalid_distinct_type);
            } else if (underlying->baseType == Type::tDistinct) {
                typeError("distinct type can't be defined in terms of another distinct type", decl, decl->at, CompilationError::invalid_distinct_type);
            } else if (!underlying->isAutoOrAlias() && !underlying->isWorkhorseType()) {
                typeError("distinct type underlying type must be a workhorse type", decl, decl->at, CompilationError::invalid_distinct_type);
            }
        } else if (decl->baseType == Type::tArray) {
            if (auto arrayType = decl->firstType) {
                if (arrayType->isAutoOrAlias()) {
                    typeError("array type is not fully resolved", arrayType, arrayType->at, CompilationError::not_resolved_yet_array_type);
                }
                if (arrayType->ref) {
                    typeError("can't declare an array of references", arrayType, arrayType->at, CompilationError::invalid_array);
                }
                if (arrayType->baseType == Type::tVoid) {
                    typeError("can't declare a void array", arrayType, arrayType->at, CompilationError::invalid_array);
                }
                if (takesNoBytes(arrayType)) {
                    typeError("can't have an array of a type of size 0", arrayType, arrayType->at, CompilationError::invalid_array_type);
                }
                if (!arrayType->canBePlacedInContainer()) {
                    typeError("can't have array of non-trivial type", arrayType, arrayType->at, CompilationError::invalid_array_type);
                }
                verifyType(arrayType, false, false, allowTemplate);
            }
        } else if (decl->baseType == Type::tTable) {
            if (auto keyType = decl->firstType) {
                if (keyType->isAutoOrAlias()) {
                    typeError("table key is not fully resolved", keyType, keyType->at, CompilationError::not_resolved_yet_table_type);
                }
                if (keyType->ref) {
                    typeError("table key can't be declared as a reference", keyType, keyType->at, CompilationError::invalid_table);
                }
                if (!keyType->isTableKeyType()) {
                    typeError("table key has to be declared as a basic 'hashable' type", keyType, keyType->at, CompilationError::invalid_table_type);
                }
                verifyType(keyType, false, false, allowTemplate);
            }
            if (auto valueType = decl->secondType) {
                if (valueType->isAutoOrAlias()) {
                    typeError("table value is not fully resolved", valueType, valueType->at, CompilationError::not_resolved_yet_table_type);
                }
                if (valueType->ref) {
                    typeError("table value can't be declared as a reference", valueType, valueType->at, CompilationError::invalid_table);
                }
                if (!valueType->canBePlacedInContainer()) {
                    typeError("can't have table value of non-trivial type", valueType, valueType->at, CompilationError::invalid_table_type);
                }
                if (takesNoBytes(valueType)) {
                    typeError("can't have a table value of a type of size 0", valueType, valueType->at, CompilationError::invalid_table_type);
                }
                verifyType(valueType, false, false, allowTemplate);
            }
        } else if (decl->baseType == Type::tBlock || decl->baseType == Type::tFunction || decl->baseType == Type::tLambda) {
            if (auto resultType = decl->firstType) {
                if (!resultType->isReturnType()) {
                    typeError("not a valid return type", resultType, resultType->at, CompilationError::invalid_result_type);
                }
                verifyType(resultType, false, false, allowTemplate);
            }
            for (auto &argType : decl->argTypes) {
                if (!classMethod && (argType->ref && argType->isRefType())) {
                    typeError("can't pass a boxed type by a reference", argType, argType->at, CompilationError::invalid_argument_type);
                }
                verifyType(argType, true, false, allowTemplate);
            }
        } else if (decl->baseType == Type::tTuple) {
            for (auto &argType : decl->argTypes) {
                if (argType->ref) {
                    typeError("tuple element can't be a reference", argType, argType->at, CompilationError::invalid_tuple);
                }
                if (argType->isVoid()) {
                    typeError("tuple element can't be void", nullptr, argType->at, CompilationError::invalid_tuple);
                }
                if (takesNoBytes(argType)) {
                    typeError("tuple element can't be a type of size 0", argType, argType->at, CompilationError::invalid_tuple_type);
                }
                if (!argType->canBePlacedInContainer()) {
                    typeError("invalid tuple element type", argType, argType->at, CompilationError::invalid_tuple_type);
                }
                verifyType(argType, false, false, allowTemplate);
            }
        } else if (decl->baseType == Type::tVariant) {
            for (auto &argType : decl->argTypes) {
                if (argType->ref) {
                    typeError("variant element can't be a reference", argType, argType->at, CompilationError::invalid_variant);
                }
                if (!argType->isVoid() && !argType->canBePlacedInContainer()) {
                    typeError("invalid variant element type", argType, argType->at, CompilationError::invalid_variant_type);
                }
                verifyType(argType, false, false, allowTemplate);
            }
        } else if (decl->baseType == Type::tStructure) {
            // A template structure has no concrete layout, so it can't be used where
            // a real value would live (parameter, variable, field, result). It IS legal
            // inside type<>/typeinfo introspection, which is how the typemacro machinery
            // reads a template's fields to instantiate it -- those sites pass allowTemplate.
            if (!allowTemplate && decl->structType && decl->structType->isTemplate) {
                templateStructureError(decl);
            }
        }
    }
    bool InferTypes::jitEnabled() const {
        return program->policies.jit_enabled && (!func || !func->requestNoJit);
    }
    void InferTypes::propagateTempType(const TypeDeclPtr &parentType, TypeDeclPtr &subexprType) {
        if (subexprType->isTempType()) {
            if (parentType->temporary)
                subexprType->temporary = true; // array<int?># -> int?#
        } else {
            subexprType->temporary = false; // array<int#> -> int
        }
    }
    TypeDecl *InferTypes::findArgumentOrResultAlias(Function *fn, const string &name, bool allowAuto, bool *constUnderDim) {
        for (auto &arg : fn->arguments) {
            if (!arg->type) continue;
            if (auto aT = arg->type->findAlias(name, allowAuto, constUnderDim)) {
                return aT;
            }
        }
        return fn->result ? fn->result->findAlias(name, allowAuto, constUnderDim) : nullptr;
    }
    static bool namesType ( Module * mod, uint64_t hName ) {
        return mod->structures.find(hName) || mod->enumerations.find(hName) || mod->aliasTypes.find(hName)
            || mod->handleTypes.find(hName)!=mod->handleTypes.end();
    }
    bool InferTypes::typeNamedInLibrary ( const string & name ) const {
        string moduleName, typeName;
        splitTypeName(name, moduleName, typeName);
        auto hName = hash64z(typeName.c_str());
        if ( namesType(thisModule, hName) ) return true;
        auto it = typeNamedElsewhere.find(hName);
        if ( it==typeNamedElsewhere.end() ) {
            bool found = false;
            program->library.foreach([&]( Module * mod ) -> bool {
                found = mod!=thisModule && namesType(mod, hName);
                return !found;
            }, "*");
            it = typeNamedElsewhere.emplace(hName, found).first;
        }
        return it->second;
    }
    bool OverloadIndex::isKnown ( const TypeDecl * passType ) {
        return passType && isResolved(passType) && !(passType->baseType==Type::tStructure && !passType->structType);
    }
    bool OverloadIndex::mayPass ( const TypeDecl * passType, const TypeDecl * argType ) {
        if ( !isResolved(argType) ) return true;
        auto argKey = keyOf(argType);
        if ( !argKey ) return true;
        if ( passType->baseType!=Type::tStructure ) return argKey==keyOf(passType);
        for ( auto st = passType->structType; st; st = st->parent ) {
            if ( argKey==uint64_t(uintptr_t(st)) ) return true;
        }
        return false;
    }
    bool InferTypes::overloadMayTakeFirst ( const string & name, const TypeDecl * passType ) const {
        if ( !OverloadIndex::isKnown(passType) ) return true;
        auto hName = hash64z(name.c_str());
        bool found = false;
        forEachModuleNaming("*", hName, [&]( Module * mod ) -> bool {
            if ( mod->genericsByName.find(hName) ) {
                found = true;
            } else if ( auto itFnList = mod->functionsByName.find(hName) ) {
                for ( auto pFn : itFnList->second ) {
                    if ( !pFn->arguments.empty() && OverloadIndex::mayPass(passType, pFn->arguments[0]->type) ) {
                        found = true;
                        break;
                    }
                }
            }
            return !found;
        });
        return found;
    }
    TypeDeclPtr InferTypes::findFuncAlias(const FunctionPtr &fptr, const string &name, bool *constUnderDim) const {
        if (auto aT = findArgumentOrResultAlias(fptr, name, true, constUnderDim)) {
            return aT;
        }
        if ( auto vT = findGlobalAlias(name) ) {
            return vT;
        }
        if (!typeNamedInLibrary(name)) {
            return nullptr;
        }
        vector<const Module *> homes;
        TypeDeclPtr mtd = program->lookupTypeDeclaration(LineInfo(), name,
            moduleScope.empty() ? nullptr : moduleScope.back(), homes);
        return (!mtd || mtd->isAlias()) ? nullptr : mtd;
    }
    static void collectAliasNames(const TypeDecl * type, vector<uint64_t> & names) {
        if ( type->baseType == Type::alias || type->baseType == Type::autoinfer ) return;
        if ( !type->alias.empty() ) names.push_back(hash64z(type->alias.c_str()));
        if ( type->firstType ) collectAliasNames(type->firstType, names);
        if ( type->secondType ) collectAliasNames(type->secondType, names);
        for ( auto & arg : type->argTypes ) {
            if ( arg ) collectAliasNames(arg, names);
        }
    }
    TypeDecl * InferTypes::findGlobalAlias(const string &name) const {
        auto & globals = thisModule->globals.each();
        if ( aliasGlobalsCount != globals.size() ) {
            aliasGlobalsByName.clear();
            aliasGlobalsPending.clear();
            vector<uint64_t> names;
            for ( uint32_t at = 0; at != uint32_t(globals.size()); ++at ) {
                auto & type = globals[at]->type;
                if ( type->isAutoOrAlias() ) {
                    aliasGlobalsPending.push_back(at);
                } else if ( type->computeAliasCache() ) {
                    names.clear();
                    collectAliasNames(type, names);
                    sort(names.begin(), names.end());
                    names.erase(unique(names.begin(), names.end()), names.end());
                    for ( auto hName : names ) aliasGlobalsByName[hName].push_back(at);
                }
            }
            aliasGlobalsCount = globals.size();
        }
        auto itNamed = aliasGlobalsByName.find(hash64z(name.c_str()));
        const vector<uint32_t> none;
        auto & named = itNamed != aliasGlobalsByName.end() ? itNamed->second : none;
        auto & pending = aliasGlobalsPending;
        size_t n = 0, p = 0;
        while ( n != named.size() || p != pending.size() ) {
            auto at = (p == pending.size() || (n != named.size() && named[n] < pending[p])) ? named[n++] : pending[p++];
            if ( auto vT = globals[at]->type->findAlias(name) ) {
                return vT;
            }
        }
        return nullptr;
    }
    TypeDeclPtr InferTypes::findAlias(const string &name, bool *constUnderDim, vector<const Module *> *homes) const {
        if (func) {
            for (auto &ast : assumeType) {
                if (ast->alias == name) {
                    return ast->assumeType->isExprType() ? nullptr : ast->assumeType;
                }
            }
            if (auto vT = local.findAliasLast(name, [&](Variable *var) { return var->type->findAlias(name, false, constUnderDim); })) {
                return vT;
            }
            for (auto &arg : func->arguments) {
                if (auto aT = arg->type->findAlias(name, false, constUnderDim)) {
                    return aT;
                }
            }
            if (auto rT = func->result->findAlias(name, true, constUnderDim)) {
                return rT;
            }
        }
        Structure *aliasStruct = currentStructure ? currentStructure : (func ? func->classParent : nullptr);
        if (aliasStruct) {
            if (auto cT = aliasStruct->findAlias(name)) {
                return cT;
            }
        }
        if ( auto vT = findGlobalAlias(name) ) {
            return vT;
        }
        if (!typeNamedInLibrary(name)) {
            return nullptr;
        }
        vector<const Module *> unasked;
        TypeDeclPtr mtd = program->lookupTypeDeclaration(LineInfo(), name,
            moduleScope.empty() ? nullptr : moduleScope.back(), homes ? *homes : unasked);
        return (!mtd || mtd->isAlias() || mtd->isExprType()) ? nullptr : mtd;
    }

    bool InferTypes::isLoop(vector<string> & visited, const TypeDeclPtr &decl) const {
        if ( decl->baseType == Type::alias ) {
            if ( find(visited.begin(), visited.end(), decl->alias) != visited.end() ) {
                return true;
            }
            visited.push_back(decl->alias);
        }
        if ( decl->firstType ) {
            if ( isLoop(visited, decl->firstType) ) {
                return true;
            }
        }
        if ( decl->secondType ) {
            if ( isLoop(visited, decl->secondType) ) {
                return true;
            }
        }
        for ( auto & argType : decl->argTypes ) {
            if ( isLoop(visited, argType) ) {
                return true;
            }
        }
        for ( auto & tme : decl->typeMacroExpr ) {
            if ( tme && tme->rtti_isTypeDecl() ) {
                auto te = static_cast<ExprTypeDecl *>(tme);
                if ( te->typeexpr && isLoop(visited, te->typeexpr) ) {
                    return true;
                }
            }
        }
        if ( decl->baseType == Type::alias ) {
            visited.pop_back();
        }
        return false;
    }

    TypeDeclPtr InferTypes::inferAlias(const TypeDeclPtr &decl, const FunctionPtr &fptr, AliasMap *aliases, OptionsMap *options, bool autoToAlias) const {
        autoToAlias |= decl->autoToAlias;
        if (decl->baseType == Type::typeDecl || decl->baseType == Type::typeMacro) {
            return nullptr;
        }
        if (decl->baseType == Type::autoinfer && (!autoToAlias || decl->alias.empty())) {
            return nullptr;
        }
        if (decl->baseType == Type::alias || (decl->baseType == Type::autoinfer && autoToAlias)) {
            if (decl->isTag)
                return nullptr; // we can never infer a tag type
            TypeDeclPtr aT = nullptr;
            bool constUnderDim = false;
            if (aliases) {
                auto it = aliases->find(decl->alias);
                if (it != aliases->end()) {
                    aT = it->second;
                }
            }
            if (!aT) {
                aT = fptr ? findFuncAlias(fptr, decl->alias, &constUnderDim) : findAlias(decl->alias, &constUnderDim);
            }
            if (!aT) {
                auto bT = nameToBasicType(decl->alias);
                if (bT != Type::none) {
                    aT = new TypeDecl(bT, decl->at);
                }
            }
            if (aT && aT->isExprType()) {
                return nullptr;
            }
            if (aT) {
                // a generic alias binds the WHOLE matched type - int[4] passed to auto(TT)
                // makes TT = int[4]; use-site FA wraps then nest naturally (TT[2] = int[2][4]).
                // (The flattened world stripped the bound dims here; that wart is gone.)
                auto resT = new TypeDecl(*aT);
                resT->at = decl->at;
                resT->ref = (resT->ref || decl->ref) && !decl->removeRef;
                resT->constant = (resT->constant || constUnderDim || decl->constant) && !decl->removeConstant;
                resT->temporary = (resT->temporary || decl->temporary) && !decl->removeTemporary;
                resT->aotAlias = false;
                resT->alias.clear();
                if ( decl->removeDim && resT->baseType==Type::tFixedArray && resT->firstType ) {
                    // TT -[] unwraps one fixed-array level; qualifiers ride to the new head
                    auto peeled = new TypeDecl(*resT->firstType);
                    peeled->at = resT->at;
                    peeled->ref = resT->ref;
                    peeled->constant = resT->constant;
                    peeled->temporary = resT->temporary;
                    resT = peeled;
                }
                return resT;
            } else {
                return nullptr;
            }
        }
        auto resT = new TypeDecl(*decl);
        if (decl->baseType == Type::tPointer) {
            if (decl->firstType) {
                resT->firstType = inferAlias(decl->firstType, fptr, aliases, options, autoToAlias);
                if (!resT->firstType)
                    return nullptr;
            }
        } else if (decl->baseType == Type::tIterator) {
            if (decl->firstType) {
                resT->firstType = inferAlias(decl->firstType, fptr, aliases, options, autoToAlias);
                if (!resT->firstType)
                    return nullptr;
            }
        } else if (decl->baseType == Type::tArray || decl->baseType == Type::tFixedArray) {
            if (decl->firstType) {
                resT->firstType = inferAlias(decl->firstType, fptr, aliases, options, autoToAlias);
                if (!resT->firstType)
                    return nullptr;
            }
            if (decl->baseType == Type::tFixedArray) {
                if (resT->firstType) {
                    // canonical form: qualifiers live on the chain head only - hoist whatever
                    // the resolved element brought in (e.g. the constness of an alias binding)
                    resT->ref = resT->ref || resT->firstType->ref;
                    resT->constant = resT->constant || resT->firstType->constant;
                    resT->temporary = resT->temporary || resT->firstType->temporary;
                    resT->firstType->ref = false;
                    resT->firstType->constant = false;
                    resT->firstType->temporary = false;
                }
                // the chain head carries the hoisted qualifiers+contracts the dim'd alias leaf used to;
                // apply and clear them here the way the dim'd alias leaf case does
                resT->ref = resT->ref && !decl->removeRef;
                resT->constant = resT->constant && !decl->removeConstant;
                resT->temporary = resT->temporary && !decl->removeTemporary;
                resT->removeRef = false;
                resT->removeConstant = false;
                resT->removeTemporary = false;
            }
        } else if (decl->baseType == Type::tTable) {
            if (decl->firstType) {
                resT->firstType = inferAlias(decl->firstType, fptr, aliases, options, autoToAlias);
                if (!resT->firstType)
                    return nullptr;
                if (!resT->firstType->isAutoOrAlias() && !resT->firstType->isTableKeyType())
                    return nullptr;
            }
            if (decl->secondType) {
                resT->secondType = inferAlias(decl->secondType, fptr, aliases, options, autoToAlias);
                if (!resT->secondType)
                    return nullptr;
            }
        } else if (decl->baseType == Type::tFunction || decl->baseType == Type::tLambda || decl->baseType == Type::tBlock) {
            for (size_t iA = 0, iAs = decl->argTypes.size(); iA != iAs; ++iA) {
                auto &declAT = decl->argTypes[iA];
                if (auto infAT = inferAlias(declAT, fptr, aliases, options, autoToAlias)) {
                    resT->argTypes[iA] = infAT;
                } else {
                    return nullptr;
                }
            }
            if (!resT->firstType)
                return nullptr;
            resT->firstType = inferAlias(decl->firstType, fptr, aliases, options, autoToAlias);
            if (!resT->firstType)
                return nullptr;
        } else if (decl->baseType == Type::tVariant || decl->baseType == Type::tTuple || decl->baseType == Type::option) {
            for (size_t iA = 0, iAs = decl->argTypes.size(); iA != iAs; ++iA) {
                auto &declAT = decl->argTypes[iA];
                if (auto infAT = inferAlias(declAT, fptr, aliases, options, autoToAlias)) {
                    resT->argTypes[iA] = infAT;
                } else {
                    return nullptr;
                }
            }
        }
        return resT;
    }
    TypeDeclPtr InferTypes::inferPartialAliases(const TypeDeclPtr &decl, const TypeDeclPtr &passType, const FunctionPtr &fptr, AliasMap *aliases) const {
        if (decl->baseType == Type::typeDecl || decl->baseType == Type::typeMacro) {
            auto resT = new TypeDecl(*decl);
            for (auto &de : resT->typeMacroExpr) {
                if (de && de->rtti_isTypeDecl()) {
                    auto td = static_cast<ExprTypeDecl*>(de);
                    // since we don't have passType in typeexpr(3), we pass what we have
                    td->typeexpr = inferPartialAliases(td->typeexpr, td->typeexpr, fptr, aliases);
                }
            }
            if (resT->baseType == Type::typeMacro) {
                auto tmn = resT->typeMacroName();
                auto tms = findTypeMacro(tmn);
                if (tms.size() == 0) {
                    return resT;
                } else if (tms.size() > 1) {
                    return resT;
                } else {
                    auto resType = tms[0]->visit(program, thisModule, resT, passType);
                    if (!resType) {
                        return resT;
                    }
                    TypeDecl::applyAutoContracts(resType, resT);
                    return resType;
                }
            }
            return resT;
        }
        if (decl->baseType == Type::autoinfer) {
            return decl;
        }
        if (decl->baseType == Type::alias) {
            TypeDeclPtr aT = nullptr;
            bool constUnderDim = false;
            if (aliases) {
                auto it = aliases->find(decl->alias);
                if (it != aliases->end()) {
                    aT = it->second;
                }
            }
            if (!aT) {
                aT = fptr ? findFuncAlias(fptr, decl->alias, &constUnderDim) : findAlias(decl->alias, &constUnderDim);
            }
            if (aT) {
                auto resT = new TypeDecl(*aT);
                resT->at = decl->at;
                resT->ref = (resT->ref || decl->ref) && !decl->removeRef;
                resT->constant = (resT->constant || constUnderDim || decl->constant) && !decl->removeConstant;
                resT->temporary = (resT->temporary || decl->temporary) && !decl->removeTemporary;
                resT->implicit = (resT->implicit || decl->implicit);
                resT->explicitConst = (resT->explicitConst || decl->explicitConst);
                resT->aotAlias = false;
                // resT->alias.clear(); // this may speed things up, but it breaks typemacro-based aliases
                if (resT->baseType == Type::autoinfer) resT->alias.clear();
                if ( decl->removeDim && resT->baseType==Type::tFixedArray && resT->firstType ) {
                    // TT -[] unwraps one fixed-array level; qualifiers ride to the new head
                    auto peeled = new TypeDecl(*resT->firstType);
                    peeled->at = resT->at;
                    peeled->ref = resT->ref;
                    peeled->constant = resT->constant;
                    peeled->temporary = resT->temporary;
                    resT = peeled;
                }
                return resT;
            } else {
                return decl;
            }
        }
        // if its an option, we go through each
        if (decl->baseType == Type::option) {
            auto resT = new TypeDecl(*decl);
            for (size_t iA = 0, iAs = decl->argTypes.size(); iA != iAs; ++iA) {
                auto &declAT = decl->argTypes[iA];
                resT->argTypes[iA] = inferPartialAliases(declAT, passType, fptr, aliases);
            }
            return resT;
        }
        // now, if pass type don't match at all, we use decl as passType
        auto passT = isSameShape(*decl, *passType) ? passType : decl;
        auto resT = new TypeDecl(*decl);
        if (decl->firstType) {
            resT->firstType = inferPartialAliases(decl->firstType, passT->firstType, fptr, aliases);
        }
        if (decl->secondType) {
            resT->secondType = inferPartialAliases(decl->secondType, passT->secondType, fptr, aliases);
        }
        for (size_t iA = 0, iAs = decl->argTypes.size(); iA != iAs; ++iA) {
            resT->argTypes[iA] = inferPartialAliases(decl->argTypes[iA], passT->argTypes[iA], fptr, aliases);
        }
        return resT;
    }
    Variable *InferTypes::findStaticClassVariable(Structure *klass, const string &memberName) const {
        if (!klass->hasStaticMembers) return nullptr;
        auto pVar = klass->module->findVariable(klass->name + "`" + memberName);
        return (pVar && pVar->static_class_member) ? pVar : nullptr;
    }
    string InferTypes::staticMethodName(Structure *owner, const string &methodName) const {
        string scope = "__";
        if (owner->module != thisModule) {
            string unqualified;
            scope = getSearchModule(unqualified)->isVisibleDirectly(owner->module) ? owner->module->name : "_";
        }
        return scope + "::" + owner->name + "`" + methodName;
    }
    static bool isPendingWith(const ExprWith *expr) {
        return expr->with && (!expr->with->type || expr->with->type->isAliasOrExpr() || evaluatesOnce(expr->with));
    }
    bool evaluatesOnce(Expression *expr) {
        if (expr->rtti_isVar() || !expr->type || expr->type->isAliasOrExpr()) return false;
        struct FindEffects : Visitor {
            bool found = false;
            virtual bool canVisitQuoteSubexpression(ExprQuote *) override { return false; }
            virtual void preVisitExpression(Expression *expr) override {
                found |= expr->rtti_isMakeBlock() || expr->rtti_isInvoke() || expr->rtti_isAscend() || expr->rtti_isNewExpr();
                if (!expr->rtti_isCallFunc()) return;
                auto callee = static_cast<ExprCallFunc *>(expr)->func;
                found |= callee && (!callee->builtIn || callee->hasObservableEffects());
            }
        } effects;
        expr->visit(effects);
        return effects.found;
    }
    ExpressionPtr InferTypes::bindToLocal(Expression *expr, ExprBlock *block) const {
        const bool byAddress = expr->type->ref;
        auto let = new ExprLet();
        let->at = expr->at;
        let->alwaysSafe = true;
        let->generated = true;
        auto var = new Variable();
        var->at = expr->at;
        var->type = new TypeDecl(Type::autoinfer, var->at);
        var->name = "_bound_" + to_string(block->list.size()) + "_" + to_string(var->at.line) + "_" + to_string(var->at.column);
        var->init = expr->clone();
        if (byAddress) {
            var->init = new ExprRef2Ptr(var->at, var->init);
            var->init->alwaysSafe = true;
        }
        var->init_via_move = !byAddress && !expr->type->canCopy();
        var->generated = true;
        let->variables.push_back(var);
        block->list.push_back(let);
        auto read = new ExprVar(expr->at, var->name);
        if (!byAddress) return read;
        return new ExprPtr2Ref(expr->at, read);
    }
    bool InferTypes::nameMayBindLater(const string &name) const {
        for (auto eW : with) {
            if (isPendingWith(eW)) return true;
        }
        for (auto &scope : loop) {
            if (!scope->rtti_isFor()) continue;
            auto eFor = static_cast<ExprFor *>(scope);
            bool iterates = false, declared = false;
            for (size_t i = 0, is = eFor->iterators.size(); i != is; ++i) {
                iterates |= eFor->iterators[i] == name || (i < eFor->iteratorsAka.size() && eFor->iteratorsAka[i] == name);
            }
            for (auto &var : eFor->iteratorVariables) {
                declared |= var->name == name || var->aka == name;
            }
            if (iterates && !declared) return true;
        }
        return false;
    }
    // src/ast/ARCHITECTURE_STATIC_MEMBERS.md#static-member-dot
    Structure *InferTypes::findQualifiedClass(Expression *receiver) const {
        if (!receiver->rtti_isVar() || receiver->type) return nullptr;
        auto var = static_cast<ExprVar *>(receiver);
        if (var->variable || nameMayBindLater(var->name) || !findMatchingVar(var->name, false).empty()) return nullptr;
        string moduleName, typeName;
        splitTypeName(var->name, moduleName, typeName);
        auto inWhichModule = getSearchModule(moduleName);
        vector<StructurePtr> classes;
        vector<TypeDeclPtr> aliases;
        vector<EnumerationPtr> enums;
        auto typeNameHash = hash64z(typeName.c_str());
        program->library.foreach ([&](Module *mod) -> bool {
                if ( inWhichModule->isVisibleDirectly(mod) ) {
                    program->library.findStructure(classes, mod, typeNameHash, inWhichModule);
                    program->library.findAlias(aliases, mod, typeNameHash, inWhichModule);
                    program->library.findEnum(enums, mod, typeNameHash, inWhichModule);
                }
                return true; }, moduleName);
        if (!enums.empty()) return nullptr;
        for (auto &alias : aliases) {
            if (!alias->isStructure() || !alias->structType) return nullptr;
            if (find(classes.begin(), classes.end(), alias->structType) == classes.end()) {
                classes.push_back(alias->structType);
            }
        }
        return classes.size() == 1 ? classes.back() : nullptr;
    }
    ExprWith *InferTypes::hasMatchingWith(const string &fieldName, bool *pending) const {
        for (auto it = with.rbegin(), its = with.rend(); it != its; ++it) {
            auto eW = *it;
            if (!eW->with) continue;    // module flavor opens no field scope
            if (isPendingWith(eW)) {
                if (pending) *pending = true;
                return nullptr;
            }
            if (auto eWT = eW->with->type) {
                StructurePtr pSt = nullptr;
                if (eWT->isStructure()) {
                    pSt = eWT->structType;
                } else if (eWT->isPointer() && eWT->firstType && eWT->firstType->isStructure()) {
                    pSt = eWT->firstType->structType;
                }
                if (pSt) {
                    if (pSt->findField(fieldName)) {
                        return eW;
                    }
                    if (findStaticClassVariable(pSt, fieldName)) {
                        return eW;
                    }
                }
            }
        }
        return nullptr;
    }
    void InferTypes::bindNames(Expression *expr) const {
        struct BindNames : Visitor {
            const Module *thisModule;
            BindNames(const Module *m) : thisModule(m) {}
            string bound(const Module *owner, const string &target) const {
                return (owner == thisModule ? "__" : owner->name) + "::" + target;
            }
            virtual void preVisit(ExprVar *var) override {
                Visitor::preVisit(var);
                if (var->variable && var->isGlobalVariable()) {
                    var->name = bound(var->variable->module, var->variable->name);
                }
            }
            virtual void preVisit(ExprCall *call) override {
                Visitor::preVisit(call);
                if (call->func && !call->func->fromGeneric) {
                    call->name = bound(call->func->module, call->func->name);
                }
            }
            virtual void preVisit(ExprAddr *addr) override {
                Visitor::preVisit(addr);
                if (addr->func && !addr->func->fromGeneric) {
                    addr->target = bound(addr->func->module, addr->func->name);
                }
            }
        } bind(thisModule);
        expr->visit(bind);
    }
    ExpressionPtr InferTypes::cloneWithObject(ExprWith *expr) const {
        auto object = expr->with->clone();
        bindNames(object);
        return object;
    }
    ExpressionPtr InferTypes::promoteToProperty(ExprVar *expr, ExpressionPtr right) {
        if (with.empty() || expr->name.find("::") != string::npos)
            return nullptr;
        PropertyProbe probe;
        probe.fnName = right ? ".`" + expr->name + "`clone" : ".`" + expr->name;
        probe.fieldName = expr->name;
        probe.hasNamed = hasPropertyFunction(probe.fnName);
        probe.hasWithName = !right && hasPropertyFunction(".");
        if (!probe.hasNamed && !probe.hasWithName)
            return nullptr;
        for (auto it = with.rbegin(), its = with.rend(); it != its; ++it) {
            auto eW = *it;
            if (!eW->with) continue;    // module flavor opens no field scope
            if (isPendingWith(eW)) return nullptr;
            if (auto eWT = eW->with->type) {
                StructurePtr pSt = nullptr;
                if (eWT->isStructure()) {
                    pSt = eWT->structType;
                } else if (eWT->isPointer() && eWT->firstType && eWT->firstType->isStructure()) {
                    pSt = eWT->firstType->structType;
                }
                if (pSt) {
                    auto withValue = cloneWithObject(eW);
                    if (eWT->isPointer()) {
                        if (auto opE = tryPropertyThroughDeref(probe, expr->at, withValue, right))
                            return opE;
                    } else {
                        if (auto opE = tryProperty(probe, expr->at, withValue, right))
                            return opE;
                    }
                }
            }
        }
        return nullptr;
    }
    vector<TypeMacro *> InferTypes::findTypeMacro(const string &name) const {
        string moduleName, funcName;
        splitTypeName(name, moduleName, funcName);
        vector<TypeMacro *> result;
        auto inWhichModule = getSearchModule(moduleName);
        program->library.foreach ([&](Module *mod) -> bool {
                if ( inWhichModule->isVisibleDirectly(mod) ) {
                    auto it = mod->typeMacros.find(funcName);
                    if ( it != mod->typeMacros.end() ) {
                        result.push_back(it->second.get());
                    }
                }
                return true; }, moduleName);
        return result;
    }
    bool InferTypes::inferTypeExpr(TypeDeclPtr &type, bool expandTypeMacros) {
        bool any = false;
        if (type->baseType == Type::tFixedArray && type->fixedDim == TypeDecl::dimConst) {
            if (type->fixedDimExpr) {
                if (auto constExpr = getConstExpr(type->fixedDimExpr)) {
                    if (constExpr->type->isIndex()) {
                        auto cI = static_cast<ExprConstInt*>(constExpr);
                        auto dI = cI->getValue();
                        if (dI > 0) {
                            type->fixedDim = dI;
                            any = true;
                        } else {
                            error("array dimension can't be 0 or less", "", "",
                                  type->at, CompilationError::invalid_array_dimension);
                        }
                    } else {
                        error("array dimension must be int32 or uint32", "", "",
                              type->at, CompilationError::invalid_array_dimension_type);
                    }
                } else {
                    error("array dimension must be constant", "", "",
                          type->at, CompilationError::invalid_array_dimension);
                }
            } else {
                error("can't deduce array dimension", "", "",
                      type->at, CompilationError::invalid_array_dimension);
            }
        }
        if (type->baseType == Type::typeDecl) {
            if (type->typeMacroExpr.size() != 1) {
                error("typeDecl must have exactly one dimension", "", "",
                      type->at, CompilationError::invalid_type_dimension);
            } else if (type->typeMacroExpr[0]->type) {
                if (!type->typeMacroExpr[0]->type->isAutoOrAlias()) {
                    auto resType = new TypeDecl(*type->typeMacroExpr[0]->type);
                    resType->ref = false;
                    if ( !resType->at.fileInfo ) resType->at = type->at;
                    TypeDecl::applyAutoContracts(resType, type);
                    type = resType;
                    return true;
                } else {
                    error("can't deduce typeDecl type", "", "",
                      type->at, CompilationError::not_resolved_yet_type);
                }
            } else {
                error("can't deduce type", "", "",
                  type->at, CompilationError::not_resolved_yet_type);
            }
        } else if (type->baseType == Type::typeMacro) {
            if (!expandTypeMacros) return any;
            auto tmn = type->typeMacroName();
            auto tms = findTypeMacro(tmn);
            if (tms.size() == 0) {
                error("can't find typeMacro " + tmn, "", "",
                      type->at, CompilationError::lookup_macro);
            } else if (tms.size() > 1) {
                error("too many typeMacro " + tmn + " found", "", "",
                      type->at, CompilationError::ambiguous_macro);
            } else {
                auto resType = tms[0]->visit(program, thisModule, type, nullptr);
                if (!resType) {
                    error("can't deduce typeMacro " + tmn, "", "",
                          type->at, CompilationError::invalid_macro_type);
                } else {
                    TypeDecl::applyAutoContracts(resType, type);
                    type = resType;
                    return true;
                }
            }
        }
        if (type->firstType) {
            any |= inferTypeExpr(type->firstType, expandTypeMacros);
        }
        if (type->secondType) {
            any |= inferTypeExpr(type->secondType, expandTypeMacros);
        }
        for (auto &argType : type->argTypes) {
            any |= inferTypeExpr(argType, expandTypeMacros);
        }
        return any;
    }
    static bool hasTypeMacro(const TypeDecl *type) {
        return anyTypeNode(type, [](const TypeDecl *node) {
            return node->baseType == Type::typeMacro ? TypeNodeWalk::match : TypeNodeWalk::descend;
        });
    }
    bool InferTypes::foldArgumentAliases(Function *generic, TypeDeclPtr &type, bool canFold) {
        vector<string> names;
        type->collectAliasList(names);
        bool bound = false;
        for (auto &name : names) {
            if (findArgumentOrResultAlias(generic, name, true)) {
                bound = true;
                continue;
            }
            auto moduleAlias = thisModule->aliasTypes.find(name);
            if (moduleAlias && moduleAlias->isAliasOrExpr()) {
                pendingGenerics.insert(generic);
                return false;
            }
        }
        if (bound || !canFold) return false;
        auto aliasT = inferAlias(type);
        if (!aliasT) return false;
        type = aliasT;
        return true;
    }
    // src/ast/ARCHITECTURE_INFER.md#generic-argument-fold
    void InferTypes::foldGenericArguments(Function *generic) {
        const bool savedFolding = enableInferTimeFolding;
        enableInferTimeFolding = true;
        bool hasMacroArgument = false;
        for (auto &arg : generic->arguments) {
            hasMacroArgument |= arg->type && hasTypeMacro(arg->type);
        }
        for (auto &arg : generic->arguments) {
            if (!arg->type) continue;
            bool folded = false;
            if (arg->type->isAlias()) {
                folded = foldArgumentAliases(generic, arg->type, !hasMacroArgument && !arg->type->isAuto());
            }
            if (hasTypeExpression(arg->type)) {
                func = generic;
                arg->type->visit(*this, false);
                folded |= inferTypeExpr(arg->type, false);
                func = nullptr;
            }
            if (folded) {
                genericArgumentsFolded = true;
                reportAstChanged();
            }
        }
        enableInferTimeFolding = savedFolding;
    }
    // src/ast/ARCHITECTURE_INFER.md#generic-argument-fold
    void InferTypes::visitGlobalLetBody(Program *prog) {
        Visitor::visitGlobalLetBody(prog);
        thisModule->generics.foreach([&](auto &generic) {
            if (!generic->isTemplate) foldGenericArguments(generic);
        });
    }
    FunctionPtr InferTypes::getOrCreateDummy(Module *mod) {
        auto dummy = new Function();
        dummy->name = "```dummy```";
        dummy->module = mod;
        dummy->generated = true;
        auto dummyName = dummy->getMangledName();
        if (auto gen = mod->findGeneric(dummyName)) {
            return gen;
        }
        auto result = dummy;
        mod->addGeneric(dummy);
        reportAstChanged();
        return result;
    }
    bool InferTypes::tryMakeStructureCtor(Structure *var, bool isPrivate, bool fromGeneric) {
        if (!hasDefaultUserConstructor(var->name)) {
            auto ctor = makeConstructor(var, isPrivate);
            if (fromGeneric) {
                ctor->fromGeneric = getOrCreateDummy(var->module);
            }
            // AOT never emits a macro class, so exporting its ctor claims a caller that
            // cannot exist - and that claim roots the whole macro into the simulated context
            bool export_for_aot = !var->cppLayout && !var->macroInterface && (daScriptEnvironment::getBound() && daScriptEnvironment::getBound()->g_isInAot);
            ctor->exports = alwaysExportInitializer || export_for_aot;
            extraFunctions.push_back(ctor);
            reportAstChanged();
            return true;
        } else {
            return false;
        }
    }
    bool InferTypes::safeExpression(Expression *expr) const {
        if (unsafeDepth)
            return true;
        if (expr->alwaysSafe)
            return true;
        return false;
    }
    void InferTypes::verifyPointerArgument(Expression *arg, const TypeDeclPtr &paramType, bool builtinCallee, bool insideUnsafe, const LineInfo &at) {
        if (!arg->type || !paramType || arg->type->baseType != Type::tPointer || paramType->baseType != Type::tPointer) {
            return;
        }
        bool argVoid = arg->type->isVoidPointer();
        if (argVoid == paramType->isVoidPointer()
            && paramType->isSameType(*arg->type, RefMatters::no, ConstMatters::no, TemporaryMatters::no, AllowSubstitute::no, true, true)) {
            return;
        }
        if (argVoid) {
            if (!arg->rtti_isNullPtr() && !relaxedVoidPointer) {
                error("can't pass " + describeType(arg->type) + " to a parameter of type " + describeType(paramType),
                      "a void? value becomes a typed pointer only through reinterpret", "",
                      at, CompilationError::invalid_argument_type);
            }
        } else if (paramType->ref && !paramType->constant && !builtinCallee && !insideUnsafe) {
            error("passing " + describeType(arg->type) + " to a parameter of type " + describeType(paramType) + " must be inside the 'unsafe' block",
                  "the callee can store a pointer of another type into it", "",
                  at, CompilationError::unsafe_function_call);
        }
    }
    static bool isStructurePointer(const TypeDecl *type) {
        return type->isPointer() && type->firstType && type->firstType->isStructure();
    }
    TypeDeclPtr InferTypes::castStruct(const LineInfo &at, const TypeDeclPtr &subexprType, const TypeDeclPtr &castType, bool upcast) const {
        auto seT = subexprType;
        auto cT = castType;
        if (seT->isStructure()) {
            if (cT->isStructure()) {
                bool compatibleCast;
                if (upcast) {
                    compatibleCast = seT->structType->isCompatibleCast(*cT->structType);
                } else {
                    compatibleCast = cT->structType->isCompatibleCast(*seT->structType);
                }
                if (compatibleCast) {
                    return makeStructCastType(seT, cT);
                } else {
                    error("incompatible cast, can't cast " + seT->structType->name + " to " + cT->structType->name, "", "",
                          at, CompilationError::invalid_cast_structure);
                }
            } else {
                error("invalid cast, expecting structure", "", "",
                      at, CompilationError::invalid_cast_structure);
            }
        } else if (isStructurePointer(seT)) {
            if (isStructurePointer(cT)) {
                bool compatibleCast;
                if (upcast) {
                    compatibleCast = seT->firstType->structType->isCompatibleCast(*cT->firstType->structType);
                } else {
                    compatibleCast = cT->firstType->structType->isCompatibleCast(*seT->firstType->structType);
                }
                if (compatibleCast) {
                    return makeStructCastType(seT, cT);
                } else {
                    error("incompatible cast, can't cast '" + seT->firstType->structType->name + "?' to '" + cT->firstType->structType->name + "?'", "", "",
                          at, CompilationError::invalid_cast_structure_pointer);
                }
            } else {
                error("invalid cast, expecting structure pointer", "", "",
                      at, CompilationError::invalid_cast_structure_pointer);
            }
        }
        return nullptr;
    }
    TypeDeclPtr InferTypes::castFunc(const LineInfo &at, const TypeDeclPtr &subexprType, const TypeDeclPtr &castType, bool upcast) const {
        auto seTF = subexprType;
        auto cTF = castType;
        if (seTF->argTypes.size() != cTF->argTypes.size()) {
            error("invalid cast, number of arguments does not match", "", "",
                  at, CompilationError::mismatching_function_argument_count);
            return nullptr;
        }
        // result
        auto funT = new TypeDecl(*seTF);
        auto cresT = cTF->firstType;
        auto resT = funT->firstType;
        if (resT == nullptr) {
            return nullptr;
        }
        if (!cresT->isSameType(*resT, RefMatters::yes, ConstMatters::no, TemporaryMatters::no)) {
            if (resT->isStructure() || isStructurePointer(resT)) {
                auto tryRes = castStruct(at, resT, cresT, upcast);
                if (tryRes) {
                    funT->firstType = tryRes;
                }
            }
        }
        funT->firstType->constant = cresT->constant;
        // arguments
        for (size_t i = 0, is = seTF->argTypes.size(); i != is; ++i) {
            auto seT = seTF->argTypes[i];
            auto cT = cTF->argTypes[i];
            if (!cT->isSameType(*seT, RefMatters::yes, ConstMatters::no, TemporaryMatters::no)) {
                if (seT->isStructure() || isStructurePointer(seT)) {
                    auto tryArg = castStruct(at, seT, cT, upcast);
                    if (tryArg) {
                        funT->argTypes[i] = tryArg;
                    }
                }
            }
            funT->argTypes[i]->constant = cT->constant;
        }
        if (castType->isSameType(*funT, RefMatters::yes, ConstMatters::yes, TemporaryMatters::yes)) {
            return funT;
        } else {
            error("incompatible cast, can't cast " + describeType(funT) + " to " + describeType(castType), "", "",
                  at, CompilationError::invalid_cast_function);
            return nullptr;
        }
    }
    void InferTypes::updateNewFlags(ExprAscend *expr) {
        if (expr->subexpr->rtti_isMakeStruct()) {
            auto mks = static_cast<ExprMakeStruct*>(expr->subexpr);
            if (expr->subexpr->type->baseType == Type::tHandle) {
                if (!mks->isNewHandle) {
                    reportAstChanged();
                    mks->isNewHandle = true;
                }
            } else {
                if (!mks->isNewClass) {
                    reportAstChanged();
                    mks->isNewClass = true;
                }
            }
        }
    }
    void InferTypes::setBlockCopyMoveFlags(ExprBlock *block) {
        if (block->returnType->isRefType() && !block->returnType->ref) {
            if (block->returnType->canCopy()) {
                block->copyOnReturn = true;
                block->moveOnReturn = false;
            } else if (block->returnType->canMove()) {
                block->copyOnReturn = false;
                block->moveOnReturn = true;
            } else {
                error("this type can't be returned at all: '" + describeType(block->returnType) + "'", "", "",
                      block->at, CompilationError::invalid_result_type);
            }
        } else {
            block->copyOnReturn = false;
            block->moveOnReturn = false;
        }
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#private-field-access
    static Structure *privateFieldsReadBy(const Function *func) {
        if (!func) return nullptr;
        if (func->isClassMethod) return func->classParent;
        const bool isGenerated = func->generated && !func->arguments.empty() && func->arguments[0]->type->isStructure();
        return isGenerated ? func->arguments[0]->type->structType : nullptr;
    }
    bool InferTypes::verifyPrivateFieldLookup(ExprField *expr) {
        // lets verify private field lookup
        if (expr->field() && expr->field()->privateField) {
            bool canLookup = false;
            if (auto owner = privateFieldsReadBy(func)) {
                gc_local<TypeDecl> selfT(new TypeDecl(owner));
                if (selfT->isSameType(*expr->value->type,
                                     RefMatters::no, ConstMatters::no, TemporaryMatters::no, AllowSubstitute::yes)) {
                    canLookup = true;
                }
            }
            if (!canLookup) {
                error("can't access private field '" + expr->name + "' of " + describeType(expr->value->type) + " outside of member functions.", "", "",
                      expr->at, CompilationError::cant_access_private_field);
                return false;
            }
        }
        return true;
    }
    ExpressionPtr InferTypes::promoteToProperty(ExprField *expr, ExpressionPtr right, const string &opName) {
        if (!expr->no_promotion && expr->value->type) {
            PropertyProbe probe;
            probe.fnName = right ? ".`" + expr->name + "`" + opName : ".`" + expr->name;
            probe.fieldName = expr->name;
            probe.hasNamed = hasPropertyFunction(probe.fnName);
            probe.hasWithName = !right && hasPropertyFunction(".");
            if (!probe.hasNamed && !probe.hasWithName)
                return nullptr;
            if (auto opE = tryProperty(probe, expr->at, expr->value, right))
                return opE;
            auto valT = expr->value->type;
            if (valT->isPointer() && valT->firstType) {
                if (auto opE = tryPropertyThroughDeref(probe, expr->at, expr->value, right))
                    return opE;
            }
        }
        return nullptr;
    }
    bool InferTypes::hasPropertyFunction(const string &propFnName) const {
        return namedInLibrary(propFnName);
    }
    ExpressionPtr InferTypes::tryProperty(const PropertyProbe &probe, const LineInfo &at, ExpressionPtr value, ExpressionPtr right) {
        if (right)
            return inferGenericOperator(probe.fnName, at, value, right);
        const auto pendingMark = pendingCandidateCount;
        if (probe.hasNamed) {
            if (auto opE = inferGenericOperator(probe.fnName, at, value, nullptr))
                return opE;
        }
        if (pendingSince(pendingMark)) return nullptr;
        if (probe.hasWithName && overloadMayTakeFirst(".", value->type)) {
            if (auto opE = inferGenericOperatorWithName(".", at, value, probe.fieldName))
                return opE;
        }
        return nullptr;
    }
    ExpressionPtr InferTypes::tryPropertyThroughDeref(const PropertyProbe &probe, const LineInfo &at, ExpressionPtr value, ExpressionPtr right) {
        auto valT = value->type;
        auto derefV = new ExprPtr2Ref(at, value);
        auto derefT = new TypeDecl(*valT->firstType);
        TypeDecl::applyAutoContracts(derefT, valT->firstType);
        derefT->ref = true;
        derefT->constant |= valT->constant;
        derefV->type = derefT;
        if (auto opE = tryProperty(probe, at, derefV, right))
            return opE;
        if (derefV->type == derefT) gc_free_now(derefT);
        gc_free_now(derefV);
        return nullptr;
    }
    LineInfo InferTypes::makeConstAt(ExprField *expr) const {
        LineInfo constAt = expr->value->at;
        constAt.last_column = expr->atField.last_column;
        constAt.last_line = expr->atField.last_line;
        return constAt;
    }
    vector<VariablePtr> InferTypes::findMatchingVar(const string &name, bool seePrivate) const {
        string moduleName, varName;
        splitTypeName(name, moduleName, varName);
        vector<VariablePtr> result;
        auto inWhichModule = getSearchModule(moduleName);
        auto varNameHash = hash64z(varName.c_str());
        program->library.foreach ([&](Module *mod) -> bool {
                if ( auto var = mod->globals.find(varNameHash) ) {
                    if ( inWhichModule->isVisibleDirectly(var->module) ) {
                        if ( seePrivate || canAccessGlobal(var,inWhichModule,thisModule) ) {
                            result.push_back(var);
                        }
                    }
                }
                return true; }, moduleName);
        return result;
    }
    // a return value that never resolves must fail loudly: errors are cleared and
    // re-reported every pass, so this only sticks if infer converges — where the old
    // silent skip let the return simulate with a garbage value (wrong code, no diagnostic)
    void InferTypes::reportUnresolvedReturnValue(ExprReturn *expr) {
        if (expr->subexpr->rtti_isBlock() && !static_cast<ExprBlock *>(expr->subexpr)->isClosure) {
            // the known producer: a statement macro (e.g. `match`) folded in value position
            error("can't return a block", "'match' is a statement, not an expression - write it as a statement and return from its arms", "",
                  expr->at, CompilationError::invalid_result);
        } else {
            error("return subexpression type is not resolved", "", "",
                  expr->at, CompilationError::not_resolved_yet_expression_type);
        }
    }
    bool InferTypes::isVoidReturnValueSettled(Expression *subexpr) const {
        if (!subexpr->rtti_isCallFunc()) {
            return true;
        }
        auto callee = ((ExprCallFunc *)subexpr)->func;
        if (!callee) {
            return false;
        }
        if (callee->builtIn || callee->isFullyInferred) {
            return true;
        }
        if (callee->module && callee->module != program->thisModule.get()) {
            return true;
        }
        return callee->hasReturn;
    }
    struct TypedReturnFinder : Visitor {
        bool found = false;
        virtual bool canVisitMakeBlockBody(ExprMakeBlock *) override { return false; }
        virtual void preVisit(ExprReturn *expr) override {
            Visitor::preVisit(expr);
            if (expr->subexpr && !expr->subexpr->rtti_isNullPtr()) {
                found = true;
            }
        }
    };
    bool InferTypes::nullReturnWaitsForTypedReturn(const TypeDeclPtr &resType, ExprReturn *expr) {
        if (resType->baseType != Type::autoinfer || !expr->subexpr || !expr->subexpr->rtti_isNullPtr()) {
            return false;
        }
        TypedReturnFinder finder;
        if (blocks.size()) {
            for (auto &stmt : blocks.back()->list) {
                stmt = stmt->visit(finder);
            }
        } else if (func && func->body) {
            func->body = func->body->visit(finder);
        }
        return finder.found;
    }
    bool InferTypes::inferReturnType(TypeDeclPtr &resType, ExprReturn *expr) {
        if (nullReturnWaitsForTypedReturn(resType, expr)) {
            error("'return null' waits for another return to give the result its type", "", "",
                  expr->at, CompilationError::not_resolved_yet_expression_type);
            return false;
        }
        if (expr->subexpr && expr->subexpr->type && expr->subexpr->type->isVoid()) {
            // 'return void_expr' is legal when the result is void, or a bare auto which the
            // generic machinery below resolves to void (structured autos like auto? reject
            // there); visit(ExprReturn) then lowers it to { void_expr; return; }
            if (resType->isVoid() || resType->baseType == Type::autoinfer) {
                if (expr->moveSemantics) {
                    error("can't return void value via move", "", "",
                          expr->at, CompilationError::invalid_result);
                    return false;
                }
                if (!isVoidReturnValueSettled(expr->subexpr)) {
                    error("subexpression type is not fully resolved yet", "", "", expr->at, CompilationError::not_resolved_yet_expression_type);
                    return false;
                }
                if (resType->isVoid()) {
                    return false;
                }
            } else if (!resType->isAuto()) {
                error("returning void value, expecting " + describeType(resType), "", "",
                      expr->at, CompilationError::invalid_result);
                return false;
            }
        }
        if (resType->isAuto()) {
            if (expr->subexpr) {
                if (!expr->subexpr->type) {
                    error("subexpression type is not resolved yet", "", "", expr->at, CompilationError::not_resolved_yet_expression_type);
                    return false;
                } else if (expr->subexpr->type->isAutoOrAlias()) {
                    error("subexpression type is not fully resolved yet", "", "", expr->at, CompilationError::not_resolved_yet_expression_type);
                    return true;
                }
                auto resT = TypeDecl::inferGenericType(resType, expr->subexpr->type, false, false, nullptr);
                if (!resT) {
                    error("type can't be inferred, " + describeType(resType) + ", returns " + describeType(expr->subexpr->type), "", "",
                          expr->at, CompilationError::mismatching_result_type);
                } else {
                    resT->ref = false;
                    TypeDecl::applyAutoContracts(resT, resType);
                    resType = resT;
                    if (!resType->ref && resType->isWorkhorseType() && !resType->isPointer()) {
                        resType->constant = true;
                    }
                    resType->sanitize();
                    if ( !resType->at.fileInfo ) resType->at = expr->at;
                    reportAstChanged();
                    return true;
                }
            } else {
                resType = new TypeDecl(Type::tVoid, expr->at);
                reportAstChanged();
                return true;
            }
        }
        if (resType->isVoid()) {
            if (expr->subexpr) {
                error("not expecting a return value", "", "",
                      expr->at, CompilationError::not_expecting_result);
            }
        } else {
            if (!expr->subexpr) {
                error("expecting a return value", "", "",
                      expr->at, CompilationError::missing_result);
            } else {
                {
                    bool rangeError = false;
                    if (auto promoted = tryPromoteConstInt(expr->subexpr, resType, rangeError)) {
                        reportAstChanged();
                        expr->subexpr = promoted;
                        return false; // next pass re-checks with promoted type
                    }
                    if (rangeError) {
                        return false; // suppress downstream invalid_return_type
                    }
                }
                if (!canCopyOrMoveType(resType, expr->subexpr->type, TemporaryMatters::yes, expr->subexpr,
                                       "incompatible return type", CompilationError::invalid_return_type, expr->at)) {
                }
                if (resType->ref && !expr->subexpr->type->isRef()) {
                    error("incompatible return type, reference matters. expecting " + describeType(resType) + ", passing " + describeType(expr->subexpr->type), "", "",
                          expr->at, CompilationError::invalid_result_type);
                }
                if (resType->isRef() && !resType->isConst() && expr->subexpr->type->isConst() && expr->moveSemantics) {
                    error("incompatible return type, constant matters. expecting " + describeType(resType) + ", passing " + describeType(expr->subexpr->type), "", "",
                          expr->at, CompilationError::invalid_result_type);
                }
            }
        }
        if (resType->isRefType()) {
            if (!resType->canCopy() && !resType->canMove()) {
                error("this type can't be returned at all " + describeType(resType), "", "",
                      expr->at, CompilationError::invalid_result_type);
            }
        }
        if (expr->moveSemantics && expr->subexpr->type->isConst()) {
            error("can't return via move from a constant value", "", "",
                  expr->at, CompilationError::cant_result);
        }
        return false;
    }
    void InferTypes::getDetailsAndSuggests(ExprReturn *expr, string &details, string &suggestions) const {
        if (verbose) {
            bool canMove = expr->subexpr->type->canMove();
            bool canClone = expr->subexpr->type->canClone();
            bool isConstant = expr->subexpr->type->isConst();
            if (canMove) {
                if (isConstant) {
                    details += "this type can't be moved because it's constant ";
                } else {
                    details += "this type can be moved ";
                    suggestions += "use return <- instead";
                }
            }
            if (canClone) {
                details += (details.size() ? "also, " : "");
                details += "this type can be cloned ";
                suggestions += (suggestions.size() ? " or " : "");
                suggestions += "use return <- clone(...) instead";
            }
            if (!canMove && !canClone) {
                details += "this type can't be copied or moved, so it can't be returned at all";
            }
        }
    }
    bool InferTypes::isConstExprFunc(Function *fun) const {
        return das::isConstExprFunc(fun);
    }
    bool InferTypes::isPodDelete(TypeDecl *typ) {
        if (typ->temporary)
            return false;
        das_set<Structure *> dep;
        bool hasHeap = false;
        if (!isPodDelete(typ, dep, hasHeap))
            return false;
        return hasHeap;
    }
    bool InferTypes::isPodDelete(TypeDecl *typ, const LineInfo &at, bool &pending) {
        const auto pendingMark = pendingCandidateCount;
        const bool podDelete = isPodDelete(typ);
        pending = reportedPending(pendingMark, "delete", at);
        return podDelete && !pending;
    }
    static bool notPodBecause(string *why, const string &reason) {
        if (why && why->empty()) *why = reason;
        return false;
    }
    bool InferTypes::isPodDelete(TypeDecl *typ, das_set<Structure *> &dep, bool &hasHeap, string *why) {
        if (typ->temporary)
            return notPodBecause(why, "temporary type " + typ->describe());
        if (typ->baseType == Type::tHandle) {
            return typ->annotation->isPod() || notPodBecause(why, "handled type " + typ->annotation->name + " is not POD");
        } else if (typ->baseType == Type::tStructure) {
            if (typ->structType) {
                if (dep.find(typ->structType) != dep.end())
                    return true;
                dep.insert(typ->structType);
                if (typ->structType->isClass)
                    return notPodBecause(why, typ->structType->name + " is a class");
                const auto finalizers = getFinalizeFunc(typ);
                if (finalizers.size() > 1)
                    return notPodBecause(why, typ->structType->name + " has more than one finalize");
                if (hasWrittenFinalize(finalizers, typ))
                    return notPodBecause(why, typ->structType->name + " has a user finalize");
                if (auto ancestor = nearestFinalizedAncestor(typ->structType))
                    return notPodBecause(why, typ->structType->name + " has a user finalize in its ancestor " + ancestor->name);
                for (const auto &fd : typ->structType->fields) {
                    if (fd.type && !fd.doNotDelete && (fd.type->constant || !isPodDelete(fd.type, dep, hasHeap, why))) {
                        return notPodBecause(why, "field " + typ->structType->name + "." + fd.name + " is constant");
                    }
                }
            }
            return true;
        } else if (typ->baseType == Type::tTuple || typ->baseType == Type::tVariant || typ->baseType == Type::option) {
            for (const auto &arg : typ->argTypes) {
                if (arg->constant || !isPodDelete(arg, dep, hasHeap, why)) {
                    return notPodBecause(why, "constant element in " + typ->describe());
                }
            }
            return true;
        } else if (typ->baseType == Type::tArray || typ->baseType == Type::tTable) {
            if (typ->firstType && (typ->firstType->constant || !isPodDelete(typ->firstType, dep, hasHeap, why)))
                return notPodBecause(why, "constant element in " + typ->describe());
            if (typ->secondType && (typ->secondType->constant || !isPodDelete(typ->secondType, dep, hasHeap, why)))
                return notPodBecause(why, "constant element in " + typ->describe());
            hasHeap = true;
        } else if (typ->baseType == Type::tFixedArray) {
            // a fixed array's elements are live at init - their pod-delete-ness (and heap) counts.
            // without this branch Foo[4] fell through to 'true' with hasHeap untouched, so a struct
            // holding array<int>[4] read as no-heap and force_inscope_pod never collected it
            if (typ->firstType && (typ->firstType->constant || !isPodDelete(typ->firstType, dep, hasHeap, why)))
                return notPodBecause(why, "constant element in " + typ->describe());
        } else if (typ->baseType == Type::tPointer) {
            return !typ->needDelete() || notPodBecause(why, "pointer " + typ->describe() + " needs delete");
        } else if (typ->baseType == Type::tIterator || typ->baseType == Type::tBlock || typ->baseType == Type::tLambda) {
            return notPodBecause(why, typ->describe() + " is not POD");
        }
        return true;
    }
    bool InferTypes::isEmptyInit(const VariablePtr &var) const {
        if (var->type && var->init) {
            if (var->init->rtti_isMakeStruct()) {
                auto ma = (ExprMakeStruct *)(var->init);
                if (ma->structs.empty() && ma->makeType) {
                    if (var->type->isGoodArrayType() && ma->makeType->isGoodArrayType() && ma->makeType->firstType->baseType == Type::autoinfer) {
                        return true;
                    } else if (var->type->isGoodTableType() && ma->makeType->isGoodTableType() && ma->makeType->firstType->baseType == Type::autoinfer && ma->makeType->secondType->baseType == Type::autoinfer) {
                        return true;
                    }
                }
            }
        }
        return false;
    }
    ExpressionPtr InferTypes::promoteToCloneToMove(const VariablePtr &var) {
        reportAstChanged();
        var->init_via_clone = false;
        var->init_via_move = true;
        return cloneToMove(var->at, var->init);
    }

    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#clone-init
    ExpressionPtr InferTypes::promoteCloneInit(const VariablePtr &var) {
        const auto &source = var->init->type;
        const bool isString = clonesString(source);
        if (!isString && !source->isWorkhorseType()) return promoteToCloneToMove(var);
        const auto pendingMark = pendingCandidateCount;
        const bool viaOperator = userCloneDecides(var->type, source);
        if (reportedPending(pendingMark, "clone", var->at)) return nullptr;
        reportAstChanged();
        var->init_via_clone = false;
        var->init_via_move = false;
        if (viaOperator) return cloneToMove(var->at, var->init);
        return isString ? cloneStringValue(var->at, var->init) : nullptr;
    }
    bool InferTypes::clonesString(const TypeDeclPtr &source) const {
        return (source->isDistinct() ? source->firstType : source)->isString() && (source->temporary || multiContext);
    }
    ExpressionPtr InferTypes::cloneStringValue(const LineInfo &at, const ExpressionPtr &source) const {
        const auto call = new ExprCall(at, "clone_string");
        call->generated = true;
        if (!source->type->isDistinct()) {
            call->arguments.push_back(source);
            return call;
        }
        call->arguments.push_back(new ExprPtr2Ref(at, source));
        const auto valueType = new TypeDecl(*source->type);
        valueType->ref = valueType->constant = valueType->temporary = false;
        const auto cast = new ExprCast(at, call, valueType);
        cast->reinterpret = cast->alwaysSafe = cast->generated = true;
        return cast;
    }
    bool InferTypes::canRelaxAssign(Expression *init) const {
        return relaxedAssign && isMovableTemporary(init);
    }
    // src/ast/ARCHITECTURE_LITERAL_MOVE.md#literal-element-move
    bool InferTypes::needsExplicitMove(const TypeDeclPtr &elemType, Expression *init) {
        if (relaxedLiteralMove || init->userSaidMove || isConsumeArgumentCall(init))
            return false;
        return !elemType->canCopy() && elemType->canMove() && !isTemporaryElement(init);
    }
    bool InferTypes::isUnresolvedCall(Expression *source) const {
        return source->rtti_isCall() && !static_cast<ExprCall *>(source)->func;
    }
    bool InferTypes::isNamedSource(Expression *source) const {
        return (source->type->ref || source->type->isRefType()) && !isTemporaryElement(source);
    }
    ExprCall *InferTypes::cloneToMove(const LineInfo &at, const ExpressionPtr &source) const {
        const auto &type = source->type;
        const auto pendingMark = pendingCandidateCount;
        const bool byReference = type && type->ref && !type->constant && !type->isRefType()
            && (userCloneDecides(type, type) || pendingSince(pendingMark));
        auto call = new ExprCall(at, byReference ? "builtin::clone_to_move_ref" : "builtin::clone_to_move");
        call->generated = true;
        call->arguments.push_back(source);
        return call;
    }
    ExpressionPtr InferTypes::moveToLocal(Expression *source) {
        auto moveExpr = new ExprCall(source->at, "builtin::move_to_local");
        moveExpr->arguments.push_back(source);
        reportAstChanged();
        return moveExpr;
    }
    // src/ast/ARCHITECTURE_LITERAL_MOVE.md#copyable-move
    ExpressionPtr InferTypes::moveCopyableElement(Expression *init) {
        if (!init->type || init->type->isAutoOrAlias() || !init->type->canCopy())
            return nullptr;
        if (isConsumeArgumentCall(init)) {
            auto source = static_cast<ExprCall *>(init)->arguments[0];
            if (isUnresolvedCall(source))
                return nullptr;
            if (isNamedSource(source))
                return moveToLocal(source->clone());
            reportAstChanged();
            return source->clone();
        }
        if (!init->userSaidMove || isUnresolvedCall(init) || !isNamedSource(init))
            return nullptr;
        if (init->type->isConst()) {
            error("can't move from a constant value " + describeType(init->type), "", "",
                  init->at, CompilationError::cant_tuple);
            return nullptr;
        }
        init->userSaidMove = false;
        return moveToLocal(init);
    }
    // src/ast/ARCHITECTURE_LITERAL_MOVE.md#copyable-move
    ExpressionPtr InferTypes::moveCopyableReturn(ExprReturn *expr, const TypeDeclPtr &resType, bool inBlock) {
        auto source = expr->subexpr;
        if (!expr->moveSemantics || resType->ref || source->type->isAutoOrAlias() || isUnresolvedCall(source) || !isNamedSource(source))
            return nullptr;
        if (!source->type->canCopy() || source->type->isConst())
            return nullptr;
        bool tiersDisagree = source->type->isRefType() || (source->type->isWorkhorseType() && !source->type->isPointer());
        if (!inBlock && !tiersDisagree)
            return nullptr;
        auto root = source;
        while (root->rtti_isField() && !static_cast<ExprField *>(root)->value->type->isPointer()) {
            root = static_cast<ExprField *>(root)->value;
        }
        if (root->rtti_isVar()) {
            auto var = static_cast<ExprVar *>(root)->variable;
            auto own = local.begin() + (inBlock ? blockFirstLocal.back() : 0);
            if (var && !var->type->ref && find(own, local.end(), var) != local.end())
                return nullptr;
        }
        return moveToLocal(source);
    }
    void InferTypes::expandTupleName(const string &name, const LineInfo &varAt, bool canShadow, CompilationError shadowError) {
        // split name which consits of multiple names separated by ` into parts
        vector<string> parts;
        size_t pos = 0;
        while (pos < name.size()) {
            auto npos = name.find("`", pos);
            if (npos == string::npos) {
                parts.push_back(name.substr(pos));
                break;
            } else {
                parts.push_back(name.substr(pos, npos - pos));
                pos = npos + 1;
            }
        }
        auto isNumber = [](const string & part) {
            return !part.empty() && all_of(part.begin(), part.end(), [](char ch){ return ch>='0' && ch<='9'; });
        };
        if (parts.size() > 3 && parts[parts.size()-3] == "at" && isNumber(parts[parts.size()-2]) && isNumber(parts.back())) {
            parts.resize(parts.size() - 3);     // ast_allocate_stack.cpp RelocatePotentiallyUninitialized rename
        }
        // `_` is the discard: it binds nothing and collides with nothing, any number of times.
        // destructuring forces a name per position, so unlike a plain `let _` there is no way
        // to simply not write one
        // a destructured name binds like a `let` declaration - enforce the same shadowing rules.
        // alias collisions (including a repeat within one pattern) are same-scope REPLACEMENT,
        // not shadowing, so they are checked unconditionally - mirroring preVisitLet, where the
        // taken-by-alias check sits outside the can_shadow/policy gate
        das_hash_set<string> reported;
        for (size_t i = 0; i != parts.size(); ++i) {
            if (parts[i] == "_" || reported.find(parts[i]) != reported.end()) continue;
            for (size_t j = i + 1; j != parts.size(); ++j) {
                if (parts[i] == parts[j]) {
                    error("can't destructure into " + parts[i] + " twice in one pattern", "", "",
                          varAt, shadowError);
                    reported.insert(parts[i]);
                    break;
                }
            }
        }
        for (auto &part : parts) {
            if (part == "_") continue;
            if (assume.findFirst(part)) {
                error("can't destructure into " + part + ", name already taken by alias", "", "",
                      varAt, shadowError);
            }
        }
        if (!canShadow && !program->policies.allow_local_variable_shadowing) {
            for (auto &part : parts) {
                if (part == "_") continue;
                if (func) {
                    for (auto &fna : func->arguments) {
                        if (fna->name == part) {
                            error("can't destructure into " + part + ", name is shadowed by function argument " + fna->name + ": " + describeType(fna->type) + " at line " + to_string(fna->at.line), "", "",
                                  varAt, shadowError);
                            break;
                        }
                    }
                }
                for (auto &blk : blocks) {
                    for (auto &bna : blk->arguments) {
                        if (bna->name == part) {
                            error("can't destructure into " + part + ", name is shadowed by block argument " + bna->name + ": " + describeType(bna->type) + " at line " + to_string(bna->at.line), "", "",
                                  varAt, shadowError);
                            break;
                        }
                    }
                }
                if (auto lv = local.findFirstNamed(part)) {
                    error("can't destructure into " + part + ", name is shadowed by local variable " + lv->name + ": " + describeType(lv->type) + " at line " + to_string(lv->at.line), "", "",
                          varAt, shadowError);
                }
                if (auto eW = hasMatchingWith(part)) {
                    error("can't destructure into " + part + ", name is shadowed by with expression at line " + to_string(eW->at.line), "", "",
                          varAt, shadowError);
                }
            }
        }
        int partIndex = 0;
        for (auto &part : parts) {
            // we build var_name._partIndex; `_` binds nothing (its position is simply skipped)
            if (part != "_") {
                auto varName = new ExprVar(varAt, name);
                auto partExpr = new ExprField(varAt, varName, "_" + to_string(partIndex), true);
                assume.push_back(AssumeEntry{new ExprAssume(varAt, part, ExpressionPtr(partExpr)), {}});
            }
            partIndex++;
        }
    }
    void InferTypes::markNoDiscard(Expression *expr) { // this one marks that expression tree is not discarded (stops at call)
        expr->markNoDiscard();
    }
    bool InferTypes::isCloneArrayExpression(ExprCall *expr) const {
        if (!expr->func)
            return false;
        if (expr->arguments.size() != 2)
            return false;
        if (!(expr->func->name == "clone" || (expr->func->fromGeneric && expr->func->fromGeneric->name == "clone")))
            return false;
        if (!expr->arguments[1]->rtti_isCall()) {
            if (expr->arguments[1]->rtti_isMakeStruct()) {
                auto mks = static_cast<ExprMakeStruct *>(expr->arguments[1]);
                if (mks->structs.size() == 0) {
                    return true; // its default<array<T>>
                } else {
                    return false;
                }
            } else {
                return false;
            }
        }
        auto call = (ExprCall *)(expr->arguments[1]);
        if (!call->func)
            return false;
        return call->func->isBuiltinGenericInstance("to_array_move");
    }

}
