#pragma once

#include "daScript/misc/platform.h"
#include "daScript/misc/vectypes.h"
#include "daScript/misc/type_name.h"
#include "daScript/misc/arraytype.h"
#include "daScript/simulate/cast.h"
#include "daScript/simulate/runtime_string.h"
#include "daScript/simulate/debug_info.h"
#include "daScript/simulate/heap.h"
#include "daScript/simulate/name_lookup.h"

#include "daScript/simulate/simulate_visit_op.h"

namespace das
{
    #define DAS_BIND_FUN(a)                     decltype(&a), a
    #define DAS_BIND_MEMBER_FUN(a)              decltype(&a), &a
    #define DAS_BIND_PROP(BIGTYPE,FIELDNAME)    decltype(&BIGTYPE::FIELDNAME), &BIGTYPE::FIELDNAME
    #define DAS_BIND_FIELD(BIGTYPE,FIELDNAME)   decltype(das::declval<BIGTYPE>().FIELDNAME), offsetof(BIGTYPE,FIELDNAME)

    #define DAS_CALL_METHOD(mname)              DAS_BIND_FUN(mname::invoke)

    #ifndef DAS_ENABLE_STACK_WALK
    #define DAS_ENABLE_STACK_WALK   1
    #endif

    #ifndef DAS_ENABLE_EXCEPTIONS
    #define DAS_ENABLE_EXCEPTIONS   0
    #endif

    #if DAS_ENABLE_PROFILER
        #define DAS_PROFILE_NODE    profileNode(this);
    #else
        #define DAS_PROFILE_NODE
    #endif

    #if DAS_ENABLE_KEEPALIVE
        #define DAS_KEEPALIVE_CALL(context) do { if ( (context)->keepAliveDue() ) os_keepalive_call((context)); } while ( 0 )
        #define DAS_KEEPALIVE_LOOP(context) do { if ( (context)->keepAliveDue() ) os_keepalive_loop((context)); } while ( 0 )
    #else
        #define DAS_KEEPALIVE_CALL(context)
        #define DAS_KEEPALIVE_LOOP(context)
    #endif

    class Context;
    struct SimNode;
    struct Block;
    struct SimVisitor;

    enum class ContextCategory : uint32_t {
        none =              0
    ,   dead =              (1<<0)
    ,   debug_context =     (1<<1)
    ,   thread_clone =      (1<<2)
    ,   job_clone =         (1<<3)
    ,   opengl =            (1<<4)
    ,   debugger_tick =     (1<<5)
    ,   debugger_attached = (1<<6)
    ,   macro_context     = (1<<7)
    ,   folding_context =   (1<<8)
    ,   audio_context =     (1<<9)
    };

    struct GlobalVariable {
        char *          name;
        VarInfo *       debugInfo;
        SimNode *       init;
        uint64_t        mangledNameHash;
        uint32_t        size;
        uint32_t        offset;
        union {
            struct {
                bool    shared : 1;
            };
            uint32_t    flags;
        };
    };

    struct SimFunction {
        char *      name;
        char *      mangledName;
        SimNode *   code;
        FuncInfo *  debugInfo;
        uint64_t    mangledNameHash;
        void *      aotFunction;
        // native JIT entry (the SimNode_Jit::func mirror), type JitFunction. Mutually exclusive
        // with aotFunction, so the invoke fastpaths test aot first, then jit, then fall to
        // code->eval. Written at install time (before any dispatch); the team publish/claim
        // seq_cst pair orders it for workers. Fork/clone contexts share the functions array,
        // so one write is global.
        void *      jitFunction;
        uint32_t    stackSize;
        union {
            uint32_t    flags;
            struct {
                bool    aot : 1;
                bool    fastcall : 1;
                bool    builtin : 1;
                bool    jit : 1;
                bool    unsafe : 1;
                bool    cmres : 1;
                bool    pinvoke : 1;
                bool    wide : 1;
            };
        };
        DAS_API const LineInfo * getLineInfo() const;
    };

    template <typename TT>
    __forceinline TT * copyNodeArray ( NodeAllocator * code, const TT * src, uint32_t count ) {
        TT * dst = (TT *) code->allocate(count * sizeof(TT));
        memcpy(dst, src, count * sizeof(TT));
        return dst;
    }

    struct DAS_API SimNode {
        SimNode ( const LineInfo & at ) : debugInfo(at) {}
        virtual SimNode * copyNode ( Context & context, NodeAllocator * code );
        virtual vec4f DAS_EVAL_ABI eval ( Context & ) = 0;
        virtual SimNode * visit ( SimVisitor & vis );
        virtual char *      evalPtr ( Context & context );
        virtual bool        evalBool ( Context & context );
        virtual float       evalFloat ( Context & context );
        virtual double      evalDouble ( Context & context );
        virtual int32_t     evalInt ( Context & context );
        virtual uint32_t    evalUInt ( Context & context );
        virtual int64_t     evalInt64 ( Context & context );
        virtual uint64_t    evalUInt64 ( Context & context );
        virtual void        evalTo ( Context & context, char * dst );
        LineInfo debugInfo;
        enum : uint32_t {
            rtti_SourceBase         = 1u<<0,
            rtti_Block              = 1u<<1,
            rtti_If                 = 1u<<2,
            rtti_Instrument         = 1u<<3,
            rtti_InstrumentFunction = 1u<<4,
            rtti_Jit                = 1u<<5,
            rtti_KeepAlive          = 1u<<6,
            rtti_CallBase           = 1u<<7,
            rtti_ErrorMessage       = 1u<<8,
            rtti_TypeInfo           = 1u<<9,
        };
        virtual uint32_t rtti_node_flags() const { return 0; }
        bool rtti_node_isSourceBase() const { return rtti_node_flags() & rtti_SourceBase; }
        bool rtti_node_isBlock() const { return rtti_node_flags() & rtti_Block; }
        bool rtti_node_isIf() const { return rtti_node_flags() & rtti_If; }
        bool rtti_node_isInstrument() const { return rtti_node_flags() & rtti_Instrument; }
        bool rtti_node_isInstrumentFunction() const { return rtti_node_flags() & rtti_InstrumentFunction; }
        bool rtti_node_isJit() const { return rtti_node_flags() & rtti_Jit; }
        bool rtti_node_isKeepAlive() const { return rtti_node_flags() & rtti_KeepAlive; }
        bool rtti_node_isCallBase() const { return rtti_node_flags() & rtti_CallBase; }
        bool rtti_node_isErrorMessage() const { return rtti_node_flags() & rtti_ErrorMessage; }
        void operator delete ( void * ) = delete;
    protected:
        ~SimNode() {}
    };

    template <typename TT> struct evalNode;
    template <> struct evalNode<bool> { static __forceinline bool eval(Context & context, SimNode * node) { return node->evalBool(context); } };
    template <> struct evalNode<int32_t> { static __forceinline int32_t eval(Context & context, SimNode * node) { return node->evalInt(context); } };
    template <> struct evalNode<uint32_t> { static __forceinline uint32_t eval(Context & context, SimNode * node) { return node->evalUInt(context); } };
    template <> struct evalNode<int64_t> { static __forceinline int64_t eval(Context & context, SimNode * node) { return node->evalInt64(context); } };
    template <> struct evalNode<uint64_t> { static __forceinline uint64_t eval(Context & context, SimNode * node) { return node->evalUInt64(context); } };
    template <> struct evalNode<float> { static __forceinline float eval(Context & context, SimNode * node) { return node->evalFloat(context); } };
    template <> struct evalNode<double> { static __forceinline double eval(Context & context, SimNode * node) { return node->evalDouble(context); } };

    struct alignas(16) Prologue {
        union {
            FuncInfo *  info;
            Block *     block;
        };
        union {
            struct {
                const char * fileName;
                LineInfo *   functionLine;
                int32_t      stackSize;
                union {
                    uint32_t flags;
                    // By default it's AOT Prologue.
                    struct {
                        bool is_jit : 1;
                    };
                };
            };
            struct {
                vec4f *     arguments;
                void *      cmres;
                LineInfo *  line;
            };
        };
    };

    struct BlockArguments {
        vec4f *     arguments;
        char *      copyOrMoveResult;
    };

