' ELSE IF and ELSE with a statement, right: e1.bas compiles and prints the lines in expected.txt,
' first from the main program, then from the SUB in the module emod.bas (modules split lines
' by other rules)
IMPORT M FROM "emod.bas"
DIM k AS INTEGER
FOR k = 1 TO 4
    IF k = 1 THEN
        PRINT "one"
    ELSEIF k = 2 THEN
        PRINT "two"
    ELSE IF k = 3 THEN ' a new IF block inside the ELSE, with its own END IF
        PRINT "three"
    ELSE
        PRINT "four"
    END IF
    END IF
NEXT k
IF k = 0 THEN
    PRINT "never"
ELSE PRINT "a statement after ELSE on its line"
END IF
IF k = 0 THEN
    PRINT "never"
ELSE: PRINT "and after ELSE:"
END IF
IF k = 5 THEN PRINT "one-line IF" ELSE PRINT "never"
M.Test
