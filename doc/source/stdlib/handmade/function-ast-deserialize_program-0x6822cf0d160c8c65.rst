Deserializes the next program from the stream and calls ``block`` with it, the way the
three-argument form does, and gives the restored program ``access`` as its file access. A stream
carries no file access, and ``get_jit_driver`` asks the program for it, so pass the file access
the program was compiled with. ``libGroup`` is the module
group the restored program finalizes its annotations against, the way ``compile_file`` takes
one: a function or block annotation's ``finish`` is handed this group, so it must be the
caller's own rather than an empty stand-in.
