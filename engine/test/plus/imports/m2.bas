' Names with periods that no module has: m2.bas runs and prints the lines in expected.txt
DIM my.list(1 TO 3) AS INTEGER ' declared: no message
my.list(2) = 7
my.count = 3 ' a variable with a period: no message
tally.arr(1) = 5 ' warning: a new array, unless tally is a module that needs an IMPORT
PRINT my.list(2); my.count; tally.arr(1)
