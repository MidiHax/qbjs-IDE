Missing IMPORT tests
====================

Each file imports the modules it uses: a module that `main.bas` imports is not known in another module until that module has an `IMPORT` of its own. Without it, QBJS compiled `Lib.F(x)` as an implicit array (QBasic allows periods in names), which read as 0, or as an empty `TYPE` that failed later with an error that named no line; and `CALL Lib.S` or `Lib.S` was a warning, and the line was left out.

* `m1.bas` imports `mlib.bas` as `Lib`, and so does nothing else: its module `muse.bas` uses `Lib` without an `IMPORT`. Each use is a compile error on its line, which gives the `IMPORT` line to add, as `m1.bas` has it.
* `m2.bas` uses names with periods that are not modules: a declared array, a variable, and an undeclared array. That one is still an implicit array, as in QBasic, with a warning in case it was meant to be a module. It runs.
* `m3.bas` calls `SUB`s of a module that no file imports. Each call is a compile error.
