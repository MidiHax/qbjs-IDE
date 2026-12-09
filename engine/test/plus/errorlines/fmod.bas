' Module for r5.bas
IMPORT FS FROM "lib/io/fs.bas"

SUB Get
    PRINT "in fmod.bas"
    FS.DownloadFile "no-such-file.txt"
END SUB

EXPORT Get
