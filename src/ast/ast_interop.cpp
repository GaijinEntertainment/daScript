#include "daScript/ast/ast_interop.h"
#include "daScript/simulate/simulate_nodes.h"
#include "daScript/ast/ast_policy_types.h"

namespace das {
    ExternalFn::ExternalFn(ExternFnNodeMaker maker, ExternFnAddress fnp, JitTarget jit, const char * name,
        BuiltinArgMaker argMaker, const ModuleLibrary & lib, const char * cppName, bool isNttp)
        : ExternalFnBase(name,cppName), nodeMaker(maker), fn(fnp), builtinAddress(jit.address) {
        builtinLinkName = jit.linkName;
        this->nttp = isNttp;
        constructExternal(argMaker(lib));
    }

    ExternalFn::ExternalFn(ExternFnNodeMaker maker, ExternFnAddress fnp, JitTarget jit, const char * name, const char * cppName)
        : ExternalFnBase(name,cppName), nodeMaker(maker), fn(fnp), builtinAddress(jit.address) {
        builtinLinkName = jit.linkName;
    }

    SimNode * ExternalFn::makeSimNode ( Context & context, const vector<ExpressionPtr> & ) {
        return nodeMaker(context, at, context.code->allocateName(this->name), fn);
    }

    SimNode * ExternalFn::makeStrictSimNode ( Context & context, const vector<ExpressionPtr> & ) {
        return (strictNodeMaker ? strictNodeMaker : nodeMaker)(context, at, context.code->allocateName(this->name), fn);
    }

    void * ExternalFn::getBuiltinAddress() const {
        return builtinAddress;
    }

    BuiltInFnNode::BuiltInFnNode(PolicyNodeMaker maker, const char * fn, BuiltinArgMaker argMaker,
        const ModuleLibrary & lib, const char * cppName, bool policyBased)
        : BuiltInFunction(fn,cppName), nodeMaker(maker) {
        this->policyBased = policyBased;
        construct(argMaker(lib));
    }

    SimNode * BuiltInFnNode::makeSimNode ( Context & context, const vector<ExpressionPtr> & ) {
        return nodeMaker(context, at);
    }

    ExternalFn * addExternFnTo ( Module & mod, ExternFnNodeMaker maker, ExternFnAddress fnp, JitTarget jit, const char * name,
            BuiltinArgMaker argMaker, const ModuleLibrary & lib, const char * cppName, bool isNttp, const callable<void(Function *)> & tempFn,
            bool isCmres, SideEffects seFlags ) {
        auto fnX = new ExternalFn(maker, fnp, jit, name, argMaker, lib, cppName, isNttp);
        tempFn(fnX);
        addExternFunc(mod, fnX, isCmres, seFlags);
        return fnX;
    }

    // add extern func

    void addExternFunc(Module& mod, const FunctionPtr & fnX, bool isCmres, SideEffects seFlags) {
        if (!isCmres) {
            if (fnX->result->isRefType() && !fnX->result->ref) {
                DAS_FATAL_ERROR(
                    "addExtern(%s)::failed in module %s\n"
                    "  this function should be bound with addExtern<DAS_BIND_FUNC(%s), SimNode_ExtFuncCallAndCopyOrMove>\n"
                    "  likely cast<> is implemented for the return type, and it should not\n",
                    fnX->name.c_str(), mod.name.c_str(), fnX->name.c_str());
            }
        }
        fnX->setSideEffects(seFlags);
        if (!mod.addFunction(fnX)) {
            DAS_FATAL_ERROR("addExtern(%s) failed in module %s\n", fnX->name.c_str(), mod.name.c_str());
        }
    }
}
