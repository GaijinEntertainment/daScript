#pragma once

#include "daScript/ast/ast.h"
#include "daScript/ast/ast_generate.h"
#include "daScript/ast/ast_visitor.h"
#include "ast_folding.h"

namespace das {

    // todo: check for eastl and look for better container
    typedef vector<Function *> MatchingFunctions;

    enum class TypeNodeWalk { match, stop, descend };

    template <typename Pred>
    bool anyTypeNode ( const TypeDecl * type, Pred && pred ) {
        switch ( pred(type) ) {
            case TypeNodeWalk::match:   return true;
            case TypeNodeWalk::stop:    return false;
            case TypeNodeWalk::descend: break;
        }
        if ( type->firstType && anyTypeNode(type->firstType, pred) ) return true;
        if ( type->secondType && anyTypeNode(type->secondType, pred) ) return true;
        for ( auto & argType : type->argTypes ) {
            if ( anyTypeNode(argType, pred) ) return true;
        }
        return false;
    }

    template <typename T, typename Keys>
    class NamedStack {
    public:
        size_t size() const { return entries.size(); }
        auto begin() const { return entries.begin(); }
        auto end() const { return entries.end(); }
        const T & operator [] ( size_t at ) const { return entries[at]; }
        const T & back() const { return entries.back(); }
        void push_back ( T entry ) {
            auto at = uint32_t(entries.size());
            Keys::forEach(entry, [&]( const string & key ) { byKey[key].push_back(at); });
            entries.push_back(das::move(entry));
        }
        void pop_back() {
            auto at = uint32_t(entries.size() - 1);
            Keys::forEach(entries.back(), [&]( const string & key ) {
                auto it = byKey.find(key);
                if ( it==byKey.end() || it->second.back()!=at ) return;
                it->second.pop_back();
                if ( it->second.empty() ) byKey.erase(it);
            });
            entries.pop_back();
        }
        void resize ( size_t n ) {
            while ( entries.size()>n ) pop_back();
        }
        const vector<uint32_t> * positions ( const string & key ) const {
            auto it = byKey.find(key);
            return it!=byKey.end() ? &it->second : nullptr;
        }
        const T * findFirst ( const string & key ) const {
            auto at = positions(key);
            return at ? &entries[at->front()] : nullptr;
        }
        const T * findLast ( const string & key ) const {
            auto at = positions(key);
            return at ? &entries[at->back()] : nullptr;
        }
        template <typename TT>
        void forEachNamed ( const string & key, TT && fn ) const {
            if ( auto at = positions(key) ) {
                for ( auto i : *at ) fn(entries[i]);
            }
        }
    protected:
        vector<T>                                   entries;
        das_hash_map<string, vector<uint32_t>>      byKey;
    };

    struct VariableKeys {
        template <typename TT>
        static void forEach ( const VariablePtr & var, TT && fn ) {
            fn(var->name);
            if ( !var->aka.empty() && var->aka!=var->name ) fn(var->aka);
        }
    };

    class LocalScope {
    public:
        size_t size() const { return vars.size(); }
        auto begin() const { return vars.begin(); }
        auto end() const { return vars.end(); }
        void push_back ( const VariablePtr & var ) {
            vars.push_back(var);
            indexAliases(uint32_t(vars.size() - 1));
        }
        void typed ( Variable * var ) {
            auto at = vars.positions(var->name);
            if ( at && vars[at->back()]==var ) indexAliases(at->back());
        }
        void resize ( size_t n ) {
            while ( vars.size()>n ) {
                auto at = uint32_t(vars.size() - 1);
                forEachAlias(vars.back()->type, [&]( const string & name ) { removeAt(byAlias, name, at); });
                vars.pop_back();
            }
        }
        template <typename TT>
        TypeDecl * findAliasLast ( const string & name, TT && find ) const {
            auto named = byAlias.find(name);
            if ( named==byAlias.end() ) return nullptr;
            for ( auto it = named->second.rbegin(); it!=named->second.rend(); ++it ) {
                if ( *it>=vars.size() ) continue;
                if ( auto t = find(vars[*it]) ) return t;
            }
            return nullptr;
        }
        const VariablePtr & operator [] ( size_t at ) const { return vars[at]; }
        const vector<uint32_t> * positions ( const string & name ) const { return vars.positions(name); }
        Variable * findLast ( const string & name ) const {
            auto var = vars.findLast(name);
            return var ? *var : nullptr;
        }
        Variable * findFirst ( const string & name ) const {
            auto var = vars.findFirst(name);
            return var ? *var : nullptr;
        }
        Variable * findFirstNamed ( const string & name ) const {
            if ( auto at = vars.positions(name) ) {
                for ( auto i : *at ) {
                    if ( vars[i]->name==name ) return vars[i];
                }
            }
            return nullptr;
        }
        template <typename TT>
        void forEachNamed ( const string & name, TT && fn ) const {
            vars.forEachNamed(name, [&]( const VariablePtr & var ) {
                if ( var->name==name ) fn(var);
            });
        }
        bool contains ( Variable * var ) const {
            auto at = vars.positions(var->name);
            return at && any_of(at->begin(), at->end(), [&]( uint32_t i ) { return vars[i]==var; });
        }
    protected:
        static void removeAt ( das_hash_map<string, vector<uint32_t>> & index, const string & key, uint32_t at ) {
            auto it = index.find(key);
            if ( it==index.end() ) return;
            auto pos = lower_bound(it->second.begin(), it->second.end(), at);
            if ( pos==it->second.end() || *pos!=at ) return;
            it->second.erase(pos);
            if ( it->second.empty() ) index.erase(it);
        }
        NamedStack<VariablePtr, VariableKeys>       vars;
        das_hash_map<string, vector<uint32_t>>      byAlias;
        template <typename TT>
        static void forEachAlias ( const TypeDecl * type, TT && fn ) {
            if ( !type ) return;
            if ( !type->alias.empty() ) fn(type->alias);
            forEachAlias(type->firstType, fn);
            forEachAlias(type->secondType, fn);
            for ( auto & arg : type->argTypes ) forEachAlias(arg, fn);
        }
        void indexAliases ( uint32_t at ) {
            auto & type = vars[at]->type;
            if ( !type || !type->computeAliasCache() ) return;
            forEachAlias(type, [&]( const string & name ) {
                auto & positions = byAlias[name];
                auto pos = lower_bound(positions.begin(), positions.end(), at);
                if ( pos==positions.end() || *pos!=at ) positions.insert(pos, at);
            });
        }
    };

    struct AssumeEntry {
        ExprAssume *            expr;
        das_hash_set<string>    vars;   // ExprVar names referenced in subexpr
    };

    struct AssumeKeys {
        template <typename TT>
        static void forEach ( const AssumeEntry & entry, TT && fn ) { fn(entry.expr->alias); }
    };

    using AssumeScope = NamedStack<AssumeEntry, AssumeKeys>;

    struct ScopedName {
        const AssumeEntry * assumed = nullptr;
        Variable * variable = nullptr;
        ExprBlock * block = nullptr;
        int argumentIndex = -1;
    };

    struct BlockLets {
        size_t                                      size = 0;
        das_hash_map<string, vector<Variable *>>    byName;
    };

