options gen2
options indenting = 4

module just_in_time shared private

//! The LLVM JIT driver: the module a program compiled with
//! ``jit_enabled`` gets when the ``jit_driver`` policy names this
//! file. ``daslang -jit`` names it where the build has LLVM. The
//! simulate macro of the module it requires compiles the program.

require llvm/daslib/llvm_jit_link
