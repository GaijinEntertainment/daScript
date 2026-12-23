//! a ?: with an int condition can't be an array dimension
options gen2
expect 30109, 31401

var g_bad : int[1 ? 1 : 1]