    class OverloadIndex {
    public:
        static constexpr size_t minIndexed = 16;
        template <typename TT>
        void forEachCandidate ( const vector<Function *> & overloads, const vector<TypeDeclPtr> & types, TT && fn ) {
            update(overloads);
            vector<uint32_t> candidates;
            for ( auto & [argIndex, positions] : byArgument ) {
                auto passType = argIndex<types.size() ? types[argIndex] : nullptr;
                if ( !passType || !isResolved(passType) || (passType->baseType==Type::tStructure && !passType->structType) ) {
                    candidates.insert(candidates.end(), positions.begin(), positions.end());
                    continue;
                }
                if ( passType->baseType!=Type::tStructure ) {
                    auto it = keyed.find(key(argIndex, keyOf(passType)));
                    if ( it!=keyed.end() ) candidates.insert(candidates.end(), it->second.begin(), it->second.end());
                    continue;
                }
                for ( auto st = passType->structType; st; st = st->parent ) {
                    auto it = keyed.find(key(argIndex, uint64_t(uintptr_t(st))));
                    if ( it!=keyed.end() ) candidates.insert(candidates.end(), it->second.begin(), it->second.end());
                }
            }
            if ( candidates.empty() ) {
                for ( auto at : unkeyed ) fn(overloads[at]);
                return;
            }
            candidates.insert(candidates.end(), unkeyed.begin(), unkeyed.end());
            sort(candidates.begin(), candidates.end());
            for ( auto at : candidates ) fn(overloads[at]);
        }
        static bool isKnown ( const TypeDecl * passType );
        static bool mayPass ( const TypeDecl * passType, const TypeDecl * argType );
    protected:
        static constexpr uint32_t maxKeyedArgument = 64;
        static uint64_t key ( uint32_t argIndex, uint64_t typeKey ) { return typeKey * maxKeyedArgument + argIndex; }
        static uint64_t keyOf ( const TypeDecl * type );
        static bool isResolved ( const TypeDecl * type ) { return !type->isAutoOrAlias() && !type->isAliasOrExpr(); }
        void update ( const vector<Function *> & overloads ) {
            if ( overloads.size()<indexed || (indexed && overloads[indexed-1]!=lastIndexed) ) {
                indexed = 0;
                unkeyed.clear();
                keyed.clear();
                byArgument.clear();
            }
            for ( ; indexed<overloads.size(); ++indexed ) {
                auto pFn = overloads[indexed];
                uint32_t keyArgument = maxKeyedArgument;
                uint64_t typeKey = 0;
                bool resolved = true;
                for ( uint32_t ai=0, ais=uint32_t(pFn->arguments.size()); ai!=ais && resolved; ++ai ) {
                    auto argType = pFn->arguments[ai]->type;
                    resolved = isResolved(argType);
                    if ( keyArgument==maxKeyedArgument && ai<maxKeyedArgument ) {
                        if ( auto k = keyOf(argType) ) {
                            keyArgument = ai;
                            typeKey = k;
                        }
                    }
                }
                if ( !resolved || keyArgument==maxKeyedArgument ) {
                    unkeyed.push_back(uint32_t(indexed));
                } else {
                    keyed[key(keyArgument, typeKey)].push_back(uint32_t(indexed));
                    byArgument[keyArgument].push_back(uint32_t(indexed));
                }
            }
            lastIndexed = overloads.empty() ? nullptr : overloads.back();
        }
        size_t                                      indexed = 0;
        Function *                                  lastIndexed = nullptr;
        vector<uint32_t>                            unkeyed;
        das_hash_map<uint64_t, vector<uint32_t>>    keyed;
        das_map<uint32_t, vector<uint32_t>>         byArgument;
    };

    struct InferCollectPolicy {
        bool enabled = false;
        uint64_t nodes = 0;
        uint64_t pct = 0;
    };

    class CaptureLambda : public Visitor {
    public:
        CaptureLambda() = delete;
        CaptureLambda(bool cm, const LocalScope & lc);
        virtual void preVisit(ExprVar *expr) override;
        virtual void preVisit(ExprCall *expr) override;
        das_hash_set<VariablePtr> scope;
        const LocalScope & locals;
        safe_var_set capt;
        bool fail = false;
        bool inClassMethod = false;
    };

    // type inference

    inline bool isSameShape(const TypeDecl &a, const TypeDecl &b) {
        return a.baseType == b.baseType && a.argTypes.size() == b.argTypes.size()
            && !a.firstType == !b.firstType && !a.secondType == !b.secondType;
    }

    class InferTypes : public FoldingVisitor {
    public:
        InferTypes(const ProgramPtr &prog, TextWriter *logs_);
        bool finished() const;
        bool verbose = true;
        bool keepFoldedIfShape = false;
        uint64_t *gcLastCount = nullptr;
        InferCollectPolicy gcPolicy;
        das_hash_map<uint64_t, OverloadIndex> *libraryOverloadIndex = nullptr;

    protected:
        static void setPlainType ( TypeDeclPtr & slot, Type baseType, const LineInfo & at );
        Structure *currentStructure = nullptr;
        mutable das_hash_map<uint64_t, vector<uint32_t>> aliasGlobalsByName;
        mutable vector<uint32_t> aliasGlobalsPending;
        mutable size_t aliasGlobalsCount = size_t(-1);
        FunctionPtr func = nullptr;
        VariablePtr globalVar = nullptr;
        LocalScope local;
        vector<ExpressionPtr> loop;
        Expression *comprehensionFor = nullptr;  // comprehension-embedded ExprFor legally has a null body until lowering
        vector<ExprBlock *> blocks;
        vector<size_t> blockFirstLocal;
        vector<size_t> blockFirstAssume;
        vector<ExprBlock *> scopes;
        vector<ExprWith *> with;
        vector<Module *> moduleScope;   // `with (module foo)` resolution override; top wins, nullptr = unresolved (poisoned)
        AssumeScope assume;
        vector<ExprAssume *> assumeType;
        vector<size_t> varStack;
        vector<size_t> assumeStack;
        vector<size_t> assumeTypeStack;
        vector<bool> inFinally;
        ExprReturn * oneReturn;
        int32_t returnCount = 0;
        bool canFoldResult = true;
        das_hash_set<int32_t> labels;
        das_hash_map<ExprBlock *, das_hash_set<int32_t>> blockLabels;
        das_hash_map<ExprBlock *, das_hash_set<int32_t>> pendingForwardLabels;
        das_hash_map<ExprBlock *, BlockLets> blockLets;
        size_t fieldOffset = 0;
        bool cppLayout = false;
        bool cppLayoutPod = false;
        const Structure *cppLayoutParent = nullptr;
        bool needRestart = false;
        bool enableInferTimeFolding = true;
        bool savedFoldingForEnum = true;        // preVisitEnumerationValue / visitEnumerationValue save-restore
        bool savedFoldingForStaticIf = true;    // preVisit(ExprIfThenElse) / visit(ExprIfThenElse) save-restore (block hooks skipped for static_if)
        bool savedFoldingForStaticAssert = true; // preVisit(ExprStaticAssert) / visit(ExprStaticAssert) save-restore
        bool foldingForcedForDim = false;       // preVisit(TypeDecl) / visit(TypeDecl) force-restore, for an array dimension
        bool disableAot = false;
        bool noHeapArrayLiterals = false;       // options no_heap_array_literals: disable building gen2 [..]/{..} literals directly on the heap
        bool multiContext = false;
        bool standaloneContext = false;
        Expression *lastEnuValue = nullptr;
        int32_t unsafeDepth = 0;
        int32_t tryRecoverDepth = 0;
        bool checkNoGlobalVariablesAtAll = false;
        bool strictSmartPointers = false;
        bool disableInit = false;
        bool strictUnsafeDelete = false;
        bool reportInvisibleFunctions = false;
        bool reportPrivateFunctions = false;
        bool noUnsafeUninitializedStructs = false;
        bool strictProperties = false;
        bool alwaysExportInitializer = false;
        bool relaxedAssign = false;
        bool relaxedLiteralMove = false;
        bool relaxedVoidPointer = false;
        bool relaxedPointerConst = false;
        bool promoteFoldedIntConstants = false;
        bool quietFolding = false;
        Expression *incDecStatement = nullptr;
        bool unsafeTableLookup = false;
        bool defaultInitContainers = true;
        bool withModuleIsUnsafe = false;
        bool debugInferFlag = false;
        bool forceInscopePod = false;
        bool logInscopePod = false;
        Module *thisModule = nullptr;
        size_t beforeFunctionErrors = 0;
        size_t beforeGlobalErrors = 0;
        bool restartBeforeGlobal = false;
        bool readsOpenGlobal = false;
        size_t beforeStructureErrors = 0;
        bool restartBeforeStructure = false;
        TextWriter *logs = nullptr;
        int32_t consumeDepth = 0;
        bool   fatalAliasLoop = false;
        bool   inArgumentInit = false;
        bool   argumentInitHadType = false;
        int32_t callDepth = 0;
        int32_t inferDepth = 0;
        mutable uint32_t pendingCandidateCount = 0;
        mutable const Function * pendingCandidate = nullptr;
        das_hash_set<const Function *> pendingGenerics;
        das_hash_set<const Structure *> sealedStructures;
        mutable das_hash_map<uint64_t, OverloadIndex> overloadIndex;
        template <typename TT>
        void forEachOverload ( Module * mod, uint64_t hFuncName, const vector<Function *> & overloads, const vector<TypeDeclPtr> & types, TT && fn ) const {
            if ( overloads.size()<OverloadIndex::minIndexed ) {
                for ( auto pFn : overloads ) fn(pFn);
                return;
            }
            auto & index = (mod!=thisModule && libraryOverloadIndex) ? *libraryOverloadIndex : overloadIndex;
            index[hash_combine64(uint64_t(uintptr_t(mod)), hFuncName)].forEachCandidate(overloads, types, fn);
        }
        mutable das_hash_map<uint64_t, vector<Module *>> modulesNaming;
        template <typename TT>
        void forEachModuleNaming ( const string & moduleName, uint64_t hFuncName, TT && fn ) const {
            if ( moduleName!="*" ) {
                program->library.foreach(fn, moduleName);
                return;
            }
            auto it = modulesNaming.find(hFuncName);
            if ( it==modulesNaming.end() ) {
                vector<Module *> mods;
                program->library.foreach([&]( Module * mod ) -> bool {
                    if ( mod==thisModule || mod->functionsByName.find(hFuncName) || mod->genericsByName.find(hFuncName) ) mods.push_back(mod);
                    return true;
                }, "*");
                it = modulesNaming.emplace(hFuncName, das::move(mods)).first;
            }
            auto mods = it->second;
            for ( auto mod : mods ) {
                if ( !fn(mod) ) break;
            }
        }
        mutable das_hash_map<uint64_t, bool> typeNamedElsewhere;
        bool typeNamedInLibrary ( const string & name ) const;
        bool overloadMayTakeFirst ( const string & name, const TypeDecl * passType ) const;
        bool namedInLibrary ( const string & name ) const {
            auto hName = hash64z(name.c_str());
            if ( thisModule->functionsByName.find(hName) || thisModule->genericsByName.find(hName) ) return true;
            bool found = false;
            forEachModuleNaming("*", hName, [&]( Module * mod ) -> bool {
                found = mod!=thisModule;
                return !found;
            });
            return found;
        }

