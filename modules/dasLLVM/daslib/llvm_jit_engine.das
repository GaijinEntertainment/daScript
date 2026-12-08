options gen2
options indenting = 4

module llvm_jit_engine shared private

require llvm/daslib/llvm_boost
require llvm/bindings/llvm_func
require llvm/bindings/llvm_struct
require llvm/bindings/llvm_enum
require jit

//! Runs in-memory jit code. Only an implementation of this class
//! calls an engine API.
class public JitEngine {
    def abstract map_symbol(name : string; address : void?) : void
    def abstract load(tm : LLVMTargetMachineRef; mod : LLVMOpaqueModule?) : void
    //! takes the buffer; every symbol is mapped before the first load
    def abstract load_object(obj : LLVMOpaqueMemoryBuffer?) : void
    def abstract lookup(name : string) : void?
    //! the engine handle for the context state, which frees it
    //! (module_jit.cpp)
    def abstract release() : void?
}

struct private OrcSymbol {
    name : LLVMOrcOpaqueSymbolStringPoolEntry?
    address : uint64
    flags : uint16
}

def private orc_check(err : LLVMOpaqueError?) {
    return if (err == null)
    let msg = LLVMGetErrorMessage(err)
    let text = clone_string(msg)
    LLVMDisposeErrorMessage(msg)
    panic("LLVM JIT: {text}")
}

class public OrcEngine : JitEngine {
    jit : LLVMOrcOpaqueLLJIT?
    symbols : table<string; void?>

    def override map_symbol(name : string; address : void?) : void {
        symbols[clone_string(name)] = address
    }

    def override load(tm : LLVMTargetMachineRef; mod : LLVMOpaqueModule?) : void {
        var obj : LLVMOpaqueMemoryBuffer?
        var error : string
        if (LLVMTargetMachineEmitToMemoryBuffer(tm, mod, LLVMCodeGenFileType.LLVMObjectFile,
                                                unsafe(addr(error)), unsafe(addr(obj))) != 0) {
            let msg = clone_string(error)
            LLVMDisposeMessage(error)
            panic("LLVM JIT: {msg}")
        }
        load_object(obj)
    }

    def override load_object(obj : LLVMOpaqueMemoryBuffer?) : void {
        if (jit == null) {
            start()
        }
        orc_check(LLVMOrcLLJITAddObjectFile(jit, LLVMOrcLLJITGetMainJITDylib(jit), obj))
    }

    def private start {
        let builder = unsafe(reinterpret<LLVMOrcOpaqueLLJITBuilder?>(jit_seh_lljit_builder()))
        orc_check(LLVMOrcCreateLLJIT(unsafe(addr(jit)), builder))
        let jd = LLVMOrcLLJITGetMainJITDylib(jit)
        let flags = uint16(int(LLVMJITSymbolGenericFlags.Exported)
            | int(LLVMJITSymbolGenericFlags.Callable))
        var syms <- [for (name, address in keys(symbols), values(symbols));
            OrcSymbol(name = LLVMOrcLLJITMangleAndIntern(jit, name),
                      address = intptr(address), flags = flags)]
        if (!empty(syms)) {
            let pairs = unsafe(reinterpret<LLVMOrcCSymbolMapPair?>(array_data_ptr(syms)))
            let mu = LLVMOrcAbsoluteSymbols(pairs, uint64(long_length(syms)))
            orc_check(LLVMOrcJITDylibDefine(jd, mu))
        }
    }

    def override lookup(name : string) : void? {
        var address = 0ul
        let err = LLVMOrcLLJITLookup(jit, unsafe(addr(address)), name)
        if (err != null) {
            LLVMConsumeError(err)
        }
        return unsafe(reinterpret<void?>(address))
    }

    def override release() : void? {
        let handle = unsafe(reinterpret<void?>(jit))
        jit = null
        return handle
    }

    def finalize {
        if (jit != null) {
            LLVMConsumeError(LLVMOrcDisposeLLJIT(jit))
        }
        delete symbols
    }
}

