Returns the record key of this program: the sum ``program_sources_key`` answers, folded with a stamp of the host -
the binaries, the command line, the program's policies and the ``DAS*`` environment - or 0 when that sum is 0 or the
build has no file I/O. The x86-64 JIT keys its saved code with it.
