' END in a SUB called from a FUNCTION called from an expression, inside a FOR loop
PRINT "start"
x = Outer(1)
PRINT "x ="; x; ": wrong"

FUNCTION Outer (n)
    PRINT "Outer"
    Inner
    PRINT "Outer after Inner: wrong"
    Outer = n + 1
END FUNCTION

SUB Inner
    FOR i = 1 TO 3
        PRINT "i ="; i
        IF i = 2 THEN END
    NEXT
END SUB