    enum EvalFlags : uint32_t {
        stopForBreak        = 1 << 0
    ,   stopForReturn       = 1 << 1
    ,   stopForContinue     = 1 << 2
    ,   jumpToLabel         = 1 << 3
    ,   yield               = 1 << 4
    ,   stopForAbort        = 1 << 5
    };

#define DAS_PROCESS_LOOP_FLAGS_LABELED(beginLabel,endLabel,howtocontinue) \
    {   if (context.stopFlags) { \
        if (context.stopFlags & EvalFlags::stopForContinue) { \
            context.stopFlags &= ~EvalFlags::stopForContinue; \
            howtocontinue; \
        } else if (context.stopFlags&EvalFlags::jumpToLabel) { \
            uint32_t labelOfs = this->ownedLabel(context.gotoLabel); \
            if ( labelOfs!=-1U ) { \
                context.stopFlags &= ~EvalFlags::jumpToLabel; \
                body = this->list + labelOfs; \
                goto beginLabel; \
            } \
        } \
        goto endLabel; \
    } }

#define DAS_PROCESS_LOOP_FLAGS(howtocontinue) \
    DAS_PROCESS_LOOP_FLAGS_LABELED(loopbegin,loopend,howtocontinue)

#define DAS_PROCESS_LOOP1_FLAGS(howtocontinue) \
    {   if (context.stopFlags) { \
        if (context.stopFlags & EvalFlags::stopForContinue) { \
            context.stopFlags &= ~EvalFlags::stopForContinue; \
            howtocontinue; \
        } \
        goto loopend; \
    } }

#define DAS_PROCESS_KEEPALIVE_LOOP1_FLAGS(howtocontinue) \
    { DAS_KEEPALIVE_LOOP(&context); \
        if (context.stopFlags) { \
        if (context.stopFlags & EvalFlags::stopForContinue) { \
            context.stopFlags &= ~EvalFlags::stopForContinue; \
            howtocontinue; \
        } \
        goto loopend; \
    } }

    // include/daScript/simulate/ARCHITECTURE.md#exception-type-identity
    class DAS_API dasException final : public std::exception {
    public:
        ~dasException() noexcept override;
        dasException ( const char * why, const LineInfo & at )
            : exceptionAt(at), exceptionWhat(why ? why : "") {}
        virtual char const* what() const noexcept override {
            return exceptionWhat.empty() ? "unknown exception" : exceptionWhat.c_str();
        }
    public:
        LineInfo exceptionAt;
        das::string exceptionWhat;
    };

    struct DAS_API SimVisitor {
        virtual ~SimVisitor () = default;
        virtual void preVisit ( SimNode * ) { }
        virtual void cr () {}
        virtual void op ( const char * /* name */, uint32_t /* sz */ = 0, const string & /* TT */ = string() ) {}
        virtual void opHashed ( const char * name, uint32_t sz, const char * TT, uint64_t /* nameHash */ ) { op(name, sz, TT); }
        virtual void sp ( uint32_t /* stackTop */,  const char * /* op */ = "#sp" ) { }
        virtual void arg ( int32_t /* argV */,  const char * /* argN */  ) { }
        virtual void arg ( uint32_t /* argV */,  const char * /* argN */  ) { }
        virtual void arg ( const char * /* argV */,  const char * /* argN */  ) { }
        virtual void arg ( vec4f /* argV */,  const char * /* argN */  ) { }
        virtual void arg ( int64_t /* argV */,  const char * /* argN */  ) { }
        virtual void arg ( uint64_t /* argV */,  const char * /* argN */  ) { }
        virtual void arg ( float /* argV */,  const char * /* argN */  ) { }
        virtual void arg ( double /* argV */,  const char * /* argN */  ) { }
        virtual void arg ( bool /* argV */,  const char * /* argN */  ) { }
        virtual void arg ( Func /* fun */,  const char * /* mangledName */, const char * /* argN */ ) { }
        virtual void arg ( Func /* fun */,  uint32_t /* mangledName */, const char * /* argN */ ) { }
        virtual void sub ( SimNode ** nodes, uint32_t count, const char * );
        virtual SimNode * sub ( SimNode * node, const char * /* opN */ = "subexpr" ) { return node->visit(*this); }
        virtual SimNode * visit ( SimNode * node ) { return node; }
        bool readsNames = true;
    };

    void printSimNode ( TextWriter & ss, Context * context, SimNode * node, bool debugHash=false );
    class Function;
    void printSimFunction ( TextWriter & ss, Context * context, Function * fun, SimNode * node, bool debugHash=false );
    DAS_API uint64_t getSemanticHash ( SimNode * node, Context * context );

    class StackWalker : public ptr_ref_count {
    public:
        virtual bool canWalkArguments () { return true; }
        virtual bool canWalkVariables () { return true; }
        virtual bool canWalkOutOfScopeVariables() { return true; }
        virtual void onBeforeCall ( Prologue *, char * ) { }
        virtual void onCallAOT ( Prologue *, const char * ) { }
        virtual void onCallJIT ( Prologue *, const char * ) { }
        virtual void onCallAt ( Prologue *, FuncInfo *, LineInfo * ) { }
        virtual void onCall ( Prologue *, FuncInfo * ) { }
        virtual void onAfterPrologue ( Prologue *, char * ) { }
        virtual void onArgument ( FuncInfo *, int, VarInfo *, vec4f ) { }
        virtual void onBeforeVariables ( ) { }
        virtual void onVariable ( FuncInfo *, LocalVariableInfo *, void *, bool ) { }
        virtual bool onAfterCall ( Prologue * ) { return true; }
        virtual void onCorruptStack ( Prologue * ) { }
    };
    typedef StackWalker * StackWalkerPtr;

    DAS_API void dapiStackWalk ( StackWalkerPtr walker, Context & context, const LineInfo & at );
    int32_t dapiStackDepth ( Context & context );

    void os_keepalive_call ( Context * );
    void os_keepalive_loop ( Context * );

    typedef shared_ptr<Context> ContextPtr;

    // todo: Move this structs to separate file
    struct CodeOfPolicies;
    struct AnnotationArgumentList;

    DAS_SIMNODE_CLASSES_BEGIN
    class DAS_API Context : public ptr_ref_count, public enable_shared_from_this<Context> {
        template <typename TT> friend struct SimNode_GetGlobalR2V;
        friend struct SimNode_GetGlobal;
        template <typename TT> friend struct SimNode_GetSharedR2V;
        friend struct SimNode_GetShared;
        friend struct SimNode_TryCatch;
        friend struct SimNode_FuncConstValue;
        friend class Program;
        friend class Module;
    public:
        struct CopyOptions
        {
            uint32_t category = 0;
            uint32_t stackSize = 0;
            bool skipInitScript = false;    // pure-data fork: skip running the global init (and, symmetrically, shutdown) script
        };

        static constexpr uint32_t CONTEXT_MAGIC = 0xDA514C09;  // "das" + "ctx" + version
        uint32_t context_magic = CONTEXT_MAGIC;
        Context(uint32_t stackSize = 16*1024, bool ph = false);
        Context(const Context &, uint32_t category_);
        Context(const Context & ctx, const CopyOptions & opts);
        Context(const Context &) = delete;
        Context & operator = (const Context &) = delete;
        virtual ~Context();
        void setup(int totalVars, uint32_t globalStringHeapSize, CodeOfPolicies policies, AnnotationArgumentList options);
        void applyPolicies(uint32_t globalStringHeapSize, const CodeOfPolicies & policies, const AnnotationArgumentList & options);
        void strip();
        void logMemInfo(TextWriter & tw);

        void makeWorkerFor(const Context & ctx);

        uint64_t getGlobalSize() const { return globalsSize; }
        uint64_t getSharedSize() const { return sharedSize; }
        void updateSharedGlobalSize(uint64_t sharedDiff, uint64_t globalDiff) {
            sharedSize += sharedDiff;
            globalsSize += globalDiff;
        }

        void onAllocateString ( void * ptr, uint64_t size, bool tempString, const LineInfo & at );
        void onFreeString ( void * ptr, bool tempString, const LineInfo & at );
        void onAllocate ( void * ptr, uint64_t size, const LineInfo & at );
        void onReallocate ( void * ptr, uint64_t size, void * newPtr, uint64_t newSize, const LineInfo & at );
        void onFree ( void * ptr, const LineInfo & at );

