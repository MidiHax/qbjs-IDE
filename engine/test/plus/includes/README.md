$INCLUDE tests
==============

The compiler reads a program's files twice: once to find the modules they `IMPORT` (`RegisterImports`), and once to read the code (`ReadLine`), and both follow `$INCLUDE` lines. QBJS's first pass took any line with `$INCLUDE` and one colon in it as one, in a comment or a string too, and neither pass noticed an include file that is being read already. So a file whose comment showed its own `$INCLUDE` line, or two files that include each other, were read without end: the compile never finished, and the page stopped responding.

* `i1.bas` includes `ia.bi`, which includes `ib.bi`. `ia.bi` has a comment that shows the line that includes it, and `i1.bas` mentions `$INCLUDE` in a string and in a comment: none of these is a metacommand. It compiles and prints the lines in `expected.txt`.
* `i2.bas` includes `self.bi`, which includes itself. It is a compile error on that line, which names the chain of includes.
* `i3.bas` includes `ca.bi`, and `ca.bi` and `cb.bi` include each other. The same.
