options gen2

module _optional_require_fixture_negated_path shared public

// Same-directory fixture for optional_require.das: the target of a
// NEGATED PATH guard (`require ?!daslib/no_such_file_xyz
// _optional_require_fixture_negated_path`) - loads because the guard
// path does not resolve.

def public negated_path_marker : int {
    return 49
}
