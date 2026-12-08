' ELSE IF where ELSEIF was meant: e2.bas does not compile
DIM k AS INTEGER
FOR k = 1 TO 3
    IF k = 1 THEN
        PRINT "one"
    ELSE IF k = 2 THEN ' error: explains ELSE IF
        PRINT "two"
    ELSE
        PRINT "other"
    END IF
NEXT k ' error: NEXT without FOR (the IF on line 4 is still open)