        __forceinline char * allocateIterator ( uint64_t size, const char * iterName, const LineInfo * at ) {
            auto aptr = heap->impl_allocateIterator(size, iterName);
            if ( !aptr ) throw_out_of_memory(false, size + 16, at);
            if ( instrumentAllocations ) onAllocate(aptr - 16, size + 16, at ? *at : LineInfo());
            return aptr;
        }

        __forceinline void freeIterator ( char * ptr, const LineInfo * at ) {
            if ( instrumentAllocations ) onFree(ptr - 16, at ? *at : LineInfo());
            heap->impl_freeIterator(ptr);
        }

        __forceinline char * allocate ( uint64_t size, const LineInfo * at = nullptr ) {
            auto aptr = heap->impl_allocate(size);
            if ( !aptr && size ) throw_out_of_memory(false, size, at);
            if ( instrumentAllocations ) onAllocate(aptr, size, at ? *at : LineInfo());
            return aptr;
        }

        __forceinline char * reallocate ( char * ptr, uint64_t oldSize, uint64_t size, const LineInfo * at ) {
            auto aptr = heap->impl_reallocate(ptr, oldSize, size);
            if ( !aptr && size ) throw_out_of_memory(false, size, at);
            if ( instrumentAllocations ) onReallocate(ptr, oldSize, aptr, size, at ? *at : LineInfo());
            return aptr;
        }

        __forceinline void free ( char * ptr, uint64_t size, const LineInfo * at = nullptr ) {
            if ( instrumentAllocations ) onFree(ptr, at ? *at : LineInfo());
            heap->impl_free(ptr, size);
        }

        __forceinline char * allocateString ( const char * text, uint64_t length, const LineInfo * at, bool tempString = false ) {
            auto astr = stringHeap->impl_allocateString(this, text, length, at);
            if ( !astr && length ) throw_out_of_memory(true, length+1, at);
            if ( instrumentAllocations ) onAllocateString(astr, length, tempString, at ? *at : LineInfo());
            return astr;
        }

        __forceinline char * allocateString ( const string & str, const LineInfo * at, bool tempString = false ) {
            auto astr = stringHeap->impl_allocateString(this, str.c_str(), uint64_t(str.size()), at);
            if ( !astr && str.size() ) throw_out_of_memory(true, uint64_t(str.size()+1), at);
            if ( instrumentAllocations ) onAllocateString(astr, str.size(), tempString, at ? *at : LineInfo());
            return astr;
        }

        __forceinline char * allocateTempString ( const char * text, uint64_t length, const LineInfo * at ) {
            return allocateString(text, length, at, /*temp*/true);
        }

        // include/daScript/simulate/ARCHITECTURE_TEMP_STRINGS.md#temp-string-buffer
        __forceinline char * allocateMaybeTempString ( const char * text, uint64_t length, const LineInfo * at ) {
            if ( tempStringWanted && !tempStringBusy && length && length<DAS_TEMP_STRING_BUFFER_SIZE && !stringHeap->isIntern() ) {
                tempStringBusy = true;
                if ( text ) memcpy(tempStringBuffer, text, length);
                tempStringBuffer[length] = 0;
                return tempStringBuffer;
            }
            return allocateString(text, length, at);
        }

        // include/daScript/simulate/ARCHITECTURE_TEMP_STRINGS.md#temp-string-buffer
        __forceinline char * takeTempStringBuffer () {
            if ( tempStringWanted && !tempStringBusy && !stringHeap->isIntern() ) {
                tempStringBusy = true;
                return tempStringBuffer;
            }
            return nullptr;
        }

        __forceinline char * allocateMaybeTempString ( const string & str, const LineInfo * at ) {
            return allocateMaybeTempString(str.c_str(), uint64_t(str.size()), at);
        }

        // include/daScript/simulate/ARCHITECTURE_TEMP_STRINGS.md#temp-string-builder
        __forceinline char * allocateBuilderTempString ( const char * text, uint64_t length, const LineInfo * at ) {
            if ( length<DAS_TEMP_STRING_BUFFER_SIZE && !stringHeap->isIntern() ) {
                tempStringBusy = true;
                memcpy(tempStringBuffer, text, length);
                tempStringBuffer[length] = 0;
                return tempStringBuffer;
            }
            auto str = allocateTempString(text, length, at);
            freeTempString(str, at);
            return str;
        }

        __forceinline void armTempString ( bool keepBusy ) {
            tempStringWanted = true;
            if ( !keepBusy ) tempStringBusy = false;
        }

    private:
        template <bool cancelPending>
        __forceinline bool freeStringStorage ( char * ptr, uint64_t length, const LineInfo * at, bool tempString ) {
            uint64_t size = length + 1;
            size = (size + 15) & ~15;
            if (stringHeap->isOwnPtr(ptr, size)) {
                if constexpr (cancelPending) {
                    if (stringDisposeQue == ptr) stringDisposeQue = nullptr;
                }
                if ( instrumentAllocations ) onFreeString(ptr, tempString, at ? *at : LineInfo());
                stringHeap->impl_freeString(ptr, length);
                return true;
            }
            return false;
        }

    public:
        __forceinline bool freeString ( char * ptr, uint64_t length, const LineInfo * at, bool tempString = false ) {
            return freeStringStorage<true>(ptr, length, at, tempString);
        }

        __forceinline void freeTempString ( char * ptr, const LineInfo * at ) {
            if ( stringHeap->isIntern() || stringHeap->isReclaimDisabled() ) return;
            if ( stringDisposeQue ) freeStringStorage<false>(stringDisposeQue,(uint64_t)strlen(stringDisposeQue),at, /*temp*/true);
            stringDisposeQue = ptr;
        }

        __forceinline char * finishTempString ( char * ptr, const LineInfo * at ) {
            tempStringWanted = false;
            if ( ptr!=tempStringBuffer ) freeTempString(ptr, at);
            return ptr;
        }

        __forceinline void * getVariable ( int index ) const {
            if ( uint32_t(index)<uint32_t(totalVariables) ) {
                const auto & gvar = globalVariables[index];
                return (gvar.shared ? shared : globals) + gvar.offset;
            } else {
                return nullptr;
            }
        }

        __forceinline VarInfo * getVariableInfo( int index ) const {
            return (uint32_t(index)<uint32_t(totalVariables)) ? globalVariables[index].debugInfo  : nullptr;;
        }

        __forceinline const GlobalVariable getGlobalVariable( int index ) const {
            return globalVariables[index];
        }

        __forceinline void simEnd() {
            thisHelper = nullptr;
        }

        __forceinline void restart( ) {
            DAS_ASSERTF(insideContext==0,"can't reset locked context");
            stopFlags = 0;
            exception = nullptr;
            last_exception = nullptr;
            fastCallDepth = 0;
            framedCallDepth = 0;
            jitStackFloor = nullptr;
        }

        __forceinline void restartHeaps() {
            DAS_ASSERTF(insideContext==0,"can't reset heaps in locked context");
            heap->reset();
            stringHeap->reset();
            stringDisposeQue = nullptr;
        }

        __forceinline uint32_t tryRestartAndLock() {
            if (insideContext == 0) {
                restart();
            }
            return lock();
        }

        __forceinline uint32_t lock() {
            return insideContext ++;
        }

        virtual uint32_t unlock() {
            return insideContext --;
        }

        __forceinline vec4f DAS_EVAL_ABI eval ( const SimFunction * fnPtr, vec4f * args = nullptr, void * res = nullptr ) {
            return callWithCopyOnReturn(fnPtr, args, res, 0);
        }

        template <typename TT>
        __forceinline void threadlock_context ( TT && subexpr ) {
            DAS_ASSERTF(contextMutex,"context mutex is not set");
            lock_guard<recursive_mutex> guard(*contextMutex);
            lock();
            subexpr();
            unlock();
        }