    public:
        vector<FunctionPtr> extraFunctions;
        das_hash_map<Function *, vector<Function *>> resultWaiters;
        das_hash_set<Function *> awaitedDefaults;
        vector<Function *> resolvedResults;
        das_hash_set<const Function *> instancesNotVisited;
        bool generatorFinalizerStale = false;
        das_hash_set<const Function *> visitedFunctions;
        bool genericArgumentsFolded = false;
        const vector<Variable *> &letsOf(ExprBlock *block, const string &name);
        void markScopeLetsUsed(const string &name);

    protected:
        string generateNewLambdaName(const LineInfo &at);
        string generateNewLocalFunctionName(const LineInfo &at);
        void pushVarStack();
        void popVarStack();
        void error(const string &err, const string &extra, const string &fixme, const LineInfo &at, CompilationError cerr = CompilationError::unspecified) const;
        void checkEmptyName(const string &name, const char *nodeKind, const LineInfo &at);
        bool rejectVoidVariantCase(const TypeDeclPtr &variantType, int index, const string &name, const LineInfo &at, CompilationError cerr);
        void reportAstChanged();
        ExpressionPtr foldedOperand ( Expression * expr ) {
            if ( !demandFoldConstInit && (expr->rtti_isOp1() || expr->rtti_isOp2() || expr->rtti_isOp3()) ) return nullptr;
            return getConstExpr(expr);
        }
        virtual void reportFolding() override;
        string describeType(const TypeDeclPtr &decl) const;
        string describeType(const TypeDecl *decl) const;
        string describeType(const TypeDeclPtr &decl, AliasDefs * aliasDefs) const;
        string describeFunction(const FunctionPtr &fun) const;
        string describeFunction(const Function *fun) const;
        string describeCandidate(const Function *fun) const;
        string privateSetterInfo(ExprOp2 *expr) const;

    protected:
        void typeError(const char *what, const TypeDecl *shown, const LineInfo &at, CompilationError cerr) const;
        void malformedTypeError(const TypeDeclPtr &decl) const;
        void templateStructureError(const TypeDeclPtr &decl) const;
        void verifyType(const TypeDeclPtr &decl, bool allowExplicit = false, bool classMethod = false, bool allowTemplate = false) const;
        void verifyPointerArgument(Expression *arg, const TypeDeclPtr &paramType, bool builtinCallee, bool insideUnsafe, const LineInfo &at);

        bool jitEnabled() const;

        void propagateTempType(const TypeDeclPtr &parentType, TypeDeclPtr &subexprType);

        // find type alias name, and resolve it to type
        // without one generic function
        TypeDeclPtr findFuncAlias(const FunctionPtr &fptr, const string &name, bool *constUnderDim = nullptr) const;
        static TypeDecl *findArgumentOrResultAlias(Function *fn, const string &name, bool allowAuto, bool *constUnderDim = nullptr);

        // find type alias name, and resolve it to type
        // within current context
        TypeDeclPtr findAlias(const string &name, bool *constUnderDim = nullptr, vector<const Module *> *homes = nullptr) const;
        TypeDecl * findGlobalAlias(const string &name) const;

        // run every visible module's variant macros through visitFn (visitIs/visitAs/visitSafeAs)
        // until one substitutes - the shared dispatch of the three variant-expression visitors
        template <typename FN>
        ExpressionPtr runVariantMacros ( FN && visitFn ) {
            ExpressionPtr substitute = nullptr;
            foreachMacroModule([&](Module *mod) -> bool {
                for (const auto &pm : mod->variantMacros) {
                    if ((substitute = visitFn(pm))) {
                        return false;
                    }
                }
                return true;
            });
            return substitute;
        }

        // infer alias type
        TypeDeclPtr inferAlias(const TypeDeclPtr &decl, const FunctionPtr &fptr = nullptr, AliasMap *aliases = nullptr, OptionsMap *options = nullptr, bool autoToAlias = false) const;

        // get loop in type system
        bool isLoop(vector<string> & visited, const TypeDeclPtr &decl) const;

        string reportInferAliasErrors(const TypeDeclPtr &decl) const;

        void reportInferAliasErrors(const TypeDeclPtr &decl, TextWriter &tw, bool autoToAlias = false) const;

        // infer alias type
        TypeDeclPtr inferPartialAliases(const TypeDeclPtr &decl, const TypeDeclPtr &passType, const FunctionPtr &fptr = nullptr, AliasMap *aliases = nullptr) const;

        // "_" is "*" with thisModule
        // "__" is thisModule->name with this module
        Module *getSearchModule(string &moduleName) const;
        void foreachMacroModule(const callable<bool (Module * module)> & visitModule) const;

        Module *getFunctionVisModule(Function *fn) const;

        bool canCallPrivate(Function *pFn, Module *mod, Module *thisMod) const;

        bool canAccessGlobal(const VariablePtr &pVar, Module *mod, Module *thisMod) const;

        // b <- a <- this
        //  a(x)    b
        //  this`a(x)   __::b
        //      inWhichModule = this
        //      objModule = _b
        bool isVisibleFunc(Module *inWhichModule, Module *objModule) const;
        bool isVisibleInstanceFunc(Module *inWhichModule, Function *pFn) const;

        MatchingFunctions findFuncAddr(const string &name) const;

        MatchingFunctions findTypedFuncAddr(string &name, const vector<TypeDeclPtr> &arguments);

        // MISSING CANDIDATES

        bool isOperator(const string &s) const;

        bool isCloseEnoughName(const string &s, const string &t) const;
        MatchingFunctions findCloseCandidates(const string &name, bool identicalName, bool generics) const;

        MatchingFunctions findMissingCandidates(const string &name, bool identicalName) const;

        MatchingFunctions findMissingGenericCandidates(const string &name, bool identicalName) const;

        bool isMatchingArgument(const FunctionPtr &pFn, TypeDeclPtr argType, TypeDeclPtr passType, bool inferAuto, bool inferBlock, AliasMap *aliases = nullptr, OptionsMap *options = nullptr) const;
        bool isMatchingResolvedArgument(const FunctionPtr &pFn, TypeDeclPtr argType, TypeDeclPtr passType, bool inferAuto, bool inferBlock, AliasMap *aliases, OptionsMap *options) const;

        static bool hasTypeExpression(const TypeDecl *type);
        bool isPendingArgument(const Function *pFn, const TypeDecl *argType, bool inferAuto) const;
        bool pendingSince(uint32_t mark) const { return pendingCandidateCount != mark; }
        bool reportedPending(uint32_t mark, const string &name, const LineInfo &at);
        void reportPendingSignature(const string &name, const LineInfo &at);

        bool isFunctionCompatible(Function *pFn, const vector<TypeDeclPtr> &types, bool inferAuto, bool inferBlock, bool checkLastArgumentsInit = true) const;

        bool isFunctionCompatible(Function *pFn, const vector<TypeDeclPtr> &nonNamedTypes, const vector<MakeFieldDeclPtr> &arguments, bool inferAuto, bool inferBlock) const;

        // piped-call padding: a trailing-piped argument may shift onto a later block-like parameter,
        // padding the gap with that overload's defaults
        bool isFunctionCompatiblePipedAt(Function *pFn, const vector<TypeDeclPtr> &types, int blockParam, bool inferAuto) const;

        bool findPipedLanding(Function *pFn, const vector<TypeDeclPtr> &types, bool inferAuto, int &blockParam, int &padCount) const;

        void findMatchingPipedFunctionsAndGenerics(MatchingFunctions &resultFunctions, MatchingFunctions &resultGenerics, const string &name, const vector<TypeDeclPtr> &types, bool visCheck, das_hash_map<Function *, pair<int, int>> &landing) const;

