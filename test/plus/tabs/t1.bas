' Lines indented with tabs (QBJS+ 1.3.0). A tab inside a string stays a tab.
FOR i = 1 TO 3
	IF i = 2 THEN PRINT "two" ELSE PRINT i
NEXT
	SELECT CASE 5
		CASE 5: PRINT "five"
	END SELECT
x$ = "a	b"
PRINT LEN(x$); ASC(MID$(x$, 2, 1))
DO
	n = n + 1
LOOP UNTIL n = 3
PRINT n