        vec4f ___noinline DAS_EVAL_ABI evalWithCatch ( SimFunction * fnPtr, vec4f * args = nullptr, void * res = nullptr );
        vec4f ___noinline DAS_EVAL_ABI evalWithCatch ( SimNode * node );
        // Run `subexpr`; catches dasException. Returns false on panic with the message in
        // exception/exceptionAt for getException(). Does NOT clear state -- caller must
        // clearException() (or use runWithCatchAndClear) before next eval, else it rethrows.
        bool ___noinline runWithCatch ( const callable<void()> & subexpr );
        // runWithCatch + clearException on failure. For callers that don't need the message.
        bool ___noinline runWithCatchAndClear ( const callable<void()> & subexpr );
        // Hard-zeros exception, last_exception, stopFlags. Safe on a locked context.
        void clearException();
        DAS_NORETURN_PREFIX void throw_error ( const char * message ) DAS_NORETURN_SUFFIX;
        DAS_NORETURN_PREFIX void throw_error_ex ( DAS_FORMAT_STRING_PREFIX const char * message, ... ) DAS_NORETURN_SUFFIX DAS_FORMAT_PRINT_ATTRIBUTE(2,3);
        DAS_NORETURN_PREFIX void throw_error_at ( const LineInfo & at, DAS_FORMAT_STRING_PREFIX const char * message, ... ) DAS_NORETURN_SUFFIX DAS_FORMAT_PRINT_ATTRIBUTE(3,4);
        DAS_NORETURN_PREFIX void throw_error_at ( const LineInfo * at, DAS_FORMAT_STRING_PREFIX const char * message, ... ) DAS_NORETURN_SUFFIX DAS_FORMAT_PRINT_ATTRIBUTE(3,4);
        DAS_NORETURN_PREFIX void throw_owned_error ( const LineInfo * at, string & text ) DAS_NORETURN_SUFFIX;
        DAS_NORETURN_PREFIX void throw_fatal_error ( const char * message, const LineInfo & at ) DAS_NORETURN_SUFFIX;
        DAS_NORETURN_PREFIX void rethrow () DAS_NORETURN_SUFFIX;
        DAS_NORETURN_PREFIX void throw_out_of_memory ( bool stringHeap, uint64_t size, const LineInfo * at=nullptr ) DAS_NORETURN_SUFFIX;

        __forceinline SimFunction * getFunction ( int index ) const {
            return (index>=0 && index<totalFunctions) ? functions + index : nullptr;
        }
        __forceinline int32_t getTotalFunctions() const {
            return totalFunctions;
        }
        __forceinline int32_t getTotalVariables() const {
            return totalVariables;
        }
        __forceinline int32_t getTotalInitFunctions() const {
            return totalInitFunctions;
        }
        __forceinline SimFunction * getInitFunction ( int index ) const {
            return (index>=0 && index<totalInitFunctions) ? initFunctions[index] : nullptr;
        }

        __forceinline uint32_t globalOffsetByMangledName ( uint64_t mnh ) const {
            auto offset = variableLookup->valueByMnh(mnh);
            DAS_ASSERT(offset!=NameLookup::NOT_FOUND);
            return offset;
        }
        __forceinline uint64_t adBySid ( uint64_t sid ) const {
            auto it = tabAdLookup->find(sid);
            DAS_ASSERT(it!=tabAdLookup->end());
            return it->second;
        }
        __forceinline SimFunction * fnByMangledName ( uint64_t mnh ) {
            if ( mnh==0 ) return nullptr;
            auto index = functionLookup->valueByMnh(mnh);
            return index!=NameLookup::NOT_FOUND ? functions + index : nullptr;
        }

        SimFunction * findFunction ( const char * name ) const;
        SimFunction * findFunction ( const char * name, bool & isUnique ) const;
        vector<SimFunction *> findFunctions ( const char * name ) const;
        int findVariable ( const char * name ) const;
        void stackWalk ( const LineInfo * at, bool showArguments, bool showLocalVariables );
        string getStackWalk ( const LineInfo * at, bool showArguments, bool showLocalVariables, bool showOutOfScope = false, bool stackTopOnly = false );
        void runInitScript ();
        bool runShutdownScript ();

        virtual void to_out ( const LineInfo * at, int level, const char * message );   // output to stdout or equivalent
        void to_out ( const LineInfo * at, const char * message ) {
            to_out(at, LogLevel::defaultPrint, message);
        }
        virtual void to_err ( const LineInfo * at, const char * message ) {
            // output to stderr or equivalent
            to_out(at, LogLevel::error, message);
        }
        virtual void breakPoint(const LineInfo & info, const char * reason = "breakpoint", const char * text = ""); // what to do in case of breakpoint

        __forceinline vec4f * abiArguments() {
            return abiArg;
        }

        __forceinline vec4f * abiThisBlockArguments() {
            return abiThisBlockArg;
        }

        __forceinline vec4f & abiResult() {
            return result;
        }

        template <typename TT>
        __forceinline void withPendingJumpHeld ( TT && body ) {
            auto flags = stopFlags;
            auto label = gotoLabel;
            auto returned = result;
            stopFlags = 0;
            body();
            stopFlags = flags;
            gotoLabel = label;
            result = returned;
        }

        __forceinline char * abiCopyOrMoveResult() {
            return (char *) abiCMRES;
        }

        __forceinline vec4f DAS_EVAL_ABI call(const SimFunction * fn, vec4f * args, LineInfo * line) {
            // PUSH
            char * EP, *SP;
            if (!stack.push(fn->stackSize, EP, SP)) {
                throw_error_at(line, "stack overflow while calling %s",fn->mangledName);
                return v_zero();
            }
            // fill prologue
            auto aa = abiArg;
            abiArg = args;
#if DAS_SANITIZER
            memset(stack.sp(), 0xcd, fn->stackSize);
#endif
#if DAS_ENABLE_STACK_WALK
            Prologue * pp = (Prologue *)stack.sp();
            pp->info = fn->debugInfo;
            pp->arguments = args;
            pp->cmres = nullptr;
            pp->line = line;
#endif
            // CALL
            fn->code->eval(*this);
            stopFlags = 0;
            // POP
            abiArg = aa;
            stack.pop(EP, SP);
            return result;
        }

        __forceinline void enterCheckedFastCall ( const LineInfo & at, const SimFunction * fn ) {
            if ( ++fastCallDepth > maxFastCallDepth ) {
                throw_error_at(at, "stack overflow, max_fast_call_depth %u exceeded while calling %s", maxFastCallDepth, fn->mangledName);
            }
        }

        __forceinline void enterCheckedFramedCall ( const LineInfo & at, const SimFunction * fn ) {
            if ( ++framedCallDepth > maxFramedCallDepth ) {
                throw_error_at(at, "stack overflow, max_framed_call_depth %u exceeded while calling %s", maxFramedCallDepth, fn->mangledName);
            }
        }

        __forceinline vec4f DAS_EVAL_ABI callOrFastcall(const SimFunction * fn, vec4f * args, LineInfo * line) {
            if ( fn->fastcall ) {
                auto aa = abiArg;
                abiArg = args;
                result = fn->code->eval(*this);
                stopFlags = 0;
                abiArg = aa;
                return result;
            } else {
                // PUSH
                char * EP, *SP;
                if (!stack.push(fn->stackSize, EP, SP)) {
                    throw_error_at(line, "stack overflow while calling %s",fn->mangledName);
                }
                // fill prologue
                auto aa = abiArg;
                abiArg = args;
#if DAS_SANITIZER
                memset(stack.sp(), 0xcd, fn->stackSize);
#endif
#if DAS_ENABLE_STACK_WALK
                Prologue * pp = (Prologue *)stack.sp();
                pp->info = fn->debugInfo;
                pp->arguments = args;
                pp->cmres = nullptr;
                pp->line = line;
#endif
                // CALL
                fn->code->eval(*this);
                stopFlags = 0;
                // POP
                abiArg = aa;
                stack.pop(EP, SP);
                return result;
            }
        }

        __forceinline vec4f DAS_EVAL_ABI callWithCopyOnReturn(const SimFunction * fn, vec4f * args, void * cmres, LineInfo * line) {
            // PUSH
            char * EP, *SP;
            if (!stack.push(fn->stackSize, EP, SP)) {
                throw_error_at(line, "stack overflow while calling %s",fn->mangledName);
            }
            // fill prologue
            auto aa = abiArg; auto acm = abiCMRES;
            abiArg = args; abiCMRES = cmres;
#if DAS_SANITIZER
            memset(stack.sp(), 0xcd, fn->stackSize);
#endif
#if DAS_ENABLE_STACK_WALK
            Prologue * pp = (Prologue *)stack.sp();
            pp->info = fn->debugInfo;
            pp->arguments = args;
            pp->cmres = cmres;
            pp->line = line;
#endif
            // CALL
            fn->code->eval(*this);
            stopFlags = 0;
            // POP
            abiArg = aa; abiCMRES = acm;
            stack.pop(EP, SP);
            return result;
        }