        bool tryPipedCallPadding(ExprLooksLikeCall *expr, vector<TypeDeclPtr> &types, MatchingFunctions &functions, MatchingFunctions &generics, bool visCheck);

        // shared winner selection for piped padding (least pad -> functions over generics -> substitute distance).
        // returns the single winner, or nullptr on ambiguity (ambiguousFunctions gets the non-generic tie set).
        Function * selectPipedWinner(MatchingFunctions &pipedFns, MatchingFunctions &pipedGens, const vector<TypeDeclPtr> &types, das_hash_map<Function *, pair<int, int>> &landing, bool &useGenerics, MatchingFunctions &ambiguousFunctions, const vector<MakeFieldDeclPtr> &named = {}) const;

        // named analogue of the piped landing search: positionals fill 0..p-1, the block lands on a block-typed
        // slot, named args map by name, defaults fill the rest.
        bool isFunctionCompatiblePipedNamedAt(Function *pFn, const vector<TypeDeclPtr> &nonNamedTypes, const vector<MakeFieldDeclPtr> &arguments, int blockParam, bool inferAuto) const;
        bool findPipedNamedLanding(Function *pFn, const vector<TypeDeclPtr> &nonNamedTypes, const vector<MakeFieldDeclPtr> &arguments, bool inferAuto, int &blockParam, int &padCount) const;
        void findMatchingPipedNamedFunctionsAndGenerics(MatchingFunctions &resultFunctions, MatchingFunctions &resultGenerics, const string &name, const vector<TypeDeclPtr> &nonNamedTypes, const vector<MakeFieldDeclPtr> &arguments, bool visCheck, das_hash_map<Function *, pair<int, int>> &landing) const;
        ExpressionPtr tryPipedNamedCallPadding(ExprNamedCall *expr, const vector<TypeDeclPtr> &nonNamedTypes, MatchingFunctions &ambiguousFunctions);
        ExpressionPtr inferInScopeOf(Function *fn, ExpressionPtr value);
        ExpressionPtr expandDefaultArgument(Function *fn, size_t index, const LineInfo &at);
        bool expandDefaultArguments(Function *fn, size_t from, size_t to, const LineInfo &at, vector<ExpressionPtr> &arguments);
        vector<ExpressionPtr> demotePipedNamedCallArguments(ExprNamedCall *expr, const FunctionPtr &pFn, int blockParam);
        static TypeDeclPtr namedArgType(MakeFieldDecl *arg);
        ExpressionPtr demoteNamedArgValue(MakeFieldDecl *arg) const;

        // piped padding for a genuine class method: self at nonNamedArguments[0] and fullNonNamedTypes[0]
        // (the caller prepends both for the implicit-self path), the block pads across defaults to reach
        // a later block param, then the result is wrapped in invoke(type<st>.name, self, ...).
        ExpressionPtr tryPipedMemberCallPadding(ExprNamedCall *expr, Structure *st, const ExpressionPtr &selfExpr, const vector<TypeDeclPtr> &fullNonNamedTypes);

        string reportAliasError(const TypeDeclPtr &type) const;

        string describeMismatchingArgument(const string &argName, const TypeDeclPtr &passType, const TypeDeclPtr &argType, int argIndex) const;

        int getMismatchingFunctionRank(const FunctionPtr &pFn, const vector<TypeDeclPtr> &nonNamedTypes, const vector<MakeFieldDeclPtr> &arguments, bool inferAuto, bool inferBlock) const;

        int getMismatchingFunctionRank(const FunctionPtr &pFn, const vector<TypeDeclPtr> &types, bool inferAuto, bool inferBlock) const;

        string describeMismatchingFunction(const FunctionPtr &pFn, const vector<TypeDeclPtr> &nonNamedTypes, const vector<MakeFieldDeclPtr> &arguments, bool inferAuto, bool inferBlock) const;

        string describeMismatchingFunction(const FunctionPtr &pFn, const vector<TypeDeclPtr> &types, bool inferAuto, bool inferBlock) const;

        string reportMismatchingMemberCall(Structure *st, const string &name, const vector<MakeFieldDeclPtr> &arguments, const vector<TypeDeclPtr> &nonNamedArguments, bool methodCall) const;

        Function *findMethodFunction(Structure *st, const string &name) const;

        bool hasMatchingMemberCall(Structure *st, const string &name, const vector<MakeFieldDeclPtr> &arguments, const vector<TypeDeclPtr> &nonNamedArguments, bool methodCall) const;

        MatchingFunctions findMatchingFunctions(const string &name, const vector<TypeDeclPtr> &types, const vector<MakeFieldDeclPtr> &arguments, bool inferBlock = false) const;

        MatchingFunctions findMatchingFunctions(const string &moduleName, Module *inWhichModule, const string &funcName, const vector<TypeDeclPtr> &types, const vector<MakeFieldDeclPtr> &arguments, bool inferBlock = false) const;

        uint64_t getLookupHash(const vector<TypeDeclPtr> &types) const;

        MatchingFunctions findMatchingFunctions(const string &name, const vector<TypeDeclPtr> &types, bool inferBlock = false, bool visCheck = true) const;

        MatchingFunctions findMatchingFunctions(const string &moduleName, Module *inWhichModule, const string &funcName, const vector<TypeDeclPtr> &types, bool inferBlock = false, bool visCheck = true) const;

        void findMatchingFunctionsAndGenerics(MatchingFunctions &resultFunctions, MatchingFunctions &resultGenerics, const string &name, const vector<TypeDeclPtr> &types, const vector<MakeFieldDeclPtr> &arguments, bool inferBlock = false) const;

        void findMatchingFunctionsAndGenerics(MatchingFunctions &resultFunctions, MatchingFunctions &resultGenerics, const string &name, const vector<TypeDeclPtr> &types, bool inferBlock = false, bool visCheck = true) const;

        void findMatchingFunctionsAndGenerics(MatchingFunctions &resultFunctions, MatchingFunctions &resultGenerics, const string &moduleName, Module *inWhichModule, const string &funcName, const vector<TypeDeclPtr> &types, bool inferBlock, bool visCheck) const;

        void addHomeFunctions(MatchingFunctions &functions, MatchingFunctions *generics, const string &funcName, const vector<TypeDeclPtr> &types, bool inferBlock) const;

        Function * lockedNameGenericOrigin(const string &name, const MatchingFunctions &functions) const;

        bool trySeedTupleShorthand(ExprLooksLikeCall *expr, bool visCheck);

        void reportDualFunctionNotFound(const string &name, const string &extra,
                                        const LineInfo &at, const MatchingFunctions &candidateFunctions,
                                        const vector<TypeDeclPtr> &types, const vector<TypeDeclPtr> &types2, bool inferAuto, bool inferBlocks, bool reportDetails,
                                        CompilationError cerror, int nExtra, const string &moreError);

        void reportDualFunctionNotFound(const string &name, const string &extra,
                                        const LineInfo &at, const MatchingFunctions &candidateFunctions,
                                        const vector<TypeDeclPtr> &types, const vector<TypeDeclPtr> *types2, bool inferAuto, bool inferBlocks, bool reportDetails,
                                        CompilationError cerror, int nExtra, const string &moreError);

        template <typename TT>
        bool writeCandidate(TextWriter &ss, Function *missFn, Module *inWhichModule, bool templateNote, TT &&details);

        void reportFunctionNotFound(const string &name, const string &extra,
                                    const LineInfo &at, const MatchingFunctions &candidateFunctions,
                                    const vector<TypeDeclPtr> &types, bool inferAuto, bool inferBlocks, bool reportDetails,
                                    CompilationError cerror, int nExtra, const string &moreError);

        void reportFunctionNotFound(const string &name, const string &extra,
                                    const LineInfo &at, const MatchingFunctions &candidateFunctions,
                                    const vector<TypeDeclPtr> &nonNamedTypes, const vector<MakeFieldDeclPtr> &arguments,
                                    bool inferAuto, bool inferBlocks, bool reportDetails,
                                    CompilationError cerror, int nExtra, const string &moreError);

        void reportCantClone(const string &message, const TypeDeclPtr &type, const LineInfo &at) const;

        void reportCantCloneFromConst(const string &errorText, CompilationError errorCode, const TypeDeclPtr &type, const LineInfo &at) const;

        MatchingFunctions findDefaultConstructor(const string &sna) const;

        bool hasDefaultUserConstructor(const string &sna) const;

        bool verifyAnyFunc(const MatchingFunctions &fnList, const LineInfo &at) const;

