' Fixed-size arrays in TYPEs in RANDOM and BINARY files
TYPE PointT
    x AS INTEGER
    y AS INTEGER
END TYPE
TYPE Rec
    id AS INTEGER
    v(1 TO 3) AS INTEGER
    g(1, 1) AS _UNSIGNED _BYTE
    s(1) AS STRING * 2
    p(1) AS PointT
END TYPE
DIM r AS Rec, q AS Rec
PRINT "LEN"; LEN(r)
r.id = 1
r.v(1) = 10: r.v(2) = 20: r.v(3) = 30
r.g(0, 0) = 1: r.g(1, 0) = 2: r.g(0, 1) = 3: r.g(1, 1) = 4
r.s(0) = "ab": r.s(1) = "c"
r.p(0).x = 5: r.p(0).y = 6: r.p(1).x = 7: r.p(1).y = 8
OPEN "t2.dat" FOR RANDOM AS #1 LEN = LEN(r)
PUT #1, 1, r
r.id = 2: r.v(2) = -1
PUT #1, 2, r
GET #1, 1, q
PRINT "rec1"; q.id; q.v(1); q.v(2); q.v(3); q.g(1, 0); q.g(0, 1); "["; q.s(0); q.s(1); "]"; q.p(1).x; q.p(0).y
GET #1, 2, q
PRINT "rec2"; q.id; q.v(2); LOF(1)
GET #1, 3, q
PRINT "past"; q.id; q.v(3); q.p(1).y; EOF(1)
CLOSE #1

' the bytes of record 1, in the order they are stored
OPEN "t2.dat" FOR BINARY AS #1
DIM b AS STRING * 24
GET #1, 1, b
FOR i = 1 TO 24: PRINT HEX$(ASC(MID$(b, i, 1))); " ";: NEXT: PRINT
CLOSE #1

' elements of array fields as GET/PUT targets
OPEN "t2b.dat" FOR BINARY AS #2
PUT #2, , r.v(3)
PUT #2, , r.p(1)
PRINT "LOF2"; LOF(2)
DIM k AS INTEGER, pt AS PointT
GET #2, 1, k
GET #2, , pt
PRINT "elem"; k; pt.x; pt.y
CLOSE #2
