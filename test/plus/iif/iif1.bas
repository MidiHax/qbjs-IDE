' _IIF(condition, ifTrue, ifFalse), and IIF without the prefix: the lines in expected.txt
DIM x AS INTEGER, n AS INTEGER
DIM s AS STRING
x = 1

PRINT "1 "; IIF(x = 1, "yes", "no")
PRINT "2 "; _IIF(x = 2, "yes", "no")
PRINT "3"; IIF(x, 10, 20) + 1
PRINT "4"; iif(0, 10, 20)
s = "A" + IIF(x = 1, "B", "C") + "D"
PRINT "5 "; s
PRINT "6 "; IIF(x > 0, IIF(x > 5, "big", "small"), "negative")

' only the value chosen is worked out: Side(2) is never called
n = IIF(x = 1, Side(1), Side(2))
PRINT "7"; n

' and the other value can't fail: no division by zero
n = 0
PRINT "8"; IIF(n <> 0, 100 \ IIF(n = 0, 1, n), -1)
PRINT "done"

FUNCTION Side (v AS INTEGER)
    PRINT "(Side"; v; "called)";
    Side = v * 100
END FUNCTION