        MatchingFunctions findStructFunc(const string &funcName, const vector<TypeDeclPtr> &types) const;
        MatchingFunctions getCloneFunc(const TypeDeclPtr &left, const TypeDeclPtr &right) const;
        static bool isUserFunction(const Function *fn);
        static bool isOwnGeneric(const Function *fn, const TypeDecl *type, bool anyType);
        bool hasCloneForInit(const TypeDeclPtr &varType, const TypeDeclPtr &initType, const LineInfo &at) const;

        MatchingFunctions getAssignFunc(const string &opName, const TypeDeclPtr &left, const TypeDeclPtr &right, MatchingFunctions &generics) const;
        bool copiesConstantField(const TypeDeclPtr &type) const;

        ExpressionPtr inferAssignOperator(const string &opName, ExprOp2 *expr, bool isRaw = false);
        bool hasUserClone(const TypeDeclPtr &type, const TypeDeclPtr &source) const;
        bool userCloneTakes(const TypeDeclPtr &to, const TypeDeclPtr &from) const;
        using SeenParts = das_set<Structure *>[4];
        bool partHasUserClone(const TypeDeclPtr &type, const TypeDeclPtr &source, SeenParts &seen) const;
        bool partHasUserClone(const TypeDeclPtr &type, const TypeDeclPtr &source) const;
        bool userCloneDecides(const TypeDeclPtr &to, const TypeDeclPtr &from) const;
        FunctionPtr makeFieldwiseClone(const TypeDeclPtr &type, const TypeDeclPtr &source, const LineInfo &at) const;

        struct AncestorAssign {
            Structure *shared = nullptr;
            const Structure *ancestor = nullptr;
            FunctionPtr function = nullptr;
        };
        FunctionPtr mostSpecialized(MatchingFunctions generics, const string &opName, const TypeDeclPtr &left, const TypeDeclPtr &right, const LineInfo &at) const;
        FunctionPtr findOwnAssign(const string &opName, const TypeDeclPtr &left, const TypeDeclPtr &right) const;
        AncestorAssign findAncestorAssign(const string &opName, const TypeDeclPtr &left, const TypeDeclPtr &right) const;
        bool verifyUnsafeAssign(const string &opName, const Function *fn, const LineInfo &at, bool isSafe);
        enum class AssignCheck { refused, allowed, needsUnsafe };
        AssignCheck verifyDerivedField(const string &opName, const AncestorAssign &found, const Structure::FieldDeclaration &field, const TypeDeclPtr &right, const LineInfo &at, bool isSafe);
        AssignCheck verifyDerivedFields(const string &opName, const AncestorAssign &found, const TypeDeclPtr &right, const LineInfo &at, bool isSafe);
        ExpressionPtr chainAssignToAncestor(const string &opName, ExprOp2 *expr);
        bool userCloneReplacesBuiltin(ExprClone *expr) const;

        bool markCallerUnsafe(ExprCall *expr);
        void reportUnsafeAddr(ExprAddr *expr);
        void reportUnsafeCall(ExprCall *expr);
        void reportUnsafeMethodCall(ExprInvoke *expr);
        void reportUnsafeMethodField(ExprField *expr);
        void markUnsafeOverride(Structure *cls, const Structure::FieldDeclaration &decl);
        bool initThroughAssign(const TypeDeclPtr &type, ExpressionPtr &init, bool &viaMove, const LineInfo &at);
        ExpressionPtr promoteInitToAssign(const string &opName, const TypeDeclPtr &varType, const ExpressionPtr &init, const LineInfo &at);

        bool verifyCloneFunc(const MatchingFunctions &fnList, const LineInfo &at) const;

        MatchingFunctions getFinalizeFunc(const TypeDeclPtr &subexpr) const;
        static void preferOwnGeneric(MatchingFunctions &functions, MatchingFunctions &generics, const TypeDeclPtr &type, bool takeAnyType);
        bool hasGenericFinalize(const TypeDeclPtr &type) const;
        bool hasWrittenFinalize(const MatchingFunctions &functions, const TypeDeclPtr &type) const;
        const Structure *nearestFinalizedAncestor(const Structure *st) const;
        static bool isSafeToFinalize(const TypeDeclPtr &type, const Structure *finalizedAncestor);
        bool verifySafeDelete(ExprDelete *expr, const Structure *finalizedAncestor);

        bool verifyFinalizeFunc(const MatchingFunctions &fnList, const LineInfo &at) const;

        ExprWith *hasMatchingWith(const string &fieldName, bool *pending = nullptr) const;
        TypeDecl *findErasedArgumentType(const string &name) const;

        // src/ast/ARCHITECTURE_STATIC_MEMBERS.md#static-member-dot
        Structure *findQualifiedClass(Expression *receiver) const;
        bool nameMayBindLater(const string &name) const;
        Structure *findStaticMethodOwner(Structure *klass, const string &methodName) const;
        Variable *findStaticClassVariable(Structure *klass, const string &memberName) const;
        string staticMethodName(Structure *owner, const string &methodName) const;
        bool anotherClassAnswers(ExprLooksLikeCall *call, Structure *klass);
        void reportClassMember(Structure *klass, const string &memberName, const LineInfo &at);
        void reportClassMethodCall(Structure *klass, const string &methodName, ExprLooksLikeCall *call);
        const Expression *pendingDotQualifier = nullptr;
        const Expression *pendingMethodCallee = nullptr;

        void bindNames(Expression *expr) const;
        ExpressionPtr cloneWithObject(ExprWith *expr) const;
        ExpressionPtr bindToLocal(Expression *expr, ExprBlock *block) const;
        ExpressionPtr promoteToProperty(ExprVar *expr, ExpressionPtr right);
        struct PropertyProbe {
            string  fnName;
            string  fieldName;
            bool    hasNamed = false;
            bool    hasWithName = false;
        };
        bool hasPropertyFunction(const string &propFnName) const;
        ExpressionPtr tryProperty(const PropertyProbe &probe, const LineInfo &at, ExpressionPtr value, ExpressionPtr right);
        ExpressionPtr tryPropertyThroughDeref(const PropertyProbe &probe, const LineInfo &at, ExpressionPtr value, ExpressionPtr right);

        vector<TypeMacro *> findTypeMacro(const string &name) const;

        bool inferTypeExpr(TypeDeclPtr &type, bool expandTypeMacros = true);
        void foldGenericArguments(Function *generic);
        bool foldArgumentAliases(Function *generic, TypeDeclPtr &type, bool canFold);

    protected:
        // type
        virtual void preVisit(TypeDecl *type) override;
        virtual TypeDeclPtr visit(TypeDecl *type) override;

        string saveAliasName;

        virtual void preVisitAlias(TypeDecl *, const string &name) override;

        virtual TypeDeclPtr visitAlias(TypeDecl *td, const string &) override;

        // enumeration

        ExpressionPtr makeEnumConstValue(Enumeration *enu, int64_t nextInt) const;

        virtual void preVisitEnumerationValue(Enumeration *enu, const string &name, Expression *value, bool last) override;

        virtual ExpressionPtr visitEnumerationValue(Enumeration *enu, const string &name, Expression *value, bool last) override;

        virtual void preVisit(Enumeration *enu) override;

        virtual EnumerationPtr visit(Enumeration *enu) override;

        virtual bool canVisitGlobalVariable ( Variable * fun ) override;
        virtual bool canVisitEnumeration ( Enumeration * en ) override;

