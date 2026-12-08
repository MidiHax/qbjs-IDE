' Field references that are right: f1.bas compiles without errors and prints the values
'$INCLUDE: 'f.bi'
IMPORT Lib FROM "flib.bas"

DIM p AS Place, places(1 TO 2) AS Place, i AS INTEGER, k AS INTEGER
DIM my.count AS INTEGER ' a name with a period in it is a variable of its own
DIM total AS SINGLE

p.name = "Hall": p.at.x = 3: p.at.Y = 4 ' field names ignore case
p.doors(1).label = "north door": p.doors(1).target = 2
places(2) = p
k = 1
places(2).doors(places(2).doors(k).target).label = "south door" ' a field inside a subscript
my.count = 5
total = 1.5E2 + .25 ' numbers with periods
PRINT p.name; p.at.x; p.at.y
PRINT places(2).doors(1).label; places(2).doors(2).label
PRINT UBOUND(p.doors); my.count; total
PRINT "text with a.dot and p.nothing in it" ' and a comment: p.nothing
PRINT Lib.Twice(21) ' a module member is not a field
Show p
PRINT Describe$(places(2))

SUB Show (q AS Place)
    PRINT "Show: "; q.name; q.doors(1).target
END SUB

FUNCTION Describe$ (q AS Place)
    Describe$ = q.name + " at" + STR$(q.at.x) + "," + STR$(q.at.y)
END FUNCTION
