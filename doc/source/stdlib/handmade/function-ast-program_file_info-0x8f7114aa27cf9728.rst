Returns the ``FileInfo`` the program holds for the source file ``name``: the one its file access gives, else one a
module of its library keeps for a source it read from the cache, else one a function of the library points at;
null when none does. Looking a file up through the access may load it. Builds without file I/O return null.
