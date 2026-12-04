#include <doctest/doctest.h>

#include "daScript/daScript.h"
#include "daScript/daScriptC.h"

using namespace das;

namespace {

vec4f c_wide_lane_sum ( das_context *, das_node *, vec4f * args ) {
    const float * lanes = (const float *) das_argument_ptr(args[0]);
    float scale = das_argument_float(args[1]);
    const int * weights = (const int *) das_argument_ptr(args[2]);
    float total = 0.f;
    for ( int i=0; i!=8; ++i ) total += lanes[i];
    for ( int i=0; i!=16; ++i ) total += float(weights[i]);
    return das_result_float(total * scale);
}

void c_wide_lane_sum_unaligned ( das_context *, das_node *, vec4f_unaligned * args, vec4f_unaligned * result ) {
    const float * lanes = (const float *) das_argument_ptr_unaligned(args);
    float total = 0.f;
    for ( int i=0; i!=8; ++i ) total += lanes[i];
    das_result_float_unaligned(result, total);
}

const char * WIDE_ARGUMENT_SCRIPT =
    "options gen2\n"
    "require c_wide_arguments\n"
    "[export]\n"
    "def aligned_sum() : float {\n"
    "    var v = vfloat8(1.)\n"
    "    v[7] = 3.\n"
    "    return c_wide_lane_sum(v, 2., vint16(1))\n"
    "}\n"
    "[export]\n"
    "def temporary_sum() : float {\n"
    "    return c_wide_lane_sum(vfloat8(2.) + vfloat8(1.), 1., vint16(0))\n"
    "}\n"
    "[export]\n"
    "def unaligned_sum() : float {\n"
    "    return c_wide_lane_sum_unaligned(vfloat8(4.))\n"
    "}\n";

}

TEST_CASE("a C function bound through the C API takes a wide vector argument") {
    das_module * mod = das_module_create((char *)"c_wide_arguments");
    das_module_group * lib = das_modulegroup_make();
    das_modulegroup_add_module(lib, mod);
    das_module_bind_interop_function(mod, lib, &c_wide_lane_sum,
        (char *)"c_wide_lane_sum", (char *)"c_wide_lane_sum", SIDEEFFECTS_none, (char *)"f gf8 f gi16");
    das_module_bind_interop_function_unaligned(mod, lib, &c_wide_lane_sum_unaligned,
        (char *)"c_wide_lane_sum_unaligned", (char *)"c_wide_lane_sum_unaligned", SIDEEFFECTS_none, (char *)"f gf8");
    das_modulegroup_release(lib);
    ((Module *) mod)->gc_collect(&gc_root::gc_get_thread_root());

    das_text_writer * tout = das_text_make_printer();
    das_module_group * group = das_modulegroup_make();
    das_file_access * access = das_fileaccess_make_default();
    das_fileaccess_introduce_file(access, (char *)"wide_arguments.das", (char *)WIDE_ARGUMENT_SCRIPT, 1);
    das_program * program = das_program_compile((char *)"wide_arguments.das", access, tout, group);
    REQUIRE(das_program_err_count(program) == 0);
    das_context * ctx = das_context_make(das_program_context_stack_size(program));
    REQUIRE(das_program_simulate(program, ctx, tout));

    das_function * aligned = das_context_find_function(ctx, (char *)"aligned_sum");
    das_function * temporary = das_context_find_function(ctx, (char *)"temporary_sum");
    das_function * unaligned = das_context_find_function(ctx, (char *)"unaligned_sum");
    REQUIRE(aligned);
    REQUIRE(temporary);
    REQUIRE(unaligned);
    CHECK(das_argument_float(das_context_eval_with_catch(ctx, aligned, nullptr)) == 52.f);
    CHECK(das_context_get_exception(ctx) == nullptr);
    CHECK(das_argument_float(das_context_eval_with_catch(ctx, temporary, nullptr)) == 24.f);
    CHECK(das_context_get_exception(ctx) == nullptr);
    CHECK(das_argument_float(das_context_eval_with_catch(ctx, unaligned, nullptr)) == 32.f);
    CHECK(das_context_get_exception(ctx) == nullptr);

    das_context_release(ctx);
    das_program_release(program);
    das_fileaccess_release(access);
    das_modulegroup_release(group);
    das_text_release(tout);
}
