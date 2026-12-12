//! a require guard is not negated: `require ?!guard target` is a
//! syntax error
expect 30151

options gen2

require ?!no_such_guard_xyz math