        // strcuture
        virtual bool canVisitStructure(Structure *st) override;
        virtual void preVisit(Structure *that) override;
        virtual void preVisitStructureField(Structure *that, Structure::FieldDeclaration &decl, bool last) override;
        bool hasSafeWhenUninitialized(const AnnotationArgumentList &args) const;
        virtual void visitStructureField(Structure *st, Structure::FieldDeclaration &decl, bool) override;
        FunctionPtr getOrCreateDummy(Module *mod);
        bool tryMakeStructureCtor(Structure *var, bool isPrivate, bool fromGeneric);
        virtual StructurePtr visit(Structure *var) override;
        // globals
        virtual void preVisitGlobalLet(const VariablePtr &var) override;
        virtual void preVisitGlobalLetInit(const VariablePtr &var, Expression *init) override;
        virtual ExpressionPtr visitGlobalLetInit(const VariablePtr &var, Expression *init) override;
        virtual VariablePtr visitGlobalLet(const VariablePtr &var) override;
        VariablePtr inferGlobalLet(const VariablePtr &var);
        virtual void visitProgram(Program *prog) override;
        virtual void visitGlobalLetBody(Program *prog) override;
        // function
        bool safeExpression(Expression *expr) const;
        virtual bool canVisitFunction(Function *fun) override;
        virtual void preVisit(Function *f) override;
        virtual void preVisitArgument(Function *fn, const VariablePtr &var, bool lastArg) override;
        virtual void preVisitArgumentInit(Function *f, const VariablePtr &arg, Expression *that) override;
        virtual ExpressionPtr visitArgumentInit(Function *f, const VariablePtr &arg, Expression *that) override;
        virtual VariablePtr visitArgument(Function *fn, const VariablePtr &var, bool lastArg) override;
        virtual FunctionPtr visit(Function *that) override;
        // any expression
        virtual void preVisitExpression(Expression *expr) override;
        // const
        vec4f getEnumerationValue(ExprConstEnumeration *expr, bool &inferred) const;
        bool isConstantType(ExprConst *c) const;
        virtual ExpressionPtr visit(ExprConst *c) override;
        // ExprUnsafe
        virtual void preVisit(ExprUnsafe *expr) override;
        virtual ExpressionPtr visit(ExprUnsafe *expr) override;
        // ExprGoto
        const das_hash_set<int32_t> &labelsOf(ExprBlock *blk);
        vector<int32_t> labelsInReach();
        void noteForwardLabel(ExprBlock *blk, int32_t label);
        bool leaveScopesToLabel(int32_t label);
        void leaveScopesToAnyLabel();
        bool maySkipNextLet(ExprBlock *blk) const;
        virtual ExpressionPtr visit(ExprGoto *expr) override;
        // ExprReader
        virtual ExpressionPtr visit(ExprReader *expr) override;
        // ExprLabel
        virtual void preVisit(ExprLabel *expr) override;
        // ExprRef2Value
        virtual ExpressionPtr visit(ExprRef2Value *expr) override;
        // ExprAddr
        void reportFunctionNotFound(ExprAddr *expr);

        virtual ExpressionPtr visit(ExprAddr *expr) override;
        // ExprPtr2Ref
        virtual ExpressionPtr visit(ExprPtr2Ref *expr) override;
        // ExprRef2Ptr
        virtual void preVisit(ExprRef2Ptr *expr) override;
        virtual ExpressionPtr visit(ExprRef2Ptr *expr) override;
        // ExprNullCoalescing
        void propagateAlwaysSafe(ExpressionPtr expr);
        virtual ExpressionPtr visit(ExprNullCoalescing *expr) override;
        // ExprStaticAssert
        virtual void preVisit(ExprStaticAssert *expr) override;
        virtual ExpressionPtr visit(ExprStaticAssert *expr) override;
        // ExprAssert
        virtual void preVisit(ExprAssert *expr) override;
        virtual ExpressionPtr visit(ExprAssert *expr) override;
        // ExprQuote
        virtual ExpressionPtr visit(ExprQuote *expr) override;
        // ExprDebug
        virtual ExpressionPtr visit(ExprDebug *expr) override;
        // ExprMemZero
        virtual ExpressionPtr visit(ExprMemZero *expr) override;
        // ExprMakeGenerator
        virtual void preVisit(ExprMakeGenerator *expr) override;
        virtual ExpressionPtr visit(ExprMakeGenerator *expr) override;
        // ExprMakeBlock
        bool verifyCapture(const vector<CaptureEntry> &capture, const CaptureLambda &cl, bool isUnsafe, const LineInfo &at);
        ExpressionPtr convertBlockToLambda(ExprMakeBlock *expr);
        ExpressionPtr convertBlockToLocalFunction(ExprMakeBlock *expr);
        virtual ExpressionPtr visit(ExprMakeBlock *expr) override;
        // find call macro
        ExprLooksLikeCall *makeCallMacro(const LineInfo &at, const string &funcName);
        // ExprInvoke
        virtual void preVisit(ExprInvoke *expr) override;
        virtual ExpressionPtr visit(ExprInvoke *expr) override;

        // ExprSetInsert
        virtual ExpressionPtr visit(ExprSetInsert *expr) override;
        // ExprErase
        virtual ExpressionPtr visit(ExprErase *expr) override;
        // ExprFind
        virtual ExpressionPtr visit(ExprFind *expr) override;
        // ExprKeyExists
        virtual ExpressionPtr visit(ExprKeyExists *expr) override;
        // ExprIs
        virtual ExpressionPtr visit(ExprIs *expr) override;

        // ExprTypeDecl
        virtual ExpressionPtr visit(ExprTypeDecl *expr) override;

        // ExprTypeInfo
        virtual ExpressionPtr visit(ExprTypeInfo *expr) override;
        ExpressionPtr foldTypeInfo(ExprTypeInfo *expr);
        // ExprDelete
        void reportMissingFinalizer(const string &message, const LineInfo &at, const TypeDeclPtr &ftype);
        virtual ExpressionPtr visit(ExprDelete *expr) override;
        // ExprCast
        TypeDeclPtr castStruct(const LineInfo &at, const TypeDeclPtr &subexprType, const TypeDeclPtr &castType, bool upcast) const;
        TypeDeclPtr castFunc(const LineInfo &at, const TypeDeclPtr &subexprType, const TypeDeclPtr &castType, bool upcast) const;

        virtual void preVisit(ExprCast *expr) override;
        virtual ExpressionPtr visit(ExprCast *expr) override;
        // ExprAscend
        void updateNewFlags(ExprAscend *expr);
        virtual void preVisit(ExprAscend *expr) override;
        virtual ExpressionPtr visit(ExprAscend *expr) override;
        // ExprNew
        virtual void preVisit(ExprNew *call) override;
        virtual void preVisitNewArg(ExprNew *call, Expression *arg, bool last) override;
        void checkEmptyBlock(Expression *arg);

        virtual ExpressionPtr visitNewArg(ExprNew *call, Expression *arg, bool last) override;
        virtual ExpressionPtr visit(ExprNew *expr) override;
        // ExprAt
        virtual ExpressionPtr visit(ExprAt *expr) override;
        // ExprSafeAt
        virtual ExpressionPtr visit(ExprSafeAt *expr) override;
        // ExprBlock
        void setBlockCopyMoveFlags(ExprBlock *block);
        enum class SeedLiteral { untouched, seeded, mismatch };
        SeedLiteral seedAutoLiteralFromTarget(Expression *arg, const TypeDeclPtr &target);
        SeedLiteral seedNullLiteralFromTarget(Expression *arg, const TypeDeclPtr &target);
        bool seedNullElement(Expression *value, const TypeDeclPtr &elementType);
        bool seedNullArray(ExprMakeArray *mka, const TypeDeclPtr &elementType);
        static bool holdsUntypedNull(const Expression *value);
        void inferMakeArrayType(ExprMakeArray *expr, Expression *typeSource);
        void setMakeArrayRecordType(ExprMakeArray *expr);
        virtual void preVisit(ExprBlock *block) override;
        bool isInOwnFinally(Variable *var);
        virtual void preVisitBlockFinal(ExprBlock *block) override;
        virtual void preVisitBlockArgument(ExprBlock *block, const VariablePtr &var, bool lastArg) override;
        virtual ExpressionPtr visitBlockArgumentInit(ExprBlock *block, const VariablePtr &arg, Expression *that) override;

        virtual void preVisitBlockExpression(ExprBlock *block, Expression *that) override;
        virtual void preVisitBlockFinalExpression(ExprBlock *block, Expression *that) override;
        virtual ExpressionPtr visitBlockExpression(ExprBlock *block, Expression *that) override;
        void verifyNoYieldInFinallyBlock(Expression *body);

        virtual ExpressionPtr visit(ExprBlock *block) override;
        // Swizzle
        virtual ExpressionPtr visit(ExprSwizzle *expr) override;
        // ExprAsVariant
        virtual ExpressionPtr visit(ExprAsVariant *expr) override;
        // ExprSafeAsVariant
        virtual ExpressionPtr visit(ExprSafeAsVariant *expr) override;
        // ExprIsVariant
        virtual ExpressionPtr visit(ExprIsVariant *expr) override;
        // ExprField
        bool verifyPrivateFieldLookup(ExprField *expr);
        ExpressionPtr promoteToProperty(ExprField *expr, ExpressionPtr right, const string &opName = "clone");

        LineInfo makeConstAt(ExprField *expr) const;

        virtual void preVisit(ExprField *expr) override;
        virtual ExpressionPtr visit(ExprField *expr) override;
        void collectMissingOperators(const string &opN, MatchingFunctions &mf, bool identicalName);
        virtual ExpressionPtr visit(ExprSafeField *expr) override;
        // tag
        virtual void preVisit(ExprTag *expr) override;
        // ExprVar
        vector<VariablePtr> findMatchingVar(const string &name, bool seePrivate) const;
        virtual void preVisit(ExprVar *expr) override;
        virtual ExpressionPtr visit(ExprVar *expr) override;
        // ExprOp1
        bool isBitfieldOp(const Function *fnc) const;
        bool hasExtraCloneFor(const TypeDeclPtr & cloneType, const TypeDeclPtr & source) const;
        static bool isIncDecOperator(const string &op);
        static string writtenOperator(const string &op);
        bool hasIncDecProperty(const string &name) const;
        void markIncDecStatement(Expression *that);
        ExpressionPtr promoteIncDecToProperty(ExprOp1 *expr);
        template <typename TT>
        ExpressionPtr compoundThroughGetter(ExprOp2 *expr, TT *place, ExpressionPtr propGet, const string &opName);
        virtual void preVisit(ExprOp1 *expr) override;
        virtual ExpressionPtr visit(ExprOp1 *expr) override;
        // ExprOp2
        bool isAssignmentOperator(const string &op);

