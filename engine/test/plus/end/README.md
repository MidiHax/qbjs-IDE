END tests
=========

`END` (and `SYSTEM`) ends the program wherever it is. Before QBJS+ 1.4.1, `END` inside a `SUB` or `FUNCTION` only returned from it: the program was marked as ended, but the code that called it carried on until it reached a loop or called another `SUB`, so `PRINT`s after the call still ran.

* `end1.bas`: `END` in a `SUB`.
* `end2.bas`: `END` in a `FOR` loop in a `SUB`, called from a `FUNCTION` that is called from an expression.
* `end3.bas`: `END` in a `SUB` of a program that uses `ON ERROR`. Ending is not an error, so the handler doesn't run.
* `end4.bas`: `SYSTEM` in a `SUB`.
* `end5.bas`: `END` in a `SUB` of an `IMPORT`ed module (`endlib.bas`).
* `end6.bas`: `END` in the main program itself, in a loop and in a `GOSUB` routine, which worked before and still does.

`expected.txt` holds what each program prints. No line ending in `wrong` should appear. In the IDE, each program should end normally, with no error on the Messages tab.
