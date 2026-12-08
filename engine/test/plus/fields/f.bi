TYPE Pos
    x AS INTEGER
    y AS INTEGER
END TYPE

TYPE Door
    label AS STRING
    target AS INTEGER
END TYPE

TYPE Place
    name AS STRING
    at AS Pos
    doors(1 TO 3) AS Door
END TYPE