        // include/daScript/simulate/ARCHITECTURE_WIDE_VECTORS.md#wide-calls
        __forceinline void callOrFastcallTo(const SimFunction * fn, vec4f * args, char * dst, LineInfo * line) {
            if ( fn->fastcall ) {
                auto aa = abiArg;
                abiArg = args;
                fn->code->evalTo(*this, dst);
                stopFlags = 0;
                abiArg = aa;
            } else {
                callWithCopyOnReturn(fn, args, dst, line);
            }
        }

#ifdef _MSC_VER
#pragma warning(push)
#pragma warning(disable:4701)
#pragma warning(disable:4324)
#endif

        __forceinline vec4f DAS_EVAL_ABI invoke(const Block &block, vec4f * args, void * cmres, LineInfo * line ) {
            char * EP, *SP;
            vec4f * TBA = nullptr;
            char * STB = stack.bottom();
#if DAS_ENABLE_STACK_WALK
            if (!stack.push_invoke(sizeof(Prologue), block.stackOffset, EP, SP)) {
                throw_error_at(line, "stack overflow during invoke");
            }
            Prologue * pp = (Prologue *)stack.ap();
            pp->block = (Block *)(intptr_t(&block) | 1);
            pp->arguments = args;
            pp->cmres = cmres;
            pp->line = line;
#else
            stack.invoke(block.stackOffset, EP, SP);
#endif
            BlockArguments * __restrict ba = nullptr;
            BlockArguments saveArguments;
            if ( block.argumentsOffset ) {
                ba = (BlockArguments *) ( STB + block.argumentsOffset );
                saveArguments = *ba;
                ba->arguments = args;
                ba->copyOrMoveResult = (char *) cmres;
            }
            TBA = abiThisBlockArg;
            abiThisBlockArg = args;
            abiThisBlockCMRES = cmres;
            vec4f * __restrict saveFunctionArguments = abiArg;
            abiArg = block.functionArguments;
            vec4f block_result = block.body->eval(*this);
            abiArg = saveFunctionArguments;
            if ( ba ) {
                *ba = saveArguments;
            }
            abiThisBlockArg = TBA;
            stack.pop(EP, SP);
            return block_result;
        }
#ifdef _MSC_VER
#pragma warning(pop)
#endif

        template <typename Fn>
        vec4f DAS_EVAL_ABI invokeEx(const Block &block, vec4f * args, void * cmres, Fn && when, LineInfo * line);

        template <typename Fn>
        vec4f DAS_EVAL_ABI callEx(const SimFunction * fn, vec4f *args, void * cmres, LineInfo * line, Fn && when) {
            // PUSH
            char * EP, *SP;
            if(!stack.push(fn->stackSize,EP,SP)) {
                throw_error_at(line, "stack overflow while calling %s",fn->mangledName);
            }
            // fill prologue
            auto aa = abiArg; auto acm = abiCMRES;
            abiArg = args;  abiCMRES = cmres;
#if DAS_SANITIZER
            memset(stack.sp(), 0xcd, fn->stackSize);
#endif
#if DAS_ENABLE_STACK_WALK
            Prologue * pp           = (Prologue *) stack.sp();
            pp->info                = fn->debugInfo;
            pp->arguments           = args;
            pp->cmres               = cmres;
            pp->line                = line;
#endif
            // CALL
            when(fn->code);
            stopFlags = 0;
            // POP
            abiArg = aa; abiCMRES = acm;
            stack.pop(EP,SP);
            return result;
        }

        __forceinline const char * getException() const {
            return exception;
        }

        void relocateCode( bool pwh = false );
        void announceCreation();
        void collectHeap(LineInfo * at, bool stringHeap, bool validate);
        bool tryCollectHeap(LineInfo * at, bool stringHeap, bool validate);
        bool markAndSweepHeap(LineInfo * at, bool stringHeap, bool validate, string & danglingReport);
        bool collectHeapIfMostlyFree(LineInfo * at = nullptr);
        void reportAnyHeap(LineInfo * at, bool sth, bool rgh, bool rghOnly, bool errorsOnly);
        void instrumentFunction ( SimFunction * , bool isInstrumenting, uint64_t userData, bool threadLocal );
        void instrumentContextNode ( const Block & blk, bool isInstrumenting, Context * context, LineInfo * line );
        void clearInstruments();
        void runVisitor ( SimVisitor * vis ) const;

        void freeGlobalsAndShared();
        void allocateGlobalsAndShared();
        uint64_t getSharedMemorySize() const;
        uint64_t getUniqueMemorySize() const;

        void resetProfiler();
        void collectProfileInfo( TextWriter & tout );

        vector<FileInfo *> getAllFiles() const;

        char * intern ( const char * str );
        char * intern ( const char * str, uint32_t len );

        void bpcallback ( const LineInfo & at );
        void instrumentFunctionCallback ( SimFunction * sim, bool entering, uint64_t userData );
        void instrumentFunctionCallbackThreadLocal ( SimFunction * sim, bool entering, uint64_t userData );
        void instrumentCallback ( const LineInfo & at );

        uint64_t getCodeAllocatorId() { return (uint64_t) code.get(); }

#define DAS_SINGLE_STEP(context,at,forceStep) \
    context.singleStep(at,forceStep);

        __forceinline void singleStep ( const LineInfo & at, bool forceStep ) {
            if ( singleStepMode ) {
                if ( hwBpIndex!=-1 ) {
                    char reason[128];
                    snprintf(reason, sizeof(reason), "hardware breakpoint 0x%p", hwBpAddress);
                    breakPoint(at, "exception",reason);
                    hwBpIndex = -1;
                } else if ( forceStep || singleStepAt==nullptr || (singleStepAt->fileInfo!=at.fileInfo || singleStepAt->line!=at.line) ) {
                    singleStepAt = &at;
                    bpcallback(at);
                }
            }
        }

        __forceinline void setSingleStep ( bool step ) { singleStepMode = step; }
        static uint32_t singleStepModeOffset () { return uint32_t(offsetof(Context, singleStepMode)); }
        void triggerHwBreakpoint ( void * addr, int index );

        __forceinline bool isGlobalPtr ( char * ptr ) const { return globals<=ptr && ptr<(globals+globalsSize); }
        __forceinline bool isSharedPtr ( char * ptr ) const { return shared<=ptr && ptr<(shared+sharedSize); }

