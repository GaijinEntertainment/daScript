options gen2
options force_inscope_pod
options indenting = 4

module just_in_time_x64_asm shared private

//! The x86-64 JIT driver of dasAsm: the module a program compiled
//! with jit_enabled gets when the jit_driver policy names this file.
//! `daslang -jit` names it on an x86-64 host with no LLVM. The
//! simulate macro of the module it requires compiles the program

require asm/jit_x64_link
