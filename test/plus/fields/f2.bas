' Misspelled and missing fields: f2.bas does not compile. Each marked line is an error.
'$INCLUDE: 'f.bi'
DIM p AS Place, places(1 TO 2) AS Place, d AS Door, k AS INTEGER

p.nmae = "Hall" ' error: Place has no nmae
PRINT p.at.z ' error: Pos has no z
places(1).doors(2).lable = "x" ' error: Door has no lable
d.target = places(d.trget).at.x ' error: Door has no trget (inside a subscript)
k = p.doors(1).label.length ' fine: label is not a TYPE, so the check stops there
IF p.name = "" THEN PRINT p.size ' error: Place has no size
Show p

SUB Show (q AS Place)
    PRINT q.title ' error: Place has no title
END SUB