        bool isLogicOperator(const string &op);

        bool isShiftOperator(const string &op);
        bool isCommutativeOperator(const string &op);

        string flipCommutativeOperatorSide(const string &op);

        bool canOperateOnPointers(const TypeDeclPtr &leftType, const TypeDeclPtr &rightType, TemporaryMatters tmatter) const;

        bool isSameSmartPtrType(const TypeDeclPtr &lt, const TypeDeclPtr &rt, bool leftOnly = false);

        void preVisit(ExprOp2 *expr) override;
        void removeR2v(ExpressionPtr &expr);
        ExpressionPtr promoteOp2ToProperty(ExprOp2 *expr);
        virtual ExpressionPtr visit(ExprOp2 *expr) override;
        // ExprOp3
        virtual ExpressionPtr visit(ExprOp3 *expr) override;
        // ExprMove
        bool isVoidOrNothing(const TypeDeclPtr &ptr) const;
        bool canCopyOrMoveType(const TypeDeclPtr &leftType, const TypeDeclPtr &rightType, TemporaryMatters tmatter, Expression *leftExpr,
                               const string &errorText, CompilationError errorCode, const LineInfo &at) const;
        // Tries to promote a const integer literal (ExprConstInt / ExprConstUInt) to targetType.
        // Returns non-null on success (new ExprConst* of targetType, with promotedFromInt=true).
        // Sets rangeError=true and emits exceeds_constant_range when the literal exceeds the target range.
        // Returns nullptr+rangeError=false when promotion is not applicable.
        ExpressionPtr tryPromoteConstInt(const ExpressionPtr &expr, const TypeDeclPtr &targetType, bool &rangeError, bool requireConstLiteral = false);
        ExpressionPtr promoteOp2Operand(const ExpressionPtr &operand, const TypeDeclPtr &targetType, bool &rangeError, bool foldedToo);
        bool op2LookupMisses(ExprOp2 *expr) const;
        struct OperatorCandidates {
            MatchingFunctions functions, generics;
            bool pending = false;
            bool none() const { return functions.empty() && generics.empty() && !pending; }
        };
        OperatorCandidates findOperatorCandidates(const string &name, const Expression *left, const Expression *right) const;
        bool op2HasNoOverload(ExprOp2 *expr) const;
        bool canSwapOp2Sides(ExprOp2 *expr) const;
        ExpressionPtr bindCompoundOperands(ExprOp2 *expr, const vector<ExpressionPtr *> &operands);
        string moveErrorInfo(ExprMove *expr) const;
        virtual void preVisit(ExprMove *expr) override;
        virtual ExpressionPtr visit(ExprMove *expr) override;
        // ExprCopy
        string copyErrorInfo(ExprCopy *expr) const;
        void preVisit(ExprCopy *expr) override;
        virtual ExpressionPtr visit(ExprCopy *expr) override;
        // ExprClone
        virtual void preVisit(ExprClone *expr) override;
        ExpressionPtr promoteAssignmentToProperty(ExprOp2 *expr);
        virtual ExpressionPtr visit(ExprClone *expr) override;
        // ExprTryCatch
        void preVisit(ExprTryCatch *expr) override;
        virtual ExpressionPtr visit(ExprTryCatch *expr) override;
        // ExprReturn
        bool inferReturnType(TypeDeclPtr &resType, ExprReturn *expr);
        bool nullReturnWaitsForTypedReturn(const TypeDeclPtr &resType, ExprReturn *expr);
        bool isVoidReturnValueSettled(Expression *subexpr) const;
        void reportUnresolvedReturnValue(ExprReturn *expr);
        virtual void preVisit(ExprReturn *expr) override;
        void getDetailsAndSuggests(ExprReturn *expr, string &details, string &suggestions) const;
        virtual ExpressionPtr visit(ExprReturn *expr) override;
        // ExprYield
        virtual ExpressionPtr visit(ExprYield *expr) override;

        // ExprBreak
        void markEarlyOut();
        virtual ExpressionPtr visit(ExprBreak *expr) override;
        // ExprContinue
        virtual ExpressionPtr visit(ExprContinue *expr) override;
        // ExprIfThenElse
        bool isConstExprFunc(Function *fun) const;
        virtual bool canVisitIfSubexpr(ExprIfThenElse *expr) override;
        virtual void preVisit(ExprIfThenElse *expr) override;
        virtual ExpressionPtr visit(ExprIfThenElse *expr) override;
        // ExprAssume
        bool canDeclareAssume(ExprAssume *expr);

        virtual ExpressionPtr visit(ExprAssume *expr) override;
        // ExprWith
        virtual void preVisitWithBody(ExprWith *expr, Expression *body) override;
        virtual ExpressionPtr visit(ExprWith *expr) override;
        // ExprWhile
        void resolveIntLoopHints(AnnotationArgumentList &args, const LineInfo &at);
        virtual void preVisit(ExprWhile *expr) override;
        virtual ExpressionPtr visit(ExprWhile *expr) override;
        // ExprFor
        virtual void preVisit(ExprFor *expr) override;
        virtual void preVisitForStack(ExprFor *expr) override;
        virtual void preVisitForSource(ExprFor *expr, Expression *that, bool last) override;
        virtual ExpressionPtr visitForSource(ExprFor *expr, Expression *that, bool last) override;
        virtual ExpressionPtr visit(ExprFor *expr) override;
        // ExprLet

        bool isPodDelete(TypeDecl *typ);
        bool isPodDelete(TypeDecl *typ, const LineInfo &at, bool &pending);
        bool cloneResolvedType(ExprVar *expr, const TypeDeclPtr &type);
        void reportPendingType(const string &name, const LineInfo &at);
        void waitForResult(Function *callee);
        void visitResultWaiters();

        bool isPodDelete(TypeDecl *typ, das_set<Structure *> &dep, bool &hasHeap, string *why = nullptr);

        virtual void preVisit(ExprLet *expr) override;
        virtual void preVisitLet(ExprLet *expr, const VariablePtr &var, bool last) override;
        virtual void preVisitLetInit(ExprLet *expr, const VariablePtr &var, Expression *init) override;
        bool isEmptyInit(const VariablePtr &var) const;
        virtual VariablePtr visitLet(ExprLet *expr, const VariablePtr &var, bool last) override;
        ExpressionPtr promoteCloneInit(const VariablePtr &var);
        bool clonesString(const TypeDeclPtr &source) const;
        ExpressionPtr cloneStringValue(const LineInfo &at, const ExpressionPtr &source) const;
        ExpressionPtr promoteToCloneToMove(const VariablePtr &var);
        bool canRelaxAssign(Expression *init) const;
        bool needsExplicitMove(const TypeDeclPtr &elemType, Expression *init);
        bool isUnresolvedCall(Expression *source) const;
        bool isNamedSource(Expression *source) const;
        ExpressionPtr moveToLocal(Expression *source);
        ExprCall *cloneToMove(const LineInfo &at, const ExpressionPtr &source) const;
        ExpressionPtr moveCopyableElement(Expression *init);
        ExpressionPtr moveCopyableReturn(ExprReturn *expr, const TypeDeclPtr &resType, bool inBlock);
        virtual ExpressionPtr visitLetInit(ExprLet *expr, const VariablePtr &var, Expression *init) override;

        void expandTupleName(const string &name, const LineInfo &varAt, bool canShadow = false,
            CompilationError shadowError = CompilationError::already_declared_local_variable);

        virtual ExpressionPtr visit(ExprLet *expr) override;
        // ExprCallMacro
        virtual void preVisit(ExprCallMacro *expr) override;
        virtual ExpressionPtr visit(ExprCallMacro *expr) override;
        // ExprLooksLikeCall
        virtual bool canVisitLooksLikeCall(ExprLooksLikeCall *call) override;
        virtual void preVisit(ExprLooksLikeCall *call) override;
        virtual ExpressionPtr visit(ExprLooksLikeCall *call) override;
        virtual ExpressionPtr visitLooksLikeCallArg(ExprLooksLikeCall *call, Expression *arg, bool last) override;
        // ExprNamedCall
        virtual bool canVisitNamedCall(ExprNamedCall *call) override;
        bool demoteCallArguments(ExprNamedCall *expr, const FunctionPtr &pFn, vector<ExpressionPtr> &newCallArguments);
        ExpressionPtr demoteCall(ExprNamedCall *expr, const FunctionPtr &pFn);
        virtual void preVisit(ExprNamedCall *call) override;
        virtual MakeFieldDeclPtr visitNamedCallArg(ExprNamedCall *call, MakeFieldDecl *arg, bool last) override;

