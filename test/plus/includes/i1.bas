' Nested includes, and lines that mention $INCLUDE without being one: i1.bas compiles and
' prints the lines in expected.txt
'$INCLUDE: 'ia.bi'
PRINT "A ="; A; " B ="; B
PRINT "'$INCLUDE: 'i1.bas' in a string is text"
' see $INCLUDE: 'nothing.bi' (not at the start of the comment: not a metacommand)
