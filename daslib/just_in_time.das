options gen2
options indenting = 4

module just_in_time shared private

//! JIT compilation configuration.
//!
//! Bootstraps the Just-In-Time compiler by requiring its backend:
//! the LLVM one, or the x86-64 one of dasAsm where that module
//! offers it - an x86-64 host with no LLVM library.

/*
    this is a JIT configuration file. We require platform appropriate jit module, as well as set necessary options.
*/

require ?!asm/jit_fallback llvm/daslib/llvm_jit_link
require ?asm/jit_fallback asm/jit_x64_link