        typedef vector<pair<Function *, int>> RankedMatchingFunctions;

        int sortCandidates(RankedMatchingFunctions &ranked, MatchingFunctions &candidates, int nArgs);

        int prepareCandidates(MatchingFunctions &candidates, const vector<TypeDeclPtr> &nonNamedArguments, const vector<MakeFieldDeclPtr> &arguments, bool inferAuto, bool inferBlocks);

        void reportMissing(ExprNamedCall *expr, const vector<TypeDeclPtr> &nonNamedArguments, const string &msg, bool reportDetails,
                           CompilationError cerror = CompilationError::function_not_found, const string &moreError = "");
        void reportExcess(ExprNamedCall *expr, const vector<TypeDeclPtr> &nonNamedArguments, const string &msg, MatchingFunctions can1, const MatchingFunctions &can2,
                          CompilationError cerror = CompilationError::function_not_found);

        int prepareCandidates(MatchingFunctions &candidates, const vector<TypeDeclPtr> &nonNamedArguments, bool inferAuto, bool inferBlocks);

        string reportMethodVsCall(ExprLooksLikeCall *expr);

        void reportMissing(ExprLooksLikeCall *expr, const vector<TypeDeclPtr> &types,
                           const string &msg, bool reportDetails,
                           CompilationError cerror = CompilationError::function_not_found);
        void reportExcess(ExprLooksLikeCall *expr, const vector<TypeDeclPtr> &types,
                          const string &msg, MatchingFunctions can1, const MatchingFunctions &can2,
                          CompilationError cerror = CompilationError::function_not_found);
        virtual ExpressionPtr visit(ExprNamedCall *expr) override;
        // ExprCall
        virtual bool canVisitCall(ExprCall *call) override;
        void markNoDiscard(Expression *expr);
        virtual void preVisit(ExprCall *call) override;
        bool isConsumeArgumentFunc(Function *fn);
        bool isConsumeArgumentCall(Expression *arg);
        virtual void preVisitCallArg(ExprCall *call, Expression *arg, bool last) override;
        virtual ExpressionPtr visitCallArg(ExprCall *call, Expression *arg, bool last) override;
        string getGenericInstanceName(const Function *fn) const;
        string callCloneName(const string &name);

        // however many casts is where its at
        static int argumentDistance(const TypeDecl &argType, const TypeDecl &funType);
        static int computeSubstituteDistance(const vector<TypeDeclPtr> &arguments, const FunctionPtr &fn);
        static int computeNamedSubstituteDistance(const vector<MakeFieldDeclPtr> &arguments, const FunctionPtr &fn);

        // -1 - less specialized, +1 - more specialized, 0 - we don't know
        int moreSpecialized(const TypeDeclPtr &t1, const TypeDeclPtr &t2, TypeDeclPtr &passType) const;

        // compares two generics
        //  one generic is more specialized than the other, if ALL arguments are more specialized or the
        bool copmareFunctionSpecialization(const FunctionPtr &f1, const FunctionPtr &f2, ExprLooksLikeCall *expr) const;

        static void applyLSP(const vector<TypeDeclPtr> &arguments, MatchingFunctions &functions, const vector<MakeFieldDeclPtr> &named = {});

        bool reportOp2Errors(ExprLooksLikeCall *expr);
        enum class InferCallError {
            functionOrGeneric,
            operatorOp2,
            operatorOp2Borrow,
            tryOperator
        };

        bool inferArguments(vector<TypeDeclPtr> &types, const vector<ExpressionPtr> &arguments);

        FunctionPtr inferFunctionCall(ExprLooksLikeCall *expr, InferCallError cerr = InferCallError::functionOrGeneric, Function *lookupFunction = nullptr, bool failOnMissingCtor = true, bool visCheck = true, TypeDeclPtr *aliasSubstitution = nullptr);
        ExpressionPtr inferGenericOperator3(const string &opN, const LineInfo &expr_at, ExpressionPtr arg0, ExpressionPtr arg1, ExpressionPtr arg2, InferCallError err = InferCallError::tryOperator);
        ExpressionPtr inferGenericOperator(const string &opN, const LineInfo &expr_at, ExpressionPtr arg0, ExpressionPtr arg1, InferCallError err = InferCallError::tryOperator);
        ExpressionPtr inferGenericOperatorWithName(const string &opN, const LineInfo &expr_at, ExpressionPtr arg0, const string &arg1, InferCallError err = InferCallError::tryOperator);
        ExpressionPtr inferNamedThenByNameOperator(const string &namedOpN, const string &byNameOpN, const LineInfo &expr_at, ExpressionPtr arg0, const string &name);

        ScopedName findScopedName(const string &name) const;
        Variable *findMatchingBlockOrLambdaVariable(const string &name);

        bool isCloneArrayExpression(ExprCall *expr) const;

        virtual ExpressionPtr visit(ExprCall *expr) override;
        // StringBuilder
        virtual void preVisitStringBuilderElement(ExprStringBuilder *sb, Expression *expr, bool last) override;
        virtual ExpressionPtr visitStringBuilderElement(ExprStringBuilder *, Expression *expr, bool) override;
        virtual ExpressionPtr visit(ExprStringBuilder *expr) override;
        // make variant
        virtual void preVisit(ExprMakeVariant *expr) override;
        virtual MakeFieldDeclPtr visitMakeVariantField(ExprMakeVariant *expr, int index, MakeFieldDecl *decl, bool last) override;
        virtual ExpressionPtr visit(ExprMakeVariant *expr) override;
        // make structure
        void describeLocalType(vector<string> &results, TypeDecl *tp, const string &prefix, das_set<Structure *> &dep) const;
        string describeLocalType(TypeDecl *tp) const;
        virtual bool canVisitMakeStructure ( ExprMakeStruct * expr ) override;
        virtual void preVisit(ExprMakeStruct *expr) override;
        bool convertCloneSemanticsToExpression(ExprMakeStruct *expr, int index, MakeFieldDecl *decl);
        void convertCloneFieldToMove(const TypeDeclPtr &fieldType, MakeFieldDecl *decl);
        virtual MakeFieldDeclPtr visitMakeStructureField(ExprMakeStruct *expr, int index, MakeFieldDecl *decl, bool last) override;
        virtual ExpressionPtr structToTuple(const TypeDeclPtr &makeType, const MakeStructPtr &st, const LineInfo &at);
        virtual ExpressionPtr visit(ExprMakeStruct *expr) override;
        // make tuple
        virtual void preVisit(ExprMakeTuple *expr) override;
        virtual ExpressionPtr visitMakeTupleIndex(ExprMakeTuple *expr, int index, Expression *init, bool lastField) override;
        virtual ExpressionPtr visit(ExprMakeTuple *expr) override;
        // make array
        virtual void preVisit(ExprMakeArray *expr) override;
        virtual bool canVisitMakeArray(ExprMakeArray *expr) override;
        virtual bool canVisitMakeArrayIndex(ExprMakeArray *expr, int index, Expression *init, bool last) override;
        virtual ExpressionPtr visitMakeArrayIndex(ExprMakeArray *expr, int index, Expression *init, bool last) override;
        virtual ExpressionPtr visit(ExprMakeArray *expr) override;
        // array comprehension
        virtual void preVisit(ExprArrayComprehension *expr) override;
        virtual void preVisitArrayComprehensionSubexpr(ExprArrayComprehension *expr, Expression *subexpr) override;
        virtual void preVisitArrayComprehensionWhere(ExprArrayComprehension *expr, Expression *where) override;
        virtual ExpressionPtr visit(ExprArrayComprehension *expr) override;
    };

    void inferTypes ( Program * program, TextWriter & logs, ModuleGroup & libGroup );
    void inferTypesDirty ( Program * program, TextWriter & logs, bool verbose, bool keepFoldedIfShape = false, das_hash_map<uint64_t, OverloadIndex> * libraryOverloadIndex = nullptr );
    void forgetInferredDeclarations ( Program * program );
    InferCollectPolicy inferCollectPolicy ( Program * program );
    uint64_t gcCollectModuleRoot ( Program * program, uint64_t lastCount, const InferCollectPolicy & policy, const vector<FunctionPtr> * pendingFunctions = nullptr );
    uint64_t gcCollectModuleRoot ( Program * program, uint64_t lastCount );
}
