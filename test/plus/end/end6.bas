' END in the main program itself, inside a loop and in a GOSUB routine (as before)
FOR i = 1 TO 5
    PRINT "i ="; i
    IF i = 2 THEN GOSUB Done
NEXT
PRINT "after the loop: wrong"
END

Done:
PRINT "Done"
END
RETURN
