' Each of these lines is a compile error (see README.md)
'$INCLUDE: 'types.bi'
IMPORT State FROM "state.bas"
COMMON SHARED gs AS STRING
COMMON SHARED /block/ x AS INTEGER
COMMON SHARED total AS INTEGER
DIM total AS INTEGER

SUB S
    COMMON SHARED y AS INTEGER
END SUB
