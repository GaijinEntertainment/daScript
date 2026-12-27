options gen2
options force_inscope_pod
options indenting = 4

module llvm_jit_finalizer shared public

require jit

[finalize(late), no_jit]
def public free_jit_dll {
    release_jit_state()
}
