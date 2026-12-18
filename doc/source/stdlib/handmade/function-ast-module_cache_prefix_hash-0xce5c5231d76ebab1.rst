Returns the key the module cache gave the records of this program's modules, up to its own module: a hash
of each record's header and policies, chained in compile order from a hash of the cache's path. It is 0 when no
module-cache writer was installed for the compile. A JIT keys its saved code with it. Builds without file I/O return 0.
