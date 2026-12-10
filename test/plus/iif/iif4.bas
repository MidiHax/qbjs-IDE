' Square is never declared, so as in QBasic it is a new array, Square(0 TO 10), and reads 0.
' It runs, with a warning on line 5 (once, though Square is used twice). DIM'd arrays get no warning.
DIM y AS INTEGER
DIM scores(1 TO 3) AS INTEGER
y = Square(3)
scores(2) = 7
Square(4) = 16
PRINT y; Square(4); scores(2)
