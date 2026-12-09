Run-time error location tests
=============================

A run-time error is reported at the file and line where it happened. The JavaScript of a program and of all its modules is one list of lines; QBJS found a line's source line by looking it up in the source of the last file compiled, which is the main program. So an error in a module was reported at a line of the main program (whichever had the same index), or at no line, and an error in an `$INCLUDE` file had the right number but the main program's name.

* `r1.bas`: an error in a `SUB` of the module `emod.bas`.
* `r2.bas`: an error in a `SUB` of the include file `inc.bm`.
* `r3.bas`: an error in the main program, which stays where it was.
* `r4.bas`: an error in `inner.bas`, a module that the module `outer.bas` imports.
* `r5.bas`: an error thrown by a library (`FS.DownloadFile` of a missing file), called from the module `fmod.bas`. The library's own frame is skipped, so the error is at the line that called it.

`expected.txt` has the output and the error of each.