        void addGcRoot ( void * ptr, TypeInfo * type );
        void removeGcRoot ( void * ptr );
        template <typename TT>
        __forceinline void foreach_gc_root ( TT && fn ) {
            for ( auto & gr : gcRoots ) {
                fn(gr.first, gr.second);
            }
        }
    public:
        unique_ptr<StringHeapAllocator>  stringHeap;
        unique_ptr<AnyHeapAllocator>     heap;
        shared_ptr<ConstStringAllocator> constStringHeap;
        shared_ptr<NodeAllocator>       code;
        shared_ptr<DebugInfoAllocator>  debugInfo;
        char *                          stringDisposeQue = nullptr;
        bool                            tempStringWanted = false;
        bool                            tempStringBusy = false;
        char                            tempStringBuffer[DAS_TEMP_STRING_BUFFER_SIZE];
        vec4f *                         tempSiteArgs = nullptr;
        uint64_t *                      annotationData = nullptr;
        char *                          globals = nullptr;
        char *                          shared = nullptr;
        StackAllocator                  stack;
        uint32_t                        insideContext = 0;
        bool                            persistent = false;
        bool                            ownStack = false;
        bool                            shutdown = false;
        bool                            breakOnException = false;
        bool                            alwaysErrorOnException = false;
        bool                            alwaysStackWalkOnException = false;
        bool                            showLocalVariablesOnException = false;
        bool                            showArgumentsOnException = false;
        bool                            instrumentAllocations = false;
        bool                            gcEnabled = false;
        uint64_t gcCollections = 0, gcTotalUsec = 0, gcLastUsec = 0, gcPeakUsec = 0;
        uint64_t gcHeapReclaimed = 0, gcStringReclaimed = 0;
        int64_t gcLastTick = 0;
        bool gcPressureInitialized = false;
        uint64_t gcHeapBaseline = 0, gcStringBaseline = 0;
        uint64_t gcHeapBudget = 8ull << 20, gcStringBudget = 8ull << 20;
        bool                            gcLogTime = false;          // log per-phase heap GC timing
        bool                            failed = false;
        bool                            verySafeContext = false;    // when true, array and table reserves don't free memory (unless the container's scratch flag or a scratch_* one-shot opts out)
        uint64_t                        maxUnreservedSize = 64ull<<20;  // mirrors CodeOfPolicies::max_unreserved_size (assigned in setup/simulate; this initializer covers raw contexts)
        bool                            sharedPtrContext = false;   // there is a shared ptr to this context
        bool                            skipInitShutdownScript = false; // this (cloned) context skipped global init, so skip shutdown too
        // atomic (relaxed): a job's post-notify cleanup reads these on a worker while the main
        // thread may already be toggling them for the next batch — either value is coherent at
        // the boundary (the fork either pools or deletes), it just must not be a data race
        atomic<bool>                    keepForkContexts{false};    // pool job-fork contexts on this context instead of clone/destroy per job
        atomic<bool>                    forkSkipInitScript{false};  // when pooling, clone job-forks with CopyOptions::skipInitScript (pure-data jobs)
        atomic<bool>                    forkSkipHeapReset{false};   // when pooling, skip restartHeaps() on reuse (pure-compute jobs whose only fork-heap alloc, the lambda capture, is freed LIFO per job — see acquireForkContext)
    public:
        // Job-fork context pooling (opt-in via keepForkContexts). Forks are reused across new_job
        // dispatches instead of cloned/destroyed each time; acquire runs on the dispatching thread,
        // release on the worker thread, so the pool is mutex-guarded. Only safe for pure-data jobs.
        urange64 getIdleForkMemory(int kind);
        Context * acquireForkContext ( uint32_t category );
        void releaseForkContext ( Context * forkContext );
    public:
        string                          name;
        Bitfield                        category = Bitfield(0u);
    public:
        vec4f *         abiThisBlockArg;
        void *          abiThisBlockCMRES = nullptr;
        vec4f *         abiArg;
        void *          abiCMRES;
    public:
        LineInfo        exceptionAt;
        string          exceptionMessage;
        const char *    exception = nullptr;
        const char *    last_exception = nullptr;
        jmp_buf *       throwBuf = nullptr;
    protected:
        friend void fusionContext( Context & context, TextWriter & logs, bool enableFusion );

        GlobalVariable * globalVariables = nullptr;
        SimFunction * functions = nullptr;
        SimFunction ** initFunctions = nullptr;
        SimFunction ** shutdownFunctions = nullptr;
        uint64_t sharedSize = 0;
        uint64_t globalsSize = 0;
        uint32_t globalInitStackSize = 0;
        int totalVariables = 0;
        int totalFunctions = 0;
        int totalInitFunctions = 0;
        int totalShutdownFunctions = 0;
        bool    globalsOwner = true;
        bool    sharedOwner = true;
    public:
        SimNode * aotInitScript = nullptr;
        typedef void ( * JitInitScriptFn ) ( void * context );
        JitInitScriptFn jitInitScript = nullptr;
    protected:
        void *          hwBpAddress = nullptr;
        const LineInfo * singleStepAt = nullptr;
        int32_t         hwBpIndex = -1;
        volatile bool   singleStepMode = false;
    public:
        bool            debugger = false;
    public:
        shared_ptr<NameLookup> functionLookup;
        shared_ptr<NameLookup> variableLookup;
        shared_ptr<das_hash_map<uint64_t,uint64_t>> tabAdLookup;
    public:
        class Program * thisProgram = nullptr;
        class DebugInfoHelper * thisHelper = nullptr;
    public:
        vec4f result;
        uint32_t stopFlags = 0;
        uint32_t gotoLabel = 0;
    public:
        recursive_mutex * contextMutex = nullptr;
    protected:
        das_hash_map<void *, TypeInfo *> gcRoots;
    public:
        das_hash_map<TypeInfo *, TypeInfo *> captureByValueTypes;   // a job lambda's capture type with the ref stripped, one per clone function, owned by this context's code arena
    public:
        int32_t         fnDepth = 0;
    public:
        vector<FileInfo*>  deleteUponFinish;
    protected:
        vector<Context *>               forkContextPool;
        mutex                           forkContextPoolMutex;
        atomic<int32_t>                 forkContextsBorrowed{0};    // acquired and not yet released; the destructor waits for zero
    public:
        // include/daScript/simulate/ARCHITECTURE.md#fastcall-depth-guard
        uint32_t                        fastCallDepth = 0;
        uint32_t                        maxFastCallDepth = 0;       //! fixed at simulate: 0 exactly when the program carries no guarded fastcall nodes
        uint32_t                        framedCallDepth = 0;
        uint32_t                        maxFramedCallDepth = 0;           //! fixed at simulate: 0 exactly when the program carries no guarded framed-call nodes
        // include/daScript/simulate/ARCHITECTURE_JIT_STACK.md#jit-stack-guard
        char *                          jitStackFloor = nullptr;
        // include/daScript/simulate/ARCHITECTURE_JIT_STACK.md#jit-keep-alive
        static constexpr uint32_t       KEEP_ALIVE_ROUNDS = 256;
        uint32_t                        keepAliveLeft = KEEP_ALIVE_ROUNDS;
        __forceinline bool keepAliveDue () {
            if ( --keepAliveLeft ) return false;
            keepAliveLeft = KEEP_ALIVE_ROUNDS;
            return true;
        }
    };

    struct das_fast_call_guard {
        __forceinline das_fast_call_guard ( Context * __context__, uint32_t cap, const char * fn )
            : context(__context__) {
            if ( ++context->fastCallDepth > cap ) {
                context->throw_error_ex("stack overflow, max_fast_call_depth %u exceeded while calling %s", cap, fn);
            }
        }
        __forceinline ~das_fast_call_guard () {
            context->fastCallDepth --;
        }
        Context * context;
    };

    class SharedStackGuard {
    public:
        inline static DAS_THREAD_LOCAL(StackAllocator *) lastContextStack;
        SharedStackGuard() = delete;
        SharedStackGuard(const SharedStackGuard &) = delete;
        SharedStackGuard & operator = (const SharedStackGuard &) = delete;
        __forceinline SharedStackGuard(Context & currentContext, StackAllocator & shared_stack) : savedStack(0) {
            savedStack.copy(currentContext.stack);
            currentContext.stack.copy(*lastContextStack ? **lastContextStack : shared_stack);
            saveLastContextStack = *lastContextStack;
            *lastContextStack = &currentContext.stack;
        }
        __forceinline ~SharedStackGuard() {
            (*lastContextStack)->copy(savedStack);
            *lastContextStack = saveLastContextStack;
            savedStack.letGo();
        }
    protected:
        StackAllocator savedStack;
        StackAllocator *saveLastContextStack = nullptr;
    };

    struct DataWalker;

#if DAS_ENABLE_PROFILER

__forceinline void profileNode ( SimNode * node ) {
    if ( auto fi = node->debugInfo.fileInfo ) {
        auto li = node->debugInfo.line;
        auto & pdata = fi->profileData;
        if ( pdata.size() <= li ) pdata.resize ( li + 1 );
        pdata[li] ++;
    }
}

#endif

#define DAS_EVAL_NODE               \
    EVAL_NODE(Ptr,char *);          \
    EVAL_NODE(Int,int32_t);         \
    EVAL_NODE(UInt,uint32_t);       \
    EVAL_NODE(Int64,int64_t);       \
    EVAL_NODE(UInt64,uint64_t);     \
    EVAL_NODE(Float,float);         \
    EVAL_NODE(Double,double);       \
    EVAL_NODE(Bool,bool);

#define DAS_NODE(TYPE,CTYPE)                                         \
    virtual vec4f DAS_EVAL_ABI eval ( das::Context & context ) override {         \
        return das::cast<CTYPE>::from(compute(context));             \
    }                                                                \
    virtual CTYPE eval##TYPE ( das::Context & context ) override {   \
        return compute(context);                                     \
    }

#define DAS_PTR_NODE    DAS_NODE(Ptr,char *)

    template <typename TT>
    __forceinline TT addressBits ( char * address ) {
        TT bits = TT();
        memcpy(&bits, &address, sizeof(TT)<sizeof(address) ? sizeof(TT) : sizeof(address));
        return bits;
    }

#define DAS_ADDRESS_NODE_EVAL(TYPE,CTYPE)                                \
    virtual CTYPE eval##TYPE ( das::Context & context ) override {       \
        return das::addressBits<CTYPE>(compute(context));                \
    }

