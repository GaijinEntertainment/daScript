#include "daScript/misc/platform.h"

#include "daScript/ast/ast.h"
#include "daScript/ast/ast_generate.h"
#include "ast_infer_type.h"
#include "ast_parse.h"
#include "daScript/ast/ast_visitor.h"
#include "daScript/simulate/das_qsort_r.h"
#include "devirtualize.h"

#include <iterator>

namespace das {

    // src/ast/ARCHITECTURE_INFER.md#instance-type-size
    static constexpr uint32_t instanceArgumentTypeNodeLimit = 4096;

    static bool argumentTypesFitInstance ( const vector<TypeDeclPtr> & types ) {
        uint32_t budget = instanceArgumentTypeNodeLimit;
        for ( auto & type : types ) {
            if ( !type->fitsNodeBudget(budget) ) return false;
        }
        return true;
    }


    static bool canBeAliasName(const string &callName) {
        string moduleName, funcName;
        splitTypeName(callName, moduleName, funcName);
        return isPlainIdentifier(funcName);
    }

    bool InferTypes::isUserFunction(const Function *fn) {
        return !fn->builtIn && !fn->generated && fn->module->name != "$" && fn->module->name != "builtin";
    }

    static bool hasBuiltinForm(const string &funcName) {
        return funcName == "finalize" || funcName == "clone" || funcName == "=" || funcName == "<-";
    }

