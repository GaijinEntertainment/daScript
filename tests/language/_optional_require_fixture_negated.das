options gen2

module _optional_require_fixture_negated shared public

// Same-directory fixture for optional_require.das: the target of a
// NEGATED guard (`require ?!no_such_guard_xyz
// _optional_require_fixture_negated`) - loads because the guard is
// absent.

def public negated_marker : int {
    return 48
}