#define DAS_ADDRESS_NODE                        \
    DAS_PTR_NODE                                \
    DAS_ADDRESS_NODE_EVAL(Int,int32_t)          \
    DAS_ADDRESS_NODE_EVAL(UInt,uint32_t)        \
    DAS_ADDRESS_NODE_EVAL(Int64,int64_t)        \
    DAS_ADDRESS_NODE_EVAL(UInt64,uint64_t)      \
    DAS_ADDRESS_NODE_EVAL(Float,float)          \
    DAS_ADDRESS_NODE_EVAL(Double,double)
#define DAS_BOOL_NODE   DAS_NODE(Bool,bool)
#define DAS_INT_NODE    DAS_NODE(Int,int32_t)
#define DAS_FLOAT_NODE  DAS_NODE(Float,float)
#define DAS_DOUBLE_NODE DAS_NODE(Double,double)

    template <typename Base, bool PROFILE = false>
    struct SimNode_ReadThrough : Base {
        using Base::Base;
#define EVAL_NODE(TYPE,CTYPE)                                       \
        virtual CTYPE eval##TYPE ( Context & context ) override {   \
            if constexpr ( PROFILE ) { DAS_PROFILE_NODE }           \
            return *(CTYPE *)this->compute(context);                \
        }
        DAS_EVAL_NODE
#undef EVAL_NODE
    };

    // include/daScript/simulate/ARCHITECTURE_WIDE_SERVICES.md#wide-invoke-by-name
    DAS_API vec4f callCheckingSlots ( Context & context, SimFunction * fn, vec4f * args, const uint8_t * argSlots,
        int nArguments, LineInfo * at, const char * errorMessage );
    DAS_API vec4f callDroppingWideResult ( Context & context, SimFunction * fn, vec4f * args, LineInfo * at );
    DAS_API bool knowsArgumentSlots ( const SimFunction * fn );
    DAS_API vec4f invokeByNameWide ( Context & context, vec4f * argValues, const uint8_t * argSlots,
        int nArguments, LineInfo * at, const char * errorMessage );

    template <typename TT>
    struct EvalTT { static __forceinline TT eval ( Context & context, SimNode * node ) {
        return cast<TT>::to(node->eval(context)); }};
    template <typename ET, int N>
    struct EvalTT<wvec<ET,N>> { static __forceinline wvec<ET,N> eval ( Context & context, SimNode * node ) {
        wvec<ET,N> value{}; node->evalTo(context, (char *) &value); return value; }};
    template <>
    struct EvalTT<int32_t> { static __forceinline int32_t eval ( Context & context, SimNode * node ) {
        return node->evalInt(context); }};
    template <>
    struct EvalTT<uint32_t> { static __forceinline uint32_t eval ( Context & context, SimNode * node ) {
        return node->evalUInt(context); }};
    template <>
    struct EvalTT<int64_t> { static __forceinline int64_t eval ( Context & context, SimNode * node ) {
        return node->evalInt64(context); }};
    template <>
    struct EvalTT<uint64_t> { static __forceinline uint64_t eval ( Context & context, SimNode * node ) {
        return node->evalUInt64(context); }};
    template <>
    struct EvalTT<float> { static __forceinline float eval ( Context & context, SimNode * node ) {
        return node->evalFloat(context); }};
    template <>
    struct EvalTT<double> { static __forceinline double eval ( Context & context, SimNode * node ) {
        return node->evalDouble(context); }};
    template <>
    struct EvalTT<bool> { static __forceinline bool eval ( Context & context, SimNode * node ) {
        return node->evalBool(context); }};
    template <>
    struct EvalTT<char *> { static __forceinline char * eval ( Context & context, SimNode * node ) {
        return node->evalPtr(context); }};

    // any kind of keep-alive

#if DAS_ENABLE_KEEPALIVE

    struct DAS_CC_API SimNode_KeepAlive : SimNode {
        SimNode_KeepAlive ( const LineInfo & at, SimNode * res ) : SimNode(at), value(res) {}
        virtual uint32_t rtti_node_flags() const override { return SimNode::rtti_node_flags() | rtti_KeepAlive; }
        virtual SimNode * visit ( SimVisitor & vis ) override;
#define EVAL_NODE(TYPE,CTYPE)\
        virtual CTYPE eval##TYPE ( Context & context ) override {   \
            DAS_KEEPALIVE_CALL(&context);                           \
            return value->eval##TYPE(context); \
        }
        DAS_EVAL_NODE
#undef  EVAL_NODE
        virtual vec4f DAS_EVAL_ABI eval ( das::Context & context ) override {
            DAS_KEEPALIVE_CALL(&context);
            return value->eval(context);
        }
        virtual void evalTo ( das::Context & context, char * dst ) override {
            DAS_KEEPALIVE_CALL(&context);
            value->evalTo(context, dst);
        }
        SimNode * value = nullptr;
    };

#endif

    // ERROR MESSAGE
    struct DAS_API SimNode_WithErrorMessage : SimNode {
        SimNode_WithErrorMessage ( const LineInfo & at, const char * em )
            : SimNode(at), errorMessage(em) {}
        virtual uint32_t rtti_node_flags() const override { return SimNode::rtti_node_flags() | rtti_ErrorMessage; }
        virtual SimNode * copyNode ( Context & context, NodeAllocator * code ) override;
        const char * errorMessage = "";
    };

    inline bool SimNode::evalBool ( Context & context ) { return cast<bool>::to(eval(context)); }
    inline float SimNode::evalFloat ( Context & context ) { return cast<float>::to(eval(context)); }
    inline double SimNode::evalDouble ( Context & context ) { return cast<double>::to(eval(context)); }
    inline int32_t SimNode::evalInt ( Context & context ) { return cast<int32_t>::to(eval(context)); }
    inline uint32_t SimNode::evalUInt ( Context & context ) { return cast<uint32_t>::to(eval(context)); }
    inline int64_t SimNode::evalInt64 ( Context & context ) { return cast<int64_t>::to(eval(context)); }
    inline uint64_t SimNode::evalUInt64 ( Context & context ) { return cast<uint64_t>::to(eval(context)); }
    inline char * SimNode::evalPtr ( Context & context ) { return cast<char *>::to(eval(context)); }
    inline void SimNode::evalTo ( Context & context, char * ) {
        context.throw_error_at(debugInfo, "internal error, this node has no wide vector value");
    }

    inline SimNode * SimNode_WithErrorMessage::copyNode ( Context & context, NodeAllocator * code ) {
        SimNode_WithErrorMessage * that = (SimNode_WithErrorMessage *) SimNode::copyNode(context, code);
        if ( errorMessage ) {
            that->errorMessage = errorMessage[0]==0 ? "" : code->allocateName(errorMessage);
        }
        return that;
    }

    // FUNCTION CALL
    struct DAS_API SimNode_CallBase : SimNode_WithErrorMessage {
        SimNode_CallBase ( const LineInfo & at, const char * msg ) : SimNode_WithErrorMessage(at,msg) {}
        virtual uint32_t rtti_node_flags() const override { return SimNode_WithErrorMessage::rtti_node_flags() | rtti_CallBase; }
        virtual SimNode * copyNode ( Context & context, NodeAllocator * code ) override;
        void visitCall ( SimVisitor & vis );
        __forceinline void evalArgs ( Context & context, vec4f * argValues ) {
            for ( int i=0, is=nArguments; i!=is && !context.stopFlags; ++i ) {
                argValues[i] = arguments[i]->eval(context);
            }
        }
        SimNode * visitOp1 ( SimVisitor & vis, const char * op, int typeSize, const char * typeName );
        SimNode * visitOp2 ( SimVisitor & vis, const char * op, int typeSize, const char * typeName );
        SimNode * visitOp3 ( SimVisitor & vis, const char * op, int typeSize, const char * typeName );
#define EVAL_NODE(TYPE,CTYPE)\
        virtual CTYPE eval##TYPE ( Context & context ) override {   \
            return cast<CTYPE>::to(eval(context));                  \
        }
        DAS_EVAL_NODE
