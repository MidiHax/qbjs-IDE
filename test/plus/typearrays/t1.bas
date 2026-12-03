' Fixed-size arrays in TYPEs: declaring, using, copying and passing them
CONST N = 3
TYPE PointT
    x AS INTEGER
    y AS INTEGER
END TYPE
TYPE Rec
    id AS LONG
    scores(1 TO N) AS INTEGER
    grid(1, 2) AS _BYTE
    tags(2) AS STRING * 4
    pts(1) AS PointT
    AS DOUBLE w(1), z
END TYPE
DIM r AS Rec, c AS Rec
DIM team(2) AS Rec
PRINT "LEN"; LEN(r); LEN(r.tags(1)); LEN(r.pts(0))
PRINT "bounds"; LBOUND(r.scores); UBOUND(r.scores); UBOUND(r.grid, 1); UBOUND(r.grid, 2); UBOUND(r.pts)
PRINT "start"; r.scores(1); r.grid(1, 2); ASC(r.tags(0)); r.pts(1).x; r.w(1)
FOR i = 1 TO N: r.scores(i) = i * 10: NEXT
r.grid(1, 2) = -5
r.tags(1) = "ab"
r.tags(2) = "toolong"
r.pts(1).x = 7: r.pts(1).y = 8
r.w(1) = 1.5: r.z = 2.5
PRINT "set"; r.scores(1); r.scores(3); r.grid(1, 2); "["; r.tags(1); "]["; r.tags(2); "]"; r.pts(1).x; r.pts(1).y; r.w(1); r.z
c = r
c.scores(1) = 99: c.pts(1).x = 70
PRINT "copy"; r.scores(1); c.scores(1); r.pts(1).x; c.pts(1).x; c.scores(3)
team(2) = r
team(2).scores(2) = 42
team(1).pts(0).y = 4
PRINT "team"; team(2).scores(2); r.scores(2); "["; team(2).tags(1); "]"; team(1).pts(0).y; team(0).scores(1)
SWAP r.scores(1), r.scores(3)
PRINT "swap"; r.scores(1); r.scores(3)
Bump r
PRINT "sub"; r.scores(2); Total(r); r.id

SUB Bump (x AS Rec)
    DIM tmp AS Rec
    tmp.scores(1) = 5
    x.scores(2) = x.scores(2) + 1
    x.id = tmp.scores(1)
END SUB

FUNCTION Total (x AS Rec)
    s = 0
    FOR i = LBOUND(x.scores) TO UBOUND(x.scores): s = s + x.scores(i): NEXT
    Total = s
END FUNCTION