    void InferTypes::foreachMacroModule(const callable<bool (Module * module)> & visitModule) const {
        string scope;
        Module * home = getSearchModule(scope);
        bool more = true;
        auto visitScope = [&](Module * from, Module * seen) {
            auto visitVisible = [&](Module * mod) -> bool {
                if (mod == thisModule || !from->isVisibleDirectly(mod) || (seen && seen->isVisibleDirectly(mod))) return true;
                return more = visitModule(mod);
            };
            Module::foreach (visitVisible);
            if (more) program->library.foreach (visitVisible, "*");
        };
        visitScope(home, nullptr);
        if (more && home != thisModule) visitScope(thisModule, home);
    }
    Module *InferTypes::getSearchModule(string &moduleName) const {
        if (moduleName == "_") {
            moduleName = "*";
            return thisModule;
        } else if (moduleName == "__") {
            moduleName = thisModule->name;
            return thisModule;
        } else if (!moduleScope.empty() && moduleScope.back()) {
            // inside `with (module foo)` - resolve as if written in foo (innermost scope wins outright)
            if (moduleName.empty()) { // ::foo means definition-context module, here that's the with-module
                moduleName = moduleScope.back()->name;
            }
            return moduleScope.back();
        } else if (func) {
            if (func->fromGeneric) {
                auto origin = func->getOrigin();
                if (moduleName.empty()) { // ::foo in generic means generic::goo, not this::foo
                    moduleName = origin->module->name;
                }
                return origin->module;
            } else {
                return func->module;
            }
        } else {
            return thisModule;
        }
    }
    Module *InferTypes::getFunctionVisModule(Function *fn) const {
        return fn->fromGeneric ? fn->getOrigin()->module : fn->module;
    }
    bool InferTypes::canCallPrivate(Function *pFn, Module *mod, Module *thisMod) const {
        if (!pFn->privateFunction) {
            return true;
        } else if (pFn->module == mod || pFn->module == thisMod) {
            return true;
        }
        // builtin module can access private functions of $
        if (pFn->module->name == "$" && mod->name == "builtin") {
            return true;
        }
        if (pFn->fromGeneric) {
            auto origin = pFn->getOrigin();
            return (origin->module == mod) || (origin->module == thisMod);
        } else {
            return false;
        }
    }
    bool InferTypes::canAccessGlobal(const VariablePtr &pVar, Module *mod, Module *thisMod) const {
        if (!pVar->private_variable) {
            return true;
        } else if (pVar->module == mod || pVar->module == thisMod) {
            return true;
        } else {
            return false;
        }
    }
    bool InferTypes::isVisibleFunc(Module *inWhichModule, Module *objModule) const {
        if (inWhichModule->isVisibleDirectly(objModule))
            return true;
        // can always call within same module from instanced generic
        if (func && func->fromGeneric) {
            auto inWhichOtherModule = func->getOrigin()->module;
            if (inWhichOtherModule->isVisibleDirectly(objModule))
                return true;
        }
        return false;
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#struct-home-lookup
    bool InferTypes::isVisibleInstanceFunc(Module *inWhichModule, Function *pFn) const {
        if (isVisibleFunc(inWhichModule, pFn->getOrigin()->module))
            return true;
        // a generic INSTANCE resolving inside `with (module foo)`: foo's require graph
        // is the resolution context, reaching origins the program module may not see.
        // locked names ("__::...") route perspective to the program module, and without
        // this arm the locked-name fallback and the generic re-lock ping-pong forever
        // (30507). instances only - user-spelled escapes over plain functions keep
        // their overload sets exactly as before
        if (!moduleScope.empty() && moduleScope.back()
            && moduleScope.back()->isVisibleDirectly(pFn->getOrigin()->module))
            return true;
        if (inWhichModule == thisModule && pFn->module == thisModule)
            return true;
        return false;
    }
    MatchingFunctions InferTypes::findFuncAddr(const string &name) const {
        string moduleName, funcName;
        splitTypeName(name, moduleName, funcName);
        MatchingFunctions result;
        // "__::" means THIS module exactly - but foreach on a module name also walks that
        // module's public dependencies, so without this filter a `require X public` twin
        // still makes the lookup ambiguous (the generated class-finalizer pin relies on it)
        const bool strictThisModule = (moduleName == "__");
        auto inWhichModule = getSearchModule(moduleName);
        auto hFuncName = hash64z(funcName.c_str());
        program->library.foreach ([&](Module *mod) -> bool {
                if ( strictThisModule && mod != inWhichModule ) return true;
                auto itFnList = mod->functionsByName.find(hFuncName);
                if ( itFnList ) {
                    // Hoist module-level visibility — pFn->module == mod for non-generic fns (set in addFunction).
                    const bool modVis = isVisibleFunc(inWhichModule, mod);
                    auto & goodFunctions = itFnList->second;
                    for ( auto & pFn : goodFunctions ) {
                        // if ( pFn->isTemplate ) continue;
                        const bool funcVis = !pFn->fromGeneric ? modVis
                                          : isVisibleInstanceFunc(inWhichModule, pFn);
                        if ( funcVis ) {
                            if ( canCallPrivate(pFn,inWhichModule,thisModule) ) {
                                result.push_back(pFn);
                            }
                        }
                    }
                }
                return true; }, moduleName);
        return result;
    }
    MatchingFunctions InferTypes::findTypedFuncAddr(string &name, const vector<TypeDeclPtr> &arguments) {
        MatchingFunctions result = findMatchingFunctions(name, arguments, false, false);
        if (result.size() == 0) {
            auto fakeCall = new ExprCall(LineInfo(), name);
            for (auto &arg : arguments) {
                // TODO: support blocks?
                auto fakeArg = new ExprTypeDecl(LineInfo(), arg);
                fakeArg->type = new TypeDecl(*arg);
                fakeCall->arguments.push_back(fakeArg);
            }
            auto fn = inferFunctionCall(fakeCall);
            if (fakeCall->name != name) {
                name = fakeCall->name;
                result = findMatchingFunctions(fakeCall->name, arguments, false, false);
            } else if (fn) {
                result.push_back(fn);
            }
        }
        return result;
    }
    bool InferTypes::isOperator(const string &s) const {
        for (auto ch : s) {
            if (ch >= '0' && ch <= '9')
                return false;
            else if (ch >= 'a' && ch <= 'z')
                return false;
            else if (ch >= 'A' && ch <= 'Z')
                return false;
            else if (ch == '_')
                return false;
        }
        return true;
    }
    bool InferTypes::isCloseEnoughName(const string &s, const string &t) const {
        if (s == t)
            return true;
        const auto ls = int64_t(s.size());
        const auto lt = int64_t(t.size());
        if (ls - lt > 3 || lt - ls > 3)
            return false; // too much difference in length, no way its typo
        if (isOperator(s) || isOperator(t))
            return false;
        string upper_s, upper_t;
        upper_s.reserve(s.size());
        for (auto ch : s)
            upper_s.push_back((char)toupper(ch));
        upper_t.reserve(t.size());
        for (auto ch : t)
            upper_t.push_back((char)toupper(ch));
        if (upper_s == upper_t)
            return true;
        /*
        Length ≤ 5: Distance ≤ 1 is likely a typo.
        Length 6–10: Distance ≤ 2 is likely a typo.
        Length > 10: Distance ≤ 3 might still be a typo.
        */
        int longer = int(ls > lt ? ls : lt);
        int maxDist = 1;
        if (longer > 10)
            maxDist = 3;
        else if (longer > 5)
            maxDist = 2;
        auto dist = levenshtein_distance(upper_s.c_str(), upper_t.c_str());
        if (dist <= maxDist) {
            return true;
        } else {
            return false;
        }
    }
    MatchingFunctions InferTypes::findCloseCandidates(const string &name, bool identicalName, bool generics) const {
        string moduleName, funcName;
        splitTypeName(name, moduleName, funcName);
        MatchingFunctions result;
        getSearchModule(moduleName);
        const bool exact = identicalName || isOperator(funcName);
        auto check = [&](Function *fn) {
            if ( (generics || !fn->isTemplate) && (exact ? fn->name == funcName : isCloseEnoughName(fn->name, funcName)) ) {
                result.push_back(fn);
            }
        };
        program->library.foreach ([&](Module *mod) -> bool {
                if ( !exact ) {
                    (generics ? mod->generics : mod->functions).foreach([&](const FunctionPtr & fn) -> bool { check(fn); return true; });
                } else if ( auto itFnList = (generics ? mod->genericsByName : mod->functionsByName).find(hash64z(funcName.c_str())) ) {
                    for ( auto fn : itFnList->second ) check(fn);
                }
                return true; }, moduleName);
        return result;
    }
    MatchingFunctions InferTypes::findMissingCandidates(const string &name, bool identicalName) const {
        return findCloseCandidates(name, identicalName, false);
    }
    MatchingFunctions InferTypes::findMissingGenericCandidates(const string &name, bool identicalName) const {
        return findCloseCandidates(name, identicalName, true);
    }
    bool InferTypes::hasTypeExpression(const TypeDecl *type) {
        return anyTypeNode(type, [](const TypeDecl *node) {
            if (node->baseType == Type::typeMacro) return TypeNodeWalk::stop;
            const bool expression = node->baseType == Type::typeDecl ||
                (node->baseType == Type::tFixedArray && node->fixedDim == TypeDecl::dimConst);
            return expression ? TypeNodeWalk::match : TypeNodeWalk::descend;
        });
    }
    // src/ast/ARCHITECTURE_INFER.md#pending-signature
    bool InferTypes::isPendingArgument(const Function *pFn, const TypeDecl *argType, bool inferAuto) const {
        if (!pFn || pFn->module != thisModule) return false;
        if (!inferAuto) return argType->isAutoOrAlias() || argType->isAliasOrExpr();
        return hasTypeExpression(argType) || pendingGenerics.find(pFn) != pendingGenerics.end();
    }
    void InferTypes::reportPendingSignature(const string &name, const LineInfo &at) {
        const size_t qualifier = name.compare(0, 3, "_::") == 0 ? 3 : name.compare(0, 4, "__::") == 0 ? 4 : 0;
        string candidate = "a candidate";
        if (verbose && pendingCandidate) {
            candidate = describeFunction(pendingCandidate) + " at " + pendingCandidate->at.describe();
        }
        error("'" + name.substr(qualifier) + "' waits for " + candidate + ", whose signature is not resolved yet", "", "",
              at, CompilationError::not_resolved_yet_function);
        if (func) func->notInferred();
    }
    bool InferTypes::reportedPending(uint32_t mark, const string &name, const LineInfo &at) {
        if (!pendingSince(mark)) return false;
        reportPendingSignature(name, at);
        return true;
    }
    bool InferTypes::isMatchingResolvedArgument(const FunctionPtr &pFn, TypeDeclPtr argType, TypeDeclPtr passType, bool inferAuto, bool inferBlock, AliasMap *aliases, OptionsMap *options) const {
        if (!passType) {
            return false;
        }
        if (argType->explicitConst && (argType->constant != passType->constant)) { // explicit const mast match
            return false;
        }
        if (argType->explicitRef && (argType->ref != passType->ref)) { // explicit ref match
            return false;
        }
        if (argType->baseType == Type::anyArgument) {
            return !argType->ref || (passType->isRef() && (argType->constant || !passType->constant));
        }
        if (inferAuto) {
            // if it's an alias, we de'alias it, and see if it matches at all
            if (argType->isAlias()) {
                argType = inferAlias(argType, pFn, aliases);
                if (!argType) {
                    return false;
                }
            }
            // match auto argument
            if (argType->isAuto()) {
                if (!TypeDecl::inferGenericType(argType, passType, true, true, options)) {
                    return false;
                }
                return !(!argType->constant && passType->constant && (argType->isRef() || passType->isPointer() || passType->isRefType()));
            }
        }
        // match inferable block
        if (inferBlock && passType->isAuto() &&
            (passType->isGoodBlockType() || passType->isGoodLambdaType() || passType->isGoodFunctionType() || passType->isGoodArrayType() || passType->isGoodTableType())) {
            return TypeDecl::inferGenericType(passType, argType, true, true, options) != nullptr;
        }
        // compare types which don't need inference
        auto tempMatters = argType->implicit ? TemporaryMatters::no : TemporaryMatters::yes;
        if (!argType->isSameType(*passType, RefMatters::no, ConstMatters::no, tempMatters, AllowSubstitute::yes, true, true)) {
            return false;
        }
        // can't pass non-ref to ref
        if (argType->isRef() && !passType->isRef()) {
            return false;
        }
        // ref types can only add constness
        if (argType->isRef() && !argType->constant && passType->constant) {
            return false;
        }
        // pointer types can only add constant
        if (argType->isPointer() && !argType->constant && passType->constant) {
            return false;
        }
        // all good
        return true;
    }
    bool InferTypes::isMatchingArgument(const FunctionPtr &pFn, TypeDeclPtr argType, TypeDeclPtr passType, bool inferAuto, bool inferBlock, AliasMap *aliases, OptionsMap *options) const {
        if (isMatchingResolvedArgument(pFn, argType, passType, inferAuto, inferBlock, aliases, options)) return true;
        if (passType && isPendingArgument(pFn, argType, inferAuto)) {
            pendingCandidateCount++;
            pendingCandidate = pFn;
        }
        return false;
    }
    bool InferTypes::isFunctionCompatible(Function *pFn, const vector<TypeDeclPtr> &types, bool inferAuto, bool inferBlock, bool checkLastArgumentsInit) const {
        if (pFn->arguments.size() < types.size()) {
            return false;
        }
        if (inferAuto && inferBlock) {
            AliasMap aliases;
            program->updateAliasMapCallback = [&](const TypeDeclPtr &argType, const TypeDeclPtr &passType) {
                OptionsMap options;
                TypeDecl::updateAliasMap(argType, passType, aliases, options);
            };
            for (;;) {
                bool anyFailed = false;
                auto totalAliases = aliases.size();
                for (size_t ai = 0, ais = types.size(); ai != ais; ++ai) {
                    auto argType = pFn->arguments[ai]->type;
                    auto passType = types[ai];
                    if (argType->isAlias()) {
                        argType = inferPartialAliases(argType, passType, pFn, &aliases);
                    }
                    OptionsMap options;
                    if (!isMatchingArgument(pFn, argType, passType, inferAuto, inferBlock, &aliases, &options)) {
                        anyFailed = true;
                        continue;
                    }
                    TypeDecl::updateAliasMap(argType, passType, aliases, options);
                }
                if (totalAliases == aliases.size()) {
                    if (!anyFailed) {
                        break;
                    }
                    program->updateAliasMapCallback = nullptr;
                    return false;
                }
            }
            // clear callback
            program->updateAliasMapCallback = nullptr;
        } else {
            for (size_t ai = 0, ais = types.size(); ai != ais; ++ai) {
                if (!isMatchingArgument(pFn, pFn->arguments[ai]->type, types[ai], inferAuto, inferBlock)) {
                    return false;
                }
            }
        }
        if (checkLastArgumentsInit) {
            for (auto ti = types.size(), tis = pFn->arguments.size(); ti != tis; ++ti) {
                if (!pFn->arguments[ti]->init) {
                    return false;
                }
            }
        }
        for (const auto &ann : pFn->annotations) {
            auto fnAnn = static_cast<FunctionAnnotation*>(ann->annotation);
            if (fnAnn->isSpecialized()) {
                string err;
                if (!fnAnn->isCompatible(pFn, types, *ann, err)) {
                    return false;
                }
            }
        }
        return true;
    }
    TypeDeclPtr InferTypes::namedArgType(MakeFieldDecl *arg) {
        if (!arg->cloneSemantics) return arg->value->type;
        const auto cloned = new TypeDecl(*arg->value->type);
        cloned->temporary = cloned->ref = false;
        cloned->constant = cloned->isWorkhorseType() && !cloned->isPointer();
        return cloned;
    }
    bool InferTypes::isFunctionCompatible(Function *pFn, const vector<TypeDeclPtr> &nonNamedTypes, const vector<MakeFieldDeclPtr> &arguments, bool inferAuto, bool inferBlock) const {
        if ((pFn->arguments.size() < arguments.size()) || (pFn->arguments.size() < nonNamedTypes.size())) {
            return false;
        }

        if (!isFunctionCompatible(pFn, nonNamedTypes, inferAuto, inferBlock, false)) {
            return false;
        }

        size_t fnArgIndex = 0;
        for (size_t ai = 0, ais = arguments.size(); ai != ais; ++ai) {
            auto &arg = arguments[ai];
            for (;;) {
                if (fnArgIndex >= pFn->arguments.size()) { // out of source arguments. done
                    return false;
                }
                auto &fnArg = pFn->arguments[fnArgIndex];
                if (fnArg->name == arg->name) { // found it, name matches
                    break;
                }

                if (!fnArg->init && fnArgIndex >= nonNamedTypes.size()) { // can't skip - no default value
                    return false;
                }
                fnArgIndex++;
            }
            if (!isMatchingArgument(pFn, pFn->arguments[fnArgIndex]->type, namedArgType(arg), inferAuto, inferBlock)) {
                return false;
            }
            fnArgIndex++;
        }
        while (fnArgIndex < pFn->arguments.size()) {
            if (!pFn->arguments[fnArgIndex]->init) {
                return false; // tail must be defaults
            }
            fnArgIndex++;
        }
        return true;
    }
    bool InferTypes::isFunctionCompatiblePipedAt(Function *pFn, const vector<TypeDeclPtr> &types, int blockParam, bool inferAuto) const {
        int p = int(types.size()) - 1;
        DAS_ASSERT(p >= 0 && blockParam > p && blockParam < int(pFn->arguments.size()));
        // specialized annotations gate matching on positionally-aligned types - bail conservatively
        for (const auto &ann : pFn->annotations) {
            auto fnAnn = static_cast<FunctionAnnotation*>(ann->annotation);
            if (fnAnn->isSpecialized()) {
                return false;
            }
        }
        // every parameter we shift across, and every parameter past the landing slot, must have a default
        for (int ai = p; ai != blockParam; ++ai) {
            if (!pFn->arguments[ai]->init) {
                return false;
            }
        }
        for (int ai = blockParam + 1, ais = int(pFn->arguments.size()); ai != ais; ++ai) {
            if (!pFn->arguments[ai]->init) {
                return false;
            }
        }
        // types[0..p-1] match positionally, types[p] (the piped argument) matches params[blockParam]
        auto paramAt = [&](int ti) -> int { return ti < p ? ti : blockParam; };
        if (inferAuto) {
            AliasMap aliases;
            program->updateAliasMapCallback = [&](const TypeDeclPtr &argType, const TypeDeclPtr &passType) {
                OptionsMap options;
                TypeDecl::updateAliasMap(argType, passType, aliases, options);
            };
            for (;;) {
                bool anyFailed = false;
                auto totalAliases = aliases.size();
                for (int ai = 0, ais = int(types.size()); ai != ais; ++ai) {
                    auto argType = pFn->arguments[paramAt(ai)]->type;
                    auto passType = types[ai];
                    if (argType->isAlias()) {
                        argType = inferPartialAliases(argType, passType, pFn, &aliases);
                    }
                    OptionsMap options;
                    if (!isMatchingArgument(pFn, argType, passType, inferAuto, true, &aliases, &options)) {
                        anyFailed = true;
                        continue;
                    }
                    TypeDecl::updateAliasMap(argType, passType, aliases, options);
                }
                if (totalAliases == aliases.size()) {
                    if (!anyFailed) {
                        break;
                    }
                    program->updateAliasMapCallback = nullptr;
                    return false;
                }
            }
            program->updateAliasMapCallback = nullptr;
        } else {
            for (int ai = 0, ais = int(types.size()); ai != ais; ++ai) {
                if (!isMatchingArgument(pFn, pFn->arguments[paramAt(ai)]->type, types[ai], inferAuto, true)) {
                    return false;
                }
            }
        }
        return true;
    }
    bool InferTypes::findPipedLanding(Function *pFn, const vector<TypeDeclPtr> &types, bool inferAuto, int &blockParam, int &padCount) const {
        int p = int(types.size()) - 1;
        if (p < 0 || int(pFn->arguments.size()) <= p + 1) {
            return false; // need at least one parameter past the piped position
        }
        // smallest landing slot wins; blockParam==p is the positional shape which already failed normal matching
        for (int k = p + 1, ks = int(pFn->arguments.size()); k != ks; ++k) {
            if (!pFn->arguments[k - 1]->init) {
                return false; // can't shift across a parameter without a default
            }
            if (isFunctionCompatiblePipedAt(pFn, types, k, inferAuto)) {
                int pads = 0;
                for (int ai = p; ai != k; ++ai) {
                    auto bt = pFn->arguments[ai]->type->baseType;
                    if (bt != Type::fakeContext && bt != Type::fakeLineInfo) {
                        ++pads; // fake args are invisible at the call site - they don't count as padding
                    }
                }
                blockParam = k;
                padCount = pads;
                return true;
            }
        }
        return false;
    }
    void InferTypes::findMatchingPipedFunctionsAndGenerics(MatchingFunctions &resultFunctions, MatchingFunctions &resultGenerics, const string &name, const vector<TypeDeclPtr> &types, bool visCheck, das_hash_map<Function *, pair<int, int>> &landing) const {
        string moduleName, funcName;
        splitTypeName(name, moduleName, funcName);
        auto inWhichModule = getSearchModule(moduleName);
        auto hFuncName = hash64z(funcName.c_str());
        // note: pFn->lookup cache is keyed by positional compatibility - piped matching bypasses it
        program->library.foreach ([&](Module *mod) -> bool {
                { // functions
                    auto itFnList = mod->functionsByName.find(hFuncName);
                    if ( itFnList ) {
                        const bool modVis = visCheck ? isVisibleFunc(inWhichModule, mod) : true;
                        const bool modVisFromThis = thisModule->isVisibleDirectly(mod);
                        auto & goodFunctions = itFnList->second;
                        for ( auto & pFn : goodFunctions ) {
                            if ( pFn->isTemplate ) continue;
                            const bool funcVis = !visCheck ? true
                                              : !pFn->fromGeneric ? modVis
                                              : isVisibleInstanceFunc(inWhichModule, pFn);
                            if ( funcVis ) {
                                if ( !pFn->fromGeneric || modVisFromThis ) {
                                    if ( !visCheck || canCallPrivate(pFn,inWhichModule,thisModule) ) {
                                        int blockParam = -1, padCount = 0;
                                        if ( findPipedLanding(pFn, types, false, blockParam, padCount) ) {
                                            resultFunctions.push_back(pFn);
                                            landing[pFn] = make_pair(blockParam, padCount);
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                { // generics
                    auto itFnList = mod->genericsByName.find(hFuncName);
                    if ( itFnList ) {
                        const bool modVis = visCheck ? isVisibleFunc(inWhichModule, mod) : true;
                        auto & goodFunctions = itFnList->second;
                        for ( auto & pFn : goodFunctions ) {
                            if ( pFn->isTemplate ) continue;
                            const bool funcVis = !visCheck ? true
                                              : !pFn->fromGeneric ? modVis
                                              : isVisibleInstanceFunc(inWhichModule, pFn);
                            if ( funcVis ) {
                                if ( !visCheck || canCallPrivate(pFn,inWhichModule,thisModule) ) {
                                    int blockParam = -1, padCount = 0;
                                    if ( findPipedLanding(pFn, types, true, blockParam, padCount) ) {
                                        resultGenerics.push_back(pFn);
                                        landing[pFn] = make_pair(blockParam, padCount);
                                    }
                                }
                            }
                        }
                    }
                }
                return true; }, moduleName);
    }
    ExpressionPtr InferTypes::inferInScopeOf(Function *fn, ExpressionPtr value) {
        auto outer = make_tuple(func, das::move(local), das::move(blocks), das::move(blockFirstLocal), das::move(blockFirstAssume), das::move(with), das::move(assume), das::move(assumeType));
        func = nullptr;
        local = {};
        blocks.clear();
        blockFirstLocal.clear();
        blockFirstAssume.clear();
        with.clear();
        assume = {};
        assumeType.clear();
        moduleScope.push_back(fn->module);
        value = value->visit(*this);
        moduleScope.pop_back();
        tie(func, local, blocks, blockFirstLocal, blockFirstAssume, with, assume, assumeType) = das::move(outer);
        return value;
    }
    ExpressionPtr InferTypes::expandDefaultArgument(Function *fn, size_t index, const LineInfo &at) {
        auto value = fn->arguments[index]->init->clone();
        stampMissingAt(value, at);
        if (!value->type) {
            if (!fn->builtIn && !fn->isGeneric()) {
                awaitedDefaults.insert(fn);
                error("default value of argument '" + fn->arguments[index]->name + "' of '" + fn->name + "' is not resolved yet", "", "",
                      at, CompilationError::not_resolved_yet_argument_type);
                return nullptr;
            }
            value = inferInScopeOf(fn, value);
            if (!value->type) reportAstChanged();
        }
        bindNames(value);
        if (value->type && value->type->baseType == Type::fakeLineInfo) {
            value->at = at;
        }
        return value;
    }
    bool InferTypes::expandDefaultArguments(Function *fn, size_t from, size_t to, const LineInfo &at, vector<ExpressionPtr> &arguments) {
        vector<ExpressionPtr> values;
        for (size_t index = from; index < to; ++index) {
            auto value = expandDefaultArgument(fn, index, at);
            if (!value) return false;
            values.push_back(value);
        }
        arguments.insert(arguments.end(), values.begin(), values.end());
        return true;
    }
    bool InferTypes::tryPipedCallPadding(ExprLooksLikeCall *expr, vector<TypeDeclPtr> &types, MatchingFunctions &functions, MatchingFunctions &generics, bool visCheck) {
        das_hash_map<Function *, pair<int, int>> landing;
        MatchingFunctions pipedFns, pipedGens;
        const auto pendingMark = pendingCandidateCount;
        findMatchingPipedFunctionsAndGenerics(pipedFns, pipedGens, expr->name, types, visCheck, landing);
        if (pendingSince(pendingMark)) return false;
        if (pipedFns.empty() && pipedGens.empty()) {
            return false;
        }
        bool useGenerics = false;
        MatchingFunctions ambiguous;
        auto winner = selectPipedWinner(pipedFns, pipedGens, types, landing, useGenerics, ambiguous);
        if (!winner) {
            // expose non-generic ambiguous candidates for the excess report (empty when generics are ambiguous)
            if (!ambiguous.empty()) functions = ambiguous;
            return false;
        }
        int p = int(types.size()) - 1;
        int k = landing[winner].first;
        // resolve all padded defaults first - bail without mutating the call if one is not ready yet
        vector<ExpressionPtr> padded;
        if (!expandDefaultArguments(winner, p, k, expr->at, padded)) {
            return false;
        }
        if (any_of(padded.begin(), padded.end(), [](auto value) { return !value->type; })) {
            expr->arguments.insert(expr->arguments.begin() + p, padded.begin(), padded.end());
            reportAstChanged();
            return false;
        }
        for (int ai = p; ai != k; ++ai) {
            const auto & argType = winner->arguments[ai]->type;
            if (!argType->isAutoOrAlias()) continue;
            AliasMap aliases;
            OptionsMap options;
            if (!isMatchingArgument(winner, argType, padded[ai - p]->type, useGenerics, true, &aliases, &options)) {
                return false;
            }
        }
        for (int ai = k - 1; ai >= p; --ai) {
            expr->arguments.insert(expr->arguments.begin() + p, padded[ai - p]);
            types.insert(types.begin() + p, padded[ai - p]->type);
        }
        if (useGenerics) {
            generics.push_back(winner);
        } else {
            functions.push_back(winner);
        }
        return true;
    }
    Function * InferTypes::selectPipedWinner(MatchingFunctions &pipedFns, MatchingFunctions &pipedGens,
            const vector<TypeDeclPtr> &types, das_hash_map<Function *, pair<int, int>> &landing,
            bool &useGenerics, MatchingFunctions &ambiguousFunctions, const vector<MakeFieldDeclPtr> &named) const {
        // least padding wins; functions win over generics at equal padding
        auto minPad = [&](const MatchingFunctions &fns) -> int {
            int best = -1;
            for (auto fn : fns) {
                auto pad = landing[fn].second;
                if (best < 0 || pad < best) best = pad;
            }
            return best;
        };
        int bestFn = minPad(pipedFns);
        int bestGen = minPad(pipedGens);
        useGenerics = bestFn < 0 || (bestGen >= 0 && bestGen < bestFn);
        auto & pool = useGenerics ? pipedGens : pipedFns;
        int best = useGenerics ? bestGen : bestFn;
        MatchingFunctions winners;
        for (auto fn : pool) {
            if (landing[fn].second == best) {
                winners.push_back(fn);
            }
        }
        if (winners.size() > 1) {
            // aligned substitute distance over the slots the user actually filled (cf. computeSubstituteDistance).
            int p = int(types.size()) - 1;
            vector<pair<int, Function *>> fnm;
            for (auto fn : winners) {
                int dist = computeNamedSubstituteDistance(named, fn);
                for (int ai = 0, ais = int(types.size()); ai != ais; ++ai) {
                    dist += argumentDistance(*types[ai], *fn->arguments[ai < p ? ai : landing[fn].first]->type);
                }
                fnm.push_back(make_pair(dist, fn));
            }
            sort(fnm.begin(), fnm.end(), [](const pair<int, Function *> &a, const pair<int, Function *> &b) { return a.first < b.first; });
            if (fnm[0].first != fnm[1].first) {
                winners.resize(1);
                winners[0] = fnm[0].second;
            }
        }
        if (winners.size() != 1) {
            // ambiguous generics stay hidden - the generic machinery downstream assumes positional alignment
            if (!useGenerics) {
                ambiguousFunctions = winners;
            }
            return nullptr;
        }
        return winners.front();
    }
    bool InferTypes::isFunctionCompatiblePipedNamedAt(Function *pFn, const vector<TypeDeclPtr> &nonNamedTypes,
            const vector<MakeFieldDeclPtr> &arguments, int blockParam, bool inferAuto) const {
        int p = int(nonNamedTypes.size()) - 1;   // positionals fill 0..p-1; nonNamedTypes[p] is the piped block
        int M = int(pFn->arguments.size());
        if (p < 0 || blockParam <= p || blockParam >= M) {
            return false;
        }
        // specialized annotations gate matching on positionally-aligned types - bail conservatively
        for (const auto &ann : pFn->annotations) {
            if (static_cast<FunctionAnnotation*>(ann->annotation)->isSpecialized()) {
                return false;
            }
        }
        vector<bool> filled(M, false);
        // leading positionals
        for (int i = 0; i < p; ++i) {
            if (!isMatchingArgument(pFn, pFn->arguments[i]->type, nonNamedTypes[i], inferAuto, true)) {
                return false;
            }
            filled[i] = true;
        }
        // the piped block lands on blockParam (a block-typed param - isMatchingArgument enforces the type)
        if (!isMatchingArgument(pFn, pFn->arguments[blockParam]->type, nonNamedTypes[p], inferAuto, true)) {
            return false;
        }
        filled[blockParam] = true;
        // named args map by name, forward order, into slots at/after p (skipping the block slot)
        int fnArgIndex = p;
        for (auto &arg : arguments) {
            for (;;) {
                if (fnArgIndex >= M) {
                    return false;
                }
                if (filled[fnArgIndex]) { // block slot (or already consumed) - skip it
                    fnArgIndex++;
                    continue;
                }
                auto &fnArg = pFn->arguments[fnArgIndex];
                if (fnArg->name == arg->name) {
                    break;
                }
                if (!fnArg->init) { // can't skip a non-default slot to reach the named arg
                    return false;
                }
                fnArgIndex++;
            }
            if (!isMatchingArgument(pFn, pFn->arguments[fnArgIndex]->type, namedArgType(arg), inferAuto, true)) {
                return false;
            }
            filled[fnArgIndex] = true;
            fnArgIndex++;
        }
        // every remaining slot must have a default
        for (int s = 0; s < M; ++s) {
            if (!filled[s] && !pFn->arguments[s]->init) {
                return false;
            }
        }
        return true;
    }
    bool InferTypes::findPipedNamedLanding(Function *pFn, const vector<TypeDeclPtr> &nonNamedTypes,
            const vector<MakeFieldDeclPtr> &arguments, bool inferAuto, int &blockParam, int &padCount) const {
        int p = int(nonNamedTypes.size()) - 1;
        int M = int(pFn->arguments.size());
        if (p < 0 || M <= p + 1) {
            return false; // need at least one parameter past the positional block position
        }
        // smallest landing slot wins; blockParam==p is the positional shape that normal matching already tried
        for (int k = p + 1; k < M; ++k) {
            if (isFunctionCompatiblePipedNamedAt(pFn, nonNamedTypes, arguments, k, inferAuto)) {
                int pads = 0;
                for (int ai = p; ai != k; ++ai) {
                    auto bt = pFn->arguments[ai]->type->baseType;
                    if (bt != Type::fakeContext && bt != Type::fakeLineInfo) {
                        ++pads; // fake args are invisible at the call site - they don't count as padding
                    }
                }
                blockParam = k;
                padCount = pads;
                return true;
            }
        }
        return false;
    }
    void InferTypes::findMatchingPipedNamedFunctionsAndGenerics(MatchingFunctions &resultFunctions, MatchingFunctions &resultGenerics,
            const string &name, const vector<TypeDeclPtr> &nonNamedTypes, const vector<MakeFieldDeclPtr> &arguments,
            bool visCheck, das_hash_map<Function *, pair<int, int>> &landing) const {
        string moduleName, funcName;
        splitTypeName(name, moduleName, funcName);
        auto inWhichModule = getSearchModule(moduleName);
        auto hFuncName = hash64z(funcName.c_str());
        program->library.foreach ([&](Module *mod) -> bool {
                { // functions
                    auto itFnList = mod->functionsByName.find(hFuncName);
                    if ( itFnList ) {
                        const bool modVis = visCheck ? isVisibleFunc(inWhichModule, mod) : true;
                        const bool modVisFromThis = thisModule->isVisibleDirectly(mod);
                        for ( auto & pFn : itFnList->second ) {
                            if ( pFn->isTemplate ) continue;
                            const bool funcVis = !visCheck ? true
                                              : !pFn->fromGeneric ? modVis
                                              : isVisibleInstanceFunc(inWhichModule, pFn);
                            if ( funcVis && ( !pFn->fromGeneric || modVisFromThis ) ) {
                                if ( !visCheck || canCallPrivate(pFn,inWhichModule,thisModule) ) {
                                    int blockParam = -1, padCount = 0;
                                    if ( findPipedNamedLanding(pFn, nonNamedTypes, arguments, false, blockParam, padCount) ) {
                                        resultFunctions.push_back(pFn);
                                        landing[pFn] = make_pair(blockParam, padCount);
                                    }
                                }
                            }
                        }
                    }
                }
                { // generics
                    auto itFnList = mod->genericsByName.find(hFuncName);
                    if ( itFnList ) {
                        const bool modVis = visCheck ? isVisibleFunc(inWhichModule, mod) : true;
                        for ( auto & pFn : itFnList->second ) {
                            if ( pFn->isTemplate ) continue;
                            const bool funcVis = !visCheck ? true
                                              : !pFn->fromGeneric ? modVis
                                              : isVisibleInstanceFunc(inWhichModule, pFn);
                            if ( funcVis && ( !visCheck || canCallPrivate(pFn,inWhichModule,thisModule) ) ) {
                                int blockParam = -1, padCount = 0;
                                if ( findPipedNamedLanding(pFn, nonNamedTypes, arguments, true, blockParam, padCount) ) {
                                    resultGenerics.push_back(pFn);
                                    landing[pFn] = make_pair(blockParam, padCount);
                                }
                            }
                        }
                    }
                }
                return true; }, moduleName);
    }
    ExpressionPtr InferTypes::demoteNamedArgValue(MakeFieldDecl *arg) const {
        // honor the named-arg binding sigil, consistent with a regular call (see demoteCallArguments)
        if (arg->moveSemantics) {
            auto moveExpr = new ExprCall(arg->at, "builtin::consume_argument");
            moveExpr->arguments.push_back(arg->value->clone());
            return moveExpr;
        } else if (arg->cloneSemantics) {
            return cloneToMove(arg->at, arg->value->clone());
        }
        return arg->value->clone();
    }
    vector<ExpressionPtr> InferTypes::demotePipedNamedCallArguments(ExprNamedCall *expr, const FunctionPtr &pFn, int blockParam) {
        int p = int(expr->nonNamedArguments.size()) - 1;  // the piped block is the last nonNamedArgument
        int M = int(pFn->arguments.size());
        vector<ExpressionPtr> result(M, nullptr);
        for (int i = 0; i < p; ++i) {
            result[i] = expr->nonNamedArguments[i]->clone();
        }
        result[blockParam] = expr->nonNamedArguments[p]->clone();
        for (auto &arg : *expr->arguments) {
            for (int s = 0; s < M; ++s) {
                if (!result[s] && pFn->arguments[s]->name == arg->name) {
                    result[s] = demoteNamedArgValue(arg);
                    break;
                }
            }
        }
        for (int s = 0; s < M; ++s) {
            if (result[s]) {
                continue;
            }
            result[s] = expandDefaultArgument(pFn, s, expr->at);
            if (!result[s]) {
                return {}; // not ready - signal the caller to retry next pass
            }
        }
        return result;
    }
    ExpressionPtr InferTypes::tryPipedNamedCallPadding(ExprNamedCall *expr, const vector<TypeDeclPtr> &nonNamedTypes, MatchingFunctions &ambiguousFunctions) {
        das_hash_map<Function *, pair<int, int>> landing;
        MatchingFunctions pipedFns, pipedGens;
        const auto pendingMark = pendingCandidateCount;
        findMatchingPipedNamedFunctionsAndGenerics(pipedFns, pipedGens, expr->name, nonNamedTypes, *expr->arguments, true, landing);
        if (pendingSince(pendingMark)) return nullptr;
        if (pipedFns.empty() && pipedGens.empty()) {
            return nullptr;
        }
        bool useGenerics = false;
        auto winner = selectPipedWinner(pipedFns, pipedGens, nonNamedTypes, landing, useGenerics, ambiguousFunctions, *expr->arguments);
        if (!winner) {
            return nullptr;
        }
        int blockParam = landing[winner].first;
        auto newArgs = demotePipedNamedCallArguments(expr, winner, blockParam);
        if (newArgs.empty()) { // a padded default was not ready
            return nullptr;
        }
        reportAstChanged();
        auto newCall = new ExprCall(expr->at, winner->name);
        newCall->arguments = das::move(newArgs);
        return newCall;
    }
    ExpressionPtr InferTypes::tryPipedMemberCallPadding(ExprNamedCall *expr, Structure *st, const ExpressionPtr &selfExpr, const vector<TypeDeclPtr> &fullNonNamedTypes) {
        // a class method is a single struct field (no name overloading), so there is exactly one candidate
        auto methodFunc = findMethodFunction(st, expr->name);
        if (!methodFunc) {
            return nullptr;
        }
        int blockParam = -1, padCount = 0;
        if (!findPipedNamedLanding(methodFunc, fullNonNamedTypes, *expr->arguments, false, blockParam, padCount)) {
            return nullptr;
        }
        auto newArgs = demotePipedNamedCallArguments(expr, methodFunc, blockParam);
        if (newArgs.empty()) { // a padded default was not ready
            return nullptr;
        }
        reportAstChanged();
        // self lands in the invoke receiver; the demoted self slot (result[0]) is dropped, same as the non-piped path
        auto pInvoke = makeInvokeMethod(expr->at, st, selfExpr, expr->name);
        pInvoke->alwaysSafe = expr->alwaysSafe;
        for (size_t i = 1, n = newArgs.size(); i != n; ++i) {
            pInvoke->arguments.push_back(newArgs[i]);
        }
        return pInvoke;
    }
    Function *InferTypes::findMethodFunction(Structure *st, const string &name) const {
        if (name.find("::") != string::npos) {
            return nullptr;
        }
        return st->findMethodFunction(name);
    }
    bool InferTypes::hasMatchingMemberCall(Structure *st, const string &name, const vector<MakeFieldDeclPtr> &arguments, const vector<TypeDeclPtr> &nonNamedArguments, bool methodCall) const {
        auto methodFunc = findMethodFunction(st, name);
        if (!methodFunc) {
            return false;
        }
        vector<TypeDeclPtr> nna = nonNamedArguments;
        if (!methodCall) {
            nna.insert(nna.begin(), new TypeDecl(st));
        }
        return isFunctionCompatible(methodFunc, nna, arguments, false, false);
    }
    MatchingFunctions InferTypes::findMatchingFunctions(const string &name, const vector<TypeDeclPtr> &types, const vector<MakeFieldDeclPtr> &arguments, bool inferBlock) const {
        string moduleName, funcName;
        splitTypeName(name, moduleName, funcName);
        auto inWhichModule = getSearchModule(moduleName);
        return findMatchingFunctions(moduleName, inWhichModule, funcName, types, arguments, inferBlock);
    }
    MatchingFunctions InferTypes::findMatchingFunctions(const string &moduleName, Module *inWhichModule, const string &funcName, const vector<TypeDeclPtr> &types, const vector<MakeFieldDeclPtr> &arguments, bool inferBlock) const {
        MatchingFunctions result;
        auto hFuncName = hash64z(funcName.c_str());
        program->library.foreach ([&](Module *mod) -> bool {
                auto itFnList = mod->functionsByName.find(hFuncName);
                if ( itFnList ) {
                    // Hoist module-level visibility — pFn->module == mod for non-generic fns.
                    const bool modVis = isVisibleFunc(inWhichModule, mod);
                    const bool modVisFromThis = thisModule->isVisibleDirectly(mod);
                    auto & goodFunctions = itFnList->second;
                    for ( auto & pFn : goodFunctions ) {
                        if ( pFn->isTemplate ) continue;
                        const bool funcVis = !pFn->fromGeneric ? modVis
                                          : isVisibleInstanceFunc(inWhichModule, pFn);
                        if ( funcVis ) {
                            if ( !pFn->fromGeneric || modVisFromThis ) {
                                if ( canCallPrivate(pFn,inWhichModule,thisModule) ) {
                                    if ( isFunctionCompatible(pFn, types, arguments, false, inferBlock) ) {
                                        result.push_back(pFn);
                                    }
                                }
                            }
                        }
                    }
                }
                return true; }, moduleName);
        return result;
    }
    uint64_t InferTypes::getLookupHash(const vector<TypeDeclPtr> &types) const {
        uint64_t argHash = UINT64_C(14695981039346656037);
        for (auto &arg : types) {
            arg->getLookupHash(argHash);
        }
        return argHash ? argHash : UINT64_C(14695981039346656037);
    }
    MatchingFunctions InferTypes::findMatchingFunctions(const string &name, const vector<TypeDeclPtr> &types, bool inferBlock, bool visCheck) const {
        string moduleName, funcName;
        splitTypeName(name, moduleName, funcName);
        auto inWhichModule = getSearchModule(moduleName);
        return findMatchingFunctions(moduleName, inWhichModule, funcName, types, inferBlock, visCheck);
    }
    MatchingFunctions InferTypes::findMatchingFunctions(const string &moduleName, Module *inWhichModule, const string &funcName, const vector<TypeDeclPtr> &types, bool inferBlock, bool visCheck) const {
        MatchingFunctions result;
        auto hFuncName = hash64z(funcName.c_str());
        uint64_t argHash = 0;
        forEachModuleNaming(moduleName, hFuncName, [&](Module *mod) -> bool {
                auto itFnList = mod->functionsByName.find(hFuncName);
                if ( itFnList ) {
                    // Hoist module-level visibility — pFn->module == mod for non-generic fns.
                    const bool modVis = visCheck ? isVisibleFunc(inWhichModule, mod) : true;
                    const bool modVisFromThis = thisModule->isVisibleDirectly(mod);
                    auto & goodFunctions = itFnList->second;
                    forEachOverload(mod, hFuncName, goodFunctions, types, [&]( Function * pFn ) {
                        if ( pFn->isTemplate ) return;
                        const bool funcVis = !visCheck ? true
                                          : !pFn->fromGeneric ? modVis
                                          : isVisibleInstanceFunc(inWhichModule, pFn);
                        if ( funcVis ) {
                            if ( !pFn->fromGeneric || modVisFromThis ) {
                                if ( canCallPrivate(pFn,inWhichModule,thisModule) ) {
                                    if ( !argHash ) {
                                        argHash = fragile_bit_set::key(getLookupHash(types));
                                    }
                                    auto itLook = program->functionLookup(pFn).find_and_reserve(argHash);    // if found in lookup
                                    if ( *itLook ) {
                                        if ( fragile_bit_set::is_true(*itLook) ) {
                                            result.push_back(pFn);
                                        }
                                        return;
                                    }
                                    const auto pendingMark = pendingCandidateCount;
                                    if ( isFunctionCompatible(pFn, types, false, inferBlock) ) {
                                        result.push_back(pFn);
                                        *itLook = fragile_bit_set::set_true(argHash);
                                    } else if ( !pendingSince(pendingMark) ) {
                                        *itLook = fragile_bit_set::set_false(argHash);
                                    }
                                }
                            }
                        }
                    });
                }
                return true; });
        return result;
    }
    Function * InferTypes::lockedNameGenericOrigin(const string & name, const MatchingFunctions & functions) const {
        if (name.compare(0, 4, "__::") != 0) return nullptr;
        auto funcName = name.substr(4);
        if (funcName.find('`') == string::npos) return nullptr;
        Function * origin = nullptr;
        auto consider = [&](Function * pFn) -> bool {       // false = not one shared family
            if (!pFn || !pFn->fromGeneric) return false;
            if (origin && origin != pFn->fromGeneric) return false;
            origin = pFn->fromGeneric;
            return true;
        };
        if (!functions.empty()) {                           // ambiguous candidates in hand
            for (auto & pFn : functions) {
                if (!consider(pFn)) return nullptr;
            }
            return origin;
        }
        auto hFuncName = hash64z(funcName.c_str());         // no visibility filter - only fromGeneric is read
        bool conflict = false;
        program->library.foreach([&](Module * mod) -> bool {
            auto itFnList = mod->functionsByName.find(hFuncName);
            if (itFnList) {
                for (auto & pFn : itFnList->second) {
                    if (!consider(pFn)) {
                        conflict = true;
                        return false;
                    }
                }
            }
            return true;
        }, "*");
        return conflict ? nullptr : origin;
    }
    void InferTypes::findMatchingFunctionsAndGenerics(MatchingFunctions &resultFunctions, MatchingFunctions &resultGenerics, const string &name, const vector<TypeDeclPtr> &types, const vector<MakeFieldDeclPtr> &arguments, bool inferBlock) const {
        string moduleName, funcName;
        splitTypeName(name, moduleName, funcName);
        auto inWhichModule = getSearchModule(moduleName);
        for ( auto pFn : findMatchingFunctions(moduleName, inWhichModule, funcName, types, arguments, inferBlock) ) {
            resultFunctions.push_back(pFn);
        }
        auto hFuncName = hash64z(funcName.c_str());
        program->library.foreach ([&](Module *mod) -> bool {
                {   // generics
                    auto itFnList = mod->genericsByName.find(hFuncName);
                    if ( itFnList ) {
                        const bool modVis = isVisibleFunc(inWhichModule, mod);
                        auto & goodFunctions = itFnList->second;
                        for ( auto & pFn : goodFunctions ) {
                            if ( pFn->isTemplate ) continue;
                            const bool funcVis = !pFn->fromGeneric ? modVis
                                              : isVisibleInstanceFunc(inWhichModule, pFn);
                            if ( funcVis ) {
                                if ( canCallPrivate(pFn,inWhichModule,thisModule) ) {
                                    if ( isFunctionCompatible(pFn, types, arguments, true, true) ) {   // infer block here?
                                        resultGenerics.push_back(pFn);
                                    }
                                }
                            }
                        }
                    }
                }
                return true; }, moduleName);
    }
    void InferTypes::findMatchingFunctionsAndGenerics(MatchingFunctions &resultFunctions, MatchingFunctions &resultGenerics, const string &moduleName, Module *inWhichModule, const string &funcName, const vector<TypeDeclPtr> &types, bool inferBlock, bool visCheck) const {
        auto hFuncName = hash64z(funcName.c_str());
        uint64_t argHash = fragile_bit_set::key(getLookupHash(types));
        forEachModuleNaming(moduleName, hFuncName, [&](Module *mod) -> bool {
                { // functions
                    auto itFnList = mod->functionsByName.find(hFuncName);
                    if ( itFnList ) {
                        // Hoist module-level visibility — pFn->module == mod by construction.
                        const bool modVis = visCheck ? isVisibleFunc(inWhichModule, mod) : true;
                        const bool modVisFromThis = thisModule->isVisibleDirectly(mod);
                        auto & goodFunctions = itFnList->second;
                        forEachOverload(mod, hFuncName, goodFunctions, types, [&]( Function * pFn ) {
                            if ( pFn->isTemplate ) return;
                            const bool funcVis = !visCheck ? true
                                              : !pFn->fromGeneric ? modVis
                                              : isVisibleInstanceFunc(inWhichModule, pFn);
                            if ( funcVis ) {
                                if ( !pFn->fromGeneric || modVisFromThis ) {
                                    if ( !visCheck || canCallPrivate(pFn,inWhichModule,thisModule) ) {
                                        auto itLook = program->functionLookup(pFn).find_and_reserve(argHash);    // if found in lookup
                                        if ( *itLook ) {
                                            if ( fragile_bit_set::is_true(*itLook) ) {
                                                resultFunctions.push_back(pFn);
                                            }
                                            return;
                                        }
                                        const auto pendingMark = pendingCandidateCount;
                                        if ( isFunctionCompatible(pFn, types, false, inferBlock) ) {
                                            resultFunctions.push_back(pFn);
                                            *itLook = fragile_bit_set::set_true(argHash);
                                        } else if ( !pendingSince(pendingMark) ) {
                                            *itLook = fragile_bit_set::set_false(argHash);
                                        }
                                    }
                                }
                            }
                        });
                    }
                }
                { // generics
                    auto itFnList = mod->genericsByName.find(hFuncName);
                    if ( itFnList ) {
                        const bool modVis = visCheck ? isVisibleFunc(inWhichModule, mod) : true;
                        auto & goodFunctions = itFnList->second;
                        for ( auto & pFn : goodFunctions ) {
                            if ( pFn->isTemplate ) continue;
                            const bool funcVis = !visCheck ? true
                                              : !pFn->fromGeneric ? modVis
                                              : isVisibleInstanceFunc(inWhichModule, pFn);
                            if ( funcVis ) {
                                if ( !visCheck || canCallPrivate(pFn,inWhichModule,thisModule) ) {
                                    auto itLook = program->functionLookup(pFn).find_and_reserve(argHash);    // if found in lookup
                                    if ( *itLook ) {
                                        if ( fragile_bit_set::is_true(*itLook) ) {
                                            resultGenerics.push_back(pFn);
                                        }
                                        continue;
                                    }
                                    const auto pendingMark = pendingCandidateCount;
                                    if ( isFunctionCompatible(pFn, types, true, true) ) {   // infer block here?
                                        resultGenerics.push_back(pFn);
                                        *itLook = fragile_bit_set::set_true(argHash);
                                    } else if ( !pendingSince(pendingMark) ) {
                                        *itLook = fragile_bit_set::set_false(argHash);
                                    }
                                }
                            }
                        }
                    }
                }
                return true; });
    }
    static bool takesTypeItself(const TypeDecl *param, const TypeDecl *type, bool anyType) {
        if (param->baseType == Type::option) {
            for (auto arm : param->argTypes) {
                if (takesTypeItself(arm, type, anyType)) return true;
                if (arm->isStructure() && type->isStructure() && arm->structType->isCompatibleCast(*type->structType)) return false;
            }
            return false;
        }
        if (param->baseType == Type::tStructure) return param->structType == type->structType;
        if (param->isAutoOrAlias() && !param->isPointer()) return anyType;
        return param->baseType == type->baseType;
    }
    bool InferTypes::isOwnGeneric(const Function *fn, const TypeDecl *type, bool anyType) {
        return isUserFunction(fn) && takesTypeItself(fn->arguments[0]->type, type, anyType);
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#struct-home-lookup
    void InferTypes::addHomeFunctions(MatchingFunctions &functions, MatchingFunctions *generics, const string &funcName, const vector<TypeDeclPtr> &types, bool inferBlock) const {
        if (types.empty()) return;
        const Structure *argStruct = devirt::classOf(types[0]);
        const bool ancestorsToo = funcName == "finalize" && types[0]->isPointer();
        for (auto st = argStruct; st; st = ancestorsToo ? st->parent : nullptr) {
            const auto takesStruct = [&](const Function *fn) { return devirt::classOf(fn->arguments[0]->type) == st; };
            if (any_of(functions.begin(), functions.end(), takesStruct)) {
                if (ancestorsToo) functions.erase(remove_if(functions.begin(), functions.end(), [&](const Function *fn) { return !takesStruct(fn); }), functions.end());
                return;
            }
            if (!st->module || st->module == thisModule) continue;
            MatchingFunctions found, foundGenerics, homeFunctions;
            findMatchingFunctionsAndGenerics(found, foundGenerics, "*", st->module, funcName, types, inferBlock, true);
            const auto isHomeCandidate = [&](const Function *fn) {
                return fn->module == st->module && !fn->generated && fn->arguments.size() == types.size();
            };
            copy_if(found.begin(), found.end(), back_inserter(homeFunctions), [&](const Function *fn) { return isHomeCandidate(fn) && takesStruct(fn); });
            const auto takesArgument = [&](const Function *fn) { return takesTypeItself(fn->arguments[0]->type, types[0], true); };
            if (generics && st == argStruct && none_of(generics->begin(), generics->end(), takesArgument)) {
                MatchingFunctions homeGenerics;
                copy_if(foundGenerics.begin(), foundGenerics.end(), back_inserter(homeGenerics), [&](const Function *fn) { return isHomeCandidate(fn) && takesArgument(fn); });
                if (!homeGenerics.empty()) *generics = das::move(homeGenerics);
            }
            if (!homeFunctions.empty()) {
                functions = das::move(homeFunctions);
                return;
            }
        }
    }
    void InferTypes::findMatchingFunctionsAndGenerics(MatchingFunctions &resultFunctions, MatchingFunctions &resultGenerics, const string &name, const vector<TypeDeclPtr> &types, bool inferBlock, bool visCheck) const {
        string moduleName, funcName;
        splitTypeName(name, moduleName, funcName);
        const bool isUnderscoreScoped = moduleName == "_";
        auto inWhichModule = getSearchModule(moduleName);
        findMatchingFunctionsAndGenerics(resultFunctions, resultGenerics, moduleName, inWhichModule, funcName, types, inferBlock, visCheck);
        if (isUnderscoreScoped && hasBuiltinForm(funcName)) {
            addHomeFunctions(resultFunctions, &resultGenerics, funcName, types, inferBlock);
            const bool isFinalize = funcName == "finalize";
            const size_t arity = isFinalize ? 1 : 2;
            if (types.size() == arity && types[0]->isStructure()) preferOwnGeneric(resultFunctions, resultGenerics, types[0], !isFinalize || !types[0]->isClass());
        }
    }
    MatchingFunctions InferTypes::findStructFunc(const string &funcName, const vector<TypeDeclPtr> &types) const {
        auto functions = findMatchingFunctions("*", thisModule, funcName, types);
        addHomeFunctions(functions, nullptr, funcName, types, false);
        applyLSP(types, functions);
        return functions;
    }
    MatchingFunctions InferTypes::findDefaultConstructor(const string &sna) const {
        vector<TypeDeclPtr> argDummy;
        return findMatchingFunctions(thisModule->name, thisModule, sna, argDummy); // "__::sna"
    }
    bool InferTypes::hasDefaultUserConstructor(const string &sna) const {
        auto fnlist = findDefaultConstructor(sna);
        for (auto &fn : fnlist) {
            if (fn->arguments.size() == 0) {
                return true;
            } else {
                bool allDefault = true;
                for (auto &arg : fn->arguments) {
                    if (!arg->init) {
                        allDefault = false;
                        break;
                    }
                }
                if (allDefault) {
                    return true;
                }
            }
        }
        return false;
    }
    bool InferTypes::verifyAnyFunc(const MatchingFunctions &fnList, const LineInfo &at) const {
        int genCount = 0;
        int customCount = 0;
        for (auto &fn : fnList) {
            if (!fn->generated) {
                customCount++;
            } else {
                genCount++;
            }
        }
        if (customCount && genCount) {
            if (verbose) {
                string candidates = program->describeCandidates(fnList);
                error("both generated and custom '" + fnList.front()->name + "' functions exist for " + describeFunction(fnList.front()), candidates, "",
                      at, CompilationError::ambiguous_function);
            } else {
                error("both generated and custom '" + fnList.front()->name + "' functions exist", "", "",
                      at, CompilationError::ambiguous_function);
            }
            return false;
        } else if (customCount > 1) {
            if (verbose) {
                string candidates = program->describeCandidates(fnList);
                error("too many custom '" + fnList.front()->name + "' functions exist for " + describeFunction(fnList.front()), candidates, "",
                      at, CompilationError::ambiguous_function);
            } else {
                error("too many custom '" + fnList.front()->name + "' functions exist", "", "",
                      at, CompilationError::ambiguous_function);
            }
            return false;
        } else {
            return true;
        }
    }
    static void keepOwnFunctions(MatchingFunctions &functions, const Structure *st) {
        functions.erase(remove_if(functions.begin(), functions.end(), [&](const Function *fn) {
            return devirt::classOf(fn->arguments[0]->type) != st;
        }), functions.end());
    }
    MatchingFunctions InferTypes::getCloneFunc(const TypeDeclPtr &left, const TypeDeclPtr &right) const {
        auto functions = findStructFunc("clone", {left, right});
        if (left->isStructure()) keepOwnFunctions(functions, left->structType);
        return functions;
    }
    MatchingFunctions InferTypes::getAssignFunc(const string &opName, const TypeDeclPtr &left, const TypeDeclPtr &right, MatchingFunctions &generics) const {
        auto leftRef = new TypeDecl(*left);
        leftRef->ref = true;
        leftRef->constant = false;
        vector<TypeDeclPtr> argDummy = {leftRef, right};
        MatchingFunctions fns;
        findMatchingFunctionsAndGenerics(fns, generics, "_::" + opName, argDummy, false, true);
        applyLSP(argDummy, fns);
        return fns;
    }
    FunctionPtr InferTypes::mostSpecialized(MatchingFunctions generics, const string &opName, const TypeDeclPtr &left, const TypeDeclPtr &right, const LineInfo &at) const {
        if (generics.size() == 1) return generics.front();
        auto leftRef = new TypeDecl(*left);
        leftRef->ref = true;
        leftRef->constant = false;
        auto probe = new ExprLooksLikeCall(at, "_::" + opName);
        auto leftProbe = new ExprConstInt(at, 0);
        leftProbe->type = leftRef;
        auto rightProbe = new ExprConstInt(at, 0);
        rightProbe->type = right;
        probe->arguments.push_back(leftProbe);
        probe->arguments.push_back(rightProbe);
        das_stable_sort(generics.data(), generics.data() + generics.size(), [&](const FunctionPtr &f1, const FunctionPtr &f2) { return copmareFunctionSpecialization(f1, f2, probe); });
        const bool oneWins = copmareFunctionSpecialization(generics.front(), generics[1], probe);
        probe->arguments.clear();
        gc_free_now(leftProbe);
        gc_free_now(rightProbe);
        gc_free_now(probe);
        return oneWins ? generics.front() : nullptr;
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#assign-chain
    FunctionPtr InferTypes::findOwnAssign(const string &opName, const TypeDeclPtr &left, const TypeDeclPtr &right) const {
        MatchingFunctions generics;
        const auto functions = getAssignFunc(opName, left, right, generics);
        for (auto fn : functions) {
            if (isUserFunction(fn) && devirt::classOf(fn->arguments[0]->type) == left->structType) return fn;
        }
        if (!functions.empty()) return nullptr;
        for (auto fn : generics) {
            if (!isOwnGeneric(fn, left, true)) continue;
            const auto winner = mostSpecialized(generics, opName, left, right, fn->at);
            return winner ? winner : fn;
        }
        return nullptr;
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#assign-chain
    InferTypes::AncestorAssign InferTypes::findAncestorAssign(const string &opName, const TypeDeclPtr &left, const TypeDeclPtr &right) const {
        if (!left->isStructure() || !right->isStructure()) return {};
        auto to = left->structType, from = right->structType;
        AncestorAssign found;
        found.shared = to;
        while (found.shared && !devirt::derivesFrom(from, found.shared)) found.shared = found.shared->parent;
        if (!found.shared || !found.shared->parent) return {};
        bool aboveShared = false;
        for (auto st = to; st; st = st->parent) {
            auto level = new TypeDecl(st);
            level->temporary = left->temporary;
            found.function = findOwnAssign(opName, level, right);
            if (found.function) {
                found.ancestor = st;
                if (!aboveShared) return {};
                const auto &fields = found.shared->fields;
                if (any_of(fields.begin() + st->fields.size(), fields.end(), [](const auto &field) { return field.type->isUnresolvedAnywhere(); })) ++pendingCandidateCount;
                return found;
            }
            aboveShared |= st == found.shared;
        }
        return {};
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#generated-field-access
    bool InferTypes::copiesConstantField(const TypeDeclPtr &type) const {
        if (!type->canCopy()) return false;
        auto plain = new TypeDecl(*type);
        plain->constant = false;
        return !userCloneTakes(plain, plain) && !findAncestorAssign("clone", plain, plain).function && !partHasUserClone(plain, plain);
    }
    bool InferTypes::hasCloneForInit(const TypeDeclPtr &varType, const TypeDeclPtr &initType, const LineInfo &at) const {
        MatchingFunctions generics;
        const auto functions = getAssignFunc("clone", varType, initType, generics);
        if (functions.empty()) return any_of(generics.begin(), generics.end(), isUserFunction) || findAncestorAssign("clone", varType, initType).function;
        return verifyCloneFunc(functions, at);
    }
    bool InferTypes::verifyCloneFunc(const MatchingFunctions &fnList, const LineInfo &at) const {
        return verifyAnyFunc(fnList, at);
    }
    bool InferTypes::verifyUnsafeAssign(const string &opName, const Function *fn, const LineInfo &at, bool isSafe) {
        if (!fn->unsafeOperation || isSafe) return true;
        error("unsafe 'operator " + (opName == "clone" ? ":=" : opName) + "' must be inside the 'unsafe' block", describeFunction(fn), "",
              at, CompilationError::unsafe_function_call);
        return false;
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#assign-chain
    InferTypes::AssignCheck InferTypes::verifyDerivedField(const string &opName, const AncestorAssign &found, const Structure::FieldDeclaration &field, const TypeDeclPtr &right, const LineInfo &at, bool isSafe) {
        const bool isCopy = opName == "=", isMove = opName == "<-", isClone = !isCopy && !isMove;
        const string verb = isCopy ? "copied" : isMove ? "moved" : "cloned";
        const string ownOperator = "operator " + (isClone ? ":=" : opName);
        const string name = "field '" + field.name + "' of " + found.shared->name;
        const auto requireUnsafe = [&](const string &message, CompilationError code) {
            if (isSafe) return AssignCheck::needsUnsafe;
            error(name + message, "", "", at, code);
            return AssignCheck::refused;
        };
        const auto &type = field.type;
        auto from = new TypeDecl(*type);
        from->constant = right->constant || (isClone && type->constant);
        from->temporary |= right->temporary;
        const bool typeAllows = isCopy ? type->canCopy() : isMove ? type->canMove() : type->canClone();
        bool constantAllows = !right->constant || (!isMove && (relaxedPointerConst || type->canCloneFromConst()));
        const bool temporaryAllows = isClone || !from->isTemp(true, false);
        bool canAssign = typeAllows && constantAllows && temporaryAllows;
        bool cloneIsUnsafe = false;
        if (isClone) {
            const auto pendingMark = pendingCandidateCount;
            MatchingFunctions generics;
            auto clones = getAssignFunc("clone", type, from, generics);
            const auto inherited = findAncestorAssign("clone", type, from);
            if (reportedPending(pendingMark, "clone", at)) return AssignCheck::refused;
            if (inherited.function) return verifyDerivedFields("clone", inherited, from, at, isSafe);
            if (clones.empty() && !generics.empty()) {
                const auto winner = mostSpecialized(generics, "clone", type, from, at);
                clones = winner ? MatchingFunctions{winner} : generics;
            }
            const bool hasClone = any_of(clones.begin(), clones.end(), isUserFunction);
            constantAllows &= hasClone || !type->constant || type->canCloneFromConst() || copiesConstantField(type);
            if (reportedPending(pendingMark, "clone", at)) return AssignCheck::refused;
            canAssign = hasClone || (typeAllows && constantAllows);
            cloneIsUnsafe = any_of(clones.begin(), clones.end(), [](const Function *fn) { return fn->unsafeOperation; });
        }
        if (!canAssign) {
            error(name + " can't be " + verb + (!typeAllows ? "" : constantAllows ? " from a temporary value" : " from a constant value"),
                  "'" + ownOperator + "' of " + found.ancestor->name + " covers only the fields of " + found.ancestor->name,
                  "write an '" + ownOperator + "' for " + found.shared->name, at,
                  !typeAllows ? (isClone ? CompilationError::cant_clone_type : CompilationError::cant_type)
                              : isCopy ? CompilationError::cant_copy : isMove ? CompilationError::cant_move : CompilationError::cant_clone);
            return AssignCheck::refused;
        }
        if (cloneIsUnsafe) return requireUnsafe(" can't be cloned without unsafe, its '" + ownOperator + "' is unsafe", CompilationError::unsafe_function_call);
        if (!isClone && type->hasClasses()) return requireUnsafe(" is or contains a class, and it can't be " + verb + " without unsafe", CompilationError::unsafe_class);
        if (isMove && strictSmartPointers && type->needInScope()) return requireUnsafe(" has smart pointers, and it can't be moved without unsafe", CompilationError::unsafe_smart_pointer);
        return AssignCheck::allowed;
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#assign-chain
    InferTypes::AssignCheck InferTypes::verifyDerivedFields(const string &opName, const AncestorAssign &found, const TypeDeclPtr &right, const LineInfo &at, bool isSafe) {
        if (!verifyUnsafeAssign(opName, found.function, at, isSafe)) return AssignCheck::refused;
        auto result = found.function->unsafeOperation ? AssignCheck::needsUnsafe : AssignCheck::allowed;
        const auto &fields = found.shared->fields;
        for (size_t fi = found.ancestor->fields.size(), fis = fields.size(); fi != fis; ++fi) {
            if (fields[fi].classMethod) continue;
            const auto check = verifyDerivedField(opName, found, fields[fi], right, at, isSafe);
            if (check == AssignCheck::refused) return check;
            if (check == AssignCheck::needsUnsafe) result = check;
        }
        return result;
    }
    static const char *operatorRunBy(const string &name) {
        if (name == "clone" || name == "clone`derived" || name == "clone_dim") return ":=";
        if (name == "=" || name == "copy`derived") return "=";
        if (name == "<-" || name == "move`derived") return "<-";
        return initHelperOperator(name);
    }
    static bool isGeneratedAssign(const Function *fn) {
        return fn->generated && !fn->getOrigin() && operatorRunBy(fn->name);
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#unsafe-clone
    static bool takesUnsafeMark(const Function *fn) {
        if (fn->lambda || fn->generator || fn->localFunction) return false;
        const auto origin = fn->getOrigin();
        return isGeneratedAssign(fn) || (origin && !origin->unsafeOperation);
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#unsafe-clone
    static bool ownUnsafeAnswers(const Function *fn) {
        const auto origin = fn->getOrigin();
        return !isGeneratedAssign(fn) && !(origin && origin->module->name == "builtin");
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#assign-chain
    ExpressionPtr InferTypes::chainAssignToAncestor(const string &opName, ExprOp2 *expr) {
        const auto &left = expr->left->type;
        const auto &right = expr->right->type;
        if (!left->isStructure() || left->constant) return nullptr;
        const auto pendingMark = pendingCandidateCount;
        const auto found = findAncestorAssign(opName, left, right);
        if (reportedPending(pendingMark, opName, expr->at)) return expr;
        if (!found.function) return nullptr;
        const bool callerAnswers = func && takesUnsafeMark(func);
        const auto check = verifyDerivedFields(opName, found, right, expr->at, callerAnswers || safeExpression(expr));
        if (check == AssignCheck::refused) return expr;
        const string name = (opName == "=" ? "copy" : opName == "<-" ? "move" : "clone") + string("`derived");
        auto to = expr->left;
        auto toType = new TypeDecl(found.shared);
        toType->at = expr->at;
        toType->temporary = left->temporary;
        if (left->structType != found.shared) to = new ExprCast(expr->at, to, toType);
        auto fn = generateDerivedAssign(name, opName, toType, right);
        fn->unsafeOperation = fn->inheritedUnsafe = check == AssignCheck::needsUnsafe;
        if (!program->findFunction(fn->getMangledName())) program->addFunction(fn);
        reportAstChanged();
        auto call = new ExprCall(expr->at, "_::" + name);
        call->genFlags = expr->genFlags;
        call->arguments.push_back(to);
        call->arguments.push_back(expr->right);
        return call;
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#fieldwise-clone
    bool InferTypes::hasUserClone(const TypeDeclPtr &type, const TypeDeclPtr &source) const {
        const auto takes = [&](bool constant, bool temporary) {
            const auto from = new TypeDecl(*type);
            from->constant = constant;
            from->temporary = temporary;
            from->ref = true;
            return userCloneTakes(type, from);
        };
        if (takes(false, false) || takes(true, false)) return true;
        return source->temporary && (takes(false, true) || takes(true, true));
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#clone-of-parts
    bool InferTypes::partHasUserClone(const TypeDeclPtr &type, const TypeDeclPtr &source, SeenParts &seen) const {
        const auto runs = [&](const TypeDeclPtr &part) {
            if (!part || part->isVoid()) return false;
            if (part->isUnresolved()) {
                ++pendingCandidateCount;
                return false;
            }
            const auto &from = part->temporary ? part : source;
            TypeDeclPtr into = part;
            if (type->temporary && !part->temporary) {
                into = new TypeDecl(*part);
                into->temporary = true;
            }
            return hasUserClone(into, from) || partHasUserClone(into, from, seen);
        };
        switch (type->baseType) {
        case Type::tFixedArray:
        case Type::tArray:
            return runs(type->firstType);
        case Type::tTable:
            return runs(type->secondType);
        case Type::tTuple:
        case Type::tVariant:
            return any_of(type->argTypes.begin(), type->argTypes.end(), runs);
        case Type::tStructure: {
            auto &seenStructs = seen[(type->temporary ? 1 : 0) + (source->temporary ? 2 : 0)];
            if (!type->structType || !seenStructs.insert(type->structType).second) return false;
            const auto &fields = type->structType->fields;
            return any_of(fields.begin(), fields.end(), [&](const auto &field) { return !field.classMethod && runs(field.type); });
        }
        default:
            return false;
        }
    }
    bool InferTypes::partHasUserClone(const TypeDeclPtr &type, const TypeDeclPtr &source) const {
        SeenParts seen;
        return partHasUserClone(type, source, seen);
    }
    bool InferTypes::userCloneTakes(const TypeDeclPtr &to, const TypeDeclPtr &from) const {
        MatchingFunctions generics;
        const auto functions = getAssignFunc("clone", to, from, generics);
        return any_of(functions.begin(), functions.end(), isUserFunction) || any_of(generics.begin(), generics.end(), isUserFunction);
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#clone-init
    bool InferTypes::userCloneDecides(const TypeDeclPtr &to, const TypeDeclPtr &from) const {
        const auto target = new TypeDecl(*to);
        target->temporary = false;
        return userCloneTakes(target, from) || hasUserClone(target, from);
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#fieldwise-clone
    FunctionPtr InferTypes::makeFieldwiseClone(const TypeDeclPtr &type, const TypeDeclPtr &source, const LineInfo &at) const {
        const auto fn = type->isTuple() ? makeCloneTuple(at, type, source->constant)
            : type->isVariant() ? makeCloneVariant(at, type, source->constant)
            : makeClone(type->structType);
        fn->arguments[0]->type->temporary = type->temporary;
        const auto &from = fn->arguments[1]->type;
        from->constant = source->constant;
        from->explicitConst = true;
        from->temporary = source->temporary;
        return fn;
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#unsafe-clone
    bool InferTypes::markCallerUnsafe(ExprCall *expr) {
        if (!func || !takesUnsafeMark(func) || (ownUnsafeAnswers(func) && safeExpression(expr))) return false;
        const auto callee = expr->func;
        const auto &name = callee->getWrittenName();
        const bool assigns = (name == "clone" && expr->arguments.size() == 2) || name == "=" || name == "<-";
        if (!assigns && !callee->inheritedUnsafe) return false;
        if (!func->inheritedUnsafe) {
            func->unsafeOperation = func->inheritedUnsafe = true;
            for (auto &fn : thisModule->functions.each()) fn->notInferred();
            forgetInferredDeclarations(program);
            reportAstChanged();
        }
        return true;
    }
    static const char *const inheritedUnsafeReason =
        "it runs an assignment operator of the type, or of a part of it, that is marked [unsafe_operation]";
    static string writtenCalleeName(Function *callee, const string &spelled) {
        return callee->fromGeneric ? callee->getWrittenName() : spelled;
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#unsafe-clone
    void InferTypes::reportUnsafeCall(ExprCall *expr) {
        const auto callee = expr->func;
        const auto name = writtenCalleeName(callee, expr->name);
        string what = "unsafe call '" + name + "'", why;
        if (callee->inheritedUnsafe) {
            why = inheritedUnsafeReason;
            const bool isAssign = name != "clone" || expr->arguments.size() == 2;
            const char *assignOperator = isAssign ? operatorRunBy(callee->getWrittenName()) : nullptr;
            if (assignOperator) what = "unsafe 'operator " + string(assignOperator) + "'";
            else if (expr->generated) what = "unsafe assignment operator";
        }
        error(what + " must be inside the 'unsafe' block", why, "", expr->at, CompilationError::unsafe_function_call);
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#unsafe-function-address
    void InferTypes::reportUnsafeAddr(ExprAddr *expr) {
        const auto callee = expr->func;
        const auto name = writtenCalleeName(callee, expr->target);
        const string why = callee->inheritedUnsafe
            ? inheritedUnsafeReason
            : "the function is marked [unsafe_operation], and a call through its address asks for no 'unsafe'";
        error("unsafe '@@" + name + "' must be inside the 'unsafe' block", why, "", expr->at, CompilationError::unsafe_function_call);
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#unsafe-method-call
    static bool isUnsafeMethod(const Structure *cls, const string &name) {
        const auto method = cls ? cls->findMethodFunction(name) : nullptr;
        return method && method->unsafeOperation;
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#unsafe-method-call
    void InferTypes::reportUnsafeMethodCall(ExprInvoke *expr) {
        const auto callee = expr->methodField();
        if (!callee || safeExpression(expr) || !isUnsafeMethod(devirt::invokedClass(callee), callee->name)) return;
        error("unsafe call '" + callee->name + "' must be inside the 'unsafe' block",
              "the method, or one it overrides, is marked [unsafe_operation]", "",
              expr->at, CompilationError::unsafe_function_call);
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#unsafe-method-call
    void InferTypes::reportUnsafeMethodField(ExprField *expr) {
        if (expr->value->rtti_isTypeDecl() || safeExpression(expr)) return;
        if (!isUnsafeMethod(devirt::classOf(expr->value->type), expr->name)) return;
        error("unsafe '." + expr->name + "' must be inside the 'unsafe' block",
              "the method is marked [unsafe_operation], and a call through its value asks for no 'unsafe'", "",
              expr->at, CompilationError::unsafe_function_call);
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#unsafe-method-call
    void InferTypes::markUnsafeOverride(Structure *cls, const Structure::FieldDeclaration &decl) {
        const auto method = cls->findMethodFunction(decl.name);
        const auto base = cls->parent ? cls->parent->findField(decl.name) : nullptr;
        if (!method || !base || !base->classMethod) return;
        const auto overridden = cls->parent->findMethodFunction(decl.name);
        if (base->init && !overridden) return;
        const bool baseIsUnsafe = overridden && overridden->unsafeOperation;
        if (method->unsafeOperation == baseIsUnsafe) return;
        if (baseIsUnsafe) {
            method->unsafeOperation = true;
            reportAstChanged();
            return;
        }
        error("method '" + decl.name + "' can't be marked [unsafe_operation], the method it overrides is not",
              "a call through '" + cls->parent->name + "' asks for no 'unsafe'", "",
              method->at, CompilationError::invalid_annotation);
    }
    // src/ast/ARCHITECTURE_INFER.md#assign-operator-lookup
    bool InferTypes::initThroughAssign(const TypeDeclPtr &type, ExpressionPtr &init, bool &viaMove, const LineInfo &at) {
        const string opName = viaMove ? "<-" : "=";
        const auto pendingMark = pendingCandidateCount;
        if (auto viaAssign = promoteInitToAssign(opName, type, init, at)) {
            if (viaAssign != init) viaMove = !type->canCopy();
            init = viaAssign;
            return true;
        }
        return reportedPending(pendingMark, opName, at);
    }
    // src/ast/ARCHITECTURE_INFER.md#assign-operator-lookup
    ExpressionPtr InferTypes::promoteInitToAssign(const string &opName, const TypeDeclPtr &varType, const ExpressionPtr &init, const LineInfo &at) {
        if ( !init->type || init->type->isAutoOrAlias() || init->type->isVoid() || init->type->isExprType() ) return nullptr;
        if ( isPromotedInitCall(init) ) return nullptr;
        if ( init->rtti_isVar() ) {
            auto initVar = static_cast<ExprVar *>(init)->variable;
            if ( initVar && initVar->generated ) return nullptr;
        }
        if ( !namedInLibrary(opName) ) return nullptr;
        MatchingFunctions generics;
        const auto pendingMark = pendingCandidateCount;
        auto fns = getAssignFunc(opName, varType, init->type, generics);
        const auto inherited = findAncestorAssign(opName, varType, init->type);
        if ( pendingSince(pendingMark) ) return nullptr;
        if ( inherited.function ) fns = {inherited.function};
        if ( fns.empty() && generics.empty() ) return nullptr;
        if ( fns.size() > 1 ) return nullptr;
        if ( fns.empty() && generics.size() > 1 ) {
            const auto winner = mostSpecialized(generics, opName, varType, init->type, at);
            if ( !winner ) return nullptr;
            generics = {winner};
        }
        const FunctionPtr &chosen = fns.empty() ? generics.front() : fns.front();
        const bool isSafe = unsafeDepth || (func && takesUnsafeMark(func));
        if ( !verifyUnsafeAssign(opName, chosen, at, isSafe) ) return init;
        if ( inherited.function && verifyDerivedFields(opName, inherited, init->type, at, isSafe)==AssignCheck::refused ) return init;
        reportAstChanged();
        const char * helper = opName == "<-"
            ? (init->type->ref ? "_::move_to_move_ref" : "_::move_to_move")
            : (init->type->ref ? "_::copy_to_move_ref" : "_::copy_to_move");
        auto call = new ExprCall(at, helper);
        call->generated = true;
        call->arguments.push_back(init);
        auto tdecl = new TypeDecl(*varType);
        tdecl->ref = false;
        tdecl->constant = false;
        tdecl->temporary = false;
        call->arguments.push_back(new ExprTypeDecl(at, tdecl));
        return call;
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#finalizer-chain
    MatchingFunctions InferTypes::getFinalizeFunc(const TypeDeclPtr &subexpr) const {
        auto functions = findStructFunc("finalize", {subexpr});
        if (subexpr->isStructure()) keepOwnFunctions(functions, subexpr->structType);
        return functions;
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#own-generic
    void InferTypes::preferOwnGeneric(MatchingFunctions &functions, MatchingFunctions &generics, const TypeDeclPtr &type, bool takeAnyType) {
        const auto isOwn = [&](bool anyType) {
            return [&type, anyType](const Function *fn) { return isOwnGeneric(fn, type, anyType); };
        };
        if (any_of(generics.begin(), generics.end(), isOwn(false))) {
            keepOwnFunctions(functions, type->structType);
        }
        const auto own = isOwn(takeAnyType);
        if (functions.empty() && any_of(generics.begin(), generics.end(), own)) {
            generics.erase(remove_if(generics.begin(), generics.end(), [&](const Function *fn) { return !own(fn); }), generics.end());
        }
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#generic-finalize
    bool InferTypes::hasGenericFinalize(const TypeDeclPtr &type) const {
        const bool isUserStruct = type->isStructure() && !type->structType->isLambda && !type->structType->generated;
        if (!isUserStruct && !type->isTuple() && !type->isVariant() && !type->isPointer()) return false;
        MatchingFunctions functions, generics;
        findMatchingFunctionsAndGenerics(functions, generics, "_::finalize", {type}, false, true);
        const bool anyType = !type->isPointer() && !type->isClass();
        return functions.empty() && any_of(generics.begin(), generics.end(), [&](const Function *fn) {
            return isOwnGeneric(fn, type, anyType);
        });
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#generic-finalize
    bool InferTypes::hasWrittenFinalize(const MatchingFunctions &functions, const TypeDeclPtr &type) const {
        if (functions.empty()) return hasGenericFinalize(type);
        return any_of(functions.begin(), functions.end(), [](const Function *fn) { return !fn->generated; });
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#finalizer-chain
    const Structure *InferTypes::nearestFinalizedAncestor(const Structure *st) const {
        for (auto ancestor = st->parent; ancestor; ancestor = ancestor->parent) {
            const auto ancestorType = new TypeDecl(ancestor);
            if (hasWrittenFinalize(getFinalizeFunc(ancestorType), ancestorType)) return ancestor;
        }
        return nullptr;
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#finalizer-chain
    bool InferTypes::isSafeToFinalize(const TypeDeclPtr &type, const Structure *finalizedAncestor) {
        if (!finalizedAncestor) return type->isSafeToDelete();
        das_set<Structure *> dep = {type->structType};
        return type->structType->isSafeToDelete(dep, finalizedAncestor->fields.size());
    }
    // src/ast/ARCHITECTURE_STRUCT_FUNCTIONS.md#finalizer-chain
    bool InferTypes::verifySafeDelete(ExprDelete *expr, const Structure *finalizedAncestor) {
        const auto &type = expr->subexpr->type;
        if (!strictUnsafeDelete || safeExpression(expr) || isSafeToFinalize(type, finalizedAncestor)) return true;
        error("delete of " + type->describe() + " requires unsafe", "", "",
              expr->at, CompilationError::unsafe_delete);
        return false;
    }
    bool InferTypes::verifyFinalizeFunc(const MatchingFunctions &fnList, const LineInfo &at) const {
        return verifyAnyFunc(fnList, at);
    }
    bool InferTypes::demoteCallArguments(ExprNamedCall *expr, const FunctionPtr &pFn, vector<ExpressionPtr> &newCallArguments) {
        auto pushDefault = [&](size_t index) -> bool {
            DAS_ASSERTF(pFn->arguments[index]->init, "somehow matched function, which does not match. can only skip defaults");
            auto value = expandDefaultArgument(pFn, index, expr->at);
            if (value) newCallArguments.push_back(value);
            return value != nullptr;
        };
        size_t fnArgIndex = 0;
        for (size_t ai = 0, ais = expr->arguments->size(); ai != ais; ++ai) {
            auto &arg = (*expr->arguments)[ai];
            for (;;) {
                DAS_ASSERTF(fnArgIndex < pFn->arguments.size(), "somehow matched function which does not match. not enough args");
                auto &fnArg = pFn->arguments[fnArgIndex];
                if (fnArg->name == arg->name) {
                    break;
                }

                if (fnArgIndex < expr->nonNamedArguments.size()) {
                    newCallArguments.push_back(expr->nonNamedArguments[fnArgIndex]->clone());
                } else if (!pushDefault(fnArgIndex)) {
                    return false;
                }
                fnArgIndex++;
            }
            // honor the named-arg binding sigil (=, <-, :=), consistent with a regular call
            newCallArguments.push_back(demoteNamedArgValue(arg));
            fnArgIndex++;
        }
        for (; fnArgIndex < pFn->arguments.size(); fnArgIndex++) {
            if (!pushDefault(fnArgIndex)) {
                return false;
            }
        }
        return true;
    }
    ExpressionPtr InferTypes::demoteCall(ExprNamedCall *expr, const FunctionPtr &pFn) {
        auto newCall = new ExprCall(expr->at, pFn->name);
        if (!demoteCallArguments(expr, pFn, newCall->arguments)) {
            return expr;
        }
        reportAstChanged();
        return newCall;
    }
    bool InferTypes::isConsumeArgumentFunc(Function *fn) {
        return fn->isBuiltinGenericInstance("consume_argument");
    }
    bool InferTypes::isConsumeArgumentCall(Expression *arg) {
        if (arg->rtti_isCall()) {
            auto argCall = (ExprCall *)arg;
            if (argCall->func && isConsumeArgumentFunc(argCall->func))
                return true;
        }
        return false;
    }
    string InferTypes::getGenericInstanceName(const Function *fn) const {
        string name;
        if (fn->module) {
            if (fn->module->name == "$") {
                name += "builtin";
            } else {
                name += fn->module->name;
            }
        }
        name += "`";
        auto fCh = fn->name[0];
        if (!(isalnum(fCh) || fCh == '_' || fCh == '`')) {
            name += "`operator";
        }
        name += fn->name;
        string newName;
        newName.reserve(fn->name.length());
        for (auto &ch : name) {
            if (isalnum(ch) || ch == '_' || ch == '`') {
                newName.append(1, ch);
            } else {
                switch (ch) {
                case '=':
                    newName += "`eq";
                    break;
                case '+':
                    newName += "`add";
                    break;
                case '-':
                    newName += "`sub";
                    break;
                case '*':
                    newName += "`mul";
                    break;
                case '/':
                    newName += "`div";
                    break;
                case '%':
                    newName += "`mod";
                    break;
                case '<':
                    newName += "`less";
                    break;
                case '>':
                    newName += "`gt";
                    break;
                case '!':
                    newName += "`not";
                    break;
                case '~':
                    newName += "`bnot";
                    break;
                case '&':
                    newName += "`and";
                    break;
                case '|':
                    newName += "`or";
                    break;
                case '^':
                    newName += "`xor";
                    break;
                case '?':
                    newName += "`qmark";
                    break;
                case '@':
                    newName += "`at";
                    break;
                case ':':
                    newName += "`col";
                    break;
                case '.':
                    newName += "`dot";
                    break;
                case '[':
                    newName += "`lsq";
                    break;
                case ']':
                    newName += "`rsq";
                    break;
                default:
                    newName += "_`_";
                    break;
                }
            }
        }
        newName += "`";
        newName += to_string(fn->getMangledNameHash());
        return newName;
    }
    string InferTypes::callCloneName(const string &name) {
        return "__::" + name;
    }
    static bool passesWithoutCast(const TypeDecl &passType, const TypeDecl &paramType) {
        return passType.isSameType(paramType, RefMatters::no, ConstMatters::no, TemporaryMatters::no, AllowSubstitute::no)
            && !TypeDecl::pointerVoidnessDiffers(passType, paramType);
    }
    int InferTypes::argumentDistance(const TypeDecl &argType, const TypeDecl &funType) {
        // tiebreaker: a candidate that exactly matches caller's constness
        // is more specific than one accepting a wider const range.
        return (passesWithoutCast(argType, funType) ? 0 : 100) + (funType.constant != argType.constant ? 1 : 0);
    }
    int InferTypes::computeSubstituteDistance(const vector<TypeDeclPtr> &arguments, const FunctionPtr &fn) {
        int distance = 0;
        for (size_t i = 0, is = arguments.size(); i != is; ++i) {
            distance += argumentDistance(*arguments[i], *fn->arguments[i]->type);
        }
        return distance;
    }
    int InferTypes::computeNamedSubstituteDistance(const vector<MakeFieldDeclPtr> &arguments, const FunctionPtr &fn) {
        int distance = 0;
        for (const auto &arg : arguments) {
            distance += argumentDistance(*namedArgType(arg), *fn->findArgument(arg->name)->type);
        }
        return distance;
    }
    int InferTypes::moreSpecialized(const TypeDeclPtr &t1, const TypeDeclPtr &t2, TypeDeclPtr &passType) const {
        // 0. deal with options
        bool opt1 = t1->baseType == Type::option;
        bool opt2 = t2->baseType == Type::option;
        if (opt1 || opt2) {
            int numS[3] = {0, 0, 0};
            if (opt1 && opt2) {
                for (auto &arg1 : t1->argTypes) {
                    for (auto &arg2 : t2->argTypes) {
                        auto res = moreSpecialized(arg1, arg2, passType);
                        numS[res + 1]++;
                    }
                }
            } else if (opt1) {
                for (auto &arg1 : t1->argTypes) {
                    auto res = moreSpecialized(arg1, t2, passType);
                    numS[res + 1]++;
                }
            } else if (opt2) {
                for (auto &arg2 : t2->argTypes) {
                    auto res = moreSpecialized(t1, arg2, passType);
                    numS[res + 1]++;
                }
            } else {
                DAS_VERIFY(0);
            }
            int total = (numS[0] ? 1 : 0) + (numS[1] ? 1 : 0) + (numS[2] ? 1 : 0);
            if (total == 1) {
                if (numS[0])
                    return -1;
                else if (numS[1])
                    return 0;
                else
                    return 1;
            } else {
                return 0;
            }
        }
        // 1. non auto is more specialized than auto
        bool a1 = t1->isAutoOrAlias();
        bool a2 = t2->isAutoOrAlias();
        if (a1 != a2) { // if one is auto
            return a1 ? -1 : 1;
        }
        // 2. if both non-auto, the one without cast is more specialized
        if (!a1 && !a2) { // if both solid types
            bool s1 = passesWithoutCast(*passType, *t1);
            bool s2 = passesWithoutCast(*passType, *t2);
            if (s1 != s2) {
                return s1 ? 1 : -1;
            } else {
                return 0;
            }
        }
        // at this point we are dealing with 2 auto types
        // 3. one with dim is more specialized, than one without
        //      if both have dim, one with actual value is more specialized, than the other one
        {
            int d1 = t1->baseType==Type::tFixedArray ? t1->fixedDim : 0;
            int d2 = t2->baseType==Type::tFixedArray ? t2->fixedDim : 0;
            if (d1 != d2) {
                if (d1 && d2) {
                    return d1 == TypeDecl::dimAuto ? -1 : 1;
                } else {
                    return d1 ? 1 : -1;
                }
            }
        }
        // 4. the one with base type of auto\alias is less specialized
        //      if both are auto\alias - we assume its the same level of specialization
        bool ba1 = t1->baseType == Type::autoinfer || t1->baseType == Type::alias;
        bool ba2 = t2->baseType == Type::autoinfer || t2->baseType == Type::alias;
        if (ba1 != ba2) {
            return ba1 ? -1 : 1;
        } else if (ba1 && ba2) {
            return 0;
        }
        // 5. if both are typemacros, we need to pick the more specialized one
        if (t1->baseType == Type::typeMacro && t2->baseType == Type::typeMacro) {
            // the one with more arguments wins
            size_t d1 = t1->typeMacroExpr.size();
            size_t d2 = t2->typeMacroExpr.size();
            if (d1 != d2) {
                return d1 < d2 ? -1 : 1;
            }
            // we go through argument, and for the type<...> compare specialization
            bool less = false;
            bool more = false;
            for (size_t d = 0; d != d1; ++d) {
                TypeDeclPtr t1Arg = nullptr, t2Arg = nullptr;
                if (t1->typeMacroExpr[d]->rtti_isTypeDecl()) {
                    t1Arg = static_cast<ExprTypeDecl*>(t1->typeMacroExpr[d])->typeexpr;
                }
                if (t2->typeMacroExpr[d]->rtti_isTypeDecl()) {
                    t2Arg = static_cast<ExprTypeDecl*>(t2->typeMacroExpr[d])->typeexpr;
                }
                if (t1Arg && t2Arg) {
                    // only if both are types, we can compare
                    int cmpr = moreSpecialized(t1Arg, t2Arg, passType);
                    if (cmpr < 0)
                        less = true;
                    else if (cmpr > 0)
                        more = true;
                }
            }
            if (less && more)
                return 0;
            else if (less)
                return -1;
            else if (more)
                return 1;
            else
                return 0;
        }
        // at this point base type is not auto for both, so lets compare the subtypes
        if (!isSameShape(*t1, *passType) || !isSameShape(*t2, *passType)) {
            return 0;
        }
        //    DAS_ASSERT(t1->baseType==passType->baseType && "how did it match otherwise?");
        //    DAS_ASSERT(t2->baseType==passType->baseType && "how did it match otherwise?");

        // if its an array or a pointer, we compare specialization of subtype
        if (t1->baseType == Type::tPointer || t1->baseType == Type::tArray || t1->baseType == Type::tIterator || t1->baseType == Type::tFixedArray) {
            return moreSpecialized(t1->firstType, t2->firstType, passType->firstType);
            // if its a table, we compare both subtypes
        } else if (t1->baseType == Type::tTable) {
            int i1 = moreSpecialized(t1->firstType, t2->firstType, passType->firstType);
            int i2 = moreSpecialized(t1->secondType, t2->secondType, passType->secondType);
            bool less = (i1 < 0) || (i2 < 0);
            bool more = (i1 > 0) || (i2 > 0);
            if (less && more)
                return 0;
            else if (less)
                return -1;
            else if (more)
                return 1;
            else
                return 0;
            // if its a tuple or a variant, we compare all subtypes
        } else if (t1->baseType == Type::tVariant || t1->baseType == Type::tTuple) {
            bool less = false;
            bool more = false;
            DAS_ASSERT(t1->argTypes.size() && passType->argTypes.size() && "how did it match otherwise?");
            DAS_ASSERT(t2->argTypes.size() && passType->argTypes.size() && "how did it match otherwise?");
            for (size_t aI = 0, aIs = t1->argTypes.size(); aI != aIs; ++aI) {
                int cmpr = moreSpecialized(
                    t1->argTypes[aI],
                    t2->argTypes[aI],
                    passType->argTypes[aI]);
                if (cmpr < 0)
                    less = true;
                else if (cmpr > 0)
                    more = true;
            }
            if (less && more)
                return 0;
            else if (less)
                return -1;
            else if (more)
                return 1;
            else
                return 0;
            // if its a block, a function, or a lambda, we compare all subtypes and firstType (result)
        } else if (t1->baseType == Type::tBlock || t1->baseType == Type::tLambda || t1->baseType == Type::tFunction) {
            bool less = false;
            bool more = false;
            int cmpr = moreSpecialized(t1->firstType, t2->firstType, passType->firstType);
            if (cmpr < 0)
                less = true;
            else if (cmpr > 0)
                more = true;
            DAS_ASSERT(t1->argTypes.size() && passType->argTypes.size() && "how did it match otherwise?");
            DAS_ASSERT(t2->argTypes.size() && passType->argTypes.size() && "how did it match otherwise?");
            for (size_t aI = 0, aIs = t1->argTypes.size(); aI != aIs; ++aI) {
                cmpr = moreSpecialized(
                    t1->argTypes[aI],
                    t2->argTypes[aI],
                    passType->argTypes[aI]);
                if (cmpr < 0)
                    less = true;
                else if (cmpr > 0)
                    more = true;
            }
            if (less && more)
                return 0;
            else if (less)
                return -1;
            else if (more)
                return 1;
            else
                return 0;
        }
        return 0;
    }
    bool InferTypes::copmareFunctionSpecialization(const FunctionPtr &f1, const FunctionPtr &f2, ExprLooksLikeCall *expr) const {
        size_t nArgs = expr->arguments.size();
        bool less = false;
        bool more = false;
        for (size_t aI = 0; aI != nArgs; ++aI) {
            const auto &f1A = f1->arguments[aI]->type;
            const auto &f2A = f2->arguments[aI]->type;
            int cmpr = moreSpecialized(f1A, f2A, expr->arguments[aI]->type);
            if (cmpr < 0)
                less = true;
            else if (cmpr > 0)
                more = true;
        }
        if (!more && !less) {
            // if functions are identical, the one with more specialization annotations win
            int spF1 = 0;
            for (auto &ann : f1->annotations) {
                auto fnA = static_cast<FunctionAnnotation*>(ann->annotation);
                if (fnA->isSpecialized())
                    spF1++;
            }
            int spF2 = 0;
            for (auto &ann : f2->annotations) {
                auto fnA = static_cast<FunctionAnnotation*>(ann->annotation);
                if (fnA->isSpecialized())
                    spF2++;
            }
            if (spF1 > spF2)
                more = true;
        }
        if (more && !less) {
            return true;
        } else {
            return false;
        }
    }
    void InferTypes::applyLSP(const vector<TypeDeclPtr> &arguments, MatchingFunctions &functions, const vector<MakeFieldDeclPtr> &named) {
        if (functions.size() <= 1)
            return;
        vector<pair<int, Function *>> fnm;
        for (auto &fn : functions) {
            auto dist = computeSubstituteDistance(arguments, fn) + computeNamedSubstituteDistance(named, fn);
            fnm.push_back(make_pair(dist, fn));
        }
        sort(fnm.begin(), fnm.end(), [&](auto a, auto b) { return a.first < b.first; });
        int count = 1;
        int depth = fnm[0].first;
        while (count < int(fnm.size())) {
            if (fnm[count].first != depth)
                break;
            count++;
        }
        if (count == 1) {
            functions.resize(1);
            functions.front() = fnm[0].second;
        }
    }
    bool InferTypes::inferArguments(vector<TypeDeclPtr> &types, const vector<ExpressionPtr> &arguments) {
        types.reserve(arguments.size());
        for (auto &ar : arguments) {
            if (!ar->type) {
                return false;
            }
            if(ar->type->baseType==Type::tVoid) {
                error("void type is not allowed as argument", "", "", ar->at, CompilationError::invalid_argument_type);
                return false;
            }
            DAS_ASSERT(!ar->type->isExprType() && "if this happens, we are calling infer function call without checking for '[expr]'. do that from where we call up the stack.");
            // if its an auto or an alias
            // we only allow it, if its a block or lambda
            if (ar->type->baseType != Type::tBlock && ar->type->baseType != Type::tLambda && ar->type->baseType != Type::tFunction && ar->type->baseType != Type::tArray && ar->type->baseType != Type::tTable) {
                if (ar->type->isAutoOrAlias()) {
                    return false;
                }
            }
            types.push_back(ar->type);
        }
        return true;
    }

    struct InferDepthGuard {
        InferDepthGuard(int32_t *depth) : depth(depth) { (*depth)++; }
        ~InferDepthGuard() { (*depth)--; }
        int32_t *depth;
    };

    bool InferTypes::trySeedTupleShorthand(ExprLooksLikeCall *expr, bool visCheck) {
        vector<size_t> shorthandIndices;
        for (size_t ai = 0, ais = expr->arguments.size(); ai != ais; ++ai) {
            auto arg = expr->arguments[ai];
            if (!arg || !arg->rtti_isMakeTuple() || !arg->type) continue;
            auto mkt = static_cast<ExprMakeTuple*>(arg);
            if (mkt->shorthandRecordNames.empty() || mkt->recordType) continue;
            if (mkt->type->baseType != Type::tTuple) continue;
            if (mkt->type->argTypes.size() != mkt->shorthandRecordNames.size()) continue;
            if (!mkt->type->argNames.empty()) continue;
            shorthandIndices.push_back(ai);
        }
        if (shorthandIndices.empty()) return false;
        vector<TypeDeclPtr> hypTypes;
        hypTypes.reserve(expr->arguments.size());
        for (auto arg : expr->arguments) hypTypes.push_back(arg ? arg->type : nullptr);
        for (size_t idx : shorthandIndices) {
            auto mkt = static_cast<ExprMakeTuple*>(expr->arguments[idx]);
            auto hyp = new TypeDecl(*mkt->type);
            hyp->argNames = mkt->shorthandRecordNames;
            hypTypes[idx] = hyp;
        }
        MatchingFunctions hypFns, hypGens;
        findMatchingFunctionsAndGenerics(hypFns, hypGens, expr->name, hypTypes, true, visCheck);
        applyLSP(hypTypes, hypFns);
        if (hypFns.size() + hypGens.size() != 1) return false;
        for (size_t idx : shorthandIndices) {
            auto mkt = static_cast<ExprMakeTuple*>(expr->arguments[idx]);
            mkt->recordType = new TypeDecl(*mkt->type);
            mkt->recordType->argNames = mkt->shorthandRecordNames;
            mkt->recordType->ref = false;
            mkt->recordType->constant = false;
        }
        return true;
    }

    // ARCHITECTURE_INFER.md#literal-takes-target-type
    bool InferTypes::holdsUntypedNull(const Expression *value) {
        if (value->rtti_isNullPtr()) {
            auto cptr = static_cast<const ExprConstPtr *>(value);
            return !cptr->isSmartPtr && !cptr->ptrType;
        }
        if (value->rtti_isMakeTuple()) {
            for (auto &element : static_cast<const ExprMakeTuple *>(value)->values) {
                if (holdsUntypedNull(element)) return true;
            }
        }
        return false;
    }
    bool InferTypes::seedNullElement(Expression *value, const TypeDeclPtr &elementType) {
        if (!elementType || elementType->isAutoOrAlias()) return false;
        if (value->rtti_isNullPtr()) {
            auto cptr = static_cast<ExprConstPtr *>(value);
            if (cptr->isSmartPtr || cptr->ptrType) return false;
            if (!elementType->isPointer() || elementType->smartPtr) return false;
            if (!elementType->firstType || elementType->firstType->isVoid()) return false;
            cptr->ptrType = new TypeDecl(*elementType->firstType);
            cptr->type = new TypeDecl(Type::tPointer, cptr->at);
            cptr->type->firstType = new TypeDecl(*cptr->ptrType);
            cptr->type->constant = cptr->type->firstType->constant;
            reportAstChanged();
            return true;
        }
        if (value->rtti_isMakeTuple() && elementType->baseType == Type::tTuple) {
            auto mkTuple = static_cast<ExprMakeTuple *>(value);
            if (mkTuple->values.size() != elementType->argTypes.size()) return false;
            bool seeded = false;
            for (size_t i = 0, is = mkTuple->values.size(); i != is; ++i) {
                seeded |= seedNullElement(mkTuple->values[i], elementType->argTypes[i]);
            }
            return seeded;
        }
        return seedNullLiteralFromTarget(value, elementType) == SeedLiteral::seeded;
    }
    bool InferTypes::seedNullArray(ExprMakeArray *mka, const TypeDeclPtr &elementType) {
        bool seeded = false;
        for (auto &value : mka->values) {
            seeded |= seedNullElement(value, elementType);
        }
        if (seeded) {
            mka->makeType = new TypeDecl(*elementType);
            mka->makeType->ref = false;
            mka->makeType->constant = false;
            mka->constValues = false;
        }
        return seeded;
    }
    // ARCHITECTURE_INFER.md#literal-takes-target-type
    InferTypes::SeedLiteral InferTypes::seedNullLiteralFromTarget(Expression *arg, const TypeDeclPtr &target) {
        if (!arg || !target || target->isAutoOrAlias()) return SeedLiteral::untouched;
        if (arg->rtti_isMakeTuple()) {
            auto mkTuple = static_cast<ExprMakeTuple *>(arg);
            if (target->baseType != Type::tTuple || mkTuple->values.size() != target->argTypes.size()) return SeedLiteral::untouched;
            auto result = SeedLiteral::untouched;
            for (size_t i = 0, is = mkTuple->values.size(); i != is; ++i) {
                if (seedNullLiteralFromTarget(mkTuple->values[i], target->argTypes[i]) == SeedLiteral::seeded) {
                    result = SeedLiteral::seeded;
                }
            }
            return result;
        }
        if (arg->rtti_isMakeArray()) {
            auto mka = static_cast<ExprMakeArray *>(arg);
            if (!mka->gen2 || target->baseType != Type::tFixedArray || !target->firstType) return SeedLiteral::untouched;
            return seedNullArray(mka, target->firstType) ? SeedLiteral::seeded : SeedLiteral::untouched;
        }
        if (!arg->rtti_isCall()) return SeedLiteral::untouched;
        auto call = static_cast<ExprCall *>(arg);
        if (!call->func || call->arguments.size() != 1) return SeedLiteral::untouched;
        auto literal = call->arguments[0];
        if (!literal->rtti_isMakeArray() || literal->rtti_isMakeTuple()) return SeedLiteral::untouched;
        auto mka = static_cast<ExprMakeArray *>(literal);
        if (!mka->gen2 || target->baseType != Type::tArray || !target->firstType) return SeedLiteral::untouched;
        if (!call->func->isBuiltinGenericInstance("to_array_move")) return SeedLiteral::untouched;
        if (!seedNullArray(mka, target->firstType)) return SeedLiteral::untouched;
        call->name = "to_array_move";
        call->func = nullptr;
        call->type = nullptr;
        return SeedLiteral::seeded;
    }

    // ARCHITECTURE_INFER.md#literal-takes-target-type
    InferTypes::SeedLiteral InferTypes::seedAutoLiteralFromTarget(Expression *arg, const TypeDeclPtr &target) {
        if (!arg || !target || target->isAutoOrAlias()) return SeedLiteral::untouched;
        if (!arg->rtti_isMakeTuple() && seedNullLiteralFromTarget(arg, target) == SeedLiteral::seeded) return SeedLiteral::seeded;
        if (arg->rtti_isMakeTuple() && target->baseType == Type::tTuple) {
            auto mkTuple = static_cast<ExprMakeTuple*>(arg);
            if (mkTuple->values.size() != target->argTypes.size()) return SeedLiteral::untouched;
            auto result = SeedLiteral::untouched;
            for (size_t i = 0, is = mkTuple->values.size(); i != is; ++i) {
                if (seedAutoLiteralFromTarget(mkTuple->values[i], target->argTypes[i]) == SeedLiteral::seeded) {
                    result = SeedLiteral::seeded;
                }
            }
            return result;
        }
        if (!arg->type || !arg->type->isAuto()) return SeedLiteral::untouched;
        TypeDeclPtr valueT = target;
        if (target->ref) {
            valueT = new TypeDecl(*target);
            valueT->ref = false;
        }
        if (arg->type->isGoodBlockType() || arg->type->isGoodLambdaType() || arg->type->isGoodFunctionType()) {
            if (!arg->rtti_isMakeBlock()) return SeedLiteral::untouched;
            auto mkBlock = static_cast<ExprMakeBlock*>(arg);
            auto block = static_cast<ExprBlock*>(mkBlock->block);
            auto retT = TypeDecl::inferGenericType(mkBlock->type, valueT, true, true, nullptr);
            if (!retT) return SeedLiteral::mismatch;
            TypeDecl::applyAutoContracts(mkBlock->type, valueT);
            TypeDecl::clone(block->returnType, retT->firstType);
            for (size_t ba = 0, bas = retT->argTypes.size(); ba != bas; ++ba) {
                TypeDecl::clone(block->arguments[ba]->type, retT->argTypes[ba]);
            }
            setBlockCopyMoveFlags(block);
            reportAstChanged();
            return SeedLiteral::seeded;
        } else if (arg->type->isGoodArrayType() || arg->type->isGoodTableType()) {
            if (!arg->rtti_isMakeStruct()) return SeedLiteral::untouched;
            auto mkStruct = static_cast<ExprMakeStruct*>(arg);
            if (!mkStruct->structs.empty()) return SeedLiteral::untouched;
            auto retT = TypeDecl::inferGenericType(mkStruct->type, valueT, true, true, nullptr);
            if (!retT) return SeedLiteral::mismatch;
            TypeDecl::applyAutoContracts(mkStruct->type, valueT);
            mkStruct->makeType = retT;
            reportAstChanged();
            return SeedLiteral::seeded;
        }
        return SeedLiteral::untouched;
    }

    FunctionPtr InferTypes::inferFunctionCall(ExprLooksLikeCall *expr, InferCallError cerr, Function *lookupFunction, bool failOnMissingCtor, bool visCheck, TypeDeclPtr *aliasSubstitution) {
        if ( inferDepth > 1 ) {
            error("infer expression depth exceeded maximum allowed", "", "",
                expr->at, CompilationError::exceeds_expression_recursion);
            return nullptr;
        }
        InferDepthGuard guard(&inferDepth);
        vector<TypeDeclPtr> types;
        if (!inferArguments(types, expr->arguments)) {
            if (func)
                func->notInferred();
            return nullptr;
        }
        MatchingFunctions functions, generics;
        const auto pendingMark = pendingCandidateCount;
        if (!lookupFunction) {
            findMatchingFunctionsAndGenerics(functions, generics, expr->name, types, true, visCheck);
            if (pendingSince(pendingMark)) {
                reportPendingSignature(expr->name, expr->at);
                return nullptr;
            }
            applyLSP(types, functions);
            if (functions.empty() && generics.empty() && trySeedTupleShorthand(expr, visCheck)) {
                reportAstChanged();
                if (func) func->notInferred();
                return nullptr;
            }
            // note: no isMakeBlock recheck here - the parser sets the flag for any piped $ / @ / @@ literal,
            // and @ / @@ are already lowered past ExprMakeBlock by the time the call infers
            if (functions.empty() && generics.empty() && expr->pipedCallArgument && !expr->arguments.empty()) {
                tryPipedCallPadding(expr, types, functions, generics, visCheck);
            }
            // a name locked to a generic-instance family ("__::module`name`hash") can
            // stop matching after its subtree was cloned or re-typed: the genericFunction
            // short-circuit does not survive ExprCall::clone, and lookup by the locked
            // name sees only the flavor-frozen instances - the generic itself is
            // unreachable under that name. fall back to the origin generic so the next
            // pass re-resolves with first-resolution semantics, reusing a sibling or
            // minting the right flavor
            if (generics.empty() && functions.size() != 1) {
                if (auto origin = lockedNameGenericOrigin(expr->name, functions)) {
                    expr->name = origin->module->name.empty() ? origin->name
                               : (origin->module->name + "::" + origin->name);
                    reportAstChanged();
                    if (func) func->notInferred();
                    return nullptr;
                }
            }
        } else {
            functions.push_back(lookupFunction);
        }
        if (functions.size() == 1) {
            auto funcC = functions.back();
            if ( inArgumentInit && funcC==func ) {
                error("recursive call in argument initializer is not allowed", "", "", expr->at, CompilationError::recursion_argument);
                return nullptr;
            }
            if (funcC->result->baseType == Type::autoinfer) {
                waitForResult(funcC);
                if ( cerr != InferCallError::tryOperator ) {
                    error("cannot infer type for function call '" + expr->name + "' with 'auto' return type", "", "", expr->at, CompilationError::invalid_function_result);
                    return nullptr;
                }
            }
            if (funcC->firstArgReturnType) {
                TypeDecl::clone(expr->type, expr->arguments[0]->type);
                expr->type->ref = false;
            } else if (!funcC->result->isAutoOrAlias()) {
                TypeDecl::clone(expr->type, funcC->result);
            } else {
                waitForResult(funcC);
                reportPendingType(expr->name, expr->at);
            }
            // infer FORWARD types
            for (size_t iF = 0, iFs = expr->arguments.size(); iF != iFs; ++iF) {
                if (seedAutoLiteralFromTarget(expr->arguments[iF], funcC->arguments[iF]->type) == SeedLiteral::mismatch) {
                    error("default arguments don't match the function signature of '" + funcC->name + "'", "", "",
                        expr->at, CompilationError::mismatching_function_argument);
                    return nullptr;
                }
            }
            // append default arguments
            if (!expandDefaultArguments(funcC, expr->arguments.size(), funcC->arguments.size(), expr->at, expr->arguments)) {
                expr->type = nullptr;
                return funcC;
            }
            // dereference what needs dereferences
            for (size_t iA = 0, iAs = expr->arguments.size(); iA != iAs; ++iA)
                if (!funcC->arguments[iA]->type->isRef())
                    expr->arguments[iA] = Expression::autoDereference(expr->arguments[iA]);
            // and all good
            return funcC;
        } else if (functions.size() > 1) {
            if (cerr != InferCallError::tryOperator) {
                reportExcess(expr, types, "too many matching functions or generics ", functions, generics);
            }
        } else if (functions.size() == 0) {
            // if there is more than one, we pick more specialized
            if (generics.size() > 1) {
                das_stable_sort(generics.data(), generics.data() + generics.size(), [&](const FunctionPtr &f1, const FunctionPtr &f2) { return copmareFunctionSpecialization(f1, f2, expr); });
                // if one is most specialized, we pick it, otherwise we report all of them
                if (copmareFunctionSpecialization(generics.front(), generics[1], expr)) {
                    generics.resize(1);
                }
            }
            if (generics.size() == 1) {
                auto oneGeneric = generics.back();
                auto genName = getGenericInstanceName(oneGeneric);
                auto instancedFunctions = findMatchingFunctions(program->thisModule->name, thisModule, genName, types, true); // "__::genName"
                // pointer/iterator element variance lets one call match several flavor
                // siblings (a const-element instance accepts a mut-element call).
                // substitute distance separates them - the exact-flavor sibling wins
                applyLSP(types, instancedFunctions);
                if (instancedFunctions.size() > 1) {
                    TextWriter ss;
                    for (auto &instFn : instancedFunctions) {
                        ss << "\t" << describeFunction(instFn) << " in "
                           << (instFn->module->name.empty() ? "this module" : ("'" + instFn->module->name + "'"))
                           << "\n";
                    }
                    error("internal compiler error: multiple instances of '" + genName + "'", ss.str(), "", expr->at, CompilationError::internal_function);
                } else if (instancedFunctions.size() == 1) {
                    expr->name = callCloneName(genName);
                    reportAstChanged();
                } else if (instancedFunctions.size() == 0) {
                    if (!argumentTypesFitInstance(types)) {
                        error("generic '" + oneGeneric->name + "' would be instanced with argument types of more than " + to_string(instanceArgumentTypeNodeLimit) + " type nodes",
                            "a generic that calls itself with a type built from its own argument type makes a larger type on every instance - "
                            "pass a type that does not grow; a large type written out directly fits once it is a field of a structure, which counts as one node", "",
                            expr->at, CompilationError::exceeds_instance_type);
                        return nullptr;
                    }
                    auto clone = oneGeneric->clone();
                    clone->name = genName;
                    clone->fromGeneric = oneGeneric;
                    clone->privateFunction = true;
                    if (func) {
                        clone->inferStack.emplace_back(expr->at, func);
                        clone->inferStack.insert(clone->inferStack.end(), func->inferStack.begin(), func->inferStack.end());
                    }
                    // we build alias map for the generic
                    AliasMap aliases;
                    bool aliasMapUpdated = false;
                    program->updateAliasMapCallback = [&](const TypeDeclPtr &argType, const TypeDeclPtr &passType) {
                        OptionsMap options;
                        TypeDecl::updateAliasMap(argType, passType, aliases, options);
                        aliasMapUpdated = true;
                    };
                    vector<bool> defaultRef(types.size());
                    for (;;) {
                        bool anyFailed = false;
                        auto totalAliases = aliases.size();
                        for (size_t ai = 0, ais = types.size(); ai != ais; ++ai) {
                            auto argType = clone->arguments[ai]->type;
                            auto passType = types[ai];
                            if (argType->isAlias()) {
                                argType = inferPartialAliases(argType, passType, clone, &aliases);
                            }
                            OptionsMap options;
                            if (!isMatchingArgument(clone, argType, passType, true, true, &aliases, &options)) {
                                anyFailed = true;
                                continue;
                            }
                            TypeDecl::updateAliasMap(argType, passType, aliases, options);
                            if (argType->baseType == Type::option) {
                                auto it = options.find(argType);
                                if (it != options.end()) {
                                    defaultRef[ai] = it->second->ref;
                                }
                            } else {
                                defaultRef[ai] = argType->ref;
                            }
                        }
                        if (!anyFailed)
                            break;
                        if (totalAliases == aliases.size()) {
                            break;
                        }
                    }
                    // now, we resolve types given inferred aliases
                    for (size_t sz = 0, szs = types.size(); sz != szs; ++sz) {
                        auto &argT = clone->arguments[sz]->type;
                        auto &passT = types[sz];
                        if (argT->isAlias()) {
                            argT = inferPartialAliases(argT, passT, clone, &aliases);
                        }
                        bool appendHasOptions = false;
                        bool isAutoWto = argT->isAutoWithoutOptions(appendHasOptions);
                        if (isAutoWto || appendHasOptions) {
                            auto resT = TypeDecl::inferGenericType(argT, passT, true, true, nullptr);
                            DAS_ASSERTF(resT, "how? we had this working at findMatchingGenerics");
                            resT->ref = defaultRef[sz];
                            TypeDecl::applyAutoContracts(resT, argT);
                            TypeDecl::applyRefToRef(resT, true);
                            resT->isExplicit = isAutoWto; // this is generic for this type, and this type only
                            argT = resT;
                        } else {
                            TypeDecl::applyRefToRef(argT, true);
                        }
                    }
                    // resolve tail-end types
                    for (size_t ai = types.size(), ais = clone->arguments.size(); ai != ais; ++ai) {
                        auto &arg = clone->arguments[ai];
                        if (arg->type->isAutoOrAlias()) {
                            if (arg->init) {
                                arg->init = arg->init->visit(*this);
                                if (arg->init->type && !arg->init->type->isAutoOrAlias()) {
                                    arg->type = new TypeDecl(*arg->init->type);
                                    if ( !arg->type->at.fileInfo ) arg->type->at = arg->at;
                                    continue;
                                }
                            }
                            auto argT = inferPartialAliases(arg->type, arg->type, clone, &aliases);
                            if ( !argT->isAutoOrAlias() ) {
                                arg->type = argT;
                                if ( !arg->type->at.fileInfo ) arg->type->at = arg->at;
                                continue;
                            }
                            error("unknown type of argument " + clone->arguments[ai]->name + "; can't instance " + describeFunction(oneGeneric), "",
                                  "provide argument type explicitly",
                                  expr->at, CompilationError::lookup_argument_type);
                            program->updateAliasMapCallback = nullptr;
                            return nullptr;
                        }
                    }
                    // clear callback
                    program->updateAliasMapCallback = nullptr;
                    // if we updated alias map (via typemacro), we need to reapply it to the result
                    if (aliasMapUpdated) {
                        for (auto &arg : clone->arguments) {
                            if (arg->type->isAlias()) {
                                arg->type = inferPartialAliases(arg->type, arg->type, clone, &aliases);
                            }
                        }
                        if (clone->result && clone->result->isAlias()) {
                            clone->result = inferPartialAliases(clone->result, clone->result, clone, &aliases);
                        }
                        // now, we go through alias map - and see, which ones are 'lost' ie no longer part of argument or results
                        for (auto it : aliases) {
                            if (!findArgumentOrResultAlias(clone, it.first, false)) {
                                auto localAlias = new ExprAssume(expr->at, it.first, it.second);
                                DAS_ASSERT(clone->body->rtti_isBlock());
                                auto blk = (ExprBlock *)clone->body;
                                blk->list.insert(blk->list.begin(), localAlias);
                            }
                        }
                    }
                    // now we verify if tail end can indeed be fully inferred
                    if (!program->addFunction(clone)) {
                        clone->module = thisModule;
                        auto exf = thisModule->functions.find(clone->getMangledName());
                        clone->module = nullptr;
                        DAS_ASSERTF(exf, "if we can't add, this means there is function with exactly this mangled name");
                        if (exf->fromGeneric != clone->fromGeneric) { // TODO: getOrigin??
                            error("can't instance generic " + describeFunction(clone),
                                  +"\ttrying to instance from module " + clone->fromGeneric->module->name + "\n" + "\texisting instance from module " + exf->fromGeneric->module->name, "",
                                  expr->at, CompilationError::already_declared_function);
                            return nullptr;
                        }
                    } else {
                        instancesNotVisited.insert(clone);
                        // perform generic_apply
                        for (auto &pA : clone->annotations) {
                            if (pA->annotation->rtti_isFunctionAnnotation()) {
                                auto ann = static_cast<FunctionAnnotation*>(pA->annotation);
                                string err;
                                if (!ann->generic_apply(clone, *(program->thisModuleGroup), pA->arguments, err)) {
                                    error("Macro [" + pA->annotation->name + "] failed to generic_apply to a function " + clone->name + "\n",
                                          err, "", clone->at, CompilationError::invalid_annotation_macro);
                                    return nullptr;
                                }
                            }
                        }
                    }
                    expr->name = callCloneName(clone->name);
                    reportAstChanged();
                }
            } else if (generics.size() > 1) {
                if (cerr != InferCallError::tryOperator) {
                    copmareFunctionSpecialization(generics.front(), generics[1], expr);
                    reportExcess(expr, types, "too many matching functions or generics ", functions, generics);
                }
            } else {
                vector<const Module *> homes;
                TypeDeclPtr aliasT = canBeAliasName(expr->name) ? findAlias(expr->name, nullptr, &homes) : nullptr;
                if (aliasT) {
                    if (aliasT->isCtorType()) {
                        program->recordTypeNames(homes);
                        expr->name = das_to_string(aliasT->baseType);
                        if (aliasT->baseType == Type::tBitfield || aliasT->baseType == Type::tBitfield8 ||
                            aliasT->baseType == Type::tBitfield16 || aliasT->baseType == Type::tBitfield64) {
                            if (aliasSubstitution) *aliasSubstitution = aliasT;
                        }
                        reportAstChanged();
                    } else if (aliasT->isStructure()) {
                        if (expr->arguments.size() == 0) {
                            program->recordTypeNames(homes);
                            if (thisModule->isVisibleDirectly(aliasT->structType->module)) {
                                expr->name = aliasT->structType->getMangledName();
                            }
                            bool isPrivate = aliasT->structType->privateStructure;
                            if (isPrivate && aliasT->structType->module != thisModule) {
                                error("can't access private structure " + aliasT->structType->name, "", "",
                                      expr->at, CompilationError::cant_access_private_structure);
                            } else { // if ( !tryMakeStructureCtor (aliasT->structType, true, true) ) {
                                if (failOnMissingCtor) {
                                    error("default constructor " + aliasT->structType->name + " is not visible directly",
                                          "try default<" + expr->name + "> instead", "", expr->at, CompilationError::lookup_function);
                                }
                            }
                        } else {
                            error("can only generate default structure constructor without arguments",
                                  "", "", expr->at, CompilationError::invalid_function_argument_count);
                        }
                    } else if (aliasT->isDistinct()) {
                        // Foo(expr) distinct construction - rewritten in visit(ExprCall); stay silent here
                    } else {
                        const char * missingMsg = expr->pipedCallArgument
                            ? "no matching functions or generics (the last argument is a piped block; no overload accepts it even after padding defaults): "
                            : "no matching functions or generics: ";
                        if (cerr == InferCallError::operatorOp2) {
                            if (!reportOp2Errors(expr)) {
                                reportMissing(expr, types, missingMsg, true);
                            }
                        } else if (cerr != InferCallError::tryOperator && cerr != InferCallError::operatorOp2Borrow) {
                            reportMissing(expr, types, missingMsg, true);
                        }
                    }
                } else {
                    const char * missingMsg = expr->pipedCallArgument
                        ? "no matching functions or generics (the last argument is a piped block; no overload accepts it even after padding defaults): "
                        : "no matching functions or generics: ";
                    if (cerr == InferCallError::operatorOp2) {
                        if (!reportOp2Errors(expr)) {
                            reportMissing(expr, types, missingMsg, true);
                        }
                    } else if (cerr != InferCallError::tryOperator && cerr != InferCallError::operatorOp2Borrow) {
                        reportMissing(expr, types, missingMsg, true);
                    }
                }
            }
        }
        return nullptr;
    }
    ExpressionPtr InferTypes::inferGenericOperator3(const string &opN, const LineInfo &expr_at, ExpressionPtr arg0, ExpressionPtr arg1, ExpressionPtr arg2, InferCallError err) {
        auto opName = "_::" + opN;
        auto tempCall = new ExprLooksLikeCall(expr_at, opName);
        tempCall->arguments.push_back(arg0);
        if (arg1)
            tempCall->arguments.push_back(arg1);
        if (arg2)
            tempCall->arguments.push_back(arg2);
        auto ffunc = inferFunctionCall(tempCall, err);
        if (opName != tempCall->name) { // this happens when the operator gets instanced
            reportAstChanged();
            auto opCall = new ExprCall(expr_at, tempCall->name);
            opCall->arguments = das::move(tempCall->arguments);
            return opCall;
        } else if (ffunc) { // function found
            reportAstChanged();
            auto opCall = new ExprCall(expr_at, opN);
            opCall->arguments = das::move(tempCall->arguments);
            return opCall;
        } else {
            gc_free_now(tempCall);
            return nullptr;
        }
    }
    ExpressionPtr InferTypes::inferGenericOperator(const string &opN, const LineInfo &expr_at, ExpressionPtr arg0, ExpressionPtr arg1, InferCallError err) {
        if ( arg0->type && arg0->type->isExprType() ) return nullptr;
        if ( arg1 && arg1->type && arg1->type->isExprType() ) return nullptr;
        auto opName = "_::" + opN;
        auto tempCall = new ExprLooksLikeCall(expr_at, opName);
        tempCall->arguments.push_back(arg0);
        if (arg1)
            tempCall->arguments.push_back(arg1);
        auto ffunc = inferFunctionCall(tempCall, err);
        if (opName != tempCall->name) { // this happens when the operator gets instanced
            reportAstChanged();
            auto opCall = new ExprCall(expr_at, tempCall->name);
            opCall->arguments = das::move(tempCall->arguments);
            return opCall;
        } else if (ffunc) { // function found
            reportAstChanged();
            auto opCall = new ExprCall(expr_at, opN);
            opCall->arguments = das::move(tempCall->arguments);
            return opCall;
        } else {
            gc_free_now(tempCall);
            return nullptr;
        }
    }
    ExpressionPtr InferTypes::inferGenericOperatorWithName(const string &opN, const LineInfo &expr_at, ExpressionPtr arg0, const string &arg1, InferCallError err) {
        auto conststring = new TypeDecl(Type::tString, expr_at);
        conststring->constant = true;
        auto fieldName = new ExprConstString(expr_at, arg1);
        fieldName->type = conststring;
        auto opE = inferGenericOperator(opN, expr_at, arg0, fieldName, err);
        if (!opE) {
            gc_free_now(fieldName);
            gc_free_now(conststring);
        }
        return opE;
    }
    // src/ast/ARCHITECTURE_INFER.md#pending-signature
    ExpressionPtr InferTypes::inferNamedThenByNameOperator(const string &namedOpN, const string &byNameOpN, const LineInfo &expr_at, ExpressionPtr arg0, const string &name) {
        const auto pendingMark = pendingCandidateCount;
        if (auto opE = inferGenericOperator(namedOpN, expr_at, arg0, nullptr)) return opE;
        if (pendingSince(pendingMark)) return nullptr;
        return inferGenericOperatorWithName(byNameOpN, expr_at, arg0, name);
    }
    ScopedName InferTypes::findScopedName(const string &name) const {
        auto lastOf = [](const vector<uint32_t> *at) { return at ? int64_t(at->back()) : int64_t(-1); };
        const int64_t assumeAt = lastOf(assume.positions(name));
        const int64_t localAt = lastOf(local.positions(name));
        ScopedName found;
        for (size_t depth = blocks.size();; --depth) {
            const int64_t firstAssume = depth ? int64_t(blockFirstAssume[depth - 1]) : 0;
            const int64_t firstLocal = depth ? int64_t(blockFirstLocal[depth - 1]) : 0;
            if (assumeAt >= firstAssume) {
                found.assumed = &assume[assumeAt];
                return found;
            }
            if (localAt >= firstLocal) {
                found.variable = local[localAt];
                return found;
            }
            if (!depth)
                return found;
            auto block = blocks[depth - 1];
            for (size_t index = 0; index != block->arguments.size(); ++index) {
                auto &arg = block->arguments[index];
                if (arg->name == name || arg->aka == name) {
                    found.variable = arg;
                    found.block = block;
                    found.argumentIndex = int(index);
                    return found;
                }
            }
        }
    }
    Variable *InferTypes::findMatchingBlockOrLambdaVariable(const string &name) {
        if (auto var = findScopedName(name).variable) {
            return var;
        }
        // function argument
        if (func) {
            for (auto &arg : func->arguments) {
                if (arg->name == name || arg->aka == name) {
                    return arg;
                }
            }
        }
        // static class method accessing static variables
        if (func && func->isStaticClassMethod) {
            if (auto var = findStaticClassVariable(func->classParent, name)) {
                return var;
            }
        }
        // global
        auto vars = findMatchingVar(name, false);
        if (vars.size() == 1) {
            auto var = vars.back();
            return var;
        }
        // and nada
        return nullptr;
    }
}