#undef  EVAL_NODE
        SimNode ** arguments = nullptr;
        TypeInfo ** types = nullptr;
        SimFunction * fnPtr = nullptr;
        int32_t  nArguments = 0;
        SimNode * cmresEval = nullptr;
        void * aotFunction = nullptr;
        // uint32_t stackTop = 0;
    };

    struct DAS_API SimNode_Final : SimNode {
        SimNode_Final ( const LineInfo & a ) : SimNode(a) {}
        virtual SimNode * copyNode ( Context & context, NodeAllocator * code ) override;
        void visitFinal ( SimVisitor & vis );
        virtual SimNode * visit ( SimVisitor & vis ) override;
        __forceinline void evalFinal ( Context & context ) {
            if ( totalFinal ) {
                context.withPendingJumpHeld([&]() {
                    for ( uint32_t i=0, is=totalFinal; i!=is; ++i ) {
                        finalList[i]->eval(context);
                    }
                });
            }
        }
#if DAS_DEBUGGER
        __forceinline void evalFinalSingleStep ( Context & context ) {
            if ( totalFinal ) {
                context.withPendingJumpHeld([&]() {
                    for ( uint32_t i=0, is=totalFinal; i!=is; ++i ) {
                        DAS_KEEPALIVE_LOOP(&context);
                        DAS_SINGLE_STEP(context,finalList[i]->debugInfo,false);
                        finalList[i]->eval(context);
                    }
                });
            }
        }
#endif
        SimNode ** finalList = nullptr;
        uint32_t totalFinal = 0;
    };

    struct DAS_API SimNode_Block : SimNode_Final {
        SimNode_Block ( const LineInfo & at ) : SimNode_Final(at) {}
        virtual uint32_t rtti_node_flags() const override { return SimNode_Final::rtti_node_flags() | rtti_Block; }
        virtual SimNode * copyNode ( Context & context, NodeAllocator * code ) override;
        void visitBlock ( SimVisitor & vis );
        void visitLabels ( SimVisitor & vis );
        virtual SimNode * visit ( SimVisitor & vis ) override;
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override;
        SimNode ** list = nullptr;
        uint32_t total = 0;
        uint64_t annotationDataSid = 0;
        uint32_t *  labels = nullptr;
        uint32_t    totalLabels = 0;
        __forceinline uint32_t ownedLabel ( uint32_t label ) const {
            return label<totalLabels ? labels[label] : -1U;
        }
    };

#if DAS_DEBUGGER
    struct SimNodeDebug_Block : SimNode_Block {
        SimNodeDebug_Block ( const LineInfo & at ) : SimNode_Block(at) {}
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override;
    };
#endif

    struct DAS_CC_API SimNode_BlockNF : SimNode_Block {
        SimNode_BlockNF ( const LineInfo & at ) : SimNode_Block(at) {}
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override;
    };

#if DAS_DEBUGGER
    struct DAS_CC_API SimNodeDebug_BlockNF : SimNode_BlockNF {
        SimNodeDebug_BlockNF ( const LineInfo & at ) : SimNode_BlockNF(at) {}
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override;
    };
#endif

    struct DAS_CC_API SimNode_BlockWithLabels : SimNode_Block {
        SimNode_BlockWithLabels ( const LineInfo & at ) : SimNode_Block(at) {}
        virtual SimNode * visit ( SimVisitor & vis ) override;
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override;
    };

#if DAS_DEBUGGER
    struct DAS_CC_API SimNodeDebug_BlockWithLabels : SimNode_BlockWithLabels {
        SimNodeDebug_BlockWithLabels ( const LineInfo & at ) : SimNode_BlockWithLabels(at) {}
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override;
    };
#endif

    struct DAS_CC_API SimNode_ForBase : SimNode_Block {
        SimNode_ForBase ( const LineInfo & at ) : SimNode_Block(at) {}
        SimNode * visitFor ( SimVisitor & vis, int total, const char * loopName );
        void allocateFor ( NodeAllocator * code, uint32_t t );
        virtual SimNode * copyNode ( Context & context, NodeAllocator * code ) override;
        SimNode **  sources = nullptr;
        uint32_t *  strides = nullptr;
        uint32_t *  stackTop = nullptr;
        uint32_t    size;
        uint32_t    totalSources;
    };

    struct DAS_API SimNode_Delete : SimNode_WithErrorMessage {
        SimNode_Delete ( const LineInfo & a, SimNode * s, uint32_t t, const char * em )
            : SimNode_WithErrorMessage(a,em), subexpr(s), total(t) {}
        virtual SimNode * visit ( SimVisitor & vis ) override;
        SimNode *   subexpr;
        uint32_t    total;
    };

    struct DAS_API SimNode_ClosureBlock : SimNode_Block {
        SimNode_ClosureBlock ( const LineInfo & at, bool nr, bool c0, uint64_t ad )
            : SimNode_Block(at), annotationData(ad), flags(0) {
                this->needResult = nr;
                this->code0 = c0;
            }
        virtual SimNode * visit ( SimVisitor & vis ) override;
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override;
        __forceinline vec4f closureResult ( Context & context ) {
            if ( context.stopFlags & EvalFlags::stopForReturn ) {
                context.stopFlags &= ~EvalFlags::stopForReturn;
                return context.abiResult();
            } else {
                if ( needResult ) context.throw_error_at(debugInfo,"end of block without return");
                return v_zero();
            }
        }
        uint64_t annotationData = 0;
        union {
            uint32_t flags;
            struct {
                bool needResult : 1;
                bool code0 : 1;
            };
        };
    };

#if DAS_DEBUGGER
    struct DAS_CC_API SimNodeDebug_ClosureBlock : SimNode_ClosureBlock {
        SimNodeDebug_ClosureBlock ( const LineInfo & at, bool nr, bool c0, uint64_t ad )
            : SimNode_ClosureBlock(at,nr,c0,ad) { }
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override;
    };
#endif

    // a block literal holding labels: takes a jump to a label it owns, hands any other outward
    struct DAS_CC_API SimNode_ClosureBlockWithLabels : SimNode_ClosureBlock {
        SimNode_ClosureBlockWithLabels ( const LineInfo & at, bool nr, uint64_t ad )
            : SimNode_ClosureBlock(at,nr,false,ad) { }
        virtual SimNode * visit ( SimVisitor & vis ) override;
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override;
    };

#if DAS_DEBUGGER
    struct DAS_CC_API SimNodeDebug_ClosureBlockWithLabels : SimNode_ClosureBlockWithLabels {
        SimNodeDebug_ClosureBlockWithLabels ( const LineInfo & at, bool nr, uint64_t ad )
            : SimNode_ClosureBlockWithLabels(at,nr,ad) { }
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override;
    };
#endif
    DAS_SIMNODE_CLASSES_END

#ifdef _MSC_VER
#pragma warning(push)
#pragma warning(disable:4701)
#pragma warning(disable:4324)
#endif
    template <typename Fn>
    vec4f DAS_EVAL_ABI Context::invokeEx(const Block &block, vec4f * args, void * cmres, Fn && when, LineInfo * line ) {
        char * EP, *SP;
        vec4f * TBA = nullptr;
        char * STB = stack.bottom();
#if DAS_ENABLE_STACK_WALK
        if (!stack.push_invoke(sizeof(Prologue), block.stackOffset, EP, SP)) {
            throw_error_at(line, "stack overflow during invokeEx");
        }
        Prologue * pp = (Prologue *)stack.ap();
        pp->block = (Block *)(intptr_t(&block) | 1);
        pp->arguments = args;
        pp->cmres = cmres;
        pp->line = line;
#else
        stack.invoke(block.stackOffset, EP, SP);
#endif
        BlockArguments * ba = nullptr;
        BlockArguments saveArguments;
        if ( block.argumentsOffset ) {
            ba = (BlockArguments *) ( STB + block.argumentsOffset );
            saveArguments = *ba;
            ba->arguments = args;
            ba->copyOrMoveResult = (char *) cmres;
        }
        TBA = abiThisBlockArg;
        abiThisBlockArg = args;
        abiThisBlockCMRES = cmres;
        vec4f * __restrict saveFunctionArguments = abiArg;
        abiArg = block.functionArguments;
        SimNode_ClosureBlock * cb = (SimNode_ClosureBlock *) block.body;
        when(cb->code0 ? cb->list[0] : block.body);
        abiArg = saveFunctionArguments;
        if ( ba ) {
            *ba = saveArguments;
        }
        abiThisBlockArg = TBA;
        stack.pop(EP, SP);
        return result;
    }
#ifdef _MSC_VER
#pragma warning(pop)
#endif
}

#include "daScript/simulate/simulate_visit_op_undef.h"


