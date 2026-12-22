// Heap totals and the log_gc_time timing line, as a script sees them.
// AOT-eligible (no options no_aot), so the AOT path of the heap-total
// builtins runs too.
options gen2

require dastest/testing_boost public
require daslib/command_line   // get_das_exe
require daslib/fio
require daslib/strings_boost

// global → the allocation escapes to the heap (escape analysis won't stack-allocate it)
var g_sink : array<int>

[test(description = "first-field aliases do not hide child objects in a heap report", timeout = 1200)]
def test_heap_report_first_field_alias(t : T?) {
    if (get_running_platform_name() == "emscripten") {
        t |> skip("no child process on the web")
        return
    }
    let fixture = path_join(get_das_root(), "tests/gc/_fixture_heap_report_field_alias.das")
    var output : string
    let argv <- [get_das_exe(), "-dasroot", get_das_root(), "-no-module-cache", fixture]
    let rc = run_and_capture(argv, output)
    t |> equal(rc, 0, "the report script runs: {output}")
    var foundScalarAlias = false
    var foundStructAlias = false
    for (line in split(output, "\n")) {
        if (contains(line, "HEAP ")) {
            foundScalarAlias ||= contains(line, "b_node.child : STRUCTURE ::ReportChild")
            foundStructAlias ||= contains(line, "d_node.child : STRUCTURE ::ReportChild")
        }
    }
    t |> success(foundScalarAlias, "the scalar field alias leaves its parent visible: {output}")
    t |> success(foundStructAlias, "the struct field alias leaves its parent visible: {output}")
}

[test(description = "heap reports visit shared nodes and lambda captures once per report", timeout = 1200)]
def test_heap_report_shared_objects(t : T?) {
    if (get_running_platform_name() == "emscripten") {
        t |> skip("no child process on the web")
        return
    }
    let fixture = path_join(get_das_root(), "tests/gc/_fixture_heap_report_walk.das")
    var output : string
    let argv <- [get_das_exe(), "-dasroot", get_das_root(), "-no-module-cache", fixture]
    let rc = run_and_capture(argv, output)
    t |> equal(rc, 0, "the report script runs: {output}")
    var nodes = 0
    var captures = 0
    for (line in split(output, "\n")) {
        nodes += contains(line, "STRUCTURE ::ReportNode") ? 1 : 0
        captures += contains(line, "STRUCTURE ::_lambda_") ? 1 : 0
    }
    t |> equal(nodes, 16, "six DAG nodes and two ring nodes in each of two reports")
    t |> equal(captures, 2, "the shared capture appears once in each report")
}

[test(description = "heap_total_allocated stays at or above the live bytes on both heaps, is non-zero, and does not shrink across a large allocation")]
def test_heap_total_allocated(t : T?) {
    t |> run("total reserved >= live bytes (both heaps)") @(t : T?) {
        t |> success(heap_total_allocated() >= heap_bytes_allocated(),
            "value heap: total reserved must be >= live bytes")
        t |> success(string_heap_total_allocated() >= string_heap_bytes_allocated(),
            "string heap: total reserved must be >= live bytes")
    }
    t |> run("totals are sane and non-decreasing after a large allocation") @(t : T?) {
        let t0 = heap_total_allocated()
        let b0 = heap_bytes_allocated()
        g_sink |> resize(1048576)          // ~4 MB on the value heap
        for (i in range(length(g_sink))) {
            g_sink[i] = i
        }
        let t1 = heap_total_allocated()
        let b1 = heap_bytes_allocated()
        t |> success(b1 > b0, "live bytes must grow after the allocation")
        t |> success(t1 >= b1, "total reserved must still be >= live bytes")
        t |> success(t1 >= t0, "total reserved must not shrink across an allocation")
        t |> success(t1 > 0ul, "total reserved must be non-zero")
        g_sink |> resize(0)
    }
}

[test(description = "options log_gc_time = true on a script's own options line makes a heap collection print its mark and sweep times, with no command-line flag", timeout = 1200)]
def test_log_gc_time_from_the_script(t : T?) {
    if (get_running_platform_name() == "emscripten") {
        t |> skip("no child process on the web")
        return
    }
    let fixture = path_join(get_das_root(), "tests/gc/_fixture_log_gc_time.das")
    var output : string
    let argv <- [get_das_exe(), "-dasroot", get_das_root(), "-no-module-cache", fixture]
    let rc = run_and_capture(argv, output)
    t |> equal(rc, 0, "the script compiles and runs, got:\n{output}")
    t |> success(output |> contains("gc: mark "), "the collection is timed, got:\n{output}")
}
