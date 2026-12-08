ELSE IF tests
=============

`ELSE IF` (two words) is not `ELSEIF`. As in QBasic, it is `ELSE` followed by a new `IF` block, which needs an `END IF` of its own. QBJS compiled it wrong: in the main program it dropped everything after the `ELSE`, so the condition was lost, and in a module it made broken JavaScript ("Unexpected token 'else'", with no line). A statement after a block `ELSE` on its line (`ELSE PRINT "x"`) was dropped in the same way.

* `e1.bas` and its module `emod.bas` use `ELSE IF` with its own `END IF`, and statements after `ELSE` on its line, in the main program and in a `SUB` of a module (the compiler splits their lines by different rules). It prints the lines in `expected.txt` twice.
* `e2.bas` writes `ELSE IF` where `ELSEIF` was meant, so the `IF` blocks don't balance. Besides the usual errors (`NEXT without FOR`, `IF without END IF`), the compile has one on the `ELSE IF` line that explains it.
* `e3.bas` does the same in a `SUB` of the module `ebad.bas`.
