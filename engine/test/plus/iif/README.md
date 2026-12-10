_IIF tests
==========

QB64-PE 4.0 added `_IIF(condition, ifTrue, ifFalse)`, which QBJS+ also takes as `IIF`. Before QBJS+ 1.5.5 QBJS had neither, and a name used with parentheses that is never declared silently became a new array, as in QBasic: `PRINT IIF(x = 1, "ok", "no")` printed 0, with no message.

* `iif1.bas` uses `_IIF` and `IIF` with numbers and strings, nested, in an expression and in lower case. Only the value chosen is worked out: a FUNCTION in the other one is not called, and a division by zero there doesn't happen. It prints the lines in `expected.txt`.
* `iif2.bas` gives `IIF` two values: a compile error.
* `iif3.bas` uses `Shout("hello")`, which is neither a FUNCTION nor, with a string subscript, an array: a compile error.
* `iif4.bas` uses `Square(3)`, never declared: as in QBasic it is a new array, so it runs and reads 0, with a warning once on the line that first uses it.
