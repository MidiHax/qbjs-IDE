Import FS From "lib/io/fs.bas"
Import OBJ From "lib/lang/object.bas"
Import JSArray From "lib/lang/array.bas"
Import String From "lib/lang/string.bas"

Option _Explicit

'1) Edit this file as needed.
'2) In console, run:    node qbc tools/qb2js.bas qb2js.js

Const FILE = 1, TEXT = 2
Const MWARNING = 0, MERROR = 1
Const False = 0
Const True = Not False
Const LF = Chr$(10)
Const CR = Chr$(13)
Const CRLF = CR + LF
Const PrintDataTypes = True
' Additional Debugging output - should be set to false for final build
Const PrintLineMapping = False
Const PrintTokenizedLine = False

Type Module
    name As String
    path As String
    source As String
    exportMethods As Object
    exportConsts As Object
    imports As Object 
    processed As Integer
End Type

Type CodeLine
    line As Integer
    text As String
    mtype As Integer
    moduleId As Integer
    module As Single
    srcLine As Integer ' qbjs+: in jsLines, the source line the JavaScript line came from (see AddJSLine)
End Type

Type Method
    line As Integer
    lastLine As Integer
    type As String
    returnType As String
    name As String
    uname As String
    argc As Integer
    args As String
    jsname As String
    sync As Integer
    builtin As Integer
    dynamic As Integer
End Type

Type Argument
    name As String
    type As String
End Type

Type QBType
    line As Integer
    name As String
    argc As Integer
    args As String
End Type

Type Variable
    type As String
    name As String
    jsname As String
    isConst As Integer
    isArray As Integer
    arraySize As Integer
    typeId As Integer
    fixedLen As String ' qbjs+: length expression for STRING * n, or ""
    dims As String ' qbjs+: bounds of a fixed-size array field in a TYPE, as written ("5", "1 TO 5, 3"), or ""
    suffixed As Integer ' qbjs+: declared with a type suffix (k$, k%), not plain (k, DIM k AS ...)
End Type

Type Label
    text As String
    index As Integer
End Type

Type CommonVar ' qbjs+: a COMMON variable, as first declared in any module
    key As String
    type As String
    isArray As Integer
    where As String
End Type

Type Container
    mode As Integer
    type As String
    label As String
    line As Integer
    caseCount As Integer
    caseVar As String
    everyCase As Integer
    ' qbjs+: jump targets when blocks are compiled as jumps (see BeginGotoScope)
    gTop As Integer
    gEnd As Integer
    gNext As Integer
    gCont As Integer
    gVar As String
    gStep As String
End Type

ReDim Shared As Module moduleMap()
ReDim Shared As Module modules(0)
ReDim Shared As CodeLine lines(0)
ReDim Shared As CodeLine jsLines(0)
ReDim Shared As Method methods(0)
ReDim Shared As Method localMethods(0)
ReDim Shared As QBType types(0)
ReDim Shared As Variable typeVars(0)
ReDim Shared As Variable globalVars(0)
ReDim Shared As Variable localVars(0)
ReDim Shared As CodeLine warnings(0)
ReDim Shared As String importLines(0)
ReDim Shared As String exportLines(0)
ReDim Shared As Variable exportConsts(0)
ReDim Shared As Method exportMethods(0)
ReDim Shared As String dataArray(0)
ReDim Shared As Label dataLabels(0)
ReDim Shared As Integer includeOnceMap()
ReDim Shared As String includeChain(0) ' qbjs+: the $INCLUDE files being read, outermost first (see IncludeIsCircular)
ReDim Shared As CommonVar commonVars(0) ' qbjs+: the COMMON variables of the program and its modules
ReDim Shared As String importAliases(0) ' qbjs+: each name a module is imported as, in any file (upper-case)
ReDim Shared As String importFroms(0)   ' qbjs+: and the file of its first IMPORT, as written ("lib.bas")
Dim Shared As String jsReservedWords(55)
Dim Shared modLevel As Integer
Dim Shared As String currentMethod
Dim Shared As Module activeModule
Dim Shared As String currentModule
Dim Shared As Integer currentModuleId
Dim Shared As Integer programMethods
Dim Shared As Integer constVarLine
Dim Shared As Integer sharedVarLine
Dim Shared As Integer staticVarLine
Dim Shared As Integer implicitVarLine
Dim Shared As String condWords(4)
Dim Shared As Integer forceSelfConvert
Dim Shared As Integer optionExplicit
Dim Shared As Integer optionExplicitArray
' qbjs+: ON ERROR support
ReDim Shared As Label codeLabels(0)    ' every line label: text = upper-case name, index = next line
ReDim Shared As String errHandlers(0)  ' labels named by ON ERROR GOTO
ReDim Shared As String refLabels(0)    ' labels named by GOTO or RESTORE anywhere in the source
Dim Shared As Integer onErrorMode      ' the program uses ON ERROR: wrap statements to catch errors
Dim Shared As String compilingModule  ' qbjs+: the module being compiled, "" for the main program
Dim Shared As Integer errRegLine       ' JS line where error handlers are registered
Dim Shared As Integer elseIfLine       ' qbjs+: the routine's first ELSE IF (see NoteElseIf), -1 once explained
Dim Shared As Integer errCopyMode      ' converting the copy of the main program that runs an error handler
' qbjs+: GOTO support
Dim Shared As Integer gotoMode         ' the code being converted is compiled as jumps
' qbjs+: QBasic variable names: k, k$ and k% are different variables (see FindVariable)
Dim Shared As Integer qbNames
Dim Shared As Integer debugMode       ' qbjs+: add a debugger hook before each line (see DebugHook)
Dim Shared As Integer debugLastLine    ' qbjs+: lines index of the last line given a hook
Dim Shared As String debugScope        ' qbjs+: "" in the main program, else the method's JS name
Dim Shared As String debugScopes       ' qbjs+: the variables of each scope, for QB.dbgScopes
Dim Shared As Integer debugInfoLine    ' qbjs+: JS line that gets the QB.dbgScopes call
Dim Shared As Integer gotoIsMain       ' ... and it is the main program
Dim Shared As Integer gotoOpenLine     ' JS line that starts the jump loop
ReDim Shared As String gotoLabels(0)   ' jump targets: index = target number, label name or "" for internal ones
ReDim Shared As Integer gotoDefined(0) ' target has been placed
ReDim Shared As Integer gotoUseLine(0) ' line of the first GOTO to it, for errors
ReDim Shared As CodeLine deferredJS(0) ' error handler functions, added at the end of main()

Sub QBToJS (source As String, sourceType As Integer, moduleName As String)
    condWords(1) = "IF": condWords(2) = "ELSEIF": condWords(3) = "WHILE": condWords(4) = "UNTIL"
    ReDim As CodeLine jsLines(0)
    ReDim As Module moduleMap()
    ReDim As Integer includeOnceMap()
    ReDim As CodeLine warnings(0)
    ' qbjs+: COMMON variables live in one object that the program and every module it imports
    ' share (see RegisterCommonVar)
    ReDim As CommonVar commonVars(0)
    ReDim As String importAliases(0)
    ReDim As String importFroms(0)
    RegisterImports source

    Dim i As Integer
    Dim keys(0) As Method
    Dim m As Module 
    keys = GetMapKeys(SortModules)
    For i = 1 To UBound(keys)
        m = moduleMap(keys(i))
        activeModule = m
        Compile m.source, m.name
    Next i

    activeModule = undefined
    Compile source, "", forceSelfConvert
End Sub

' We need to make sure that modules are compiled before other modules
' into which they are being imported.  This method will generate a
' circular dependency error in the case that two libraries import
' each other
Function SortModules
    Dim results() As Object
    ReDim moduleNames(0) As String
    moduleNames = GetMapKeys(moduleMap)
    
    Dim As Integer i, skipCount, lastSkipCount
    skipCount = UBound(moduleNames)
    Do 
        lastSkipCount = skipCount
        skipCount = 0
        For i = 1 To UBound(moduleNames)
            Dim m As Module
            m = moduleMap(moduleNames(i))
            If m.processed Then _Continue

            Dim As Integer importCount
            Dim ikeys(0) As String
            ikeys = OBJ.Keys(m.imports)
            importCount = UBound(ikeys)
            If importCount = 0 Then
                results(m.path) = m
                m.processed = -1

                ' remove this dependency from all of the other lists
                Dim k As Integer
                Dim mm As Module
                For k = 1 To UBound(moduleNames)
                    mm = moduleMap(moduleNames(k))
                    If Not mm.processed Then
                        If OBJ.HasProperty(mm.imports, m.path) Then OBJ.RemoveProperty mm.imports, m.path
                    End If
                Next k
            Else
                skipCount = skipCount + 1
            End If
        Next i
    Loop While skipCount > 0 And lastSkipCount > skipCount

    If skipCount > 0 Then 
        AddError 0, "Circular import dependency"
    End If

    SortModules = results
End Function

Sub Compile (source As String, moduleName As String, selfConvert)
    ResetDataStructures
    compilingModule = moduleName ' qbjs+
    ' qbjs+: QBasic variable names for programs. The compiler itself and imported QBJS
    ' libraries keep QBJS names, as their native JavaScript blocks use them.
    ' (set with True/False: NOT is bitwise in QBJS, so it needs -1/0, not a JS boolean)
    If Not selfConvert AndAlso moduleName = "" Then qbNames = True Else qbNames = False
    ReadLinesFromText source

    FindMethods
    programMethods = UBound(methods)
    InitGX
    InitQBMethods
    InitJSReservedWords

    ' Detect whether we are converting ourself to javascript. If so:
    '   1) Place the converted code into an object named QB6Compiler
    '   2) Forgo initializing the game events and default screen
    '   3) Add an externally callable javascript function named "compile"
    '      which will allow us to call the converter from a web application
    Dim isGX As Integer: isGX = False

    If selfConvert And moduleName = "" Then
        AddJSLine 0, "if (typeof QB == 'undefined' && module) { QB = require('./qb-console.js').QB(); }"
        AddJSLine 0, "async function _QBCompiler() {"
    End If

    If moduleName <> "" Then
        AddJSLine 0, "async function __qblib_" + moduleName + "() {"

    End If

    ' Initialize any imported libraries
    Dim i As Integer
    For i = 1 To UBound(importLines)
        AddJSLine 0, importLines(i) ' qbjs+: no source line (i was the import's number)
    Next i
    ReDim As String importLines(0)

    ' Add a placeholder lines for constants, shared variables and static method variables
    ' These lines will be appended to as shared variable declarations are encountered
    AddJSLine 0, "/* global constants: */ "
    constVarLine = UBound(jsLines)
    AddJSLine 0, "/* shared variables: */ "
    sharedVarLine = UBound(jsLines)
    AddJSLine 0, "/* static method variables: */ "
    staticVarLine = UBound(jsLines)
    AddJSLine 0, ""
    debugInfoLine = UBound(jsLines) ' qbjs+
    debugScopes = ""
    debugScope = ""

    AddJSLine 0, "async function main() {"

    If Not selfConvert And moduleName = "" Then AddJSLine 0, "QB.start();"
    If debugMode AndAlso qbNames Then AddJSLine 0, "QB.dbgMain((___x) => eval(___x));" ' qbjs+: the main program's variables

    If Not selfConvert And moduleName = "" Then
        Dim mtest As Method
        If FindMethod("GXOnGameEvent", mtest, "SUB", True) Then
            AddJSLine 0, "    await GX.registerGameEvents(sub_GXOnGameEvent);"
            isGX = True
        Else
            AddJSLine 0, "    await GX.registerGameEvents(function(e){});"
            AddJSLine 0, "    QB.sub_Screen(0);"
        End If
    End If
    AddJSLine 0, ""
    ' qbjs+: error handlers named by ON ERROR GOTO are registered on this line
    If Not selfConvert Then FindErrorHandlers
    errRegLine = UBound(jsLines)

    InitData

    ' qbjs+: the main program is made of the lines before the first method, the lines
    ' between methods and the lines after the last one. They are listed first, so that
    ' they can be checked for GOTO before they are converted.
    ReDim As Integer segStart(1), segEnd(1)
    Dim segCount As Integer
    segStart(1) = 1: segEnd(1) = MainEnd: segCount = 1
    Dim As Object mlist
    mlist = JSArray.Create
    Dim As Integer i, j, startLine, endLine
    For i = 1 To UBound(methods)
        If methods(i).line <> 0 Then JSArray.Push mlist, methods(i)
    Next i
    Dim as Object pm, m
    ' Convert any lines found between method definitions
    For i = 1 To mlist.length - 1
        pm = JSArray.Item(mlist, i-1)
        m = JSArray.Item(mlist, i)
        startLine = pm.lastLine + 1
        endLine = m.line - 1
        If endLine >= startLine Then
            segCount = segCount + 1
            ReDim _Preserve As Integer segStart(segCount), segEnd(segCount)
            segStart(segCount) = startLine: segEnd(segCount) = endLine
        End If
    Next i
    ' Convert any lines found after the last method definition
    If mlist.length > 0 Then
        m = JSArray.Item(mlist, mlist.length-1)
        segCount = segCount + 1
        ReDim _Preserve As Integer segStart(segCount), segEnd(segCount)
        segStart(segCount) = m.lastLine + 1: segEnd(segCount) = UBound(lines)
    End If

    Dim mainGoto As Integer: mainGoto = False
    If Not selfConvert Then
        For i = 1 To segCount
            If LinesUseGoto(segStart(i), segEnd(i)) Then mainGoto = True
        Next i
    End If
    If mainGoto Then BeginGotoScope True
    For i = 1 To segCount
        ConvertLines segStart(i), segEnd(i), ""
    Next i
    If mainGoto Then EndGotoScope
    If onErrorMode Then AddErrorHandlers segStart(), segEnd(), segCount ' qbjs+
    FlushDeferredJS
    If debugMode AndAlso qbNames Then debugScopes = Chr$(34) + Chr$(34) + ": { name: " + Chr$(34) + "Main program" + Chr$(34) + ", vars: [].concat(" + DebugVarList(globalVars()) + ", " + DebugVarList(localVars()) + ") }" ' qbjs+

    If Not selfConvert And Not isGX And moduleName = "" Then AddJSLine 0, "QB.end();"
    ' qbjs+: END in a SUB, a FUNCTION or a module throws a signal that ends the program here
    If moduleName = "" Then
        AddJSLine 0, "} try { await main(); } catch (___e) { if (!(___e && ___e._qbEnd)) { throw ___e; } }"
    Else
        AddJSLine 0, "} await main();"
    End If

    ConvertMethods
    If debugMode AndAlso qbNames Then jsLines(debugInfoLine).text = "QB.dbgScopes({ " + debugScopes + " });" ' qbjs+

    If Not selfConvert And moduleName = "" Then InitTypes

    If selfConvert Then
        AddJSLine 0, "async function compile(src, debug) {"
        AddJSLine 0, "   await sub_SetDebugMode(debug ? -1 : 0);"
        AddJSLine 0, "   await sub_QBToJS(src, TEXT, '');"
        AddJSLine 0, "   var js = '';"
        AddJSLine 0, "   for (var i=1; i<= QB.func_UBound(jsLines); i++) {"
        If PrintLineMapping Then
            AddJSLine 0, "      js += '/* ' + i + ':' + this.getSourceLine(i) + ' */ ' + QB.arrayValue(jsLines, [i]).value.text + '\n';"
        Else
            AddJSLine 0, "      js += QB.arrayValue(jsLines, [i]).value.text + '\n';"
        End If
        AddJSLine 0, "   }"
        AddJSLine 0, "   return js;"
        AddJSLine 0, "}"
        AddJSLine 0, "function getWarnings() {"
        AddJSLine 0, "   var w = [];"
        AddJSLine 0, "   for (var i=1; i <= QB.func_UBound(warnings); i++) {"
        AddJSLine 0, "      w.push({"
        AddJSLine 0, "         line: QB.arrayValue(warnings, [i]).value.line,"
        AddJSLine 0, "         text: QB.arrayValue(warnings, [i]).value.text,"
        AddJSLine 0, "         mtype: QB.arrayValue(warnings, [i]).value.mtype,"
        AddJSLine 0, "         moduleId: QB.arrayValue(warnings, [i]).value.moduleId,"
        AddJSLine 0, "         module: QB.arrayValue(warnings, [i]).value.module,"
        AddJSLine 0, "      });"
        AddJSLine 0, "   }"
        AddJSLine 0, "   return w;"
        AddJSLine 0, "}"
        AddJSLine 0, "function _getMethods(methods) {"
        AddJSLine 0, "   var m = [];"
        AddJSLine 0, "   for (var i=1; i <= QB.func_UBound(methods); i++) {"
        AddJSLine 0, "      var lidx = QB.arrayValue(methods, [i]).value.line;"
        AddJSLine 0, "      m.push({"
        AddJSLine 0, "         line: QB.arrayValue(lines, [lidx]).value.line,"
        AddJSLine 0, "         type: QB.arrayValue(methods, [i]).value.type,"
        AddJSLine 0, "         returnType: QB.arrayValue(methods, [i]).value.returnType,"
        AddJSLine 0, "         name: QB.arrayValue(methods, [i]).value.name,"
        AddJSLine 0, "         uname: QB.arrayValue(methods, [i]).value.uname,"
        AddJSLine 0, "         jsname: QB.arrayValue(methods, [i]).value.jsname,"
        AddJSLine 0, "         argc: QB.arrayValue(methods, [i]).value.argc,"
        AddJSLine 0, "         args: QB.arrayValue(methods, [i]).value.args"
        AddJSLine 0, "      });"
        AddJSLine 0, "   }"
        AddJSLine 0, "   return m;"
        AddJSLine 0, "}"
        AddJSLine 0, "function getMethods() { return _getMethods(methods); }"
        AddJSLine 0, "function getExportMethods() { return _getMethods(exportMethods); }"
        AddJSLine 0, "function getExportConsts() {"
        AddJSLine 0, "   var c = [];"
        AddJSLine 0, "   for (var i=1; i <= QB.func_UBound(exportConsts); i++) {"
        AddJSLine 0, "      c.push({"
        AddJSLine 0, "         name: QB.arrayValue(exportConsts, [i]).value.name,"
        AddJSLine 0, "         jsname: QB.arrayValue(exportConsts, [i]).value.jsname"
        AddJSLine 0, "      });"
        AddJSLine 0, "   }"
        AddJSLine 0, "   return c;"
        AddJSLine 0, "}"
        AddJSLine 0, "function getSourceLine(jsLine) {"
        AddJSLine 0, "   if (jsLine < 1 || jsLine > QB.func_UBound(jsLines)) { return 0; }"
        AddJSLine 0, "   return QB.arrayValue(jsLines, [jsLine]).value.srcLine || 0;"
        AddJSLine 0, "}"
        AddJSLine 0, "function getSourceFile(jsLine) {"
        AddJSLine 0, "   if (jsLine < 1 || jsLine > QB.func_UBound(jsLines)) { return ''; }"
        AddJSLine 0, "   var m = QB.arrayValue(jsLines, [jsLine]).value.module;"
        AddJSLine 0, "   return m && m.path ? m.path : '';"
        AddJSLine 0, "}"
        AddJSLine 0, "function getModule(id) {"
        AddJSLine 0, "   return QB.arrayValue(modules, [id]).value;"
        AddJSLine 0, "}"
        AddJSLine 0, "function setSelfConvert() { sub_SetSelfConvert(); }"
        AddJSLine 0, ""
        AddJSLine 0, "return {"
        AddJSLine 0, "   compile: compile,"
        AddJSLine 0, "   getWarnings: getWarnings,"
        AddJSLine 0, "   getMethods: getMethods,"
        AddJSLine 0, "   getExportMethods: getExportMethods,"
        AddJSLine 0, "   getExportConsts: getExportConsts,"
        AddJSLine 0, "   getSourceLine: getSourceLine,"
        AddJSLine 0, "   getSourceFile: getSourceFile,"
        AddJSLine 0, "   getModule: getModule,"
        AddJSLine 0, "   setSelfConvert: setSelfConvert,"
        AddJSLine 0, "};"
        AddJSLine 0, "}"
        AddJSLine 0, "if (typeof module != 'undefined') { module.exports.QBCompiler = _QBCompiler; }"

    ElseIf moduleName <> "" Then
        AddJSLine 0, "}"
    End If
End Sub

Sub SetSelfConvert ()
    forceSelfConvert = True
End Sub

Sub InitTypes
    Dim As Integer i, j, jsidx
    Dim As String typestr
    typestr = "{ "

    ' Find the insertion point
    For i = 1 To UBound(jsLines)
        If jsLines(i).text = "QB.start();" Then
            jsidx = i
            Exit For
        End If
    Next i

    For i = 1 To UBound(types)
        typestr = typestr + types(i).name + ":["

        Dim idx As Integer
        idx = 0
        For j = 1 To UBound(typeVars)
            If typeVars(j).typeId = i Then
                If idx > 0 Then typestr = typestr + ", "
                typestr = typestr + "{ name: '" + typeVars(j).name + "', type: '" + typeVars(j).type + "'"
                If typeVars(j).fixedLen <> "" Then typestr = typestr + ", len: " + ConvertExpression(typeVars(j).fixedLen, 0)
                If typeVars(j).dims <> "" Then typestr = typestr + ", dims: [" + FormatArraySize(typeVars(j).dims, 0) + "]" ' qbjs+
                typestr = typestr + " }"
                idx = idx + 1
            End If
        Next j

        typestr = typestr + "]"
        If i < UBound(types) Then typestr = typestr + ", "
    Next i

    typestr = typestr + "}"

    jsLines(jsidx).text = jsLines(jsidx).text + " QB.setTypeMap(" + typestr + ");"
End Sub

Sub ResetDataStructures
    ReDim As CodeLine lines(0)
    ReDim As Method methods(0)
    ReDim As QBType types(0)
    ReDim As Variable typeVars(0)
    ReDim As Variable globalVars(0)
    ReDim As Variable localVars(0)
    ReDim As String dataArray(0)
    ReDim As Label dataLabels(0)
    ReDim As Module modules(0)
    ReDim As String includeChain(0) ' qbjs+
    ReDim As Method exportMethods(0)
    ReDim As Variable exportConsts(0)
    currentMethod = ""
    programMethods = 0
    staticVarLine = 0
    optionExplicit = False
    optionExplicitArray = False
    ReDim As Label codeLabels(0)
    ReDim As String errHandlers(0)
    ReDim As String refLabels(0)
    onErrorMode = False
    errCopyMode = False
    errRegLine = 0
    gotoMode = False
    ReDim As CodeLine deferredJS(0)
End Sub

Sub InitData
    If UBound(dataArray) < 1 Then Exit Sub

    Dim ds As String
    ds = "[" + Join(dataArray(), 1, -1, ",") + "]"
    AddJSLine 0, "QB.setData(" + ds + ");"

    Dim i As Integer
    For i = 1 To UBound(dataLabels)
        AddJSLine 0, "QB.setDataLabel('" + dataLabels(i).text + "', " + Str$(dataLabels(i).index) + ");"
    Next i
End Sub

Sub PrintJS
    Dim i As Integer
    For i = 1 To UBound(jsLines)
        Print jsLines(i).text
    Next i
End Sub

' qbjs+: END and SYSTEM. In the main program's own code, returning from main() ends it. In a
' SUB, a FUNCTION or a module's code, returning would only leave that one: the caller would carry
' on until it next checked QB.halted(). So these throw a signal instead, which ON ERROR passes on
' (QB.handleError) and the main program catches where it calls main().
Function EndProgramJS$ (functionName As String)
    If functionName = "" And compilingModule = "" Then
        EndProgramJS$ = "QB.halt(); return;"
    Else
        EndProgramJS$ = "QB.halt(); throw { _qbEnd: true };"
    End If
End Function

' qbjs+: checks the TYPE field names in a statement, so that a misspelled or missing field
' (ex.introDesc where ex is a RoomExit) is a compile error with its line, rather than an
' undefined value at run time. A reference is checked when it starts with a variable of a
' TYPE: r.f, r.f.g, a(i).f, a(i).arr(j).g. Anything else is left alone: module members
' (Lib.Sub), JavaScript objects, numbers, names with periods in them, and variables that
' are not declared yet.
' Returns the statement with each field name it checked spelled as its TYPE declares it:
' QBasic ignores case in names, but the fields are JavaScript properties, so p.at.Y has to
' become p.at.y to be the same field.
Function CheckFieldNames$ (sl As String, lineNumber As Integer)
    Dim l As String
    l = sl
    CheckFieldNames$ = sl
    Dim As Integer i, n, quoted, startPos, p, typeId, found, j, isField
    Dim As String c, prev, baseName, fname, tname
    Dim v As Variable
    n = Len(l)
    quoted = False
    i = 1
    While i <= n
        c = Mid$(l, i, 1)
        If c = Chr$(34) Then
            quoted = Not quoted
            i = i + 1
        ElseIf quoted Then
            i = i + 1
        ElseIf c = "'" Then
            i = n + 1 ' the rest is a comment
        ElseIf IsNameStart(c) Then
            If i > 1 Then prev = Mid$(l, i - 1, 1) Else prev = ""
            startPos = i
            p = i
            While p <= n AndAlso IsNameChar(Mid$(l, p, 1)): p = p + 1: Wend
            baseName = Mid$(l, startPos, p - startPos)
            ' a field after a period, or part of a number (1.5E3), is not where a reference starts
            If prev = "." Or IsNameChar(prev) Then
                i = p
                _Continue
            End If
            ' the reference: base name, an optional subscript, then .field parts
            Dim As Integer hasIndex, q
            hasIndex = False
            q = SkipParens(l, p)
            If q > p Then hasIndex = True
            If q <= n AndAlso Mid$(l, q, 1) = "." AndAlso q < n AndAlso IsNameStart(Mid$(l, q + 1, 1)) Then
                found = FindVariable(baseName, v, hasIndex)
                If found AndAlso Not hasIndex Then
                    ' a name that contains periods (my.var) is a variable of its own
                    Dim w As Variable
                    Dim fullName As String
                    Dim e As Integer
                    e = q + 1
                    While e <= n AndAlso (IsNameChar(Mid$(l, e, 1)) Or Mid$(l, e, 1) = "."): e = e + 1: Wend
                    fullName = Mid$(l, startPos, e - startPos)
                    If FindVariable(fullName, w, False) Then found = False
                End If
                If found Then typeId = FindTypeId(v.type) Else typeId = -1
                While typeId > 0 AndAlso q <= n AndAlso Mid$(l, q, 1) = "." AndAlso q < n AndAlso IsNameStart(Mid$(l, q + 1, 1))
                    p = q + 1
                    While p <= n AndAlso IsNameChar(Mid$(l, p, 1)): p = p + 1: Wend
                    fname = Mid$(l, q + 1, p - q - 1)
                    tname = types(typeId).name
                    isField = False
                    For j = 1 To UBound(typeVars)
                        If typeVars(j).typeId = typeId AndAlso UCase$(typeVars(j).name) = UCase$(RemoveSuffix(fname)) Then
                            isField = True
                            Exit For
                        End If
                    Next j
                    If Not isField Then
                        AddError lineNumber, "TYPE " + tname + " has no field '" + fname + "' (" + Mid$(l, startPos, p - startPos) + ")"
                        typeId = -1
                    Else
                        ' the declared spelling (same length: only the case can differ)
                        l = Left$(l, q) + typeVars(j).name + Mid$(l, q + 1 + Len(typeVars(j).name))
                        ' a field that is not a TYPE ends the check: QBJS programs keep JavaScript
                        ' objects in untyped fields (m.module.path)
                        q = SkipParens(l, p)
                        typeId = FindTypeId(typeVars(j).type)
                    End If
                Wend
            End If
            ' go on after the name, so that references inside the subscript are checked too
            i = startPos + Len(baseName)
        Else
            i = i + 1
        End If
    Wend
    CheckFieldNames$ = l
End Function

Function IsNameStart (c As String)
    IsNameStart = (c >= "A" And c <= "Z") Or (c >= "a" And c <= "z") Or c = "_"
End Function

Function IsNameChar (c As String)
    IsNameChar = (c >= "A" And c <= "Z") Or (c >= "a" And c <= "z") Or (c >= "0" And c <= "9") Or c = "_" _
        Or c = "$" Or c = "%" Or c = "&" Or c = "!" Or c = "#"
End Function

' If l has a ( at position p (after spaces), the position after its matching ); otherwise p
Function SkipParens (l As String, p As Integer)
    Dim As Integer q, depth, quoted
    Dim c As String
    SkipParens = p
    q = p
    If q > Len(l) OrElse Mid$(l, q, 1) <> "(" Then Exit Function
    depth = 0
    quoted = False
    While q <= Len(l)
        c = Mid$(l, q, 1)
        If c = Chr$(34) Then
            quoted = Not quoted
        ElseIf Not quoted Then
            If c = "(" Then
                depth = depth + 1
            ElseIf c = ")" Then
                depth = depth - 1
                If depth = 0 Then
                    SkipParens = q + 1
                    Exit Function
                End If
            End If
        End If
        q = q + 1
    Wend
End Function

Sub ConvertLines (firstLine As Integer, lastLine As Integer, functionName As String)
    Dim typeMode As Integer: typeMode = False
    Dim jsMode As Integer: jsMode = False
    Dim ignoreMode As Integer: ignoreMode = False
    Dim As Integer i, j
    Dim indent As Integer
    Dim tempIndent As Integer
    Dim m As Method
    Dim totalIndent As Integer
    totalIndent = 1
    'Dim caseCount As Integer
    Dim containers(10000) As Container ' TODO: replace hardcoded limit?
    Dim cindex As Integer
    Dim caseVar As String
    Dim currType As Integer
    Dim loopIndex As String
    Dim sfix As String
    Dim ctype As String
    debugLastLine = 0 ' qbjs+
    elseIfLine = 0 ' qbjs+

    ' Add a line as a placeholder for implicit variable declarations
    AddJSLine firstLine, "/* implicit variables: */ "
    implicitVarLine = UBound(jsLines)
    Dim As Integer hli

    For i = firstLine To lastLine
        indent = 0
        tempIndent = 0

        ' qbjs+: labels are jump targets when the code is compiled as jumps. An ON ERROR
        ' handler's label is an ordinary label: the handler runs in a copy of the main program
        ' that starts at it (see AddErrorHandlers).
        If gotoMode Then
            For hli = 1 To UBound(codeLabels)
                If codeLabels(hli).index = i Then AddJSLine i, DefineGotoLabel(codeLabels(hli).text, i)
            Next hli
        End If
        Dim l As String
        l = String.Trim(lines(i).text)
        'Handle ? shorthand for print
        If Left$(l, 1) = "?" And Mid$(l, 2, 1) <> " " Then
            l = "Print " + Mid$(l, 2)
        End If

        'Handle MID$() sub syntax
        If UCase$(Left$(l, 5)) = "MID$(" Then
            l = Left$(l, 4) + " " + Mid$(l, 5)
        End If

        ReDim As String parts(0)
        Dim c As Integer
        c = SLSplit(l, parts(), True)
        If c < 1 Then _Continue

        If PrintTokenizedLine Then AddJSLine 0, "//// " + Join(parts(), 1, -1, "|")

        Dim js As String
        js = ""
        Dim first As String
        first = UCase$(parts(1))

        sfix = FixCondition(first, parts(), 1, "")
        If sfix <> "" Then first = sfix

        ' qbjs+: misspelled TYPE fields are compile errors
        If Not jsMode And Not ignoreMode And Not typeMode AndAlso Left$(first, 1) <> "$" AndAlso first <> "DATA" AndAlso first <> "REM" Then
            Dim fixedLine As String
            fixedLine = CheckFieldNames$(l, i)
            If fixedLine <> l Then
                l = fixedLine
                c = SLSplit(l, parts(), True)
            End If
        End If

        If jsMode = True Then
            If Left$(first, 4) = "$END" Then
                If jsMode Then
                    jsMode = False
                    AddJSLine 0, "//-------- END JS native code block --------"
                End If
            Else
                AddJSLine i, lines(i).text
            End If

        ElseIf ignoreMode = True Then
            If Left$(first, 4) = "$END" Then ignoreMode = False

        ElseIf Left$(first, 4) = "$END" Then
            ' shrug

        ElseIf first = "$ELSE" Or first = "$ELSEIF" Then
            ignoreMode = True

        ElseIf typeMode = True Then
            If first = "END" Then
                Dim second As String: second = UCase$(parts(2))
                If second = "TYPE" Then
                    typeMode = False
                End If
            ElseIf Not errCopyMode Then
                DeclareTypeVar parts(), currType, i
            End If
        Else
            CheckParen lines(i).text, i

            If first <> "CASE" AndAlso first <> "END" AndAlso containers(cindex).type = "SELECT" Then AddError i, "Expected CASE expression: " + first

            If first = "CONST" AndAlso errCopyMode Then
                ' qbjs+: constants are already declared by the main program

            ElseIf first = "CONST" Then
                ReDim As String constParts(0)
                Dim As Integer constCount
                constCount = ListSplit(Join(parts(), 2, -1, " "), constParts())
                Dim constIdx As Integer
                For constIdx = 1 To constCount
                    Dim eqi As Integer
                    eqi = InStr(constParts(constIdx), "=")
                    If eqi < 1 Then
                        AddWarning i, "Invalid Const syntax: [" + constParts(constIdx) + "]"
                    Else
                        Dim As String cleft, cright
                        cleft = Left$(constParts(constIdx), eqi - 1)
                        cright = Mid$(constParts(constIdx), eqi + 1)
                        If functionName = "" Then
                            jsLines(constVarLine).text = jsLines(constVarLine).text + "const " + ConstJSName(String.Trim(cleft)) + " = " + ConvertExpression(cright, i) + "; "
                        Else
                            js = js + "const " + ConstJSName(String.Trim(cleft)) + " = " + ConvertExpression(cright, i) + "; "
                        End If
                        AddConst String.Trim(cleft), functionName
                    End If
                Next constIdx

            ElseIf first = "OPTION" Then
                second = UCase$(String.Trim(parts(2)))
                If second = "_EXPLICIT" Or second = "EXPLICIT" Then
                    optionExplicit = True
                ElseIf second = "_EXPLICITARRAY" Or second = "EXPLICITARRAY" Then
                    optionExplicitArray = True
                End If

            ElseIf first = "DIM" Or first = "REDIM" Or first = "STATIC" Or first = "SHARED" Or first = "COMMON" Then
                js = DeclareVar(parts(), i)
                ' qbjs+: in a handler's copy of the main program, DIM sets the main program's
                ' variables again rather than declaring new ones in the handler function
                If errCopyMode Then js = String.Replace(js, "var ", "")

            ElseIf gotoMode AndAlso IsGotoBlockLine(first, parts(), c) Then
                ' qbjs+: with GOTO, block statements become jumps (see BeginGotoScope), so that
                ' a label can be anywhere, including inside a loop
                Dim As Integer gti, gci, gsel, gfi, geq, gto, gstep, gcount, gk, gseg, gtoi
                Dim As String gcond, gvar, gsval, guval, gfstep, gsecond
                ReDim As String gparts(0)
                ReDim As String gsegs(0)
                gsecond = ""
                If c > 1 Then gsecond = UCase$(parts(2))
                If first = "IF" Then
                    For gti = 2 To UBound(parts)
                        If UCase$(parts(gti)) = "THEN" Then Exit For
                    Next gti
                    cindex = cindex + 1
                    containers(cindex).type = "IF"
                    containers(cindex).line = i
                    NoteElseIf i
                    containers(cindex).gNext = NewGotoTarget
                    containers(cindex).gEnd = NewGotoTarget
                    js = "if (!(" + ConvertExpression(Join(parts(), 2, gti - 1, " "), i) + ")) { " + GotoJs(containers(cindex).gNext) + " }"
                    indent = 1
                ElseIf first = "ELSEIF" Or first = "ELSE" Then
                    If containers(cindex).type <> "IF" Then
                        AddError i, first + " without IF"
                    Else
                        js = GotoJs(containers(cindex).gEnd) + " " + CaseJs(containers(cindex).gNext)
                        containers(cindex).gNext = 0
                        If first = "ELSEIF" Then
                            containers(cindex).gNext = NewGotoTarget
                            js = js + " if (!(" + ConvertExpression(Join(parts(), 2, UBound(parts) - 1, " "), i) + ")) { " + GotoJs(containers(cindex).gNext) + " }"
                        End If
                    End If
                    tempIndent = -1
                ElseIf first = "ENDIF" Or (first = "END" And gsecond = "IF") Then
                    If CheckBlockEnd(containers(), cindex, "END IF", i) Then
                        js = CaseJs(containers(cindex).gNext) + " " + CaseJs(containers(cindex).gEnd)
                        cindex = cindex - 1
                        indent = -1
                    End If
                ElseIf first = "FOR" Then
                    gfstep = "1"
                    geq = 0: gto = 0: gstep = 0
                    For gfi = 2 To UBound(parts)
                        If parts(gfi) = "=" AndAlso geq = 0 Then
                            geq = gfi
                        ElseIf UCase$(parts(gfi)) = "TO" Then
                            gto = gfi
                        ElseIf UCase$(parts(gfi)) = "STEP" Then
                            gstep = gfi
                            gfstep = ConvertExpression(Join(parts(), gfi + 1, -1, " "), i)
                        End If
                    Next gfi
                    gvar = ConvertExpression(Join(parts(), 2, geq - 1, " "), i)
                    gsval = ConvertExpression(Join(parts(), geq + 1, gto - 1, " "), i)
                    If gstep > 0 Then
                        guval = ConvertExpression(Join(parts(), gto + 1, gstep - 1, " "), i)
                    Else
                        guval = ConvertExpression(Join(parts(), gto + 1, -1, " "), i)
                    End If
                    cindex = cindex + 1
                    containers(cindex).type = "FOR"
                    containers(cindex).line = i
                    containers(cindex).gTop = NewGotoTarget
                    containers(cindex).gCont = NewGotoTarget
                    containers(cindex).gEnd = NewGotoTarget
                    containers(cindex).gVar = gvar
                    containers(cindex).gStep = gfstep
                    js = gvar + " = " + gsval + "; " + CaseJs(containers(cindex).gTop) + " if (!((" + gfstep + " > 0) ? (" + gvar + " <= " + guval + ") : (" + gvar + " >= " + guval + "))) { " + GotoJs(containers(cindex).gEnd) + " }"
                    indent = 1
                ElseIf first = "NEXT" Then
                    gcount = 1
                    If c > 1 Then gcount = ListSplit(Join(parts(), 2, -1, " "), gparts())
                    For gk = 1 To gcount
                        If CheckBlockEnd(containers(), cindex, "NEXT", i) Then
                            js = js + CaseJs(containers(cindex).gCont) + " " + containers(cindex).gVar + " += " + containers(cindex).gStep + "; " + GotoJs(containers(cindex).gTop) + " " + CaseJs(containers(cindex).gEnd) + " "
                            cindex = cindex - 1
                            indent = -1
                        Else
                            Exit For
                        End If
                    Next gk
                ElseIf first = "DO" Or first = "WHILE" Then
                    cindex = cindex + 1
                    containers(cindex).type = first
                    containers(cindex).line = i
                    containers(cindex).gTop = NewGotoTarget
                    containers(cindex).gCont = NewGotoTarget
                    containers(cindex).gEnd = NewGotoTarget
                    js = CaseJs(containers(cindex).gTop)
                    containers(cindex).mode = 2
                    If first = "WHILE" Then
                        js = js + " if (!(" + ConvertExpression(Join(parts(), 2, -1, " "), i) + ")) { " + GotoJs(containers(cindex).gEnd) + " }"
                        containers(cindex).mode = 1
                    ElseIf c > 1 Then
                        sfix = FixCondition(UCase$(parts(2)), parts(), 2, "DO ")
                        gcond = ConvertExpression(Join(parts(), 3, -1, " "), i)
                        If UCase$(parts(2)) = "WHILE" Then gcond = "!(" + gcond + ")"
                        js = js + " if (" + gcond + ") { " + GotoJs(containers(cindex).gEnd) + " }"
                        containers(cindex).mode = 1
                    End If
                    indent = 1
                ElseIf first = "LOOP" Or first = "WEND" Then
                    If CheckBlockEnd(containers(), cindex, first, i) Then
                        js = CaseJs(containers(cindex).gCont) + " "
                        If containers(cindex).mode = 1 Or c < 2 Then
                            js = js + GotoJs(containers(cindex).gTop)
                        Else
                            sfix = FixCondition(UCase$(parts(2)), parts(), 2, "LOOP ")
                            gcond = ConvertExpression(Join(parts(), 3, UBound(parts), " "), i)
                            If UCase$(parts(2)) = "UNTIL" Then gcond = "!(" + gcond + ")"
                            js = js + "if (" + gcond + ") { " + GotoJs(containers(cindex).gTop) + " }"
                        End If
                        js = js + " " + CaseJs(containers(cindex).gEnd)
                        cindex = cindex - 1
                        indent = -1
                    End If
                ElseIf first = "SELECT" Then
                    cindex = cindex + 1
                    containers(cindex).type = "SELECT"
                    containers(cindex).line = i
                    containers(cindex).caseVar = GenJSVar
                    containers(cindex).caseCount = 0
                    If gsecond = "EVERYCASE" Then containers(cindex).everyCase = True Else containers(cindex).everyCase = False
                    containers(cindex).gEnd = NewGotoTarget
                    containers(cindex).gNext = 0
                    js = "var " + containers(cindex).caseVar + " = " + ConvertExpression(Join(parts(), 3, -1, " "), i) + ";"
                    indent = 1
                ElseIf first = "CASE" Then
                    gsel = cindex
                    If containers(gsel).type = "CASE" Then gsel = cindex - 1
                    If containers(gsel).type <> "SELECT" Then
                        AddError i, "CASE without SELECT CASE"
                        _Continue
                    End If
                    If containers(gsel).caseCount = 0 Then
                        cindex = cindex + 1
                        containers(cindex).type = "CASE"
                        containers(cindex).line = i
                    ElseIf Not containers(gsel).everyCase Then
                        js = GotoJs(containers(gsel).gEnd) + " "
                    End If
                    js = js + CaseJs(containers(gsel).gNext)
                    containers(gsel).gNext = 0
                    If gsecond <> "ELSE" Then
                        If gsecond = "IS" Then
                            gcond = containers(gsel).caseVar + " " + ConvertExpression(Join(parts(), 3, -1, " "), i)
                        Else
                            gcond = ""
                            gcount = ListSplit(Join(parts(), 2, -1, " "), gparts())
                            For gk = 1 To gcount
                                If gk > 1 Then gcond = gcond + " || "
                                gseg = SLSplit2(gparts(gk), gsegs())
                                gtoi = 0
                                For gfi = 0 To gseg
                                    If UCase$(gsegs(gfi)) = "TO" Then
                                        gtoi = gfi
                                        Exit For
                                    End If
                                Next gfi
                                If gtoi = 0 Then
                                    gcond = gcond + containers(gsel).caseVar + " == " + ConvertExpression(gparts(gk), i)
                                Else
                                    gcond = gcond + "(" + containers(gsel).caseVar + " >= " + ConvertExpression(Join(gsegs(), 1, gtoi - 1, " "), i) + " && " + containers(gsel).caseVar + " <= " + ConvertExpression(Join(gsegs(), gtoi + 1, -1, " "), i) + ")"
                                End If
                            Next gk
                        End If
                        containers(gsel).gNext = NewGotoTarget
                        js = js + " if (!(" + gcond + ")) { " + GotoJs(containers(gsel).gNext) + " }"
                    End If
                    containers(gsel).caseCount = containers(gsel).caseCount + 1
                    tempIndent = -1
                ElseIf first = "END" And gsecond = "SELECT" Then
                    If CheckBlockEnd(containers(), cindex, "END SELECT", i) Then
                        If containers(cindex).type = "CASE" Then cindex = cindex - 1 Else AddWarning i, "Empty SELECT CASE block"
                        js = CaseJs(containers(cindex).gNext) + " " + CaseJs(containers(cindex).gEnd)
                        cindex = cindex - 1
                        indent = -1
                    End If
                ElseIf first = "EXIT" Or first = "_CONTINUE" Or first = "CONTINUE" Then
                    ' EXIT DO/FOR/WHILE/SELECT/CASE, or _CONTINUE (innermost loop)
                    gci = 0
                    For gk = cindex To 1 Step -1
                        If first = "EXIT" Then
                            If containers(gk).type = gsecond Or (gsecond = "CASE" And containers(gk).type = "SELECT") Then gci = gk
                        ElseIf containers(gk).type = "FOR" Or containers(gk).type = "DO" Or containers(gk).type = "WHILE" Then
                            gci = gk
                        End If
                        If gci > 0 Then Exit For
                    Next gk
                    If gci = 0 Then
                        AddError i, Join(parts(), 1, -1, " ") + " outside of a matching block"
                    ElseIf first <> "EXIT" Then
                        js = GotoJs(containers(gci).gCont)
                    ElseIf gsecond = "CASE" AndAlso containers(gci).everyCase AndAlso containers(gci).gNext > 0 Then
                        js = GotoJs(containers(gci).gNext)
                    Else
                        js = GotoJs(containers(gci).gEnd)
                    End If
                End If


            ElseIf first = "SELECT" Then
                cindex = cindex + 1
                containers(cindex).type = "SELECT"
                containers(cindex).line = i
                caseVar = GenJSVar
                containers(cindex).label = GenJSVar
                containers(cindex).caseVar = caseVar
                containers(cindex).caseCount = 0
                js = containers(cindex).label + ": { "

                If UCase$(parts(2)) = "EVERYCASE" Then containers(cindex).everyCase = True
                js = js + "var " + caseVar + " = " + ConvertExpression(Join(parts(), 3, -1, " "), i) + "; "
                indent = 1
                'caseCount = 0

            ElseIf first = "CASE" Then
                Dim pcindex As Integer
                pcindex = cindex
                If containers(pcindex).type = "CASE" Then pcindex = cindex - 1
                If containers(pcindex).type <> "SELECT" Then
                    AddError i, "CASE without SELECT CASE"
                    _Continue
                End If
                If containers(pcindex).caseCount > 0 Then 
                    js = "} } "
                Else
                    cindex = cindex + 1
                End if
                containers(cindex).type = "CASE"
                containers(cindex).line = i
                containers(cindex).label = GenJSVar
                
                'If caseCount > 0 Then js = "} "
                If UCase$(parts(2)) = "ELSE" Then
                    If Not containers(pcindex).everyCase Then js = js + "else "
                    js = js + "{ " + containers(cindex).label + ": { "
                ElseIf UCase$(parts(2)) = "IS" Then
                    'If caseCount > 0 And Not containers(cindex).everyCase Then js = js + "else "
                    If containers(pcindex).caseCount > 0 And Not containers(pcindex).everyCase Then js = js + "else "
                    'js = js + "if ( " + caseVar + " " + ConvertExpression(Join(parts(), 3, -1, " "), i) + " ) { "
                    js = js + "if ( " + containers(pcindex).caseVar + " " + ConvertExpression(Join(parts(), 3, -1, " "), i) + " ) { "
                    js = js + containers(cindex).label + ": { "
                Else
                    ReDim As String caseParts(0)
                    Dim cscount As Integer
                    cscount = ListSplit(Join(parts(), 2, -1, " "), caseParts())
                    'If caseCount > 0 And Not containers(cindex).everyCase Then js = js + "else "
                    If containers(pcindex).caseCount > 0 And Not containers(pcindex).everyCase Then js = js + "else "
                    js = js + "if ("
                    caseVar = containers(pcindex).caseVar
                    Dim ci As Integer
                    For ci = 1 To cscount
                        If ci > 1 Then js = js + " || "
                        ReDim As String caseSegments(0)
                        Dim As Integer csegcount, toIndex, csi
                        toIndex = 0
                        csegcount = SLSplit2(caseParts(ci), caseSegments())
                        For csi = 0 To csegcount
                            If "TO" = UCase$(caseSegments(csi)) Then
                                toIndex = csi
                                Exit For
                            End If
                        Next csi
                        If toIndex = 0 Then
                            js = js + caseVar + " == " + ConvertExpression(caseParts(ci), i)
                        Else
                            Dim As String lvalue, rvalue
                            lvalue = ConvertExpression(Join(caseSegments(), 1, toIndex - 1, " "), i)
                            rvalue = ConvertExpression(Join(caseSegments(), toIndex + 1, -1, " "), i)
                            js = js + "( " + caseVar + " >= " + lvalue + " && " + caseVar + " <= " + rvalue + ") "
                        End If
                    Next ci
                    js = js + ") {" + containers(cindex).label + ": { "
                End If
                'caseCount = caseCount + 1
                containers(pcindex).caseCount = containers(pcindex).caseCount + 1

            ElseIf first = "FOR" Then
                Dim fstep As String: fstep = "1"
                Dim eqIdx As Integer
                Dim toIdx As Integer
                Dim stepIdx As Integer
                'Dim fcond As String: fcond = " <= "
                stepIdx = 0
                Dim fi As Integer
                For fi = 2 To UBound(parts)
                    Dim fword As String
                    fword = UCase$(parts(fi))
                    If fword = "=" Then
                        eqIdx = fi
                    ElseIf fword = "TO" Then
                        toIdx = fi
                    ElseIf fword = "STEP" Then
                        stepIdx = fi
                        fstep = ConvertExpression(Join(parts(), fi + 1, -1, " "), i)
                    End If
                Next fi
                Dim fvar As String
                fvar = ConvertExpression(Join(parts(), 2, eqIdx - 1, " "), i)
                Dim sval As String
                sval = ConvertExpression(Join(parts(), eqIdx + 1, toIdx - 1, " "), i)
                Dim uval As String
                uval = ConvertExpression(Join(parts(), toIdx + 1, stepIdx - 1, " "), i)

                cindex = cindex + 1
                containers(cindex).type = "FOR"
                containers(cindex).label = GenJSLabel
                containers(cindex).line = i

                loopIndex = GenJSVar
                js = "var " + loopIndex + " = 0; " + containers(cindex).label + ":"
                js = js + " for (" + fvar + "=" + sval + "; (" + fstep + " > 0) ? (" + fvar + " <= " + uval + ") : (" + fvar + " >= " + uval + "); " + fvar + "+=" + fstep + ") {"
                js = js + " if (QB.halted()) { return; } "
                js = js + loopIndex + "++; "
                js = js + "  if (" + loopIndex + " % 100 == 0) { await QB.autoLimit(); }"

                indent = 1

            ElseIf first = "IF" Then
                cindex = cindex + 1
                containers(cindex).type = "IF"
                containers(cindex).line = i
                NoteElseIf i

                Dim As Integer thenIndex, thenFound
                For thenIndex = 2 To UBound(parts)
                    If UCase$(parts(thenIndex)) = "THEN" Then thenFound = True: Exit For
                Next thenIndex
                If Not thenFound Then AddError i, "IF statement missing THEN"

                js = "if (" + ConvertExpression(Join(parts(), 2, thenIndex - 1, " "), i) + ") {"
                indent = 1

            ElseIf first = "ELSEIF" Then
                Dim As Integer thenIndex, thenFound
                For thenIndex = 2 To UBound(parts)
                    If UCase$(parts(thenIndex)) = "THEN" Then thenFound = True: Exit For
                Next thenIndex

                If Not thenFound Then AddError i, "ELSEIF statement missing THEN"

                'js = "} else if (" + ConvertExpression(Join(parts(), 2, UBound(parts) - 1, " "), i) + ") {"
                js = "} else if (" + ConvertExpression(Join(parts(), 2, thenIndex - 1, " "), i) + ") {"
                tempIndent = -1

            ElseIf first = "ELSE" Then
                js = "} else {"
                tempIndent = -1

            ElseIf first = "NEXT" Then
                If c > 1 Then
                    ReDim nparts(0) As String
                    Dim npcount As Integer
                    Dim npi As Integer
                    npcount = ListSplit(Join(parts(), 2, -1, " "), nparts())
                    For npi = 1 To npcount
                        If CheckBlockEnd(containers(), cindex, first, i) Then
                            js = js + "} "
                            indent = -1
                            cindex = cindex - 1
                        Else
                            Exit For
                        End If
                    Next npi
                Else
                    If CheckBlockEnd(containers(), cindex, first, i) Then
                        js = js + "}"
                        indent = -1
                        cindex = cindex - 1
                    End If
                End If

            ElseIf first = "END" Or first = "ENDIF" Then
                If UBound(parts) = 1 And first = "END" Then
                    js = EndProgramJS$(functionName)
                ElseIf UBound(parts) = 1 And first = "ENDIF" Then
                    If CheckBlockEnd(containers(), cindex, "ENDIF", i) Then
                        js = js + "}"
                        indent = -1
                        cindex = cindex - 1
                    End If
                Else
                    second = UCase$(parts(2))
                    If second = "IF" Then
                        If CheckBlockEnd(containers(), cindex, "END IF", i) Then
                            js = js + "}"
                            indent = -1
                            cindex = cindex - 1
                        End If
                    ElseIf second = "SELECT" Then
                        If CheckBlockEnd(containers(), cindex, "END SELECT", i) Then
                            js = " } "
                            indent = -1
                            If containers(cindex).type = "CASE" Then
                                cindex = cindex - 2
                                js = js + " } } "
                            Else
                                cindex = cindex - 1
                                AddWarning i, "Empty SELECT CASE block"
                            End If
                        End If
                    Else
                        AddError i, "Syntax error after END"
                    End If
                End If

            ElseIf first = "SYSTEM" Then
                js = EndProgramJS$(functionName)

            ElseIf first = "DECLARE" AndAlso c > 1 AndAlso (UCase$(parts(2)) = "SUB" Or UCase$(parts(2)) = "FUNCTION") Then
                ' qbjs+: QuickBASIC prototypes (DECLARE SUB x (a$)) are not needed: ignore them

            ElseIf first = "VIEW" AndAlso c > 1 AndAlso UCase$(parts(2)) = "PRINT" Then
                ' qbjs+: VIEW PRINT [top TO bottom] sets the text window that PRINT scrolls
                js = ConvertViewPrint(parts(), c, i)

            ElseIf first = "ON" AndAlso c > 1 AndAlso UCase$(parts(2)) = "ERROR" Then
                ' qbjs+: ON ERROR GOTO label | ON ERROR GOTO 0
                If c = 4 AndAlso UCase$(parts(3)) = "GOTO" Then
                    If parts(4) = "0" Then
                        js = "QB.setErrorHandler(null);"
                    ElseIf IsErrorHandler(UCase$(parts(4))) AndAlso FindCodeLabel(UCase$(parts(4))) Then
                        js = "QB.setErrorHandler('" + UCase$(parts(4)) + "');"
                    Else
                        AddError i, "Label not defined: " + parts(4)
                    End If
                Else
                    AddWarning i, "Only ON ERROR GOTO label and ON ERROR GOTO 0 are supported - ignoring line"
                    js = "// " + l
                End If

            ElseIf first = "RESUME" Then
                ' qbjs+: in the handler (the copy of the main program, see AddErrorHandlers)
                ' RESUME returns what to do: 1 = retry, 2 = next statement, or the name of the
                ' label to go on from. Reached in the main program itself, it is error 20.
                If Not errCopyMode Then
                    js = "QB.sub_Error(20);"
                    If c > 1 AndAlso parts(2) <> "0" AndAlso UCase$(parts(2)) <> "NEXT" AndAlso Not FindCodeLabel(UCase$(parts(2))) Then
                        AddError i, "Label not defined: " + parts(2)
                    End If
                ElseIf c = 1 OrElse parts(2) = "0" Then
                    js = "return 1;"
                ElseIf UCase$(parts(2)) = "NEXT" Then
                    js = "return 2;"
                Else
                    js = "return '" + UCase$(parts(2)) + "';"
                End If

            ElseIf first = "GOTO" OrElse first = "GOSUB" OrElse first = "RETURN" OrElse (c = 1 AndAlso IsLineNumber(first)) OrElse OnGotoIndex(parts(), c) > 0 Then
                ' qbjs+: jumps, in code compiled as jumps (see BeginGotoScope)
                If Not gotoMode Then
                    AddError i, first + " is not supported here"
                Else
                    js = ConvertGoto(first, parts(), c, i)
                End If

            ElseIf first = "$NOPREFIX" Then
                ' nothing to do here, keywords prefixes are optional

            ElseIf first = "$IF" Then
                If UBound(parts) > 1 Then
                    If UCase$(parts(2)) = "JAVASCRIPT" Then
                        jsMode = True
                        js = "//-------- BEGIN JS native code block --------"
                    ElseIf UCase$(parts(2)) <> "WEB" Then
                        ignoreMode = True
                    End If
                End If

            ElseIf first = "DO" Then
                cindex = cindex + 1
                containers(cindex).label = GenJSLabel
                containers(cindex).type = "DO"
                containers(cindex).line = i

                loopIndex = GenJSVar
                js = "var " + loopIndex + " = 0; " + containers(cindex).label + ":"

                If UBound(parts) > 1 Then
                    sfix = FixCondition(UCase$(parts(2)), parts(), 2, "DO ")

                    If UCase$(parts(2)) = "WHILE" Then
                        js = js + " while (" + ConvertExpression(Join(parts(), 3, -1, " "), i) + ") {"
                    Else
                        js = js + " while (!(" + ConvertExpression(Join(parts(), 3, -1, " "), i) + ")) {"
                    End If
                    containers(cindex).mode = 1
                Else
                    js = js + " do {"
                    containers(cindex).mode = 2
                End If
                indent = 1
                js = js + " if (QB.halted()) { return; }"
                js = js + loopIndex + "++; "
                js = js + "  if (" + loopIndex + " % 100 == 0) { await QB.autoLimit(); }"


            ElseIf first = "WHILE" Then
                cindex = cindex + 1
                containers(cindex).label = GenJSLabel
                containers(cindex).type = "WHILE"
                containers(cindex).line = i

                loopIndex = GenJSVar
                js = "var " + loopIndex + " = 0; " + containers(cindex).label + ":"
                js = js + " while (" + ConvertExpression(Join(parts(), 2, -1, " "), i) + ") {"
                js = js + " if (QB.halted()) { return; }"
                js = js + loopIndex + "++; "
                js = js + "  if (" + loopIndex + " % 100 == 0) { await QB.autoLimit(); }"

                indent = 1

            ElseIf first = "WEND" Then
                If CheckBlockEnd(containers(), cindex, first, i) Then
                    js = "}"
                    cindex = cindex - 1
                    indent = -1
                End If

            ElseIf first = "LOOP" Then
                If CheckBlockEnd(containers(), cindex, first, i) Then
                    If containers(cindex).mode = 1 Then
                        js = "}"
                    Else
                        sfix = FixCondition(UCase$(parts(2)), parts(), 2, "LOOP ")

                        js = "} while (("
                        If UBound(parts) < 2 Then
                            js = js + "1));"
                        Else
                            If UCase$(parts(2)) = "UNTIL" Then js = "} while (!("
                            js = js + ConvertExpression(Join(parts(), 3, UBound(parts), " "), i) + "))"
                        End If
                    End If
                    cindex = cindex - 1
                    indent = -1
                End If

            ElseIf first = "_CONTINUE" Or first = "CONTINUE" Then
                js = "continue;"

            ElseIf first = "EXIT" Then
                second = ""
                If UBound(parts) > 1 Then second = UCase$(parts(2))

                If second = "FUNCTION" Then
                    js = "return " + RemoveSuffix(functionName) + ";"

                ElseIf second = "SUB" Then
                    js = "return;"

                ElseIf second = "DO" Or second = "WHILE" Or second = "FOR" Or second = "SELECT" Or second = "CASE" Then
                    Dim lli As Integer
                    For lli = cindex To 0 Step -1
                        If lli > 0 Then
                            If containers(lli).type = second Then Exit For
                        End If
                    Next lli
                    If lli > 0 Then
                        js = "break " + containers(lli).label + ";"
                    Else
                        AddError i, "EXIT " + second + " without " + second
                    End If

                Else
                    AddError i, "Syntax error after EXIT"
                End If

            ElseIf first = "TYPE" Then
                typeMode = True
                If Not errCopyMode Then ' qbjs+: the main program has declared the TYPE
                    Dim qbtype As QBType
                    qbtype.line = i
                    qbtype.name = UCase$(parts(2))
                    AddType qbtype
                    currType = UBound(types)
                End If

            ElseIf first = "EXPORT" Then
                If c > 1 Then
                    Dim exparts(0) As String
                    Dim excount As Integer
                    excount = ListSplit(Join(parts(), 2, -1, " "), exparts())

                    Dim exi As Integer
                    For exi = 1 To excount
                        ParseExport exparts(exi), i
                    Next exi
                    _Continue
                Else
                    ' TODO: add syntax warning
                End If

            ElseIf first = "CALL" Then
                Dim subline As String
                subline = String.Trim(Join(parts(), 2, -1, " "))

                Dim subend As Integer
                subend = InStr(subline, "(")

                Dim subname As String
                If subend = 0 Then
                    subname = subline
                Else
                    subname = Left$(subline, subend - 1)
                End If

                If FindMethod(subname, m, "SUB", True) Then
                    Dim subargs As String
                    If subname = subline Then
                        subargs = ""
                    Else
                        subargs = Mid$(subline, Len(subname) + 2, Len(subline) - Len(subname) - 2)
                    End If
                    js = ConvertSub(m, subargs, i)
                ElseIf MissingImportHint(subname) <> "" Then
                    AddError i, "No SUB '" + subname + "'. " + MissingImportHint(subname) ' qbjs+
                Else
                    AddWarning i, "Missing Sub [" + subname + "], ignoring Call command"
                End If

            ElseIf c > 2 Or first = "LET" Then
                Dim assignment As Integer
                assignment = 0
                For j = 1 To UBound(parts)
                    If parts(j) = "=" Then
                        If j > 1 Then
                            If UCase$(parts(j - 1)) = "_CLIPBOARD$" Then Exit For
                            If UCase$(parts(j - 1)) = "_CLIPBOARDIMAGE" Then Exit For
                            If UCase$(parts(1)) = "MID$" Then Exit For
                            If UCase$(parts(1)) = "OPEN" Then Exit For ' qbjs+: OPEN ... LEN = n
                        End If

                        assignment = j
                        Exit For
                    End If
                Next j

                Dim asnVarIndex: asnVarIndex = 1
                If first = "LET" Then asnVarIndex = 2

                If assignment > 0 AndAlso GetParenDepth(Join(parts(), asnVarIndex, assignment)) > 0 Then assignment = 0

                If assignment > 0 Then
                    ' This is a variable assignment
                    Dim As String leftSide, rightSide, leftConverted, rightConverted
                    leftSide = String.Trim(Join(parts(), asnVarIndex, assignment - 1, " "))
                    rightSide = String.Trim(Join(parts(), assignment + 1, -1, " "))
                    leftConverted = ConvertExpression(leftSide, i)
                    rightConverted = ConvertExpression(rightSide, i)
                    If IsIntegerVar(leftSide) Then rightConverted = "Math.round( " + rightConverted + " )"
                    rightConverted = AssignValue(leftSide, rightConverted, i) ' qbjs+: STRING * n, record copies
                    js = RemoveSuffix(leftConverted) + " = " + rightConverted + ";"
                Else
                    ' Check to see if there was no space left between the sub name and initial paren
                    Dim parendx As Integer
                    parendx = InStr(parts(1), "(")
                    If parendx > 0 Then
                        ' If so, resplit the line with a space between
                        Dim As String sname, arg1
                        sname = Mid$(parts(1), 1, parendx - 1)
                        arg1 = Mid$(parts(1), parendx)
                        c = SLSplit(sname + " " + arg1 + Join(parts(), 2, -1, " "), parts(), True)
                    End If

                    If FindMethod(parts(1), m, "SUB", True) Then
                        js = ConvertSub(m, Join(parts(), 2, -1, " "), i)
                    ElseIf MissingImportHint(parts(1)) <> "" Then
                        AddError i, "No SUB '" + parts(1) + "'. " + MissingImportHint(parts(1)) ' qbjs+
                    Else
                        js = "// " + l
                        AddWarning i, "Missing or unsupported method: '" + parts(1) + "' - ignoring line"
                    End If
                End If


            Else
                If FindMethod(parts(1), m, "SUB", True) Then
                    js = ConvertSub(m, Join(parts(), 2, -1, " "), i)
                ElseIf MissingImportHint(parts(1)) <> "" Then
                    AddError i, "No SUB '" + parts(1) + "'. " + MissingImportHint(parts(1)) ' qbjs+
                Else
                    js = "// " + l
                    AddWarning i, "Missing or unsupported method: '" + parts(1) + "' - ignoring line"
                End If
            End If

            If (indent < 0) Then totalIndent = totalIndent + indent
            If js = undefined Then js = "" ' qbjs+: a converter that skipped the statement
            If js <> "" AndAlso onErrorMode AndAlso Not errCopyMode Then js = WrapForErrors(first, js, lines(i).line) ' qbjs+
            If js <> "" AndAlso debugMode AndAlso qbNames Then js = DebugHook(first, l, js, i) + js ' qbjs+
            If js <> "" Then AddJSLine i, String.PadStart("", (totalIndent + tempIndent) * 3, " ") + js
            If (indent > 0) Then totalIndent = totalIndent + indent

        End If

    Next i

    If gotoMode Then ' qbjs+: labels after the last line (before END SUB, a SUB, or the end)
        For hli = 1 To UBound(codeLabels)
            If codeLabels(hli).index = lastLine + 1 Then
                AddJSLine lastLine, DefineGotoLabel(codeLabels(hli).text, lastLine)
            End If
        Next hli
    End If

    If cindex > 0 Then
        AddError containers(cindex).line, containers(cindex).type + " without " + EndPhraseFor(containers(cindex).type)
        ExplainElseIf
    End If

End Sub

' qbjs+: ELSE IF (two words) is ELSE followed by a new IF block, as in QBasic, and that block
' needs an END IF of its own. Usually ELSEIF was meant, and then the blocks don't balance: the
' error is then on a later line (END IF, NEXT, ...), so ExplainElseIf adds one on the ELSE IF.
' Called for an IF statement: notes it if it follows an ELSE on the same source line.
Sub NoteElseIf (i As Integer)
    If elseIfLine <> 0 Or i < 2 Then Exit Sub
    If lines(i - 1).line = lines(i).line AndAlso UCase$(String.Trim(lines(i - 1).text)) = "ELSE" Then elseIfLine = i
End Sub

' Called when the blocks of a routine don't balance: explains its ELSE IF, if it has one (once)
Sub ExplainElseIf
    If elseIfLine < 1 Then Exit Sub
    AddError elseIfLine, "ELSE IF starts a new IF block inside the ELSE, which needs its own END IF. To continue the IF above, write ELSEIF (one word)"
    elseIfLine = -1
End Sub

Function LinesUseGoto (firstLine As Integer, lastLine As Integer)
    ' qbjs+: True if the lines use GOTO, GOSUB, RETURN, ON ... GOTO/GOSUB, RESUME label,
    ' or a line number as a statement (IF x THEN 100). Native JavaScript blocks are skipped.
    Dim As Integer i, c, rawJS
    Dim w As String
    ReDim As String gparts(0)
    LinesUseGoto = False
    rawJS = False
    For i = firstLine To lastLine
        c = SLSplit(String.Trim(lines(i).text), gparts(), False)
        If c < 1 Then _Continue
        w = UCase$(gparts(1))
        If w = "$IF" AndAlso c > 1 Then
            If UCase$(gparts(2)) = "JAVASCRIPT" Then rawJS = True
        ElseIf Left$(w, 4) = "$END" Then
            rawJS = False
        ElseIf Not rawJS Then
            If w = "GOTO" Or w = "GOSUB" Or w = "RETURN" Or (c = 1 AndAlso IsLineNumber(w)) Or OnGotoIndex(gparts(), c) > 0 Then
                LinesUseGoto = True
                Exit Function
            End If
            If w = "RESUME" AndAlso c > 1 Then
                If UCase$(gparts(2)) <> "NEXT" AndAlso gparts(2) <> "0" Then
                    LinesUseGoto = True
                    Exit Function
                End If
            End If
        End If
    Next i
End Function

Function OnGotoIndex (parts() As String, c As Integer)
    ' qbjs+: for ON expr GOTO|GOSUB a, b, c returns the index of GOTO/GOSUB, otherwise 0
    ' (ON ERROR and event traps such as ON TIMER are not jumps)
    Dim As Integer k
    Dim w As String
    OnGotoIndex = 0
    If c < 4 Then Exit Function
    If UCase$(parts(1)) <> "ON" Then Exit Function
    w = UCase$(parts(2))
    If w = "ERROR" Or Left$(w, 5) = "TIMER" Or Left$(w, 3) = "KEY" Or Left$(w, 5) = "STRIG" Or _
       Left$(w, 4) = "PLAY" Or Left$(w, 3) = "COM" Or Left$(w, 3) = "PEN" Or Left$(w, 6) = "UEVENT" Then Exit Function
    For k = 3 To c - 1
        If UCase$(parts(k)) = "GOTO" Or UCase$(parts(k)) = "GOSUB" Then
            OnGotoIndex = k
            Exit Function
        End If
    Next k
End Function

' qbjs+: VIEW PRINT [top TO bottom]
Function ConvertViewPrint$ (parts() As String, c As Integer, lineNumber As Integer)
    Dim k As Integer
    Dim toAt As Integer
    ConvertViewPrint = ""
    If c < 3 Then
        ConvertViewPrint = "QB.sub_ViewPrint();"
        Exit Function
    End If
    toAt = 0
    For k = 3 To c
        If UCase$(parts(k)) = "TO" Then
            toAt = k
            Exit For
        End If
    Next k
    If toAt < 4 Or toAt = c Then
        AddWarning lineNumber, "Expected VIEW PRINT top TO bottom"
        Exit Function
    End If
    ConvertViewPrint = "QB.sub_ViewPrint(" + ConvertExpression(Join(parts(), 3, toAt - 1, " "), lineNumber) + ", " + ConvertExpression(Join(parts(), toAt + 1, -1, " "), lineNumber) + ");"
End Function

Function IsLineNumber (s As String)
    Dim i As Integer
    Dim ch As String
    IsLineNumber = False
    If Len(s) < 1 Then Exit Function
    For i = 1 To Len(s)
        ch = Mid$(s, i, 1)
        If ch < "0" Or ch > "9" Then Exit Function
    Next i
    IsLineNumber = True
End Function

Sub BeginGotoScope (isMain As Integer)
    ' qbjs+: GOTO support. JavaScript has no goto, so code that uses GOTO or GOSUB is
    ' compiled as numbered sections inside a loop:
    '
    '   ___d: for (;;) { switch (___pc) { case 0: ... case 7: ... break ___d; } }
    '
    ' A jump sets ___pc and continues the loop. Labels become "case n:", and IF, FOR, DO,
    ' WHILE, SELECT CASE and EXIT become conditional jumps, so a label can be anywhere.
    ' GOSUB pushes the return target on ___gs, and RETURN pops it.
    gotoMode = True
    gotoIsMain = isMain
    ReDim As String gotoLabels(0)
    ReDim As Integer gotoDefined(0)
    ReDim As Integer gotoUseLine(0)
    AddJSLine 0, "var ___pc = 0, ___gs = [], ___n = 0; ___d: for (;;) { if (QB.halted()) { return; } if (++___n % 100 == 0) { await QB.autoLimit(); } switch (___pc) { case 0:"
    gotoOpenLine = UBound(jsLines)
End Sub

Sub EndGotoScope
    Dim k As Integer
    Dim lbl As String
    AddJSLine 0, "break ___d; } }"
    For k = 1 To UBound(gotoLabels)
        If gotoLabels(k) <> "" AndAlso Not gotoDefined(k) Then AddError gotoUseLine(k), "Label not defined: " + gotoLabels(k)
    Next k
    If gotoIsMain Then
        ' labels of the main program, for RESUME label
        lbl = ""
        For k = 1 To UBound(gotoLabels)
            If gotoLabels(k) <> "" AndAlso gotoDefined(k) Then
                If lbl <> "" Then lbl = lbl + ", "
                lbl = lbl + "'" + gotoLabels(k) + "': " + _Trim$(Str$(k))
            End If
        Next k
        jsLines(gotoOpenLine).text = "var ___lbl = {" + lbl + "}; " + jsLines(gotoOpenLine).text
    End If
    gotoMode = False
End Sub

Function NewGotoTarget
    Dim n As Integer
    n = UBound(gotoLabels) + 1
    ReDim _Preserve As String gotoLabels(n)
    ReDim _Preserve As Integer gotoDefined(n)
    ReDim _Preserve As Integer gotoUseLine(n)
    gotoLabels(n) = ""
    gotoDefined(n) = False
    gotoUseLine(n) = 0
    NewGotoTarget = n
End Function

Function LabelGotoTarget (labelName As String, lineNumber As Integer)
    ' the jump target number of a label
    Dim k As Integer
    For k = 1 To UBound(gotoLabels)
        If gotoLabels(k) = labelName Then
            LabelGotoTarget = k
            Exit Function
        End If
    Next k
    k = NewGotoTarget
    gotoLabels(k) = labelName
    gotoUseLine(k) = lineNumber
    LabelGotoTarget = k
End Function

Function DefineGotoLabel$ (labelName As String, lineNumber As Integer)
    Dim k As Integer
    k = LabelGotoTarget(labelName, lineNumber)
    If gotoDefined(k) Then AddError lineNumber, "Duplicate label: " + labelName
    gotoDefined(k) = True
    DefineGotoLabel = CaseJs(k)
End Function

Function GotoJs$ (target As Integer)
    GotoJs = "___pc = " + _Trim$(Str$(target)) + "; continue ___d;"
End Function

Function CaseJs$ (target As Integer)
    If target > 0 Then CaseJs = "case " + _Trim$(Str$(target)) + ":" Else CaseJs = ""
End Function

Function IsGotoBlockLine (first As String, parts() As String, c As Integer)
    ' block statements that are compiled as jumps in code that uses GOTO
    Dim second As String
    IsGotoBlockLine = False
    second = ""
    If c > 1 Then second = UCase$(parts(2))
    If first = "IF" Or first = "ELSEIF" Or first = "ELSE" Or first = "ENDIF" Or first = "FOR" Or first = "NEXT" Or _
       first = "DO" Or first = "LOOP" Or first = "WHILE" Or first = "WEND" Or first = "SELECT" Or first = "CASE" Or _
       first = "_CONTINUE" Or first = "CONTINUE" Then
        IsGotoBlockLine = True
    ElseIf first = "END" AndAlso (second = "IF" Or second = "SELECT") Then
        IsGotoBlockLine = True
    ElseIf first = "EXIT" AndAlso (second = "DO" Or second = "FOR" Or second = "WHILE" Or second = "SELECT" Or second = "CASE") Then
        IsGotoBlockLine = True
    End If
End Function

Function ConvertGoto$ (first As String, parts() As String, c As Integer, lineNumber As Integer)
    ' qbjs+: GOTO label, GOSUB label, RETURN [label], ON expr GOTO|GOSUB a, b, c,
    ' and a bare line number (from IF x THEN 100)
    Dim As Integer k, n, j, ret
    Dim As String js, tlist, ov
    ReDim As String targets(0)
    ConvertGoto = ""
    If first = "GOTO" Then
        If c <> 2 Then
            AddError lineNumber, "Syntax error: GOTO label"
            Exit Function
        End If
        ConvertGoto = GotoJs(LabelGotoTarget(UCase$(parts(2)), lineNumber))
    ElseIf first = "GOSUB" Then
        If c <> 2 Then
            AddError lineNumber, "Syntax error: GOSUB label"
            Exit Function
        End If
        ret = NewGotoTarget
        ConvertGoto = "___gs.push(" + _Trim$(Str$(ret)) + "); " + GotoJs(LabelGotoTarget(UCase$(parts(2)), lineNumber)) + " " + CaseJs(ret)
    ElseIf first = "RETURN" Then
        js = "if (___gs.length < 1) { QB.sub_Error(3); } "
        If c = 1 Then
            js = js + "___pc = ___gs.pop(); continue ___d;"
        Else
            js = js + "___gs.pop(); " + GotoJs(LabelGotoTarget(UCase$(parts(2)), lineNumber))
        End If
        ConvertGoto = js
    ElseIf c = 1 AndAlso IsLineNumber(first) Then
        ConvertGoto = GotoJs(LabelGotoTarget(first, lineNumber))
    Else
        k = OnGotoIndex(parts(), c)
        n = ListSplit(Join(parts(), k + 1, -1, " "), targets())
        tlist = ""
        For j = 1 To n
            If j > 1 Then tlist = tlist + ","
            tlist = tlist + _Trim$(Str$(LabelGotoTarget(UCase$(String.Trim(targets(j))), lineNumber)))
        Next j
        ov = GenJSVar
        js = "var " + ov + " = Math.round(" + ConvertExpression(Join(parts(), 2, k - 1, " "), lineNumber) + "); "
        js = js + "if (" + ov + " >= 1 && " + ov + " <= " + _Trim$(Str$(n)) + ") { "
        If UCase$(parts(k)) = "GOSUB" Then
            ret = NewGotoTarget
            js = js + "___gs.push(" + _Trim$(Str$(ret)) + "); "
        End If
        js = js + "___pc = [" + tlist + "][" + ov + " - 1]; continue ___d; }"
        If UCase$(parts(k)) = "GOSUB" Then js = js + " " + CaseJs(ret)
        ConvertGoto = js
    End If
End Function

Sub DeferJSLines (startIdx As Integer)
    ' qbjs+: moves the JS lines from startIdx on (an error handler function) to the end
    ' of main(), outside of the jump loop
    Dim As Integer k, n
    For k = startIdx To UBound(jsLines)
        n = UBound(deferredJS) + 1
        ReDim _Preserve As CodeLine deferredJS(n)
        deferredJS(n).line = jsLines(k).line
        deferredJS(n).text = jsLines(k).text
    Next k
    ReDim _Preserve As CodeLine jsLines(startIdx - 1)
End Sub

Sub FlushDeferredJS
    Dim k As Integer
    For k = 1 To UBound(deferredJS)
        AddJSLine deferredJS(k).line, deferredJS(k).text
    Next k
    ReDim As CodeLine deferredJS(0)
End Sub

Sub FindErrorHandlers
    ' qbjs+: finds the labels named by ON ERROR GOTO. If there are any ON ERROR statements,
    ' statements are compiled so that errors go to the active handler.
    Dim As Integer i, c, n
    ReDim As String hparts(0)
    For i = 1 To UBound(lines)
        c = SLSplit(String.Trim(lines(i).text), hparts(), False)
        If c > 1 Then
            If UCase$(hparts(1)) = "ON" AndAlso UCase$(hparts(2)) = "ERROR" Then
                onErrorMode = True
                If c = 4 AndAlso UCase$(hparts(3)) = "GOTO" AndAlso hparts(4) <> "0" Then
                    If Not IsErrorHandler(UCase$(hparts(4))) Then
                        n = UBound(errHandlers) + 1
                        ReDim _Preserve As String errHandlers(n)
                        errHandlers(n) = UCase$(hparts(4))
                    End If
                End If
            End If
        End If
    Next i
End Sub

Sub FindReferencedLabels (sourceLines() As String)
    ' qbjs+: collects the names that follow GOTO or RESTORE
    Dim As Integer i, j, c, n
    ReDim As String rparts(0)
    For i = 1 To UBound(sourceLines)
        If InStr(UCase$(sourceLines(i)), "GOTO") > 0 Or InStr(UCase$(sourceLines(i)), "GOSUB") > 0 Or _
       InStr(UCase$(sourceLines(i)), "RESTORE") > 0 Or InStr(UCase$(sourceLines(i)), "RESUME") > 0 Then
            c = SLSplit(String.Replace(sourceLines(i), Chr$(13), ""), rparts(), False)
            For j = 1 To c - 1
                Dim rword As String: rword = UCase$(rparts(j))
                If rword = "GOTO" Or rword = "GOSUB" Or rword = "RESTORE" Or rword = "RESUME" Then
                    ' the name, or a list of names (ON n GOTO a, b, c), up to the next statement
                    Dim rrest As String
                    rrest = Join(rparts(), j + 1, -1, " ")
                    If InStr(rrest, ":") > 0 Then rrest = Left$(rrest, InStr(rrest, ":") - 1)
                    ReDim As String rnames(0)
                    Dim As Integer rk, rcount
                    rcount = Split(rrest, ",", rnames())
                    For rk = 1 To rcount
                        Dim rname As String: rname = UCase$(String.Trim(rnames(rk)))
                        ' qbjs+: RESUME NEXT, RESUME 0 and ON ERROR GOTO 0 do not name a label
                        If rname = "0" OrElse (rword = "RESUME" AndAlso rname = "NEXT") Then rname = ""
                        If rname <> "" AndAlso Not IsReferencedLabel(rname) Then
                            n = UBound(refLabels) + 1
                            ReDim _Preserve As String refLabels(n)
                            refLabels(n) = rname
                        End If
                    Next rk
                End If
            Next j
        End If
    Next i
End Sub

Function IsReferencedLabel (labelName As String)
    Dim i As Integer
    IsReferencedLabel = False
    For i = 1 To UBound(refLabels)
        If refLabels(i) = labelName Then
            IsReferencedLabel = True
            Exit Function
        End If
    Next i
End Function

Sub AddErrorHandlers (segStart() As Integer, segEnd() As Integer, segCount As Integer)
    ' qbjs+: ON ERROR handlers. In QBasic a handler is ordinary main-program code: it can
    ' GOSUB and GOTO anywhere in the main program, and run on into the code after it. Here the
    ' main program is compiled once more, as jumps, into a function for each handler, which
    ' starts at the handler's label and shares the main program's variables:
    '
    '   async function ___err_H() { var ___pc = <H>, ...; ___d: for (;;) { switch (___pc) { ... } } return -1; }
    '
    ' RESUME returns from it (see the RESUME statement), and running off its end ends the
    ' program, as running off the end of the main program does. In the main program itself
    ' the handler's code is still there, so GOTO to the handler's label works too.
    Dim As Integer h, k, s, found, entry
    Dim hname As String
    For h = 1 To UBound(errHandlers)
        found = False
        For k = 1 To UBound(codeLabels)
            If codeLabels(k).text = errHandlers(h) Then
                For s = 1 To segCount
                    If codeLabels(k).index >= segStart(s) AndAlso codeLabels(k).index <= segEnd(s) + 1 Then found = True
                Next s
            End If
        Next k
        If Not found Then
            If FindCodeLabel(errHandlers(h)) Then AddWarning 0, "ON ERROR handler '" + errHandlers(h) + "' must be in the main program, not in a SUB or FUNCTION"
            _Continue
        End If
        hname = ErrorHandlerJSName(errHandlers(h))
        AddJSLine 0, "async function " + hname + "() {"
        jsLines(errRegLine).text = jsLines(errRegLine).text + "QB.defineErrorHandler('" + errHandlers(h) + "', " + hname + "); "
        errCopyMode = True
        BeginGotoScope False
        For s = 1 To segCount
            ConvertLines segStart(s), segEnd(s), ""
        Next s
        entry = LabelGotoTarget(errHandlers(h), 0)
        EndGotoScope
        jsLines(gotoOpenLine).text = String.Replace(jsLines(gotoOpenLine).text, "var ___pc = 0,", "var ___pc = " + _Trim$(Str$(entry)) + ",")
        errCopyMode = False
        AddJSLine 0, "return -1; }"
    Next h
End Sub

Function IsErrorHandler (labelName As String)
    Dim i As Integer
    IsErrorHandler = False
    For i = 1 To UBound(errHandlers)
        If errHandlers(i) = labelName Then
            IsErrorHandler = True
            Exit Function
        End If
    Next i
End Function

Function FindCodeLabel (labelName As String)
    Dim i As Integer
    FindCodeLabel = False
    For i = 1 To UBound(codeLabels)
        If codeLabels(i).text = labelName Then
            FindCodeLabel = True
            Exit Function
        End If
    Next i
End Function

Function ErrorHandlerJSName$ (labelName As String)
    ErrorHandlerJSName = "___err_" + String.Replace(labelName, ".", "_")
End Function

Function WrapForErrors$ (first As String, js As String, sourceLine As Integer)
    ' qbjs+: wraps a compiled statement so an error in it goes to the ON ERROR handler.
    ' QB.handleError returns 1 to run the statement again (RESUME), 2 to go on to the next
    ' one (RESUME NEXT), or 0 if the program ended. Block lines (IF, FOR, LOOP, ...) are not
    ' wrapped, since they are only part of a JS statement, and neither are lines with an
    ' unlabelled break or continue, which would apply to the wrapper's loop.
    WrapForErrors = js
    If js = undefined OrElse js = "" Then Exit Function
    If first = "IF" Or first = "ELSEIF" Or first = "ELSE" Or first = "END" Or first = "ENDIF" Or _
       first = "FOR" Or first = "NEXT" Or first = "DO" Or first = "LOOP" Or first = "WHILE" Or _
       first = "WEND" Or first = "SELECT" Or first = "CASE" Or first = "EXIT" Or first = "_CONTINUE" Or _
       first = "CONTINUE" Or first = "CONST" Or first = "SYSTEM" Or first = "ON" Or first = "RESUME" Or _
       first = "TYPE" Or first = "OPTION" Or first = "EXPORT" Or Left$(first, 1) = "$" Or _
       first = "GOTO" Or first = "GOSUB" Or first = "RETURN" Or IsLineNumber(first) Then Exit Function
    If Left$(js, 2) = "//" Then Exit Function
    If InStr(js, "break;") > 0 Or InStr(js, "continue;") > 0 Then Exit Function
    ' In the main program compiled as jumps, 3 means RESUME label: jump to the label.
    If gotoMode AndAlso gotoIsMain Then
        WrapForErrors = "for(;;) { try { " + js + " } catch(___e) { var ___r = await QB.handleError(___e, " + _Trim$(Str$(sourceLine)) + ", true); if (___r == 1) { continue; } if (___r == 3) { ___pc = ___lbl[QB.resumeLabel()]; continue ___d; } if (___r != 2) { return; } } break; }"
    Else
        WrapForErrors = "for(;;) { try { " + js + " } catch(___e) { var ___r = await QB.handleError(___e, " + _Trim$(Str$(sourceLine)) + ", false); if (___r == 1) { continue; } if (___r != 2) { return; } } break; }"
    End If
End Function

Function DebugHook$ (first As String, l As String, js As String, i As Integer)
    ' qbjs+: in a debug build, the first statement of each source line starts with
    '
    '   if (QB.dbgHit(12, "vars.bi")) { await QB.dbgPause(12, "vars.bi", (___x) => eval(___x)); }
    '
    ' QB.dbgHit says whether to stop there (a breakpoint, a step or a pause); the file is ""
    ' for the program and the $INCLUDE name for an include file. The arrow function reads
    ' variables in the statement's scope. The other statements of the line have no hook, so a
    ' line is one step. Lines that only close or continue a block (ELSE, CASE, NEXT, LOOP,
    ' END IF, labels) have none either: a hook there would run at the end of the block before.
    DebugHook = ""
    Dim t As String: t = LTrim$(js)
    If Left$(t, 1) = "}" Or Left$(t, 2) = "//" Or Left$(t, 2) = "/*" Or Left$(t, 5) = "case " Or Left$(t, 8) = "default:" Then Exit Function
    If first = "CASE" Or first = "ELSE" Or first = "ELSEIF" Or first = "NEXT" Or first = "LOOP" Or first = "WEND" Or _
       first = "ENDIF" Or first = "DECLARE" Or first = "TYPE" Or Left$(first, 1) = "$" Then Exit Function
    If first = "END" AndAlso String.Trim(Mid$(l, 4)) <> "" Then Exit Function ' END IF, END SELECT; END alone ends the program
    If debugLastLine > 0 Then
        If lines(debugLastLine).line = lines(i).line AndAlso lines(debugLastLine).module = lines(i).module Then Exit Function
    End If
    debugLastLine = i
    Dim As String f, ln
    f = ""
    If lines(i).module <> undefined Then f = lines(i).module.path
    f = JSStringLiteral(f)
    ln = _Trim$(Str$(lines(i).line))
    DebugHook = "if (QB.dbgHit(" + ln + ", " + f + ")) { await QB.dbgPause(" + ln + ", " + f + ", (___x) => eval(___x), " + JSStringLiteral(debugScope) + "); } "
End Function

Function DebugVarList$ (vlist() As Variable)
    ' qbjs+: the variables of a list as a JavaScript array for QB.dbgScopes:
    ' [{ n: "k$", j: "k$s", t: "STRING", a: 0 }, ...]. Constants, the runtime's own names
    ' (QB.x, GX.x) and SUB/FUNCTION parameters of those types are left out. The list may
    ' name a variable twice (REDIM, SHARED); the debugger shows it once.
    Dim As String r, j
    Dim i As Integer
    r = "["
    For i = 1 To UBound(vlist)
        j = vlist(i).jsname
        If j = "" Then j = vlist(i).name
        If Not vlist(i).isConst AndAlso vlist(i).type <> "CONST" AndAlso (InStr(j, ".") = 0 OrElse IsCommonJSName(j)) AndAlso _
           vlist(i).type <> "SUB" AndAlso vlist(i).type <> "FUNCTION" AndAlso j <> "" Then
            If r <> "[" Then r = r + ", "
            r = r + "{ n: " + JSStringLiteral(SpelledName(vlist(i))) + ", j: " + JSStringLiteral(j) + ", t: " + JSStringLiteral(vlist(i).type)
            If vlist(i).isArray Then r = r + ", a: 1"
            r = r + " }"
        End If
    Next i
    DebugVarList = r + "]"
End Function

Function SourceLocation$ (i As Integer)
    ' qbjs+: the source line of lines(i) and its file, as JavaScript arguments: 12, ""
    ' for the program, 3, "vars.bi" for an include file (named as its $INCLUDE line does)
    Dim f As String
    f = ""
    If i > 0 Then
        If lines(i).module <> undefined Then f = lines(i).module.path
        SourceLocation = _Trim$(Str$(lines(i).line)) + ", " + JSStringLiteral(f)
    Else
        SourceLocation = "0, " + Chr$(34) + Chr$(34)
    End If
End Function

Sub SetDebugMode (d As Integer)
    ' qbjs+: compile(src, true) makes a debug build
    debugMode = d
End Sub

Function GetParenDepth (text As String)
    Dim As Long p, curpos, arrpos, dpos
    Dim cstr As String
    cstr = String.Trim(text)

    Dim quoteMode As Integer
    Dim paren As Integer
    Dim i As Integer
    For i = 1 To Len(cstr)
        Dim c As String
        c = Mid$(cstr, i, 1)

        If c = Chr$(34) Then
            quoteMode = Not quoteMode

        ElseIf quoteMode Then
            ' ignore character

        ElseIf c = "(" Then
            paren = paren + 1

        ElseIf c = ")" Then
            paren = paren - 1
        End If
    Next i

     GetParenDepth = paren
End Function

Function IsIntegerVar (text As String)
    Dim typeName As String
    typeName = GetVarType(text)
    If typeName = "_BIT" Or typeName = "_UNSIGNED _BIT" Or _
       typeName = "_BYTE" Or typeName = "_UNSIGNED _BYTE" Or _
       typeName = "INTEGER" Or typeName = "_UNSIGNED INTEGER" Or _
       typeName = "LONG" Or typeName = "_UNSIGNED LONG" Or _
       typeName = "_INTEGER64" Or typeName = "_UNSIGNED _INTEGER64" Then
        IsIntegerVar = True
    End If
End Function

Function IsValidVarname (varname As String)
    Dim As String vname, s
    Dim As Integer i, c, valid
    valid = True
    vname = String.Trim(varname)
    ' Check for reserved words
    If vname = "true" Or vname = "false" Then IsValidVarname = False: Exit Function
    vname = UCase$(RemoveSuffix(vname))
    If vname = "TO" Or vname = "UNDEFINED" Then
        IsValidVarname = False
        Exit Function
    End If
    ' Check for function or sub references
    ' TODO: This check should be removed after a proper method reference is implemented in the language
    If Mid$(vname, 1, 4) = "SUB_" Or Mid$(vname, 1, 5) = "FUNC_" Then
        IsValidVarname = False
        Exit Function
    End If
    ' Check to see if the name contains valid characters
    ' Periods are allowed after the first character (e.g. a.x, a.b.c), but not
    ' doubled (a..b) or trailing (a.)
    c = Asc(Mid$(vname, 1, 1))
    If (c >= 65 And c <= 90) Or c = 95 Then
        For i = 2 To Len(vname)
            c = Asc(Mid$(vname, i, 1))
            If (c >= 65 And c <= 90) Or (c >= 48 And c <= 57) Or c = 95 Then
                ' valid character
            ElseIf c = 46 And i < Len(vname) AndAlso Mid$(vname, i - 1, 1) <> "." Then
                ' valid period
            Else
                valid = False
                Exit For
            End If
        Next i
    Else
        valid = False
    End If
    IsValidVarname = valid
End Function

' Returns the javascript name for a variable. Periods are valid in variable names
' (e.g. a.x) so they are replaced with "$_", which can never appear in a valid
' variable name ("$" may only be followed by a number, as in a$5).
Function VarJSName$ (vname As String)
    VarJSName = String.Replace(RemoveSuffix(vname), ".", "$_")
End Function

' Returns true if the specified name is a reference to an element of an
' existing variable (e.g. p.x where p is declared As MyType) or to a member
' of an imported module. Any variable type counts, not only custom types,
' since variables can also hold javascript objects (e.g. s.length).
' Otherwise, a name with periods in it is a regular variable name.
Function IsMemberRef (vname As String)
    Dim As String prefix
    Dim As Integer didx, pidx, found, i
    Dim v As Variable
    IsMemberRef = False
    prefix = String.Trim(vname)
    didx = InStr(prefix, ".")
    If didx = 0 Then Exit Function
    If didx = 1 Then
        ' Continuation of a member reference (e.g. the ".x" in a(1).x)
        IsMemberRef = True
        Exit Function
    End If
    prefix = Left$(prefix, didx - 1)
    pidx = InStr(prefix, "(")
    If pidx Then prefix = Left$(prefix, pidx - 1)
    found = FindVariable(prefix, v, False)
    If Not found Then found = FindVariable(prefix, v, True)
    If found Then
        IsMemberRef = True
        Exit Function
    End If
    For i = 1 To UBound(modules)
        If UCase$(modules(i).name) = UCase$(prefix) Then
            IsMemberRef = True
            Exit Function
        End If
    Next i
    ' Javascript reserved words and globals (e.g. arguments.length, QB._domElements).
    ' These are case sensitive so that names like math.x remain regular variables.
    If IsJSReservedWord(prefix) Then IsMemberRef = True
    Select Case prefix
        Case "QB", "GX", "globalThis", "window", "document", "navigator", "location", _
             "console", "Math", "JSON", "Date", "Number", "Object", "Array", "Promise"
            IsMemberRef = True
    End Select
End Function

' qbjs+: modules missing an IMPORT. Each file imports the modules it uses, and without the
' IMPORT, Lib.F(x) was an implicit array and CALL Lib.S a line ignored with a warning.

' Records a name a module is imported as (RegisterImports sees every file's IMPORTs first)
Sub NoteImportAlias (aname As String, from As String)
    Dim i As Integer
    For i = 1 To UBound(importAliases)
        If importAliases(i) = UCase$(aname) Then Exit Sub
    Next i
    i = UBound(importAliases) + 1
    ReDim _Preserve As String importAliases(i)
    ReDim _Preserve As String importFroms(i)
    importAliases(i) = UCase$(aname)
    importFroms(i) = from
End Sub

' The file a module name is imported from somewhere in the program, as written, or ""
Function ImportFrom$ (aname As String)
    Dim i As Integer
    ImportFrom$ = ""
    If aname = "" Then Exit Function
    For i = 1 To UBound(importAliases)
        If importAliases(i) = UCase$(aname) Then ImportFrom$ = importFroms(i): Exit Function
    Next i
End Function

' For a name with a period that is not declared (no SUB, FUNCTION or array has it), such as
' Lib.Load: the part before the period, if it could be a module of this file: "" when there is
' no period, or the part before it is a variable, a module this file imports or a JavaScript
' object (see IsMemberRef)
Function ModulePrefix$ (sname As String)
    Dim As String n, prefix
    Dim didx As Integer
    ModulePrefix$ = ""
    n = String.Trim(sname)
    didx = InStr(n, ".")
    If didx < 2 Then Exit Function
    prefix = Left$(n, didx - 1)
    If Not IsValidVarname(prefix) Or IsMemberRef(n) Then Exit Function
    ModulePrefix$ = prefix
End Function

' The advice to IMPORT the module, or "" (see ModulePrefix): with the IMPORT another file has,
' if the program imports a module by that name
Function MissingImportHint$ (sname As String)
    Dim As String prefix, from
    MissingImportHint$ = ""
    prefix = ModulePrefix(sname)
    If prefix = "" Then Exit Function
    from = ImportFrom(prefix)
    If from <> "" Then
        MissingImportHint$ = prefix + " is a module that another file imports, but this file has no IMPORT " + prefix + ". Each file imports the modules it uses: add IMPORT " + prefix + " FROM " + from
    Else
        MissingImportHint$ = "If " + prefix + " is a module, this file needs IMPORT " + prefix + " FROM " + Chr$(34) + "file.bas" + Chr$(34) + ": each file imports the modules it uses"
    End If
End Function

Function BeginPhraseFor$ (endPhrase As String)
    Dim bp As String
    Select Case endPhrase
        Case "NEXT": bp = "FOR"
        Case "LOOP": bp = "DO"
        Case "WEND": bp = "WHILE"
        Case "END IF", "ENDIF": bp = "IF"
        Case "END SELECT": bp = "SELECT"
    End Select
    BeginPhraseFor = bp
End Function

Function EndPhraseFor$ (beginPhrase As String)
    Dim ep As String
    Select Case beginPhrase
        Case "FOR": ep = "NEXT"
        Case "DO": ep = "LOOP"
        Case "WHILE": ep = "WEND"
        Case "IF": ep = "END IF"
        Case "SELECT": ep = "END SELECT"
    End Select
    EndPhraseFor = ep
End Function

Function CheckBlockEnd (cstack() As Container, cindex As Integer, endPhrase As String, lineNumber As Integer)
    Dim As String ctype, beginPhrase
    Dim success As Integer
    success = True
    beginPhrase = BeginPhraseFor(endPhrase)
    If cindex > 0 Then ctype = cstack(cindex).type
    If ctype = "CASE" And beginPhrase = "SELECT" Then ctype = cstack(cindex-1).type
    If ctype <> beginPhrase Then
        AddError lineNumber, endPhrase + " without " + beginPhrase
        ExplainElseIf ' qbjs+
        success = False
    End If

    CheckBlockEnd = success
End Function

Function FixCondition$ (word As String, parts() As String, idx As Integer, prefix As String)
    ' The fact that we are doing this probably means we need to improve the initial "tokenizer"
    ' Is this is a condition keyword with no space between the keyword and the open paren?
    FixCondition = ""
    Dim As Integer c, j
    For j = 0 To UBound(condWords)
        If InStr(word, condWords(j) + "(") = 1 Then
            ' If so, resplit the line with a space between
            Dim As String a1
            a1 = Mid$(parts(idx), Len(condWords(j)) + 1)
            c = SLSplit(prefix + condWords(j) + " " + a1 + Join(parts(), idx + 1, -1, " "), parts(), True)
            FixCondition = condWords(j)
            Exit For
        End If
    Next j
End Function

Sub ParseExport (s As String, lineIndex As Integer)
    Dim exportedItem As String
    Dim ef As Method
    Dim es As Method
    Dim ev As Variable
    Dim exportName As String
    Dim parts(0) As String
    Dim found As Integer: found = False

    Dim c As Integer
    c = SLSplit(s, parts(), False)

    If FindMethod(parts(1), es, "SUB", False) Then
        If c > 2 Then
            exportName = parts(3)
        Else
            exportName = parts(1)
        End If
        exportedItem = es.jsname
        es.name = exportName
        AddLibMethod es
        exportName = "sub_" + exportName
        RegisterExport exportName, exportedItem
        found = True
    End If

    If FindMethod(parts(1), ef, "FUNCTION", False) Then
        If c > 2 Then
            exportName = parts(3)
        Else
            exportName = parts(1)
        End If
        exportedItem = ef.jsname
        ef.name = exportName
        AddLibMethod ef
        exportName = "func_" + exportName
        RegisterExport exportName, exportedItem
        found = True
    End If

    If FindVariable(parts(1), ev, False) Then
        If ev.isConst = True Then
            If c > 2 Then
                exportName = parts(3)
            Else
                exportName = parts(1)
            End If
            exportedItem = ev.jsname
            ev.name = exportName
            exportedItem = ev.jsname
            If exportName = "" Then exportName = parts(1)
            ev.name = exportName
            AddLibConst exportName
            RegisterExport exportName, exportedItem
            found = True
        End If
    End If

    If Not found Then
        ' TODO: this is not actually being reported - warnings seem to be cleared after module compilation is complete
        AddWarning lineIndex, "Invalid export [" + parts(1) + "].  Exported items must be a Sub, Function or Const in the current module."
    End If

End Sub

Sub RegisterExport (exportName As String, exportedItem As String)
    Dim esize
    esize = UBound(exportLines) + 1
    ReDim _Preserve exportLines(esize) As String
    exportLines(esize) = exportName + ": " + exportedItem + ","
End Sub

Function ConvertSub$ (m As Method, args As String, lineNumber As Integer)
    ' This actually converts the parameters passed to the sub
    Dim js As String

    ' Let's handle the weirdo Line Input command which has a space;
    ' _Clipboard$ and _ClipboardImage SUBs too.
    ' TODO: this may have issues if used in combination with Input
    If m.name = "Line" Or m.name = "_Clipboard$" Or m.name = "_ClipboardImage" Then
        Dim parts(0) As String
        Dim plen As Integer
        plen = SLSplit(args, parts(), False)
        If plen > 0 Then
            If UCase$(parts(1)) = "INPUT" Then
                m.name = "Line Input"
                m.jsname = "QB.sub_LineInput"
                args = Join(parts(), 2, -1, " ")
                m.sync = True
            ElseIf parts(1) = "=" Then
                Select Case m.name
                    Case "_Clipboard$"
                        m.jsname = "QB.sub__Clipboard"
                    Case "_ClipboardImage"
                        m.jsname = "QB.sub__ClipboardImage"
                End Select
                args = Join(parts(), 2, -1, " ")
            End If
        End If
    End If

    ' Handle special cases for methods which take ranges and optional parameters
    If m.name = "Line" Then
        js = CallMethod(m) + "(" + ConvertLine(args, lineNumber) + ");"

    ElseIf m.name = "Cls" Then
        js = CallMethod(m) + "(" + ConvertCls(args, lineNumber) + ");"

    ElseIf m.name = "Open" Then
        js = CallMethod(m) + "(" + ConvertOpen(args, lineNumber) + ");"

    ElseIf m.name = "Close" Then
        js = CallMethod(m) + "(" + String.Replace(args, "#", "") + ");"

    ElseIf m.name = "Seek" Then ' qbjs+: allow SEEK #n, pos
        js = CallMethod(m) + "(" + ConvertMethodParams(String.Replace(args, "#", ""), lineNumber) + ");"

        'ElseIf m.name = "Get" Then
        '    js = ConvertGet(m, args, lineNumber)

    ElseIf m.name = "Input" Then
        If String.StartsWith(String.Trim(args), "#") Then
            m.jsname = "QB.sub_InputFromFile"
            js = ConvertFileInput(m, args, lineNumber)
        Else
            m.jsname = "QB.sub_Input"
            js = ConvertInput(m, args, lineNumber)
        End If

    ElseIf m.name = "Line Input" Then
        If String.StartsWith(String.Trim(args), "#") Then
            m.jsname = "QB.sub_LineInputFromFile"
            js = ConvertFileLineInput(m, args, lineNumber)
            m.name = "Line"
            m.jsname = "QB.sub_Line"
        Else
            js = ConvertInput(m, args, lineNumber)
            m.name = "Line"
            m.jsname = "QB.sub_Line"
            m.sync = False
        End If

    ElseIf m.name = "Mid$" Then
        js = ConvertSubMid(m, args, lineNumber)

    ElseIf m.name = "Name" Then
        js = CallMethod(m) + "(" + ConvertSubName(args, lineNumber) + ");"

    ElseIf m.name = "PSet" Or m.name = "Circle" Or m.name = "PReset" Or m.name = "Paint" Then
        js = CallMethod(m) + "(" + ConvertPSet(args, lineNumber) + ");"

    ElseIf m.name = "?" Or m.name = "Print" Then
        'js = CallMethod(m) + "(" + ConvertPrint(args, lineNumber) + ");"
        m.name = "Print"
        js = ConvertPrint(m, args, lineNumber)

    ElseIf m.name = "Put" Or m.name = "Get" Then
        js = ConvertPut(m, args, lineNumber)

    ElseIf m.name = "Randomize" Then
        js = ConvertRandomize(m, args, lineNumber)

    ElseIf m.name = "Read" Then
        js = ConvertRead(m, args, lineNumber)

    ElseIf m.name = "Restore" Then
        js = CallMethod(m) + "('" + UCase$(args) + "');"

    ElseIf m.name = "Swap" Then
        js = ConvertSwap(m, args, lineNumber)

    ElseIf m.name = "Window" Then
        js = CallMethod(m) + "(" + ConvertWindow(args, lineNumber) + ");"

    ElseIf m.name = "Write" Then
        js = ConvertWrite(m, args, lineNumber)

    ElseIf m.name = "_PrintString" Or m.name = "PrintString" Then
        js = CallMethod(m) + "(" + ConvertPrintString(args, lineNumber) + ");"

    ElseIf m.name = "_PutImage" Or m.name = "PutImage" Then
        js = CallMethod(m) + "(" + ConvertPutImage(args, lineNumber) + ");"

    ElseIf m.name = "_FullScreen" Or m.name = "FullScreen" Then
        js = CallMethod(m) + "(" + ConvertFullScreen(args) + ");"

    ElseIf m.name = "_Echo" Or m.name = "Echo" Or m.name = "_LogTrace" Or m.name = "LogTrace" Or m.name = "_LogInfo" Or m.name = "LogInfo" Or _
           m.name = "_LogWarn" Or m.name = "LogWarn" Or m.name = "_LogError" Or m.name = "LogError" Then
        ' qbjs+: the message also goes to the IDE's Messages tab, with the line it came from
        Dim msgArg As String
        msgArg = ConvertMethodParams(args, lineNumber)
        If String.Trim(msgArg) = "" Then msgArg = "''"
        js = CallMethod(m) + "(" + msgArg + ", " + SourceLocation(lineNumber) + ");"

    Else
        js = CallMethod(m) + "(" + ConvertMethodParams(args, lineNumber) + ");"
    End If

    ConvertSub = js
End Function

Function ConvertPut$ (m As Method, args As String, lineNumber As Integer)
    ReDim parts(0) As String
    Dim argc As Integer
    ConvertPut = "" ' qbjs+: never null (the ON ERROR wrapper needs a string)
    ' qbjs+: screen GET (x1, y1)-(x2, y2), a%() and PUT (x, y), a%() are graphics, not files
    If Left$(String.Trim(args), 1) = "(" Or UCase$(Left$(String.Trim(args), 4)) = "STEP" Then
        AddWarning lineNumber, "Screen " + UCase$(m.name) + " (graphics) is not supported - ignoring line"
        Exit Function
    End If
    argc = ListSplit(args, parts())

    If argc < 3 Then
        ' qbjs+: GET #n [, record] without a variable reads into FIELD variables
        AddWarning lineNumber, UCase$(m.name) + " without a variable (FIELD buffer) is not supported - ignoring line"
        Exit Function
    End If

    Dim As String fh, position, vname
    fh = String.Trim(parts(1))
    position = String.Trim(parts(2))
    vname = String.Trim(parts(3))
    vname = String.Replace(vname, "()", "")

    fh = String.Replace(fh, "#", "")
    If position = "" Then position = "undefined"

    Dim v As Variable
    Dim As String target, flen
    Dim pidx As Integer
    pidx = InStr(vname, "(")
    If FindVariable(vname, v, False) Then
        target = v.jsname
    ElseIf InStr(vname, ".") > 0 AndAlso ResolveFieldVar(vname, v) Then
        ' qbjs+: a TYPE field, e.g. GET #1, , r.score or PUT #1, n, team(i).name
        target = ConvertExpression(vname, lineNumber)
    ElseIf pidx > 1 And Right$(vname, 1) = ")" Then
        ' qbjs+: an array element, e.g. GET #1, n, team(i)
        If Not FindVariable(Left$(vname, pidx - 1), v, True) Then
            AddWarning lineNumber, "Invalid variable '" + vname + "'"
            Exit Function
        End If
        target = ConvertExpression(vname, lineNumber)
    ElseIf FindVariable(vname, v, True) Then
        target = v.jsname
    Else
        ' qbjs+: implicit declaration, as in GET #1, , n%
        If Not optionExplicit AndAlso IsValidVarname(vname) Then
            RegisterImplicitVar vname, DataTypeFromName(vname), "", lineNumber
        End If
        If Not FindVariable(vname, v, False) Then
            AddWarning lineNumber, "Invalid variable '" + vname + "'"
            Exit Function
        End If
        target = v.jsname
    End If
    If position <> "undefined" Then position = ConvertExpression(position, lineNumber)
    flen = ""
    If v.fixedLen <> "" Then flen = ", " + ConvertExpression(v.fixedLen, lineNumber)

    If m.name = "Put" Then
        ConvertPut = CallMethod(m) + "(" + ConvertExpression(fh, lineNumber) + ", " + position + ", '" + v.type + "', " + target + flen + ");"
    Else ' Get
        Dim As String js, varobj
        varobj = GenJSVar
        js = "var " + varobj + " = { value: " + target + " }; "
        js = js + CallMethod(m) + "(" + ConvertExpression(fh, lineNumber) + ", " + position + ", '" + v.type + "', " + varobj + flen + "); "
        js = js + target + " = " + varobj + ".value;"
        ConvertPut = js
    End If

End Function

Function ConvertFullScreen$ (args As String)
    ReDim parts(0) As String
    Dim argc As Integer
    Dim mode As String: mode = "QB.STRETCH"
    Dim doSmooth As String: doSmooth = "false"

    argc = ListSplit(args, parts())
    If argc > 0 Then
        Dim arg As String
        arg = UCase$(parts(1))
        If arg = "_OFF" Or arg = "OFF" Then
            mode = "QB.OFF"
        ElseIf arg = "_STRETCH" Or arg = "STRETCH" Then
            mode = "QB.STRETCH"
        ElseIf arg = "_SQUAREPIXELS" Or arg = "SQUAREPIXELS" Then
            mode = "QB.SQUAREPIXELS"
        End If
    End If
    If argc > 1 Then
        If UCase$(parts(2)) = "_SMOOTH" Or UCase$(parts(2)) = "SMOOTH" Then doSmooth = "true"
    End If

    ConvertFullScreen = mode + ", " + doSmooth
End Function

Function ResolveFieldVar (vname As String, v As Variable)
    ' qbjs+: finds the type (and fixed string length) of a TYPE field reference such as
    ' r.score, r.pos.x or team(i).name. Returns False if vname is not one.
    Dim fparts(0) As String
    Dim As Integer n, i, j, pidx, typeId, found
    Dim base As String
    ResolveFieldVar = False
    n = Split(vname, ".", fparts())
    If n < 2 Then Exit Function
    base = String.Trim(fparts(1))
    pidx = InStr(base, "(")
    If pidx > 1 Then
        If Not FindVariable(Left$(base, pidx - 1), v, True) Then Exit Function
    Else
        If Not FindVariable(base, v, False) Then Exit Function
    End If
    v.isArray = False
    For i = 2 To n
        If v.isArray Then Exit Function ' a field of a whole array (r.a.x)
        typeId = FindTypeId(v.type)
        If typeId < 1 Then Exit Function
        Dim As String fpart, fname
        Dim hasIndex As Integer
        fpart = String.Trim(fparts(i))
        pidx = InStr(fpart, "(")
        hasIndex = (pidx > 1)
        If hasIndex Then fname = String.Trim(Left$(fpart, pidx - 1)) Else fname = fpart
        found = False
        For j = 1 To UBound(typeVars)
            If typeVars(j).typeId = typeId AndAlso UCase$(typeVars(j).name) = UCase$(fname) Then
                v.type = typeVars(j).type
                v.fixedLen = typeVars(j).fixedLen
                ' an array field without a subscript is the whole array (UBOUND(r.a))
                v.isArray = (typeVars(j).dims <> "" And Not hasIndex)
                found = True
                Exit For
            End If
        Next j
        If Not found Then Exit Function
    Next i
    ResolveFieldVar = True
End Function

Function ResolveVarRef (ref As String, v As Variable)
    ' qbjs+: finds the variable (with its type and fixed string length) that a reference
    ' names: a variable (s), an array element (team(i)) or a TYPE field (r.p.x, team(i).name).
    ' Returns False for anything else, such as an expression.
    Dim As String vname, c
    Dim As Integer pidx, depth, i, found
    ResolveVarRef = False
    vname = String.Trim(ref)
    found = False
    pidx = InStr(vname, "(")
    If InStr(vname, ".") > 0 AndAlso Not FindVariable(vname, v, False) Then
        found = ResolveFieldVar(vname, v)
    ElseIf pidx > 1 And Right$(vname, 1) = ")" Then
        ' only a single array reference like team(i), not an expression like a(1) + b(2)
        depth = 0
        For i = pidx To Len(vname)
            c = Mid$(vname, i, 1)
            If c = "(" Then depth = depth + 1
            If c = ")" Then
                depth = depth - 1
                If depth = 0 And i < Len(vname) Then Exit Function
            End If
        Next i
        found = FindVariable(Left$(vname, pidx - 1), v, True)
    ElseIf pidx = 0 Then
        If IsValidVarname(vname) Then found = FindVariable(vname, v, False)
    End If
    ResolveVarRef = found
End Function

Function ConvertLenOf$ (arg As String, lineNumber As Integer)
    ' qbjs+: returns JS for LEN(arg) when arg is a TYPE variable, a TYPE array element,
    ' or a fixed-length string variable; otherwise returns "" (use the normal LEN).
    Dim v As Variable
    ConvertLenOf = ""
    If Not ResolveVarRef(arg, v) Then Exit Function

    If v.fixedLen <> "" Then
        ConvertLenOf = ConvertExpression(v.fixedLen, lineNumber)
    ElseIf FindTypeId(v.type) > 0 Then
        ConvertLenOf = "QB.typeSize('" + v.type + "')"
    End If
End Function

Function AssignValue$ (target As String, valueJs As String, lineNumber As Integer)
    ' qbjs+: the JS for a value being stored in target. A STRING * n target gets the value
    ' padded with spaces or cut to n characters, and a TYPE target gets a copy of the record,
    ' as in QBasic (JS objects would otherwise be shared).
    Dim v As Variable
    AssignValue = valueJs
    If Not ResolveVarRef(target, v) Then Exit Function
    If v.fixedLen <> "" Then
        AssignValue = "QB.fixStr(" + valueJs + ", " + ConvertExpression(v.fixedLen, lineNumber) + ")"
    ElseIf FindTypeId(v.type) > 0 And Not forceSelfConvert Then
        ' (not when building the compiler itself, whose source relies on QBJS's shared records)
        AssignValue = "QB.copyRec(" + valueJs + ")"
    End If
End Function

Function InitFieldValue$ (bvar As Variable, lineNumber As Integer)
    ' qbjs+: initial value of a TYPE field; a fixed-size array field (a(5) AS INTEGER) is an
    ' array of that many elements, each with the starting value of its type.
    If bvar.dims <> "" Then
        InitFieldValue = "QB.initArray([" + FormatArraySize(bvar.dims, lineNumber) + "], " + InitVarValue(bvar, lineNumber) + ")"
    Else
        InitFieldValue = InitVarValue(bvar, lineNumber)
    End If
End Function

Function InitVarValue$ (bvar As Variable, lineNumber As Integer)
    ' qbjs+: initial value of a variable; a STRING * n starts as n CHR$(0) characters.
    If bvar.fixedLen <> "" Then
        InitVarValue = "QB.initFixStr(" + ConvertExpression(bvar.fixedLen, lineNumber) + ")"
    Else
        InitVarValue = InitTypeValue(bvar.type, lineNumber)
    End If
End Function

Function ConvertOpen$ (args As String, lineNumber As Integer)
    ' qbjs+: supports OPEN file [FOR mode] [ACCESS ...] [LOCK ...] AS [#]n [LEN = reclen].
    ' Without FOR the mode is RANDOM, as in QBasic.
    Dim As Integer argc, i, forIdx, asIdx, eqIdx
    ReDim parts(0) As String
    Dim As String filename, mode, handle, reclen, p, rest
    ConvertOpen = ""
    argc = SLSplit(args, parts(), False)

    forIdx = 0
    asIdx = 0
    For i = 1 To argc
        p = UCase$(parts(i))
        If p = "FOR" And forIdx = 0 And asIdx = 0 Then forIdx = i
        If p = "AS" And asIdx = 0 Then asIdx = i
    Next i

    If asIdx < 2 Or asIdx = argc Or forIdx = 1 Then
        AddWarning lineNumber, "Syntax Error in Open statement"
        Exit Function
    End If

    If forIdx > 0 Then
        filename = Join(parts(), 1, forIdx - 1, " ")
        mode = UCase$(parts(forIdx + 1))
    Else
        filename = Join(parts(), 1, asIdx - 1, " ")
        mode = "RANDOM"
    End If
    If mode <> "INPUT" And mode <> "OUTPUT" And mode <> "APPEND" And mode <> "BINARY" And mode <> "RANDOM" Then
        AddWarning lineNumber, "Unsupported Open mode: " + mode
        Exit Function
    End If

    handle = String.Replace(parts(asIdx + 1), "#", "")
    reclen = "undefined"
    If argc > asIdx + 1 Then
        rest = String.Trim(Join(parts(), asIdx + 2, -1, " "))
        eqIdx = InStr(rest, "=")
        If UCase$(Left$(rest, 3)) = "LEN" And eqIdx > 0 Then
            reclen = ConvertExpression(Mid$(rest, eqIdx + 1), lineNumber)
        Else
            AddWarning lineNumber, "Syntax Error in Open statement"
            Exit Function
        End If
    End If

    ConvertOpen = ConvertExpression(filename, lineNumber) + ", QB." + mode + ", " + ConvertExpression(handle, lineNumber) + ", " + reclen
End Function

Function ConvertLine$ (args As String, lineNumber As Integer)
    Dim argc As Integer
    ReDim parts(0) As String
    Dim As String coord, lcolor, mode, style
    coord = ConvertCoordParam("", True, lineNumber)
    lcolor = "undefined"
    mode = "undefined"
    style = "undefined"

    argc = ListSplit(args, parts())
    If argc >= 1 Then coord = ConvertCoordParam(parts(1), True, lineNumber)
    If argc >= 2 And String.Trim(parts(2)) <> "" Then lcolor = ConvertExpression(parts(2), lineNumber)
    If argc >= 3 And String.Trim(parts(3)) <> "" Then mode = "'" + UCase$(String.Trim(parts(3))) + "'"
    If argc >= 4 And String.Trim(parts(4)) <> "" Then style = ConvertExpression(parts(4), lineNumber)

    ConvertLine = coord + ", " + lcolor + ", " + mode + ", " + style
End Function

Function ConvertPutImage$ (args As String, lineNumber As Integer)
    Dim argc As Integer
    ReDim parts(0) As String
    Dim As String startCoord, sourceImage, destImage, destCoord, doSmooth
    startCoord = ConvertCoordParam("", True, lineNumber)
    destCoord = ConvertCoordParam("", True, lineNumber)
    sourceImage = "undefined"
    destImage = "undefined"

    doSmooth = "false"
    If String.EndsWith(String.Trim(UCase$(args)), "_SMOOTH") Or String.EndsWith(String.Trim(UCase$(args)), "SMOOTH") Then
        doSmooth = "true"
        args = Left$(String.Trim(args), Len(String.Trim(args)) - 7)
    End If

    argc = ListSplit(args, parts())
    If argc >= 1 Then startCoord = ConvertCoordParam(parts(1), True, lineNumber)
    If argc >= 2 Then sourceImage = ConvertExpression(parts(2), lineNumber)
    If argc >= 3 Then
        If String.Trim(parts(3)) <> "" Then destImage = ConvertExpression(parts(3), lineNumber)
    End If
    If argc >= 4 Then destCoord = ConvertCoordParam(parts(4), True, lineNumber)
    If argc >= 5 Then
        If String.Trim(UCase$(parts(5))) = "_SMOOTH" Or String.Trim(UCase$(parts(5))) = "SMOOTH" Then doSmooth = "true"
    End If

    ConvertPutImage = startCoord + ", " + sourceImage + ", " + destImage + ", " + destCoord + ", " + doSmooth
End Function

Function ConvertWindow$ (args As String, lineNumber As Integer)
    Dim As String invertFlag
    Dim firstParam As String
    Dim theRest As String
    Dim idx As Integer
    Dim sstep As String
    Dim estep As String
    invertFlag = "false"

    Dim kwd As String
    kwd = "SCREEN"
    If (UCase$(Left$(args, Len(kwd))) = kwd) Then
        args = Right$(args, Len(args) - Len(kwd))
        invertFlag = "true"
    End If
    args = String.Trim(args)

    sstep = "false"
    estep = "false"

    idx = FindParamChar(args, ",")
    If idx = -1 Then
        firstParam = args
        theRest = ""
    Else
        firstParam = Left$(args, idx - 1)
        theRest = Right$(args, Len(args) - idx)
    End If

    idx = FindParamChar(firstParam, "-")
    Dim startCord As String
    Dim endCord As String
    If idx = -1 Then
        endCord = firstParam
    Else
        startCord = Left$(firstParam, idx - 1)
        endCord = Right$(firstParam, Len(firstParam) - idx)
    End If

    idx = InStr(startCord, "(")
    startCord = Right$(startCord, Len(startCord) - idx)
    idx = _InStrRev(startCord, ")")
    startCord = Left$(startCord, idx - 1)
    startCord = ConvertExpression(startCord, lineNumber)
    If (String.Trim(startCord) = "") Then startCord = "undefined, undefined"

    idx = InStr(endCord, "(")
    endCord = Right$(endCord, Len(endCord) - idx)
    idx = _InStrRev(endCord, ")")
    endCord = Left$(endCord, idx - 1)
    endCord = ConvertExpression(endCord, lineNumber)

    ConvertWindow = invertFlag + ", " + startCord + ", " + endCord
End Function

Function ConvertCls$ (args As String, lineNumber As Integer)
    Dim argc As Integer
    ReDim parts(0) As String
    argc = ListSplit(args, parts())

    Dim As String method, bgcolor
    method = "undefined"
    bgcolor = "undefined"

    If argc >= 1 Then
        If String.Trim(parts(1)) <> "" Then method = ConvertExpression(parts(1), lineNumber)
    End If
    If argc >= 2 Then bgcolor = ConvertExpression(parts(2), lineNumber)

    ConvertCls$ = method + ", " + bgcolor
End Function

Function ConvertSubMid$ (m As Method, args As String, lineNumber As Integer)
    Dim js As String
    Dim midArgs(0) As String

    Dim idx As Integer
    idx = InStr(args, "(")
    args = Right$(args, Len(args) - idx)
    idx = _InStrRev(args, ")")
    args = Left$(args, idx-1) + Right$(args, Len(args) - idx)
    args = String.Replace(args, "=", ",")

    Dim argc As Integer
    argc = ListSplit(args, midArgs())

    Dim var1 As String
    Dim var2 As String
    Dim startPosition As String
    Dim length As String

    If argc = 4 Then
        var1 = ConvertExpression(midArgs(1), lineNumber)
        startPosition = ConvertExpression(midArgs(2), lineNumber)
        length = ConvertExpression(midArgs(3), lineNumber)
        var2 = ConvertExpression(midArgs(4), lineNumber)
    ElseIf argc = 3 Then
        var1 = ConvertExpression(midArgs(1), lineNumber)
        startPosition = ConvertExpression(midArgs(2), lineNumber)
        length = "undefined"
        var2 = ConvertExpression(midArgs(3), lineNumber)
    Else
        AddError lineNumber, "Syntax error; expected MID$(var1$, start%[, length%]) = var2$"
        Exit Function
    End If
    js = var1 + " = " + CallMethod(m) + "(" + var1 + "," + startPosition + "," + length + "," + var2 + "); "
    ConvertSubMid = js
End Function

Function ConvertSubName$ (args As String, lineNumber As Integer)
    Dim argc As Integer
    ReDim parts(0) As String
    Dim asIndex As Integer

    argc = SLSplit2(args, parts())

    Dim i As Integer
    For i = 1 To argc
        If UCase$(parts(i)) = "AS" Then asIndex = i
    Next i

    If asIndex = 0 Or asIndex = argc Then
        AddWarning lineNumber, "Syntax Error"
        ConvertSubName$ = "undefined, undefined"
    Else
        Dim As String oldname, newname
        oldname = Join(parts(), 1, asIndex - 1, " ")
        newname = Join(parts(), asIndex + 1, -1, " ")
        ConvertSubName$ = ConvertExpression(oldname, lineNumber) + ", " + ConvertExpression(newname, lineNumber)
    End If
End Function

Function ConvertRandomize$ (m As Method, args As String, lineNumber As Integer)
    Dim uusing As String
    Dim theseed As String
    uusing = "false"
    theseed = args
    If String.Trim(args) = "" Then
        theseed = "undefined"
    Else
        If (UCase$(String.Trim(Left$(args, 5))) = "USING") Then
            uusing = "true"
            theseed = String.Trim(Right$(args, Len(args) - 5))
        End If
        theseed = ConvertExpression(theseed, lineNumber)
    End If
    ConvertRandomize = CallMethod(m) + "(" + uusing + ", " + theseed + ")"
End Function

Function ConvertRead$ (m As Method, args As String, lineNumber As Integer)
    Dim js As String
    Dim vname As String
    Dim pcount As Integer
    ReDim parts(0) As String
    ReDim vars(0) As String
    Dim vcount As Integer
    Dim p As String
    pcount = ListSplit(args, parts())
    Dim i As Integer
    For i = 1 To pcount
        p = String.Trim(parts(i))
        vcount = UBound(vars) + 1
        ReDim _Preserve As String vars(vcount)
        vars(vcount) = p
    Next i
    vname = GenJSVar
    ' qbjs+: read one value at a time, so READ a, b, c assigns a and b before an
    ' "Out of DATA" error on c, as in QB64. With QBasic names, DATA items are text, and
    ' QB.readValue converts each one to the type of its variable.
    js = "var " + vname + " = new Array(1); "
    Dim As String rtarget, rkind
    For i = 1 To UBound(vars)
        js = js + CallMethod(m) + "(" + vname + "); "
        rtarget = ConvertExpression(vars(i), lineNumber) ' (registers an implicit variable first)
        If qbNames Then
            rkind = ReadKind(GetVarType(vars(i)))
            js = js + rtarget + " = " + AssignValue(vars(i), "QB.readValue(" + vname + "[0], '" + rkind + "')", lineNumber) + "; "
        Else
            js = js + rtarget + " = " + AssignValue(vars(i), vname + "[0]", lineNumber) + "; "
        End If
    Next i
    ConvertRead$ = js
End Function

Function ReadKind$ (vartype As String)
    ' qbjs+: how READ converts a DATA item: S = string, I = integer, N = number, "" = guess
    Dim t As String: t = NormalizeType(vartype)
    If t = "STRING" Then
        ReadKind = "S"
    ElseIf t = "_BIT" Or t = "_UNSIGNED _BIT" Or t = "_BYTE" Or t = "_UNSIGNED _BYTE" Or _
           t = "INTEGER" Or t = "_UNSIGNED INTEGER" Or t = "LONG" Or t = "_UNSIGNED LONG" Or _
           t = "_INTEGER64" Or t = "_UNSIGNED _INTEGER64" Or t = "_OFFSET" Or t = "_UNSIGNED _OFFSET" Then
        ReadKind = "I"
    ElseIf t = "SINGLE" Or t = "DOUBLE" Or t = "_FLOAT" Then
        ReadKind = "N"
    Else
        ReadKind = ""
    End If
End Function

Function ConvertCoordParam$ (param As String, hasEndCoord As Integer, lineNumber As Integer)
    If String.Trim(param) = "" Then
        If hasEndCoord Then
            ConvertCoordParam = "false, undefined, undefined, false, undefined, undefined"
        Else
            ConvertCoordParam = "false, undefined, undefined"
        End If
    Else
        Dim As String js, startCoord, endCoord, sstep, estep
        Dim As Integer idx
        sstep = "false"
        estep = "false"

        idx = FindParamChar(param, "-")
        If idx = -1 Then
            startCoord = param
            endCoord = ""
        Else
            startCoord = Left$(param, idx - 1)
            endCoord = Right$(param, Len(param) - idx)
        End If

        If UCase$(Left$(String.Trim(startCoord), 4)) = "STEP" Then
            sstep = "true"
        End If
        If UCase$(Left$(String.Trim(endCoord), 4)) = "STEP" Then
            estep = "true"
        End If

        idx = InStr(startCoord, "(")
        startCoord = Right$(startCoord, Len(startCoord) - idx)
        idx = _InStrRev(startCoord, ")")
        startCoord = Left$(startCoord, idx - 1)
        startCoord = ConvertExpression(startCoord, lineNumber)
        If (String.Trim(startCoord) = "") Then startCoord = "undefined, undefined"

        If hasEndCoord Then
            idx = InStr(endCoord, "(")
            endCoord = Right$(endCoord, Len(endCoord) - idx)
            idx = _InStrRev(endCoord, ")")
            endCoord = Left$(endCoord, idx - 1)
            endCoord = ConvertExpression(endCoord, lineNumber)
            If (String.Trim(endCoord) = "") Then endCoord = "undefined, undefined"

            ConvertCoordParam$ = sstep + ", " + startCoord + ", " + estep + ", " + endCoord
        Else
            ConvertCoordParam$ = sstep + ", " + startCoord
        End If

    End If
End Function

Function ConvertPSet$ (args As String, lineNumber As Integer)
    Dim firstParam As String
    Dim theRest As String
    Dim idx As Integer
    Dim sstep As String
    sstep = "false"

    idx = FindParamChar(args, ",")
    If idx = -1 Then
        firstParam = args
        theRest = ""
    Else
        firstParam = Left$(args, idx - 1)
        theRest = Right$(args, Len(args) - idx)
    End If

    If UCase$(String.Trim(Left$(firstParam, 4))) = "STEP" Then
        sstep = "true"
    End If

    idx = InStr(firstParam, "(")
    firstParam = Right$(firstParam, Len(firstParam) - idx)
    idx = _InStrRev(firstParam, ")")
    firstParam = Left$(firstParam, idx - 1)
    firstParam = ConvertExpression(firstParam, lineNumber)
    If (String.Trim(firstParam) = "") Then firstParam = "undefined, undefined"

    theRest = ConvertOptionalParams(theRest, lineNumber) ' qbjs+

    ConvertPSet = sstep + ", " + firstParam + ", " + theRest
End Function

Function ConvertOptionalParams$ (args As String, lineNumber As Integer)
    ' qbjs+: arguments that may be left out, as in CIRCLE (x, y), r, c, , , .5. Each empty
    ' argument becomes undefined (the runtime's default); upstream left ", , ," in the
    ' JavaScript. Without empty arguments the result is the same as before.
    Dim As String rest, item, js
    Dim As Integer idx, hasEmpty
    ReDim As String items(0)
    Dim n As Integer
    rest = args
    n = 0
    hasEmpty = False
    Do
        idx = FindParamChar(rest, ",")
        If idx = -1 Then
            item = rest
        Else
            item = Left$(rest, idx - 1)
            rest = Mid$(rest, idx + 1)
        End If
        n = n + 1
        ReDim _Preserve As String items(n)
        items(n) = item
        If String.Trim(item) = "" Then hasEmpty = True
    Loop While idx <> -1
    If Not hasEmpty Then
        ConvertOptionalParams = ConvertExpression(args, lineNumber)
        Exit Function
    End If
    ' trailing empty arguments can simply be left out
    While n > 0 AndAlso String.Trim(items(n)) = ""
        n = n - 1
    Wend
    js = ""
    For idx = 1 To n
        If idx > 1 Then js = js + ", "
        If String.Trim(items(idx)) = "" Then
            js = js + "undefined"
        Else
            js = js + ConvertExpression(items(idx), lineNumber)
        End If
    Next idx
    ConvertOptionalParams = js
End Function

Function ConvertPrintItems$ (item As String, lineNumber As Integer)
    ' qbjs+: converts one PRINT item, which may be several items written next to each
    ' other without ; (QBasic allows "Zorag"q$ and SPC(4) "text"). SPC(n) and TAB(n) become
    ' markers that QB.sub_Print and QB.sub_PrintToFile turn into spaces.
    Dim As String rest, piece, js, u
    Dim As Integer cut
    js = ""
    rest = String.Trim(item)
    While rest <> ""
        cut = PrintItemEnd(rest)
        piece = String.Trim(Left$(rest, cut))
        rest = String.Trim(Mid$(rest, cut + 1))
        If js <> "" Then js = js + ", QB.PREVENT_NEWLINE, "
        u = UCase$(piece)
        If (Left$(u, 3) = "SPC" Or Left$(u, 3) = "TAB") AndAlso Left$(LTrim$(Mid$(u, 4)), 1) = "(" AndAlso Right$(u, 1) = ")" Then
            Dim inner As String
            inner = LTrim$(Mid$(piece, 4))
            inner = Mid$(inner, 2, Len(inner) - 2)
            If Left$(u, 3) = "SPC" Then
                js = js + "QB.printSpc(" + ConvertExpression(inner, lineNumber) + ")"
            Else
                js = js + "QB.printTab(" + ConvertExpression(inner, lineNumber) + ")"
            End If
        Else
            js = js + ConvertExpression(piece, lineNumber)
        End If
    Wend
    ConvertPrintItems = js
End Function

Function PrintItemEnd (text As String)
    ' qbjs+: length of the first item in text: the whole text, unless it continues with
    ' another item without an operator in between: after SPC(...) / TAB(...), after a string
    ' literal, or before one.
    Dim As Integer k, depth, inQuote, n
    Dim As String ch, u, after, before
    n = Len(text)
    PrintItemEnd = n
    u = UCase$(text)
    ' SPC(...) / TAB(...) at the start
    If (Left$(u, 3) = "SPC" Or Left$(u, 3) = "TAB") AndAlso Left$(LTrim$(Mid$(u, 4)), 1) = "(" Then
        depth = 0
        For k = 4 To n
            ch = Mid$(text, k, 1)
            If ch = Chr$(34) Then
                If inQuote Then inQuote = False Else inQuote = True
            ElseIf Not inQuote Then
                If ch = "(" Then depth = depth + 1
                If ch = ")" Then
                    depth = depth - 1
                    If depth = 0 Then
                        PrintItemEnd = k
                        Exit Function
                    End If
                End If
            End If
        Next k
        Exit Function
    End If
    depth = 0
    inQuote = False
    For k = 1 To n
        ch = Mid$(text, k, 1)
        If ch = Chr$(34) Then
            If Not inQuote Then
                ' a string starting after an operand: "a" b$ "c" -> split before it
                before = RTrim$(Left$(text, k - 1))
                If depth = 0 AndAlso before <> "" AndAlso EndsWithOperand(before) Then
                    PrintItemEnd = Len(before)
                    Exit Function
                End If
                inQuote = True
            Else
                inQuote = False
                ' a string followed by an operand: "Zorag"q$ -> split after it
                after = LTrim$(Mid$(text, k + 1))
                If depth = 0 AndAlso after <> "" AndAlso Not StartsWithOperator(after) Then
                    PrintItemEnd = k
                    Exit Function
                End If
            End If
        ElseIf Not inQuote Then
            If ch = "(" Then depth = depth + 1
            If ch = ")" Then depth = depth - 1
        End If
    Next k
End Function

Function EndsWithOperand (text As String)
    ' True if text ends with a name, number, ) or a string (not an operator such as + or AND)
    Dim As String ch, w
    Dim k As Integer
    EndsWithOperand = False
    ch = Right$(text, 1)
    If ch = ")" Or ch = Chr$(34) Then
        EndsWithOperand = True
        Exit Function
    End If
    If Not IsWordChar(ch) Then Exit Function
    k = Len(text)
    While k > 0 AndAlso IsWordChar(Mid$(text, k, 1))
        k = k - 1
    Wend
    w = UCase$(Mid$(text, k + 1))
    If w = "AND" Or w = "OR" Or w = "NOT" Or w = "XOR" Or w = "MOD" Or w = "EQV" Or w = "IMP" Then Exit Function
    EndsWithOperand = True
End Function

Function StartsWithOperator (text As String)
    ' True if text starts with an operator or a closing/joining symbol
    Dim As String ch, u
    ch = Left$(text, 1)
    StartsWithOperator = True
    If InStr("+-*/\^=<>),", ch) > 0 Then Exit Function
    u = UCase$(text)
    If StatementWordAt(u, 1, "AND") Or StatementWordAt(u, 1, "OR") Or StatementWordAt(u, 1, "XOR") Or _
       StatementWordAt(u, 1, "MOD") Or StatementWordAt(u, 1, "EQV") Or StatementWordAt(u, 1, "IMP") Then Exit Function
    StartsWithOperator = False
End Function

Function ConvertPrintItems$ (item As String, lineNumber As Integer)
    ' qbjs+: converts one PRINT item, which may be several items written next to each
    ' other without ; (QBasic allows "Zorag"q$ and SPC(4) "text"). SPC(n) and TAB(n) become
    ' markers that QB.sub_Print and QB.sub_PrintToFile turn into spaces.
    Dim As String rest, piece, js, u
    Dim As Integer cut
    js = ""
    rest = String.Trim(item)
    While rest <> ""
        cut = PrintItemEnd(rest)
        piece = String.Trim(Left$(rest, cut))
        rest = String.Trim(Mid$(rest, cut + 1))
        If js <> "" Then js = js + ", QB.PREVENT_NEWLINE, "
        u = UCase$(piece)
        If (Left$(u, 3) = "SPC" Or Left$(u, 3) = "TAB") AndAlso Left$(LTrim$(Mid$(u, 4)), 1) = "(" AndAlso Right$(u, 1) = ")" Then
            Dim inner As String
            inner = LTrim$(Mid$(piece, 4))
            inner = Mid$(inner, 2, Len(inner) - 2)
            If Left$(u, 3) = "SPC" Then
                js = js + "QB.printSpc(" + ConvertExpression(inner, lineNumber) + ")"
            Else
                js = js + "QB.printTab(" + ConvertExpression(inner, lineNumber) + ")"
            End If
        Else
            js = js + ConvertExpression(piece, lineNumber)
        End If
    Wend
    ConvertPrintItems = js
End Function

Function PrintItemEnd (text As String)
    ' qbjs+: length of the first item in text: the whole text, unless it continues with
    ' another item without an operator in between: after SPC(...) / TAB(...), after a string
    ' literal, or before one.
    Dim As Integer k, depth, inQuote, n
    Dim As String ch, u, after, before
    n = Len(text)
    PrintItemEnd = n
    u = UCase$(text)
    ' SPC(...) / TAB(...) at the start
    If (Left$(u, 3) = "SPC" Or Left$(u, 3) = "TAB") AndAlso Left$(LTrim$(Mid$(u, 4)), 1) = "(" Then
        depth = 0
        For k = 4 To n
            ch = Mid$(text, k, 1)
            If ch = Chr$(34) Then
                If inQuote Then inQuote = False Else inQuote = True
            ElseIf Not inQuote Then
                If ch = "(" Then depth = depth + 1
                If ch = ")" Then
                    depth = depth - 1
                    If depth = 0 Then
                        PrintItemEnd = k
                        Exit Function
                    End If
                End If
            End If
        Next k
        Exit Function
    End If
    depth = 0
    inQuote = False
    For k = 1 To n
        ch = Mid$(text, k, 1)
        If ch = Chr$(34) Then
            If Not inQuote Then
                ' a string starting after an operand: "a" b$ "c" -> split before it
                before = RTrim$(Left$(text, k - 1))
                If depth = 0 AndAlso before <> "" AndAlso EndsWithOperand(before) Then
                    PrintItemEnd = Len(before)
                    Exit Function
                End If
                inQuote = True
            Else
                inQuote = False
                ' a string followed by an operand: "Zorag"q$ -> split after it
                after = LTrim$(Mid$(text, k + 1))
                If depth = 0 AndAlso after <> "" AndAlso Not StartsWithOperator(after) Then
                    PrintItemEnd = k
                    Exit Function
                End If
            End If
        ElseIf Not inQuote Then
            If ch = "(" Then depth = depth + 1
            If ch = ")" Then depth = depth - 1
        End If
    Next k
End Function

Function EndsWithOperand (text As String)
    ' True if text ends with a name, number, ) or a string (not an operator such as + or AND)
    Dim As String ch, w
    Dim k As Integer
    EndsWithOperand = False
    ch = Right$(text, 1)
    If ch = ")" Or ch = Chr$(34) Then
        EndsWithOperand = True
        Exit Function
    End If
    If Not IsWordChar(ch) Then Exit Function
    k = Len(text)
    While k > 0 AndAlso IsWordChar(Mid$(text, k, 1))
        k = k - 1
    Wend
    w = UCase$(Mid$(text, k + 1))
    If w = "AND" Or w = "OR" Or w = "NOT" Or w = "XOR" Or w = "MOD" Or w = "EQV" Or w = "IMP" Then Exit Function
    EndsWithOperand = True
End Function

Function StartsWithOperator (text As String)
    ' True if text starts with an operator or a closing/joining symbol
    Dim As String ch, u
    ch = Left$(text, 1)
    StartsWithOperator = True
    If InStr("+-*/\^=<>),", ch) > 0 Then Exit Function
    u = UCase$(text)
    If StatementWordAt(u, 1, "AND") Or StatementWordAt(u, 1, "OR") Or StatementWordAt(u, 1, "XOR") Or _
       StatementWordAt(u, 1, "MOD") Or StatementWordAt(u, 1, "EQV") Or StatementWordAt(u, 1, "IMP") Then Exit Function
    StartsWithOperator = False
End Function

Function ConvertPrint$ (m As Method, args As String, lineNumber As Integer)
    Dim fh As String
    Dim pcount As Integer
    Dim startIdx As Integer
    Dim parts(0) As String
    pcount = PrintSplit(args, parts())
    startIdx = 1

    m.jsname = "QB.sub_Print"
    If pcount > 0 Then
        If String.StartsWith(String.Trim(parts(1)), "#") Then
            fh = String.Replace(String.Trim(parts(1)), "#", "")
            m.jsname = "QB.sub_PrintToFile"
            startIdx = 3
            If String.Trim(parts(2)) <> "," Then
                AddWarning lineNumber, "Syntax error, missing expected ','"
                startIdx = 2
            End If
        End If
    End If

    Dim js As String
    js = CallMethod(m) + "("

    If fh <> "" Then
        js = js + fh + ", "
    End If

    js = js + "["
    Dim As Integer i, usingMode
    For i = startIdx To pcount
        If i > startIdx AndAlso Not usingMode Then js = js + ","

        If UCase$(parts(i)) = "USING" Then
            usingMode = True
            js = js + " QB.formatUsing("
            Continue
        End If

        If parts(i) = "," Then
            If usingMode Then 
                If i = UBound(parts) Then
                    usingMode = False
                    js = js + "), QB.COLUMN_ADVANCE, QB.PREVENT_NEWLINE"
                Else
                    js = js + ","
                End If 
            Else 
                js = js + "QB.COLUMN_ADVANCE"
            End If

        ElseIf parts(i) = ";" Then
            If usingMode Then 
                If i = UBound(parts) Then
                    usingMode = False
                    js = js + "), QB.PREVENT_NEWLINE"
                Else
                    js = js + ","
                End If 
            Else 
                js = js + "QB.PREVENT_NEWLINE"
            End If

        ElseIf qbNames AndAlso Not usingMode Then
            ' qbjs+: SPC(n), TAB(n), and items written next to each other ("a"b$)
            js = js + ConvertPrintItems(parts(i), lineNumber)
        ElseIf qbNames AndAlso Not usingMode Then
            ' qbjs+: SPC(n), TAB(n), and items written next to each other ("a"b$)
            js = js + ConvertPrintItems(parts(i), lineNumber)
        Else
            js = js + ConvertExpression(parts(i), lineNumber)
        End If
    Next i
    If usingMode Then js = js + ")"

    ConvertPrint = js + "]);"
End Function

Function ConvertWrite$ (m As Method, args As String, lineNumber As Integer)
    Dim fh As String
    Dim pcount As Integer
    Dim startIdx As Integer
    Dim parts(0) As String
    pcount = ListSplit(args, parts())
    startIdx = 1

    m.jsname = "QB.sub_Write"
    If pcount > 0 Then
        If String.StartsWith(String.Trim(parts(1)), "#") Then
            fh = String.Replace(String.Trim(parts(1)), "#", "")
            m.jsname = "QB.sub_WriteToFile"
            startIdx = 2
        End If
    End If

    Dim js As String
    js = CallMethod(m) + "("

    If fh <> "" Then
        js = js + fh + ", "
    End If

    js = js + "["
    Dim i As Integer
    For i = startIdx To pcount
        If i > startIdx Then js = js + ","

        Dim t As String
        t = "UNKNOWN"
        Dim v As Variable
        Dim isVar As Integer
        isVar = FindVariable(parts(i), v, False)
        If isVar Then
            t = v.type
        ElseIf String.StartsWith(parts(i), Chr$(34)) Then
            t = "STRING"
        End If

        If qbNames Then
            ' qbjs+: the value of every item is passed (upstream passed the JavaScript text of
            ' anything but a variable, so WRITE #1, -2.5 wrote "- 2.5" and x + 1 wrote " x + 1")
            js = js + "{ qb:1, type:'" + t + "', value:" + String.Trim(ConvertExpression(parts(i), lineNumber)) + "}"
        ElseIf isVar Then
            js = js + "{ type:'" + t + "', value:" + String.Trim(ConvertExpression(parts(i), lineNumber)) + "}"
        Else
            js = js + "{ type:'" + t + "', value:'" + String.Replace(String.Trim(ConvertExpression(parts(i), lineNumber)), "'", "\'") + "'}"
        End If
    Next i

    ConvertWrite = js + "]);"
End Function

Function ConvertPrintString$ (args As String, lineNumber As Integer)
    Dim firstParam As String
    Dim theRest As String
    Dim idx As Integer

    idx = FindParamChar(args, ",")
    If idx = -1 Then
        firstParam = args
        theRest = ""
    Else
        firstParam = Left$(args, idx - 1)
        theRest = Right$(args, Len(args) - idx)
    End If

    idx = InStr(firstParam, "(")
    firstParam = Right$(firstParam, Len(firstParam) - idx)
    idx = _InStrRev(firstParam, ")")
    firstParam = Left$(firstParam, idx - 1)

    ConvertPrintString = ConvertExpression(firstParam, lineNumber) + ", " + ConvertExpression(theRest, lineNumber)
End Function

Function ConvertFileLineInput$ (m As Method, args As String, lineNumber As Integer)
    Dim js As String
    Dim fh As String
    Dim vname As String
    Dim retvar As String
    Dim pcount As Integer
    ReDim parts(0) As String

    pcount = ListSplit(args, parts())
    If pcount <> 2 Then
        AddWarning lineNumber, "Syntax error"
        ConvertFileLineInput = ""
        Exit Function
    End If

    fh = String.Replace(String.Trim(parts(1)), "#", "")
    retvar = String.Trim(parts(2))

    vname = GenJSVar
    js = "var " + vname + " = new Array(1); "
    js = js + CallMethod(m) + "(" + fh + ", " + vname + "); "
    js = js + ConvertExpression(retvar, lineNumber) + " = " + AssignValue(retvar, vname + "[0]", lineNumber) + "; " ' qbjs+

    ConvertFileLineInput = js
End Function

Function ConvertInput$ (m As Method, args As String, lineNumber As Integer)
    Dim js As String
    Dim vname As String
    Dim pcount As Integer
    ReDim parts(0) As String
    ReDim vars(0) As String
    Dim varIndex As Integer: varIndex = 1
    Dim preventNewline As String: preventNewline = "false"
    Dim addQuestionPrompt As String: addQuestionPrompt = "false"
    Dim promptStr As String: promptStr = "undefined"
    Dim vcount As Integer

    Dim p As String
    pcount = PrintSplit(args, parts())
    Dim i As Integer
    For i = 1 To pcount
        p = String.Trim(parts(i))
        If p = ";" Then
            If i = 1 Then
                preventNewline = "true"
            Else
                addQuestionPrompt = "true"
            End If
        ElseIf String.StartsWith(p, Chr$(34)) Then
            promptStr = p
        ElseIf p <> "," Then
            vcount = UBound(vars) + 1
            ReDim _Preserve As String vars(vcount)
            vars(vcount) = p
        End If
    Next i

    vname = GenJSVar
    js = "var " + vname + " = new Array(" + Str$(UBound(vars)) + "); "
    js = js + CallMethod(m) + "(" + vname + ", " + preventNewline + ", " + addQuestionPrompt + ", " + promptStr + "); "
    For i = 1 To UBound(vars)
        ' Convert to appropriate variable type on assignment
        Dim vartype As String
        vartype = GetVarType(vars(i))
        If vartype = "_BIT" Or vartype = "_BYTE" Or vartype = "INTEGER" Or vartype = "LONG" Or vartype = "_INTEGER64" Or vartype = "_OFFSET" Or _
           vartype = "_UNSIGNED _BIT" Or vartype = "_UNSIGNED _BYTE" Or vartype = "_UNSIGNED INTEGER" Or vartype = "_UNSIGNED LONG" Or vartype = "_UNSIGNED _INTEGER64" Or vartype = "_UNSIGNED _OFFSET" Then
            js = js + ConvertExpression(vars(i), lineNumber) + " = QB.toInteger(" + vname + "[" + Str$(i - 1) + "]); "
        ElseIf vartype = "SINGLE" Or vartype = "DOUBLE" Or vartype = "_FLOAT" Then
            js = js + ConvertExpression(vars(i), lineNumber) + " = QB.toFloat(" + vname + "[" + Str$(i - 1) + "]); "
        Else
            js = js + ConvertExpression(vars(i), lineNumber) + " = " + AssignValue(vars(i), vname + "[" + Str$(i - 1) + "]", lineNumber) + "; " ' qbjs+
        End If
        'End If
    Next i
    ConvertInput = js
End Function

Function ConvertFileInput$ (m As Method, args As String, lineNumber As Integer)
    Dim js As String
    Dim fh As String
    Dim vname As String
    Dim retvar As String
    Dim pcount As Integer
    ReDim parts(0) As String

    pcount = ListSplit(args, parts())
    If pcount < 2 Then
        AddWarning lineNumber, "Syntax error"
        ConvertFileInput = ""
        Exit Function
    End If

    fh = String.Replace(String.Trim(parts(1)), "#", "")
    retvar = String.Trim(parts(2))

    vname = GenJSVar
    js = "var " + vname + " = new Array(" + Str$(UBound(parts) - 1) + "); "

    Dim i As Integer
    If qbNames Then
        ' qbjs+: QBasic INPUT #. The runtime reads the values as a stream, numbers and
        ' strings by QBasic's rules, so it is told which variables are numbers (S, I, N; U =
        ' unknown), and QB.readValue converts each value to its variable's type.
        Dim As String ikinds, itargets, ikind
        ikinds = ""
        itargets = ""
        For i = 2 To UBound(parts)
            Dim itarget As String
            itarget = ConvertExpression(parts(i), lineNumber) ' (registers an implicit variable first)
            ikind = ReadKind(GetVarType(parts(i)))
            If ikind = "" Then ikind = "U"
            ikinds = ikinds + ikind
            itargets = itargets + itarget + " = " + AssignValue(parts(i), "QB.readValue(" + vname + "[" + Str$(i - 2) + "], '" + ikind + "')", lineNumber) + "; "
        Next i
        js = js + CallMethod(m) + "(" + fh + ", " + vname + ", '" + ikinds + "'); " + itargets
        ConvertFileInput = js
        Exit Function
    End If
    js = js + CallMethod(m) + "(" + fh + ", " + vname + "); "

    For i = 2 To UBound(parts)
        ' Convert to appropriate variable type on assignment
        Dim vartype As String
        vartype = GetVarType(parts(i))
        If vartype = "_BIT" Or vartype = "_BYTE" Or vartype = "INTEGER" Or vartype = "LONG" Or vartype = "_INTEGER64" Or vartype = "_OFFSET" Or _
           vartype = "_UNSIGNED _BIT" Or vartype = "_UNSIGNED _BYTE" Or vartype = "_UNSIGNED INTEGER" Or vartype = "_UNSIGNED LONG" Or vartype = "_UNSIGNED _INTEGER64" Or vartype = "_UNSIGNED _OFFSET" Then
            js = js + ConvertExpression(parts(i), lineNumber) + " = QB.toInteger(" + vname + "[" + Str$(i - 2) + "]); "
        ElseIf vartype = "SINGLE" Or vartype = "DOUBLE" Or vartype = "_FLOAT" Then
            js = js + ConvertExpression(parts(i), lineNumber) + " = QB.toFloat(" + vname + "[" + Str$(i - 2) + "]); "
        Else
            js = js + ConvertExpression(parts(i), lineNumber) + " = " + AssignValue(parts(i), vname + "[" + Str$(i - 2) + "]", lineNumber) + "; " ' qbjs+
        End If
    Next i

    ConvertFileInput = js
End Function


Function GetVarType$ (vname As String)
    Dim vartype As String
    vartype = "UNKNOWN"

    ReDim parts(0) As String
    Dim pcount As Integer
    Dim found As Integer
    Dim v As Variable
    Dim pidx As Integer
    pcount = Split(vname, ".", parts())
    If pcount = 1 Or Not IsMemberRef(vname) Then
        pidx = InStr(vname, "(")
        If pidx Then vname = Left$(vname, pidx - 1)
        found = FindVariable(vname, v, False)
        If Not found Then found = FindVariable(vname, v, True)
        If found Then
            vartype = v.type
        End If
    Else
        vname = parts(1)
        pidx = InStr(vname, "(")
        If pidx Then vname = Left$(vname, pidx - 1)
        found = FindVariable(vname, v, False)
        If Not found Then found = FindVariable(vname, v, True)

        If found Then
            Dim typeId As Integer
            typeId = FindTypeId(v.type)

            Dim i As Integer
            Dim j As Integer
            For i = 2 To pcount

                For j = 1 To UBound(typeVars)
                    If typeVars(j).typeId = typeId And typeVars(j).name = parts(i) Then
                        vartype = typeVars(j).type
                        typeId = FindTypeId(vartype)
                    End If
                Next j

            Next i
        End If
    End If


    GetVarType = vartype
End Function

Function ConvertSwap$ (m As Method, args As String, lineNumber As Integer)
    Dim js As String
    Dim swapArray As String: swapArray = GenJSVar
    Dim swapArgs(0) As String
    Dim swapCount As Integer
    swapCount = ListSplit(args, swapArgs())
    Dim var1 As String
    Dim var2 As String
    var1 = ConvertExpression(swapArgs(1), lineNumber)
    var2 = ConvertExpression(swapArgs(2), lineNumber)
    js = "var " + swapArray + " = [" + var1 + "," + var2 + "]; "
    js = js + CallMethod(m) + "(" + swapArray + "); "
    js = js + var1 + " = " + swapArray + "[0]; "
    js = js + var2 + " = " + swapArray + "[1];"
    ConvertSwap = js
End Function

Function GenJSVar$
    GenJSVar = "___v" + GenJSName
End Function

Function GenJSLabel$
    GenJSLabel = "___l" + GenJSName
End Function

Function GenJSName$
    GenJSName$ = String.Trim(Str$(_Round(Rnd * 10000000)))
End Function

Function FindParamChar (s As String, ch As String)
    Dim idx As Integer
    idx = -1

    Dim c As String
    Dim quote As Integer
    Dim paren As Integer
    Dim i As Integer
    For i = 1 To Len(s)
        c = Mid$(s, i, 1)
        If c = Chr$(34) Then
            quote = Not quote
        ElseIf Not quote And c = "(" Then
            paren = paren + 1
        ElseIf Not quote And c = ")" Then
            paren = paren - 1
        ElseIf Not quote And paren = 0 And c = ch Then
            idx = i
            Exit For
        End If
    Next i

    FindParamChar = idx
End Function

Sub DeclareTypeVar (parts() As String, typeId As Integer, lineNumber As Integer)

    Dim vname As String
    Dim vtype As String: vtype = ""
    Dim vtypeIndex As Integer: vtypeIndex = 4
    Dim isGlobal As Integer: isGlobal = False
    Dim isArray As Integer: isArray = False
    Dim isStatic As Integer: isStatic = False
    Dim arraySize As String
    Dim pstart As Integer
    Dim bvar As Variable
    Dim varnames(0) As String
    Dim vnamecount As Integer
    Dim findVar As Variable
    Dim asIdx As Integer
    asIdx = 0
    bvar.typeId = typeId


    Dim i As Integer
    For i = 1 To UBound(parts)
        If UCase$(parts(i)) = "AS" Then asIdx = i
    Next i

    If asIdx = 1 Then

        ' Handle Dim As syntax
        bvar.type = UCase$(parts(asIdx + 1))
        Dim nextIdx As Integer
        nextIdx = asIdx + 2
        If bvar.type = "_UNSIGNED" Or bvar.type = "UNSIGNED" Then
            bvar.type = NormalizeType("_UNSIGNED " + UCase$(parts(asIdx + 2)))
            nextIdx = asIdx + 3
        End If
        bvar.fixedLen = ""
        If nextIdx < UBound(parts) Then
            If parts(nextIdx) = "*" Then
                bvar.fixedLen = parts(nextIdx + 1)
                nextIdx = nextIdx + 2
                ' SLSplit leaves an empty token after an operator followed by a space
                If bvar.fixedLen = "" AndAlso nextIdx <= UBound(parts) Then
                    bvar.fixedLen = parts(nextIdx)
                    nextIdx = nextIdx + 1
                End If
            End If
        End If

        vnamecount = ListSplit(Join(parts(), nextIdx, -1, " "), varnames())
        For i = 1 To vnamecount
            vname = String.Trim(varnames(i))
            pstart = InStr(vname, "(")
            If pstart > 0 Then
                bvar.isArray = True
                bvar.dims = String.Trim(Mid$(vname, pstart + 1, Len(vname) - pstart - 1)) ' qbjs+: fixed-size array field
                bvar.name = RemoveSuffix(String.Trim(Left$(vname, pstart - 1)))
                If bvar.dims = "" Then AddError lineNumber, "An array in a TYPE needs its size, as in " + bvar.name + "(10)"
            Else
                bvar.isArray = False
                bvar.dims = ""
                bvar.name = vname
            End If
            AddVariable bvar, typeVars()
        Next i

    Else
        'Handle traditional syntax
        ' qbjs+: the name may be a fixed-size array, a(5) or a(1 TO 5, 3), so the AS is looked for
        If asIdx < 2 Then
            AddError lineNumber, "Expected: name AS type"
            Exit Sub
        End If
        Dim fname As String
        fname = String.Trim(Join(parts(), 1, asIdx - 1, " "))
        pstart = InStr(fname, "(")
        If pstart > 1 AndAlso Right$(fname, 1) = ")" Then
            bvar.isArray = True
            bvar.dims = String.Trim(Mid$(fname, pstart + 1, Len(fname) - pstart - 1))
            bvar.name = String.Trim(Left$(fname, pstart - 1))
            If bvar.dims = "" Then AddError lineNumber, "An array in a TYPE needs its size, as in " + bvar.name + "(10)"
        Else
            bvar.isArray = False
            bvar.dims = ""
            bvar.name = fname
        End If
        bvar.type = UCase$(parts(asIdx + 1))
        If bvar.type = "_UNSIGNED" Or bvar.type = "UNSIGNED" Then bvar.type = NormalizeType("_UNSIGNED " + UCase$(parts(asIdx + 2)))
        bvar.fixedLen = ""
        If UBound(parts) >= asIdx + 3 Then
            If parts(asIdx + 2) = "*" Then bvar.fixedLen = parts(asIdx + 3)
            If bvar.fixedLen = "" AndAlso parts(asIdx + 2) = "*" AndAlso UBound(parts) >= asIdx + 4 Then bvar.fixedLen = parts(asIdx + 4)
        End If
        AddVariable bvar, typeVars()
    End If

End Sub

Function DeclareVar$ (parts() As String, lineNumber As Integer)

    Dim vname As String
    Dim vtype As String: vtype = ""
    Dim vtypeIndex As Integer: vtypeIndex = 4
    Dim isGlobal As Integer: isGlobal = False
    Dim isShared As Integer: isShared = False
    Dim isArray As Integer: isArray = False
    Dim isStatic As Integer: isStatic = False
    Dim isCommon As Integer: isCommon = False
    Dim arraySize As String
    Dim pstart As Integer
    Dim bvar As Variable
    Dim varnames(0) As String
    Dim vnamecount As Integer
    Dim findVar As Variable
    Dim asIdx As Integer
    asIdx = 0
    Dim js As String: js = ""
    Dim bPreserve As String: bPreserve = "false"

    If UCase$(parts(1)) = "STATIC" Then
        If currentMethod = "" Then
            AddWarning lineNumber, "STATIC must be used within a SUB/FUNCTION"
            DeclareVar = ""
            Exit Function
        Else
            isStatic = True
        End If
    ElseIf UCase$(parts(1)) = "SHARED" Then
        If currentMethod = "" Then
            AddWarning lineNumber, "SHARED must be used within a SUB/FUNCTION"
            DeclareVar = ""
            Exit Function
        Else
            isShared = True
        End If
    ElseIf UCase$(parts(1)) = "COMMON" Then
        ' qbjs+: COMMON [SHARED] variables are shared by the program and its modules
        If currentMethod <> "" Then
            AddError lineNumber, "COMMON must be outside a SUB/FUNCTION"
            DeclareVar = ""
            Exit Function
        End If
        isCommon = True
        Dim cfirst As String
        cfirst = ""
        If UBound(parts) > 1 Then cfirst = UCase$(parts(2))
        If cfirst = "SHARED" AndAlso UBound(parts) > 2 Then cfirst = UCase$(parts(3))
        If Left$(cfirst, 1) = "/" Then
            AddError lineNumber, "Named COMMON blocks (COMMON /name/) are not supported"
            DeclareVar = ""
            Exit Function
        End If
    End If

    Dim i As Integer
    For i = 1 To UBound(parts)
        If UCase$(parts(i)) = "AS" Then asIdx = i
        If UCase$(parts(i)) = "_PRESERVE" Or UCase$(parts(i)) = "PRESERVE" Then bPreserve = "true"
        If UCase$(parts(i)) = "SHARED" Then isGlobal = True
    Next i


    If asIdx = 2 Or _
       (asIdx = 3 And (isGlobal Or bPreserve = "true") And Not isShared) Or _
       (asIdx = 4 And isGlobal And bPreserve = "true") Then

        ' Handle Dim As syntax
        bvar.type = UCase$(parts(asIdx + 1))
        Dim nextIdx As Integer
        nextIdx = asIdx + 2
        If bvar.type = "_UNSIGNED" Or bvar.type = "UNSIGNED" Then
            bvar.type = bvar.type + " " + UCase$(parts(asIdx + 2))
            nextIdx = asIdx + 3
        End If
        bvar.typeId = FindTypeId(bvar.type)
        bvar.fixedLen = ""
        If nextIdx < UBound(parts) Then
            If parts(nextIdx) = "*" Then
                bvar.fixedLen = parts(nextIdx + 1)
                nextIdx = nextIdx + 2
                ' SLSplit leaves an empty token after an operator followed by a space
                If bvar.fixedLen = "" AndAlso nextIdx <= UBound(parts) Then
                    bvar.fixedLen = parts(nextIdx)
                    nextIdx = nextIdx + 1
                End If
            End If
        End If

        vnamecount = ListSplit(Join(parts(), nextIdx, -1, " "), varnames())
        For i = 1 To vnamecount
            vname = String.Trim(varnames(i))
            bvar.suffixed = False ' qbjs+: DIM AS type name: a plain name
            pstart = InStr(vname, "(")
            If pstart > 0 Then
                bvar.isArray = True
                arraySize = Mid$(vname, pstart + 1, Len(vname) - pstart - 1)
                bvar.name = RemoveSuffix(Left$(vname, pstart - 1))
            Else
                bvar.isArray = False
                arraySize = ""
                bvar.name = vname
            End If

            js = RegisterVar(bvar, js, isGlobal, isStatic, bPreserve, arraySize, lineNumber, isCommon)
        Next i


    Else
        'Handle traditional syntax
        Dim vpartcount As Integer
        Dim vparts(0) As String
        nextIdx = 0
        For i = 1 To UBound(parts)
            Dim p As String
            p = UCase$(parts(i))
            If p = "DIM" Or p = "REDIM" Or p = "SHARED" Or p = "_PRESERVE" Or p = "PRESERVE" Or p = "STATIC" Or p = "COMMON" Then
                nextIdx = i + 1
            End If
        Next i

        vnamecount = ListSplit(Join(parts(), nextIdx, -1, " "), varnames())
        For i = 1 To vnamecount

            vpartcount = SLSplit2(varnames(i), vparts())
            bvar.fixedLen = ""
            If vpartcount = 5 Or vpartcount = 6 Then
                If vparts(4) = "*" Then
                    bvar.fixedLen = vparts(5)
                    If bvar.fixedLen = "" AndAlso vpartcount = 6 Then bvar.fixedLen = vparts(6)
                    vpartcount = 3
                End If
            End If
            ' qbjs+: DIM k$ / DIM a$(10) are suffixed names; DIM k AS STRING is a plain one.
            ' The type comes from the name without its dimensions (upstream read it from
            ' "a$(10)", which gave SINGLE).
            Dim vbase As String
            vbase = vparts(1)
            If qbNames AndAlso InStr(vbase, "(") > 0 Then vbase = Left$(vbase, InStr(vbase, "(") - 1)
            bvar.suffixed = False
            If vpartcount = 1 Then
                bvar.type = DataTypeFromName(vbase)
                If qbNames Then bvar.suffixed = (RemoveSuffix(vbase) <> String.Trim(vbase))
            ElseIf vpartcount = 3 Then
                bvar.type = UCase$(vparts(3))
            ElseIf vpartcount = 4 Then
                bvar.type = UCase$(Join(vparts(), 3, -1, " "))
            Else
                ' Log error?
                AddError lineNumber, "Syntax Error"
            End If
            bvar.name = RemoveSuffix(vparts(1))
            bvar.typeId = FindTypeId(bvar.type)


            pstart = InStr(bvar.name, "(")
            If pstart > 0 Then
                bvar.isArray = True
                arraySize = Mid$(bvar.name, pstart + 1, Len(bvar.name) - pstart - 1)
                bvar.name = RemoveSuffix(Left$(bvar.name, pstart - 1))
            Else
                bvar.isArray = False
                arraySize = ""
            End If

            js = RegisterVar(bvar, js, isGlobal, isStatic, bPreserve, arraySize, lineNumber, isCommon)
        Next i
    End If

    If isStatic Then
        jsLines(staticVarLine).text = jsLines(staticVarLine).text + js
        DeclareVar = "/* static variable(s): " + Join(parts(), 1, -1, " ") + " */"
    ElseIf isShared Then
        DeclareVar = "/* shared variable(s): " + Join(parts(), 1, -1, " ") + " */"
    Else
        DeclareVar = js
    End If
End Function

Function RegisterVar$ (bvar As Variable, js As String, isGlobal As Integer, isStatic As Integer, bPreserve As String, arraySize As String, lineNumber As Integer, isCommon As Integer)
    Dim findVar As Variable
    Dim varExists As Integer

    bvar.type = NormalizeType(bvar.type)
    If isCommon Then
        RegisterVar = RegisterCommonVar(bvar, js, isGlobal, arraySize, lineNumber)
        Exit Function
    End If
    varExists = FindVariable(SpelledName(bvar), findVar, bvar.isArray)
    If varExists AndAlso IsCommonJSName(findVar.jsname) AndAlso Not isStatic Then
        ' qbjs+: DIM or REDIM of a COMMON array sizes the shared array; anything else would
        ' make a second variable of the same name
        If Not bvar.isArray Then
            AddError lineNumber, "Duplicate definition: " + bvar.name + " is a COMMON variable"
            RegisterVar = js
            Exit Function
        End If
        bvar.jsname = findVar.jsname
    ElseIf qbNames AndAlso varExists AndAlso Not isStatic Then
        bvar.jsname = findVar.jsname ' the same variable again (REDIM, SHARED): same name
    Else
        bvar.jsname = NewVarJSName(bvar)
        If isStatic Then
            bvar.jsname = "$" + currentMethod + "__" + bvar.jsname
        End If
    End If

    If isGlobal Then
        AddVariable bvar, globalVars()
    Else
        AddVariable bvar, localVars()
    End If

    If Not bvar.isArray Then
        Dim v As String: v = "var "
        If isGlobal Then
            If Not varExists Then
                jsLines(sharedVarLine).text = jsLines(sharedVarLine).text + "var " + bvar.jsname + " = " + InitVarValue(bvar, lineNumber) + "; "
            End If
            v = ""
        End If
     
        js = js + v + bvar.jsname + " = " + InitVarValue(bvar, lineNumber) + "; "
        ' If this is a FUNCTION or SUB type we also need to make sure this method name is registered in the current scope
        If bvar.type = "SUB" Or bvar.type = "FUNCTION" Then
            Dim m As Method
            If FindMethod(bvar.name, m, bvar.type, False) < 1 Then
                m.name = bvar.name
                m.type = bvar.type
                If isGlobal Then
                    m.dynamic = True
                    AddMethod m, "", True
                Else
                    AddLocalMethod m
                End If
            End If
        End If
    Else
        If isGlobal And Not varExists Then
            jsLines(sharedVarLine).text = jsLines(sharedVarLine).text + "var " + bvar.jsname + " = QB.initArray([0], " + InitVarValue(bvar, lineNumber) + "); "
            varExists = True
        End If

        If varExists Then
            js = js + "QB.resizeArray(" + bvar.jsname + ", [" + FormatArraySize(arraySize, lineNumber) + "], " + InitVarValue(bvar, lineNumber) + ", " + bPreserve + "); "
        Else
            js = js + "var " + bvar.jsname + " = QB.initArray([" + FormatArraySize(arraySize, lineNumber) + "], " + InitVarValue(bvar, lineNumber) + "); "
        End If
    End If

    If PrintDataTypes Then js = js + " /* " + bvar.type + " */ "

    RegisterVar = js
End Function

' qbjs+: COMMON [SHARED] declares a variable kept in __qbjs_common, one object shared by the
' program and every module it imports, so they all see the same value. Variables are matched
' by name (without a suffix, case ignored), not by position as in QBasic, and must have the
' same type everywhere. Each declaration sets the starting value only if no module has yet, so
' importing a module doesn't reset it. COMMON SHARED is also seen in SUBs and FUNCTIONs.
Function RegisterCommonVar$ (bvar As Variable, js As String, isGlobal As Integer, arraySize As String, lineNumber As Integer)
    Dim key As String
    key = UCase$(VarJSName(RemoveSuffix(bvar.name)))
    Dim where As String
    where = "the main program"
    If lines(lineNumber).module <> undefined Then where = lines(lineNumber).module.path
    where = where + ", line " + String.Trim(Str$(lines(lineNumber).line))

    Dim As Integer i, found
    found = False
    For i = 1 To UBound(commonVars)
        If commonVars(i).key = key Then
            found = True
            If commonVars(i).type <> bvar.type Or commonVars(i).isArray <> bvar.isArray Then
                AddError lineNumber, "COMMON " + bvar.name + " is " + CommonDesc(bvar.type, bvar.isArray) + " here but " + _
                    CommonDesc(commonVars(i).type, commonVars(i).isArray) + " in " + commonVars(i).where
            End If
        End If
    Next i
    If Not found Then
        Dim cv As CommonVar
        cv.key = key
        cv.type = bvar.type
        cv.isArray = bvar.isArray
        cv.where = where
        i = UBound(commonVars) + 1
        ReDim _Preserve As CommonVar commonVars(i)
        commonVars(i) = cv
    End If
    ' the store is declared once, at the start of the first line, so that the modules'
    ' functions and the program all see it (and the lines keep their numbers)
    If UBound(commonVars) = 1 AndAlso Not found Then jsLines(1).text = "var __qbjs_common = {}; " + jsLines(1).text

    bvar.jsname = "__qbjs_common." + key
    If isGlobal Then
        AddVariable bvar, globalVars()
    Else
        AddVariable bvar, localVars()
    End If

    Dim initValue As String
    If bvar.isArray Then
        If arraySize = "" Then
            initValue = "QB.initArray([0], " + InitVarValue(bvar, lineNumber) + ")"
        Else
            initValue = "QB.initArray([" + FormatArraySize(arraySize, lineNumber) + "], " + InitVarValue(bvar, lineNumber) + ")"
        End If
    Else
        initValue = InitVarValue(bvar, lineNumber)
    End If
    jsLines(sharedVarLine).text = jsLines(sharedVarLine).text + "if (!(" + JSStringLiteral(key) + " in __qbjs_common)) { " + bvar.jsname + " = " + initValue + "; } "
    RegisterCommonVar = js + "/* COMMON " + bvar.name + " */ "
End Function

Function CommonDesc$ (vtype As String, isArray As Integer)
    If isArray Then CommonDesc = "an array of " + vtype Else CommonDesc = vtype
End Function

Function IsCommonJSName (jsname As String)
    IsCommonJSName = (Left$(jsname, 14) = "__qbjs_common.")
End Function

' A member reference (p.x, p.scores) as JavaScript. It is written as typed, except that a
' COMMON variable's name becomes its place in __qbjs_common (__qbjs_common.P.x).
Function MemberRefJS$ (ref As String)
    Dim As Integer didx, neg
    Dim As String r, prefix
    Dim v As Variable
    MemberRefJS = ref
    r = ref
    neg = (Left$(r, 1) = "-")
    If neg Then r = Mid$(r, 2)
    didx = InStr(r, ".")
    If didx < 2 Then Exit Function
    prefix = Left$(r, didx - 1)
    If InStr(prefix, "(") Then Exit Function ' an array element's field: see QB.arrayValue
    If FindVariable(prefix, v, False) AndAlso IsCommonJSName(v.jsname) Then
        r = v.jsname + Mid$(r, didx)
        If neg Then r = "-" + r
        MemberRefJS = r
    End If
End Function

Sub RegisterImplicitVar (varname As String, dataType As String, arraySize As String, lineNumber As Integer)
    Dim ivar As Variable
    ivar.name = RemoveSuffix(varname)
    ivar.suffixed = (RemoveSuffix(varname) <> String.Trim(varname)) ' qbjs+
    ivar.type = dataType
    If arraySize <> "" Then ivar.isArray = True
    jsLines(implicitVarLine).text = jsLines(implicitVarLine).text + RegisterVar(ivar, "", False, False, "", arraySize, lineNumber, False)
End Sub

Function FormatArraySize$ (sizeString As String, lineNumber As Integer)
    Dim sizeParams As String: sizeParams = ""
    ReDim parts(0) As String
    Dim pcount As Integer
    pcount = ListSplit(sizeString, parts())
    Dim i As Integer
    For i = 1 To pcount
        ReDim subparts(0) As String
        Dim scount As Integer
        scount = SLSplit2(parts(i), subparts())

        If i > 1 Then sizeParams = sizeParams + ","

        Dim As Integer j, toIndex
        toIndex = 0
        For j = 0 To scount
            If "TO" = UCase$(subparts(j)) Then
                toIndex = j
                Exit For
            End If
        Next j

        If toIndex = 0 Then
            sizeParams = sizeParams + "{l:0,u:" + ConvertExpression(parts(i), lineNumber) + "}"
        Else
            ' This must be the "x To y" format
            Dim As String lb, ub
            lb = ConvertExpression(Join(subparts(), 1, toIndex - 1, " "), lineNumber)
            ub = ConvertExpression(Join(subparts(), toIndex + 1, -1, " "), lineNumber)
            sizeParams = sizeParams + "{l:" + lb + ",u:" + ub + "}"
        End If
    Next i
    FormatArraySize = sizeParams
End Function

Function InitTypeValue$ (vtype As String, lineNumber As Integer)
    Dim value As String
    If vtype = "STRING" Then
        value = "''"
    ElseIf vtype = "OBJECT" Then
        value = "{}"
    ElseIf vtype = "_BIT" Or vtype = "_UNSIGNED _BIT" Or vtype = "_BYTE" Or vtype = "_UNSIGNED _BYTE" Or _
           vtype = "INTEGER" Or vtype = "_UNSIGNED INTEGER" Or vtype = "LONG" Or vtype = "_UNSIGNED LONG" Or _
           vtype = "_INTEGER64" Or vtype = "_UNSIGNED INTEGER64" Or _
           vtype = "SINGLE" Or vtype = "DOUBLE" Or vtype = "_FLOAT" Or _
           vtype = "_OFFSET" Or vtype = "_UNSIGNED _OFFSET" Then
        value = "0"
    ElseIf vtype = "FUNCTION" Or vtype = "SUB" Then
        value = "function() { return 0; }"
    Else ' Custom Type
        Dim typeId As Integer
        typeId = FindTypeId(vtype)
        If typeId = -1 Then
            AddError lineNumber, "Unknown type: " + vtype
            value = "''"
        Else
            value = "{"
            Dim i As Integer
            For i = 1 To UBound(typeVars)
                If typeId = typeVars(i).typeId Then
                    value = value + typeVars(i).name + ":" + InitFieldValue(typeVars(i), lineNumber) + "," ' qbjs+: STRING * n and array fields
                End If
            Next i
            value = Left$(value, Len(value) - 1) + "}"
        End If
    End If

    InitTypeValue = value
End Function

Function FindTypeId (typeName As String)
    Dim id As Integer
    id = -1
    Dim i As Integer
    For i = 1 To UBound(types)
        If types(i).name = typeName Then
            id = i
            Exit For
        End If
    Next i
    FindTypeId = id
End Function

Function ConvertExpression$ (ex As String, lineNumber As Integer)
    Dim c As String
    Dim js As String: js = ""
    Dim As Integer refStart, refEnd ' qbjs+: where the last array reference is in js (see memberRef)
    Dim word As String: word = ""
    Dim bvar As Variable
    Dim m As Method
    Dim intdiv As Integer

    Dim stringLiteral As Integer
    Dim i As Integer: i = 1
    While i <= Len(ex)
        c = Mid$(ex, i, 1)

        If c = Chr$(34) Then
            js = js + c
            stringLiteral = Not stringLiteral

        ElseIf stringLiteral Then
            js = js + c

        Else
            If c = " " Or c = "," Or i = Len(ex) Then ' isOperator Or i = Len(ex) Then
                If i = Len(ex) Then word = word + c
                Dim uword As String: uword = UCase$(String.Trim(word))
                If uword = "NOT" Then
                    js = js + "~"
                ElseIf uword = "NEGATE" Or uword = "_NEGATE" Then
                    js = js + "!"
                ElseIf uword = "AND" Then
                    js = js + " & "
                ElseIf uword = "OR" Then
                    js = js + " | "
                ElseIf uword = "ANDALSO" Or uword = "_ANDALSO" Then
                    js = js + " && "
                ElseIf uword = "ORELSE" Or uword = "_ORELSE" Then
                    js = js + " || "
                ElseIf uword = "MOD" Then
                    js = js + " % "
                ElseIf uword = "XOR" Then
                    js = js + " ^ "
                ElseIf uword = "EQV" Then
                    js = js + " === "
                    AddWarning lineNumber, "EQV bitwise operator is unsupported, replaced with boolean equivalence '==='"
                ElseIf uword = "IMP" Then
                    js = js + " | "
                    AddError lineNumber, "IMP operator is unsupported"
                ElseIf uword = "=" Then
                    js = js + " == "
                ElseIf uword = "<>" Then
                    js = js + " != "
                ElseIf uword = "^" Then
                    js = js + " ** "
                ElseIf uword = "\" Then
                    js = js + " \ " ' mark this expression as containing an integer division
                    intdiv = True ' we'll handle the necessary adjustments at the end of the loop

                ElseIf String.StartsWith(uword, "&H") Or String.StartsWith(uword, "&O") Or String.StartsWith(uword, "&B") Then
                    js = js + " QB.func_Val('" + uword + "') "

                ElseIf String.StartsWith(uword, "@") Then
                    ' Handle method pointer references
                    Dim mref As String
                    Dim fres As Integer
                    mref = Mid$(String.Trim(word), 2)
                    fres = FindMethod(mref, m, "FUNCTION", False)
                    If fres < 1 Then fres = FindMethod(mref, m, "SUB", False)
                    If fres Then
                        js = js + " " + m.jsname
                    Else
                        AddError lineNumber, "Missing or invalid method reference (" + mref + ")"
                    End If
                Else
                    ' A reference to a custom type element (e.g. p.x) takes precedence
                    ' over a variable whose name contains a period
                    Dim memberRef As Integer
                    memberRef = IsMemberRef(word)
                    If Not memberRef AndAlso FindVariable(word, bvar, False) Then
                        js = js + " " + bvar.jsname
                    Else
                        If FindMethod(word, m, "FUNCTION", True) Then
                            If m.name <> currentMethod Then
                                js = js + CallMethod$(m) + "()"
                            Else
                                js = js + " " + word
                            End If
                        Else
                            ' Check for implicit variable declaration
                            ' (qbjs+: with QBasic names a bare name is never an array, so
                            ' a = 1 is a new variable even if there is an array a(); see UBOUND)
                            If Not qbNames AndAlso Not memberRef AndAlso FindVariable(word, bvar, True) Then
                                js = js + " " + bvar.jsname
                            Else
                                Dim varname As String
                                varname = String.Trim(word)
                                If Not memberRef AndAlso IsValidVarname(varname) Then
                                    Dim dt As String
                                    dt = DataTypeFromName(varname)
                                    If optionExplicit Then
                                        AddError lineNumber, "Variable '" + RemoveSuffix(varname) + "' (" + dt + ") not defined"
                                    Else
                                        RegisterImplicitVar varname, dt, "", lineNumber
                                        If FindVariable(varname, bvar, False) Then
                                            js = js + " " + bvar.jsname
                                        Else
                                            AddError i, "Implicit variable declaration error"
                                        End If
                                    End If
                                Else
                                    js = js + " " + MemberRefJS(RemoveSuffix(word))
                                End If
                            End If
                        End If

                    End If
                End If
                If c = "," And i <> Len(ex) Then
                    js = js + ","
                End If
                word = ""

            ElseIf c = "(" Then
                ' Find the end of the group
                Dim done As Integer: done = False
                Dim pcount As Integer: pcount = 0
                Dim c2 As String
                Dim ex2 As String: ex2 = ""
                Dim stringLiteral2 As Integer
                stringLiteral2 = False
                i = i + 1
                While Not done And i <= Len(ex)
                    c2 = Mid$(ex, i, 1)
                    If c2 = Chr$(34) Then
                        stringLiteral2 = Not stringLiteral2
                    ElseIf Not stringLiteral2 And c2 = "(" Then
                        pcount = pcount + 1
                    ElseIf Not stringLiteral2 And c2 = ")" Then
                        If pcount = 0 Then
                            done = True
                        Else
                            pcount = pcount - 1
                        End If
                    End If

                    If Not done Then
                        ex2 = ex2 + c2
                        i = i + 1
                    End If
                Wend

                ' Determine whether the current word is a function or array variable
                Dim fneg As String
                fneg = ""
                If Len(word) > 0 Then
                    If Left$(word, 1) = "-" Then
                        fneg = "-"
                        word = Mid$(word, 2)
                    End If
                End If
                memberRef = IsMemberRef(word)
                If Not memberRef AndAlso FindVariable(word, bvar, True) Then
                    If String.Trim(ex2) = "" Then
                        ' This is the case where the array variable is being passed as a parameter
                        js = js + fneg + bvar.jsname
                    Else
                        ' This is the case where a dimension is specified in order to retrieve or set a value in the array
                        refStart = Len(js) + Len(fneg)
                        js = js + fneg + "QB.arrayValue(" + bvar.jsname + ", [" + ConvertExpression(ex2, lineNumber) + "]).value"
                        refEnd = Len(js)
                    End If
                ElseIf UCase$(String.Trim(word)) = "LEN" AndAlso ConvertLenOf(ex2, lineNumber) <> "" Then
                    ' qbjs+: byte size of a TYPE variable, or the declared size of a STRING * n
                    js = js + fneg + "(" + ConvertLenOf(ex2, lineNumber) + ")"
                ElseIf FindMethod(word, m, "FUNCTION", True) Then
                    ' qbjs+: UBOUND(a) and LBOUND(a) name an array without (), as in QBasic
                    If qbNames AndAlso (UCase$(String.Trim(word)) = "UBOUND" Or UCase$(String.Trim(word)) = "LBOUND") Then ex2 = ArrayArgument(ex2)
                    js = js + fneg + "(" + CallMethod(m) + "(" + ConvertMethodParams(ex2, lineNumber) + "))"
                ElseIf Not memberRef AndAlso (UCase$(String.Trim(word)) = "_IIF" Or UCase$(String.Trim(word)) = "IIF") Then
                    ' qbjs+: _IIF(condition, ifTrue, ifFalse), as in QB64-PE: only the value chosen is worked out
                    js = js + fneg + ConvertIIf(String.Trim(word), ex2, lineNumber)
                Else
                    varname = String.Trim(word)
                    If varname <> "" Then
                        If optionExplicit Or optionExplicitArray Then
                            AddError lineNumber, "Missing function or array [" + word + "]"
                            js = js + fneg + "(" + ConvertExpression(ex2, lineNumber) + ")"
                        ElseIf memberRef AndAlso Left$(varname, 1) = "." AndAlso refEnd = Len(js) AndAlso refEnd > 0 Then
                            ' qbjs+: an array field of the array element just converted, team(1).scores(3)
                            js = Left$(js, refStart) + "QB.arrayValue(" + Mid$(js, refStart + 1) + varname + ", [" + ConvertExpression(ex2, lineNumber) + "]).value"
                            refEnd = Len(js)
                        ElseIf memberRef Then
                            ' Array stored in an element of an existing variable, don't declare it as a new variable
                            refStart = Len(js) + Len(fneg)
                            js = js + fneg + "QB.arrayValue(" + MemberRefJS(varname) + ", [" + ConvertExpression(ex2, lineNumber) + "]).value"
                            refEnd = Len(js)
                        ElseIf ImportFrom(ModulePrefix(varname)) <> "" Then
                            ' qbjs+: a module imported by another file, but not by this one: Lib.F(x)
                            ' was an implicit array, read as 0 (or as an empty TYPE, failing later)
                            AddError lineNumber, "No FUNCTION or array '" + varname + "'. " + MissingImportHint(varname)
                            js = js + fneg + "(" + ConvertExpression(ex2, lineNumber) + ")"
                        Else
                            ' determine how many dimensions are referenced in ex2
                            ReDim params(0) As String
                            Dim As String arraySize
                            Dim As Integer argc, ai
                            argc = ListSplit(ex2, params())
                            ' qbjs+: a name never declared becomes an array, as in QBasic, but it is more
                            ' often a FUNCTION that doesn't exist (a misspelling, or one QBJS doesn't
                            ' have), so it is a warning; with a string subscript it can't be an array
                            Dim As Integer strSub
                            strSub = False
                            For ai = 1 To argc
                                If Left$(String.Trim(params(ai)), 1) = Chr$(34) Then strSub = True
                            Next ai
                            If strSub Then
                                AddError lineNumber, "There is no FUNCTION '" + varname + "', and it can't be an array: a subscript is a string."
                            ElseIf MissingImportHint(varname) <> "" Then
                                ' another name with a period may be a module that no file imports
                                AddWarning lineNumber, "'" + varname + "' is not declared, so it is a new array (subscripts 0 to 10). " + MissingImportHint(varname)
                            Else
                                AddWarning lineNumber, "'" + varname + "' is not declared, so it is a new array (subscripts 0 to 10). If it is meant to be a FUNCTION, there is none by that name."
                            End If
                            ' construct the array size string
                            arraySize = "10"
                            For ai = 2 To argc: arraySize = arraySize + ", 10": Next ai
                            dt = DataTypeFromName(varname)
                            RegisterImplicitVar varname, dt, arraySize, lineNumber
                            If FindVariable(varname, bvar, True) Then
                                If String.Trim(ex2) = "" Then
                                    ' This is the case where the array variable is being passed as a parameter
                                    js = js + fneg + bvar.jsname
                                Else
                                    ' This is the case where a dimension is specified in order to retrieve or set a value in the array
                                    js = js + fneg + "QB.arrayValue(" + bvar.jsname + ", [" + ConvertExpression(ex2, lineNumber) + "]).value"
                                End If
                            Else
                                AddError i, "Implicit variable declaration error"
                            End If
                        End If
                    Else
                        js = js + fneg + "(" + ConvertExpression(ex2, lineNumber) + ")"
                    End If
                End If
                word = ""

            Else
                word = word + c
            End If
        End If
        i = i + 1
    Wend
    If intdiv Then
        js = ConvertIntDiv(js)
    End If
    ConvertExpression = js
End Function

Function ConvertIntDiv$ (s As String)
    Dim As Integer idx, sidx, eidx, smode, qmode, pcount, ci
    Dim As String c ', part
    idx = InStr(s, "\")
    While idx > 0
        ' search for the position to insert the beginning of the round operation
        smode = 0: qmode = 0: pcount = 0
        For sidx = idx - 1 To 1 Step -1
            c = Mid$(s, sidx, 1)
            If c = " " Then
                If smode = 0 Then
                    ' Move along
                ElseIf smode = 1 Then
                    If pcount <= 0 Then
                        ' See if a minus sign precedes the token
                        For ci = sidx - 1 To 1 Step -1
                            c = Mid$(s, ci, 1)
                            If c <> " " Then
                                If c = "-" Then sidx = ci
                                Exit For
                            End If
                        Next ci
                        Exit For
                    End If
                    smode = 0
                End If
            Else
                If smode = 0 Then smode = 1
                If c = Chr$(34) Then
                    qmode = Not qmode
                ElseIf c = ")" And Not qmode Then
                    pcount = pcount + 1
                ElseIf c = "(" And Not qmode Then
                    pcount = pcount - 1
                End If
            End If
        Next sidx

        pcount = Abs(pcount)
        ' search for the position to insert the end of the round operation
        smode = 0: qmode = 0
        For eidx = idx + 1 To Len(s)
            c = Mid$(s, eidx, 1)
            If c = " " Or c = "-" Then
                If smode = 0 Then
                    ' Move along
                ElseIf smode = 1 Then
                    If pcount = 0 Then Exit For
                    smode = 0
                End If
            Else
                If smode = 0 Then smode = 1
                If c = Chr$(34) Then
                    qmode = Not qmode
                ElseIf c = ")" And Not qmode Then
                    pcount = pcount - 1
                ElseIf c = "(" And Not qmode Then
                    pcount = pcount + 1
                End If
            End If
        Next eidx

        s = Left$(s, sidx) + " QB.func_Fix(QB.func_Cint(" + _
            Mid$(s, sidx + 1, idx - sidx - 1) + ") / QB.func_Cint(" + _
            Mid$(s, idx + 1, eidx - idx - 1) + "))" + Mid$(s, eidx)

        idx = InStr(s, "\")
    Wend
    
    ConvertIntDiv = s
End Function


' Handle optional parameters
Function ConvertMethodParams$ (args As String, lineNumber As Integer)
    Dim js As String
    ReDim params(0) As String
    Dim argc As Integer
    argc = ListSplit(args, params())
    Dim i As Integer
    For i = 1 To argc
        If i > 1 Then js = js + ","
        If String.Trim(params(i)) = "" Then
            js = js + " undefined"
        Else
            js = js + " " + ConvertExpression(params(i), lineNumber)
        End If
    Next i
    ConvertMethodParams = js
End Function

Function CallMethod$ (m As Method)
    Dim js As String
    If m.sync Then js = "await "
    js = js + m.jsname
    CallMethod = js
End Function

Function FindVariable (varname As String, bvar As Variable, isArray As Integer)
    ' qbjs+: with qbNames, a name with a type suffix (k$, k%) finds the variable of that
    ' type, and a name without one (k) finds the variable declared without a suffix (k, or
    ' DIM k AS ...), or else k!. So k, k$ and k% are three variables, as in QBasic.
    ' Without qbNames, the suffix is ignored, as in QBJS.
    Dim found As Integer: found = False
    Dim As String fvarname, wantType
    Dim hasSuffix As Integer: hasSuffix = False
    fvarname = String.Trim(UCase$(RemoveSuffix(varname)))
    If qbNames Then
        hasSuffix = (fvarname <> String.Trim(UCase$(varname)))
        wantType = NormalizeType(DataTypeFromName(String.Trim(varname)))
    End If
    found = FindVariableIn(localVars(), fvarname, isArray, hasSuffix, wantType, bvar)
    If Not found Then found = FindVariableIn(globalVars(), fvarname, isArray, hasSuffix, wantType, bvar)
    FindVariable = found
End Function

Function FindVariableIn (vlist() As Variable, fvarname As String, isArray As Integer, hasSuffix As Integer, wantType As String, bvar As Variable)
    Dim As Integer i, pass, ok
    FindVariableIn = False
    For pass = 1 To 2
        For i = 1 To UBound(vlist)
            If vlist(i).isArray = isArray And UCase$(vlist(i).name) = fvarname Then
                ok = False
                If Not qbNames Then
                    ok = (pass = 1)
                ElseIf hasSuffix Then
                    ok = (pass = 1) AndAlso (vlist(i).isConst OrElse vlist(i).type = wantType)
                ElseIf pass = 1 Then
                    If vlist(i).suffixed Then ok = False Else ok = True
                Else
                    ok = vlist(i).suffixed AndAlso vlist(i).type = "SINGLE"
                End If
                If ok Then
                    bvar.type = vlist(i).type
                    bvar.name = vlist(i).name
                    bvar.jsname = vlist(i).jsname
                    bvar.isConst = vlist(i).isConst
                    bvar.isArray = vlist(i).isArray
                    bvar.arraySize = vlist(i).arraySize
                    bvar.typeId = vlist(i).typeId
                    bvar.fixedLen = vlist(i).fixedLen
                    bvar.suffixed = vlist(i).suffixed
                    FindVariableIn = True
                    Exit Function
                End If
            End If
        Next i
    Next pass
End Function

Function ArrayArgument$ (args As String)
    ' qbjs+: turns "a, 2" into "a(), 2" when a is an array, for UBOUND/LBOUND
    ReDim As String aparts(0)
    Dim As Integer n, k
    Dim av As Variable
    Dim first As String
    ArrayArgument = args
    n = ListSplit(args, aparts())
    If n < 1 Then Exit Function
    first = String.Trim(aparts(1))
    If Not IsValidVarname(first) Then Exit Function
    If Not FindVariable(first, av, True) Then Exit Function
    first = first + "()"
    For k = 2 To n
        first = first + ", " + aparts(k)
    Next k
    ArrayArgument = first
End Function

Function SpelledName$ (bvar As Variable)
    ' qbjs+: the name as it would be written for this variable (k$ for a suffixed string)
    If qbNames AndAlso bvar.suffixed Then
        SpelledName = RemoveSuffix(bvar.name) + SuffixForType(NormalizeType(bvar.type))
    Else
        SpelledName = bvar.name
    End If
End Function

Function NewVarJSName$ (bvar As Variable)
    ' qbjs+: the JavaScript name of a new variable: VarJSName (dots become $_), and with
    ' qbNames, a suffixed variable gets a type tag (k$ -> k$s, k% -> k$i), and if the name is
    ' still taken by another variable (a plain variable and an array may share a name in
    ' QBasic), $a or $v is added.
    Dim js As String
    js = VarJSName(bvar.name)
    If qbNames Then
        If bvar.suffixed Then js = js + "$" + TypeTag(NormalizeType(bvar.type))
        While JSNameInUse(js)
            If bvar.isArray Then js = js + "$a" Else js = js + "$v"
        Wend
    End If
    NewVarJSName = js
End Function

Function JSNameInUse (jsname As String)
    Dim i As Integer
    JSNameInUse = True
    For i = 1 To UBound(localVars)
        If localVars(i).jsname = jsname Then Exit Function
    Next i
    For i = 1 To UBound(globalVars)
        If globalVars(i).jsname = jsname Then Exit Function
    Next i
    JSNameInUse = False
End Function

Function TypeTag$ (vtype As String)
    Dim t As String
    Select Case vtype
        Case "STRING": t = "s"
        Case "INTEGER": t = "i"
        Case "LONG": t = "l"
        Case "SINGLE": t = "f"
        Case "DOUBLE": t = "d"
        Case "_INTEGER64": t = "ll"
        Case "_BYTE": t = "b"
        Case "_UNSIGNED INTEGER": t = "ui"
        Case "_UNSIGNED LONG": t = "ul"
        Case "_UNSIGNED _INTEGER64": t = "ull"
        Case "_UNSIGNED _BYTE": t = "ub"
        Case "_FLOAT": t = "x"
        Case "_BIT": t = "bit"
        Case "_UNSIGNED _BIT": t = "ubit"
        Case "_OFFSET": t = "o"
        Case "_UNSIGNED _OFFSET": t = "uo"
        Case Else: t = "t"
    End Select
    TypeTag = t
End Function

Function SuffixForType$ (vtype As String)
    Dim t As String
    Select Case vtype
        Case "STRING": t = "$"
        Case "INTEGER": t = "%"
        Case "LONG": t = "&"
        Case "SINGLE": t = "!"
        Case "DOUBLE": t = "#"
        Case "_INTEGER64": t = "&&"
        Case "_BYTE": t = "%%"
        Case "_UNSIGNED INTEGER": t = "~%"
        Case "_UNSIGNED LONG": t = "~&"
        Case "_UNSIGNED _INTEGER64": t = "~&&"
        Case "_FLOAT": t = "##"
        Case "_BIT": t = "`"
        Case "_OFFSET": t = "%&"
        Case "_UNSIGNED _OFFSET": t = "~%&"
        Case Else: t = ""
    End Select
    SuffixForType = t
End Function

Function FindMethod (mname As String, m As Method, t As String, includeBuiltIn As Integer)
    Dim umname As String: umname = String.Trim(UCase$(RemoveSuffix(mname)))
    Dim found As Integer: found = 0
    Dim i As Integer
    For i = 1 To UBound(localMethods)
        If localMethods(i).uname = umname Then
            found = True
            m.line = localMethods(i).line
            m.type = localMethods(i).type
            m.returnType = localMethods(i).returnType
            m.name = localMethods(i).name
            m.jsname = localMethods(i).jsname
            m.uname = localMethods(i).uname
            m.argc = localMethods(i).argc
            m.args = localMethods(i).args
            m.sync = localMethods(i).sync
            found = i
           Exit For
       End If
    Next i
    If Not found Then
        For i = 1 To UBound(methods)
            If (Not includeBuiltIn) And methods(i).builtin Then
                ' Skip it
            ElseIf methods(i).uname = umname And methods(i).type = t Then
                found = True
                m.line = methods(i).line
                m.type = methods(i).type
                m.returnType = methods(i).returnType
                m.name = methods(i).name
                m.jsname = methods(i).jsname
                m.uname = methods(i).uname
                m.argc = methods(i).argc
                m.args = methods(i).args
                m.sync = methods(i).sync
                found = i
                Exit For
            End If
        Next i
        If Not found Then
            For i = 1 To UBound(exportMethods)
                If exportMethods(i).uname = umname And exportMethods(i).type = t Then
                    found = True
                    m.line = exportMethods(i).line
                    m.type = exportMethods(i).type
                    m.returnType = exportMethods(i).returnType
                    m.name = exportMethods(i).name
                    m.jsname = exportMethods(i).jsname
                    m.uname = exportMethods(i).uname
                    m.argc = exportMethods(i).argc
                    m.args = exportMethods(i).args
                    m.sync = exportMethods(i).sync
                    found = i
                    Exit For
                End If
            Next i
        End If
    End If
    FindMethod = found
End Function

Sub ConvertMethods ()
    AddJSLine 0, ""

    Dim i As Integer
    For i = 1 To UBound(methods)
        If (methods(i).line <> 0) Then
            'currentMethod = methods(i).name

            Dim lastLine As Integer
            lastLine = methods(i).lastLine
            If lastLine = -1 Then
                lastLine = methods(i + 1).line - 1
                If lastLine < 0 Then lastLine = UBound(lines)
            End If

            ' clear the local variables and methods
            ReDim As Method localMethods(0)
            ReDim As Variable localVars(0)
            Dim intConv As String
            intConv = ""

            ' All program methods are defined as async as we do not know whether
            ' a synchronous wait will occur downstream
            Dim methodDec As String
            methodDec = "async function " + methods(i).jsname + "("
            If methods(i).argc > 0 Then
                ReDim As String args(0)
                Dim c As Integer
                c = Split(methods(i).args, ",", args())
                Dim a As Integer
                For a = 1 To c
                    Dim v As Integer
                    ReDim As String parts(0)
                    v = Split(args(a), ":", parts())

                    ' add the parameter to the local variables
                    Dim bvar As Variable
                    bvar.name = RemoveSuffix(parts(1))
                    bvar.type = NormalizeType(parts(2))
                    bvar.typeId = FindTypeId(bvar.type)
                    If parts(3) = "true" Then
                        bvar.isArray = True
                    End If
                    ' qbjs+: a parameter written with a suffix (a$) is a suffixed variable
                    bvar.suffixed = qbNames AndAlso (RemoveSuffix(parts(1)) <> String.Trim(parts(1)))
                    bvar.jsname = NewVarJSName(bvar)
                    AddVariable bvar, localVars()

                    methodDec = methodDec + bvar.jsname + "/*" + parts(2) + "*/"
                    If a < c Then methodDec = methodDec + ","

                    ' convert integer parameters from floating point (or string)
                    If Not bvar.isArray Then
                        Dim typeName As String
                        typeName = UCase$(bvar.type)
                        If typeName = "_BIT" Or typeName = "_UNSIGNED _BIT" Or _
                           typeName = "_BYTE" Or typeName = "_UNSIGNED _BYTE" Or _
                           typeName = "INTEGER" Or typeName = "_UNSIGNED INTEGER" Or _
                           typeName = "LONG" Or typeName = "_UNSIGNED LONG" Or _
                           typeName = "_INTEGER64" Or typeName = "_UNSIGNED _INTEGER64" Then
                            ' qbjs+: the parameter's JS name is known (a lookup by the bare name
                            ' would not find a suffixed parameter such as n%)
                            intConv = intConv + bvar.jsname + " = Math.round(" + bvar.jsname + "); "

                        ElseIf typeName = "FUNCTION" Or typeName = "SUB" Then
                            Dim m As Method
                            m.name = bvar.name
                            m.type = bvar.type
                            AddLocalMethod m
                        End If
                    End If
                Next a
            End If
            methodDec = methodDec + ") {"

            AddJSLine methods(i).line, methodDec
            AddJSLine methods(i).line, "if (QB.halted()) { return; }; " + intConv
            If methods(i).type = "FUNCTION" Then
                Dim fvar As Variable
                fvar.name = RemoveSuffix(methods(i).name)
                fvar.type = DataTypeFromName(methods(i).name)
                fvar.fixedLen = ""
                If FindTypeId(methods(i).returnType) > 0 Then
                    ' qbjs+: a FUNCTION ... AS a TYPE starts with an empty record of that
                    ' TYPE, so f.x = ... works and a FUNCTION that never sets it returns zeros,
                    ' as QBasic would. Other AS types are left as they were (not enforced).
                    fvar.type = methods(i).returnType
                    AddJSLine methods(i).line, "var " + RemoveSuffix(methods(i).name) + " = " + InitTypeValue(fvar.type, methods(i).line) + ";"
                Else
                    AddJSLine methods(i).line, "var " + RemoveSuffix(methods(i).name) + " = null;"
                End If
                AddVariable fvar, localVars()
            End If
            currentMethod = RemoveSuffix(methods(i).name)


            ' qbjs+: a method that uses GOTO or GOSUB is compiled as jumps
            Dim methodGoto As Integer
            methodGoto = LinesUseGoto(methods(i).line + 1, lastLine - 1)
            If methodGoto Then BeginGotoScope False
            debugScope = methods(i).jsname ' qbjs+
            ConvertLines methods(i).line + 1, lastLine - 1, methods(i).name
            If methodGoto Then EndGotoScope
            If debugMode AndAlso qbNames Then ' qbjs+: the method's variables, for the debugger
                debugScopes = debugScopes + ", " + JSStringLiteral(methods(i).jsname) + ": { name: " + JSStringLiteral(methods(i).type + " " + methods(i).name) + ", vars: " + DebugVarList(localVars()) + " }"
            End If
            If methods(i).type = "FUNCTION" Then
                AddJSLine lastLine, "return " + RemoveSuffix(methods(i).name) + ";"
            End If
            AddJSLine lastLine, "}"
        End If
    Next i

    ' Add the export lines
    If UBound(exportLines) > 0 Then
        AddJSLine 0, "return {"
        For i = 1 To UBound(exportLines)
            AddJSLine i, exportLines(i)
        Next i
        AddJSLine 0, "};"
        ReDim exportLines(0) As String
    End If
End Sub

Sub RegisterImports (sourceText As String, parentModule As Object)
    ReDim As String sourceLines(0)
    Dim rawJS
    Dim lcount As Integer
    Dim i As Integer
    lcount = Split(sourceText, LF, sourceLines())
    For i = 1 To lcount
        Dim fline As String
        fline = sourceLines(i)
        If String.StartsWith(LTrim$(UCase$(fline)), "IMPORT ") Then
            ReDim parts(0) As String
            Dim pcount As Integer
            pcount = SLSplit(fline, parts(), False)
            If pcount = 4 Then
                Dim sourceUrl As String
                Dim importRes As FetchResponse
                sourceUrl = NormalizeImportPath(Mid$(parts(4), 2, Len(parts(4)) - 2), parentModule)
                NoteImportAlias parts(2), parts(4) ' qbjs+
                Dim m As Module
                m.path = sourceUrl
                m.name = String.Replace(LCase$(sourceUrl), "://", "_")
                m.name = String.Replace(m.name, "/", "_")
                m.name = String.Replace(m.name, "\", "_")
                m.name = String.Replace(m.name, ".", "_")
                m.name = String.Replace(m.name, "-", "_")
                Dim mm As Module
                mm = moduleMap(m.path)
                If mm.name = "" Then
                    Dim As Method mmethods(0)
                    Dim As Variable mconsts(0)
                    m.exportMethods = mmethods
                    m.exportConsts = mconsts
                    moduleMap(m.path) = m
                    Dim importRes As FetchResponse
                    Fetch sourceUrl, importRes
                    If importRes.status <> 200 Then
                        AddError i, "File not found: " + sourceUrl
                        _Continue
                    End If
                    m.source = importRes.text

                    RegisterImports m.source, m 
                End If

                If parentModule <> undefined Then
                    OBJ.SetProperty parentModule.imports, m.path, m.path
                End If
            End If

        Else
            ' qbjs+: an include line as ReadLine reads it (upstream took any line with $INCLUDE
            ' and one colon, in a comment or a string too), and not one of the files being read:
            ' ReadLine reports a circular include. Either could make this loop forever.
            Dim As String includePath, includeFilename
            includePath = IncludeFileOf(fline, IsDataLine(fline))
            If includePath <> "" AndAlso IncludeChainText(includePath) = "" Then
                includeFilename = LCase$(FS.GetFilename(includePath))

                If includeFilename = "gx.bi" Or includeFilename = "gx.bm" Then _Continue

                Dim importRes As FetchResponse
                Fetch includePath, importRes
                If importRes.status <> 200 Then
                    'AddError i, "File not found: " + includePath
                    ' This will be reported in ReadLine
                    _Continue
                End If

                IncludeChainPush includePath
                RegisterImports importRes.text, parentModule
                IncludeChainPop
            End If
        End If
    Next i
End Sub

Function NormalizeImportPath (sourceUrl, parentModule)
    If Left$(sourceUrl, 1) = "." Then
        Dim ppath As String
        If parentModule <> undefined Then 
            ppath = FS.GetParentPath(parentModule.path)
            If Mid$(parentModule.path, 1, 1) <> "/" Then ppath = Mid$(ppath, 2)
        End If
        If ppath <> "" Then ppath = ppath + "/"
        sourceUrl = FS.NormalizePath(ppath + sourceUrl)
    End If

    NormalizeImportPath = sourceUrl
End Function

Function TabsToSpaces$ (s As String)
    ' qbjs+: a tab outside quotes becomes a space, so a line indented with tabs is read like
    ' one indented with spaces. The compiler finds a statement's first word with LTrim$ and
    ' String.Trim, which in the browser's runtime (qb.js) remove spaces only, as in QBasic, so
    ' a tab-indented IF or FOR was not recognized there (the command-line compiler's runtime
    ' trims tabs too, which hid it).
    If InStr(s, Chr$(9)) = 0 Then
        TabsToSpaces = s
        Exit Function
    End If
    Dim As Integer i, inQuote
    Dim As String c, r
    inQuote = False
    r = ""
    For i = 1 To Len(s)
        c = Mid$(s, i, 1)
        If c = Chr$(34) Then inQuote = Not inQuote
        If c = Chr$(9) And Not inQuote Then c = " "
        r = r + c
    Next i
    TabsToSpaces = r
End Function

Sub ReadLinesFromText (sourceText As String)
    ReDim As String sourceLines(0)
    Dim rawJS
    Dim lcount As Integer
    Dim i As Integer
    lcount = Split(sourceText, LF, sourceLines())
    For i = 1 To lcount ' qbjs+: a tab outside quotes reads as a space (see TabsToSpaces)
        sourceLines(i) = TabsToSpaces(sourceLines(i))
    Next i
    FindReferencedLabels sourceLines() ' qbjs+
    For i = 1 To lcount
        Dim fline As String
        fline = sourceLines(i)

        If String.Trim(fline) <> "" Then ' remove all blank lines

            Dim lineIndex As Integer
            lineIndex = i

            If String.StartsWith(LTrim$(UCase$(fline)), "IMPORT ") Then
                ReDim parts(0) As String
                Dim pcount As Integer
                pcount = SLSplit(fline, parts(), False)
                If pcount = 4 Then
                    Dim moduleName As String
                    Dim sourceUrl As String
                    Dim importRes As FetchResponse
                    sourceUrl = NormalizeImportPath(Mid$(parts(4), 2, Len(parts(4)) - 2), activeModule)
                    moduleName = parts(2)
                    modLevel = modLevel + 1

                    Dim m As Module
                    m = moduleMap(sourceUrl)

                    Dim il As Integer
                    il = UBound(importLines) + 1
                    ReDim _Preserve importLines(il) As String
                    importLines(il) = "var " + moduleName + " = await __qblib_" + m.name + "();"

                    Dim mcount As Integer
                    mcount = UBound(modules) + 1
                    ReDim _Preserve modules(mcount) As Module
                    modules(mcount).name = moduleName
                    modules(mcount).path = sourceUrl

                    Dim j As Integer
                    Dim moduleMethods(0) As Method
                    moduleMethods = m.exportMethods
                    For j = 1 To UBound(moduleMethods)
                        AddExportMethod moduleMethods(j), moduleName + "."
                    Next j

                    Dim moduleConsts(0) As Method
                    moduleConsts = m.exportConsts
                    For j = 1 To UBound(moduleConsts)
                        AddExportConst moduleConsts(j), moduleName + "."
                    Next j

                    _Continue
                Else
                    AddError i, "Syntax Error:  Import [Alias] From " + Chr$(34) + "[filename]" + Chr$(34)
                    _Continue
                End If
            End If

            fline = String.Replace(fline, CR, "")
            While String.EndsWith(fline, " _")
                i = i + 1
                Dim nextLine As String
                nextLine = String.Replace(sourceLines(i), CR, "")
                fline = Left$(fline, Len(fline) - 1) + nextLine
            Wend

            rawJS = ReadLine(i, fline, rawJS)
        End If
    Next i
End Sub

Function ReadLine (lineIndex As Integer, fline As String, rawJS As Integer)
    ' Step 0: If this is an IncludeOnce directive, add it to the map and continue
    If String.Trim(UCase$(fline)) = "$INCLUDEONCE" Then
        If activeModule <> undefined Then includeOnceMap(activeModule.path) = 1
        Exit Function
    End If

    ' Step 1: Remove any comments from the line
    Dim quoteDepth As Integer
    quoteDepth = 0
    Dim includeExit As Integer
    Dim i As Integer
    ' qbjs+: in a DATA line, ' and REM are part of the data ("DATA rabbit's foot")
    Dim isData As Integer: isData = False
    If qbNames AndAlso Not rawJS Then isData = IsDataLine(fline)
    For i = 1 To Len(fline)
        Dim As String c, c4, comment
        c = Mid$(fline, i, 1)
        c4 = UCase$(Mid$(fline, i, 4))
        If c = Chr$(34) Then
            If quoteDepth = 0 Then
                quoteDepth = 1
            Else
                quoteDepth = 0
            End If
        End If
        If quoteDepth = 0 And Not isData And (c = "'" Or c4 = "REM ") Then

            ' Look inside the comment for an $Include directive (qbjs+: see IncludeFileOf)
            Dim As String includePath, includeFilename, includeChainMsg
            includePath = IncludeFileOf(fline, isData)
            If includePath <> "" Then
                includeFilename = LCase$(FS.GetFilename(includePath))

                If includeOnceMap(includePath) Then Exit Function
                ' qbjs+: a file that is being read already would be read forever
                includeChainMsg = IncludeChainText(includePath)
                If includeChainMsg <> "" Then
                    AddSourceError lineIndex, "$INCLUDE: '" + includePath + "' is circular: " + includeChainMsg
                    Exit Function
                End If
                If includeFilename = "gx.bi" OrElse includeFilename = "gx.bm" Then
                    AddWarning lineIndex, "Skipping GX $Include '" + includePath + "', using built-in version."
                    Exit Function
                End If

                Dim importRes As FetchResponse
                Fetch includePath, importRes
                If importRes.status <> 200 Then
                    AddError lineIndex, "File not found: " + includePath
                    Exit Function
                End If

                ' qbjs+: the include gets a module object of its own. (The including
                ' file's object was changed in place before, so its lines read before a
                ' nested $INCLUDE were reported as being in the nested file.)
                Dim As Object savedModule
                Dim incModule As Module
                savedModule = activeModule
                If activeModule <> undefined Then OBJ.Assign incModule, activeModule
                incModule.path = includePath
                activeModule = incModule

                IncludeChainPush includePath
                ReadLinesFromText importRes.text
                IncludeChainPop

                activeModule = savedModule
            End If

            fline = Left$(fline, i - 1)
            Exit For
        End If
    Next i

    ReadLine = rawJS

    If String.Trim(fline) = "" Then Exit Function

    Dim word As String
    Dim words(0) As String
    Dim wcount As Integer
    wcount = SLSplit(fline, words(), False)

    ' Step 2: Determine whether native js is being included
    If Left$(UCase$(words(1)), 4) = "$END" Then
        If rawJS Then rawJS = Not rawJS
        AddLine lineIndex, fline
        ReadLine = rawJS
        Exit Function
    End If
    If rawJS Then
        AddLine lineIndex, fline
        Exit Function
    End If
    If UCase$(words(1)) = "$IF" And wcount > 1 Then
        If UCase$(words(2)) = "JAVASCRIPT" Then
            rawJS = True
            AddLine lineIndex, fline
            ReadLine = rawJS
            Exit Function
        End If
    End If

    ' Step 3: Determine whether this line contains a data statement or line label
    Dim index As Integer
    ' qbjs+: a line number ("10 PRINT"), which is a label
    If IsLineNumber(words(1)) Then
        index = UBound(dataLabels) + 1
        ReDim _Preserve As Label dataLabels(index)
        dataLabels(index).text = words(1)
        dataLabels(index).index = UBound(dataArray)
        index = UBound(codeLabels) + 1
        ReDim _Preserve As Label codeLabels(index)
        codeLabels(index).text = words(1)
        codeLabels(index).index = UBound(lines) + 1
        If wcount = 1 Then Exit Function
        fline = Mid$(LTrim$(fline), Len(words(1)) + 1)
        wcount = SLSplit(fline, words(), False)
    End If
    ' qbjs+: a label followed by a statement on the same line ("oops: PRINT ERR"). Only
    ' names used by GOTO or RESTORE count, so "CLS: PRINT" is still two statements.
    If wcount > 1 AndAlso String.EndsWith(words(1), ":") AndAlso IsReferencedLabel(UCase$(Left$(words(1), Len(words(1)) - 1))) Then
        rawJS = ReadLine(lineIndex, words(1), rawJS) ' records the label
        fline = Mid$(LTrim$(fline), Len(words(1)) + 1)
        wcount = SLSplit(fline, words(), False)
    End If
    If wcount = 1 Then
        If String.EndsWith(words(1), ":") Then
            index = UBound(dataLabels) + 1
            ReDim _Preserve As Label dataLabels(index)
            dataLabels(index).text = Left$(UCase$(words(1)), Len(words(1)) - 1)
            dataLabels(index).index = UBound(dataArray)
            ' qbjs+: remember where code labels are, for ON ERROR GOTO
            index = UBound(codeLabels) + 1
            ReDim _Preserve As Label codeLabels(index)
            codeLabels(index).text = dataLabels(UBound(dataLabels)).text
            codeLabels(index).index = UBound(lines) + 1
            Exit Function
        End If
    End If
    If UCase$(words(1)) = "DATA" Then
        Dim dstr As String
        Dim dcount As Integer
        ReDim As String de(0)
        If qbNames Then
            ' qbjs+: each item is kept as text (READ converts it to the variable's type):
            ' a quoted item as written, an unquoted one trimmed, so "DATA Chain Mail" works
            dstr = Mid$(LTrim$(fline), 5)
            dcount = SplitDataItems(dstr, de())
        Else
            dstr = Join(words(), 2, -1, " ")
            dcount = ListSplit(dstr, de())
        End If

        For i = 1 To dcount
            index = UBound(dataArray) + 1
            ReDim _Preserve As String dataArray(index)
            dataArray(index) = de(i)
        Next i
        Exit Function
    End If

    ' Step 4: Determine whether this line contains a single line if/then or if/then/else statement
    ' qbjs+: with QBasic rules, AddStatements splits the line: a one-line IF takes the
    ' rest of the line, so IF a THEN x: IF b THEN y nests, as in QBasic
    If qbNames Then
        AddStatements lineIndex, fline
        If quoteDepth <> 0 Then AddError UBound(lines), "Unterminated string constant"
        Exit Function
    End If
    ' qbjs+: a statement after a block ELSE on its line (ELSE IF x THEN, ELSE PRINT) is a
    ' statement of its own after the ELSE. Upstream added ELSE IF x THEN twice (two ELSEs:
    ' broken JavaScript), and the ELSE of ELSE PRINT dropped the PRINT.
    If wcount > 1 AndAlso UCase$(words(1)) = "ELSE" Then
        AddLine lineIndex, "Else"
        fline = Mid$(LTrim$(fline), 5)
        wcount = SLSplit(fline, words(), False)
    End If
    Dim As Integer ifIdx, thenIdx, elseIdx, gotoIdx
    For i = 1 To wcount
        word = UCase$(words(i))
        If word = "IF" Then
            ifIdx = i
        ElseIf word = "THEN" Then
            thenIdx = i
        ElseIf word = "ELSE" Then
            elseIdx = i
        ElseIf word = "GOTO" AndAlso gotoIdx = 0 Then
            gotoIdx = i
        End If
    Next i

    ' qbjs+: IF condition GOTO label (no THEN)
    If ifIdx = 1 AndAlso thenIdx = 0 AndAlso gotoIdx > 2 Then
        AddLine lineIndex, Join(words(), 1, gotoIdx - 1, " ") + " Then"
        AddSubLines lineIndex, Join(words(), gotoIdx, -1, " ")
        AddLine lineIndex, "End If"
        Exit Function
    End If

    ' If there is content before the IF, split it into individual lines
    If ifIdx > 1 Then
        ' Unless it is an END IF
        If UCase$(words(ifIdx - 1)) <> "END" Then
            AddSubLines lineIndex, Join(words(), 1, ifIdx - 1, " ")
        End If
    End If

    If thenIdx > 0 And thenIdx < wcount Then
        AddLine lineIndex, Join(words(), ifIdx, thenIdx, " ")
        If elseIdx > 0 Then
            AddSubLines lineIndex, Join(words(), thenIdx + 1, elseIdx - 1, " ")
            AddLine lineIndex, "Else"
            AddSubLines lineIndex, Join(words(), elseIdx + 1, -1, " ")
        Else
            AddSubLines lineIndex, Join(words(), thenIdx + 1, -1, " ")
        End If
        AddLine lineIndex, "End If"

    Else
        AddSubLines lineIndex, fline
    End If

    If quoteDepth <> 0 Then AddError UBound(lines), "Unterminated string constant"
End Function

Sub AddStatements (lineIndex As Integer, text As String)
    ' qbjs+: adds the statements of a line (or of the THEN/ELSE part of a one-line IF)
    ' as separate lines. Statements are separated by colons outside quotes, except that a
    ' one-line IF takes the rest of the line:
    '
    '   IF a THEN x: IF b THEN y ELSE z     ->  If a Then / x / If b Then / y / Else / z / End If / End If
    '
    ' An ELSE belongs to the nearest IF that has no ELSE yet. "IF x THEN" at the end of the
    ' line is a block IF, and IF x GOTO label is IF x THEN GOTO label.
    Dim As String rest, stmt, body
    Dim As Integer thenPos, gotoPos, elsePos, colonPos
    rest = text
    While String.Trim(rest) <> ""
        rest = LTrim$(rest)
        ' a statement after a block ELSE on its line (ELSE IF x THEN, ELSE PRINT) is a statement
        ' of its own after the ELSE. Upstream kept the line whole, and the ELSE dropped the rest.
        If StatementWordAt(rest, 1, "ELSE") Then
            AddLine lineIndex, "Else"
            rest = LTrim$(Mid$(rest, 5))
        End If
        If String.Trim(rest) = "" Then
            ' nothing after the ELSE
        ElseIf StatementWordAt(rest, 1, "IF") Then
            thenPos = FindStatementWord(rest, "THEN", 3)
            gotoPos = 0
            If thenPos = 0 Then gotoPos = FindStatementWord(rest, "GOTO", 3)
            If thenPos > 0 Then
                body = Mid$(rest, thenPos + 4)
                If String.Trim(body) = "" Then
                    AddLine lineIndex, String.Trim(rest) ' block IF
                    Exit Sub
                End If
                AddLine lineIndex, String.Trim(Left$(rest, thenPos - 1)) + " Then"
            ElseIf gotoPos > 0 Then
                body = Mid$(rest, gotoPos)
                AddLine lineIndex, String.Trim(Left$(rest, gotoPos - 1)) + " Then"
            Else
                AddLine lineIndex, String.Trim(rest) ' no THEN: reported later
                Exit Sub
            End If
            elsePos = FindOwnElse(body)
            If elsePos > 0 Then
                AddStatements lineIndex, Left$(body, elsePos - 1)
                AddLine lineIndex, "Else"
                AddStatements lineIndex, Mid$(body, elsePos + 4)
            Else
                AddStatements lineIndex, body
            End If
            AddLine lineIndex, "End If"
            Exit Sub
        End If
        colonPos = FindStatementColon(rest)
        If colonPos = 0 Then
            stmt = rest
            rest = ""
        Else
            stmt = Left$(rest, colonPos - 1)
            rest = Mid$(rest, colonPos + 1)
        End If
        If String.Trim(stmt) <> "" Then AddLine lineIndex, String.Trim(stmt)
    Wend
End Sub

Function IsWordChar (ch As String)
    ' letters, digits and the characters that can be part of a name (a.b, k$, x%)
    Dim a As Integer
    IsWordChar = False
    If ch = "" Then Exit Function
    a = Asc(UCase$(ch))
    If (a >= 65 And a <= 90) Or (a >= 48 And a <= 57) Or ch = "_" Or ch = "." Or ch = "$" Or ch = "%" Or _
       ch = "&" Or ch = "!" Or ch = "#" Or ch = "~" Or ch = "`" Then IsWordChar = True
End Function

Function StatementWordAt (text As String, wpos As Integer, word As String)
    ' True if the whole word (not part of a longer name) is at wpos
    StatementWordAt = False
    If UCase$(Mid$(text, wpos, Len(word))) <> word Then Exit Function
    If wpos > 1 Then
        If IsWordChar(Mid$(text, wpos - 1, 1)) Then Exit Function
    End If
    If IsWordChar(Mid$(text, wpos + Len(word), 1)) Then Exit Function
    StatementWordAt = True
End Function

Function FindStatementWord (text As String, word As String, startPos As Integer)
    ' position of the first whole word outside quotes, from startPos, or 0
    Dim As Integer k, inQuote
    inQuote = False
    FindStatementWord = 0
    For k = 1 To Len(text)
        If Mid$(text, k, 1) = Chr$(34) Then
            If inQuote Then inQuote = False Else inQuote = True
        ElseIf Not inQuote AndAlso k >= startPos Then
            If StatementWordAt(text, k, word) Then
                FindStatementWord = k
                Exit Function
            End If
        End If
    Next k
End Function

Function FindOwnElse (body As String)
    ' position of the ELSE that belongs to the IF whose THEN part starts body, or 0:
    ' each nested IF takes the next unclaimed ELSE
    Dim As Integer k, inQuote, depth
    inQuote = False
    depth = 0
    FindOwnElse = 0
    For k = 1 To Len(body)
        If Mid$(body, k, 1) = Chr$(34) Then
            If inQuote Then inQuote = False Else inQuote = True
        ElseIf Not inQuote Then
            If StatementWordAt(body, k, "IF") Then
                depth = depth + 1
            ElseIf StatementWordAt(body, k, "ELSE") Then
                If depth = 0 Then
                    FindOwnElse = k
                    Exit Function
                End If
                depth = depth - 1
            End If
        End If
    Next k
End Function

Function FindStatementColon (text As String)
    ' position of the first colon outside quotes, or 0
    Dim As Integer k, inQuote
    inQuote = False
    FindStatementColon = 0
    For k = 1 To Len(text)
        If Mid$(text, k, 1) = Chr$(34) Then
            If inQuote Then inQuote = False Else inQuote = True
        ElseIf Not inQuote AndAlso Mid$(text, k, 1) = ":" Then
            FindStatementColon = k
            Exit Function
        End If
    Next k
End Function

' qbjs+: the file of the $INCLUDE metacommand on a line, normalized, or "" if it has none.
' The metacommand is a comment (after ' or REM, outside quotes; in a DATA line these are data)
' that is $INCLUDE: 'file'. ReadLine and RegisterImports both use this, so they agree on which
' lines include a file.
Function IncludeFileOf$ (fline As String, isData As Integer)
    Dim As Integer i, inQuote
    Dim As String c, comment
    IncludeFileOf$ = ""
    If isData Then Exit Function
    inQuote = False
    For i = 1 To Len(fline)
        c = Mid$(fline, i, 1)
        If c = Chr$(34) Then
            If inQuote Then inQuote = False Else inQuote = True
        ElseIf Not inQuote AndAlso (c = "'" Or UCase$(Mid$(fline, i, 4)) = "REM ") Then
            If c = "'" Then comment = Mid$(fline, i + 1) Else comment = Mid$(fline, i + 4)
            If InStr(UCase$(comment), "$INCLUDE") = 0 Then Exit Function
            ReDim cparts(0) As String
            Dim ccount As Integer
            ccount = Split(comment, ":", cparts)
            If UBound(cparts) <> 2 Then Exit Function
            If UCase$(String.Trim(cparts(1))) <> "$INCLUDE" Then Exit Function
            IncludeFileOf$ = NormalizeImportPath(String.Replace(String.Trim(cparts(2)), "'", ""))
            Exit Function
        End If
    Next i
End Function

' qbjs+: if path is one of the $INCLUDE files being read (includeChain), the chain from it to
' the include of it again, for the error: "a.bi includes b.bi, which includes a.bi"; else ""
Function IncludeChainText$ (path As String)
    Dim As Integer k, j
    Dim t As String
    IncludeChainText$ = ""
    For k = 1 To UBound(includeChain)
        If UCase$(includeChain(k)) = UCase$(path) Then
            t = includeChain(k)
            For j = k + 1 To UBound(includeChain)
                If j = k + 1 Then t = t + " includes " Else t = t + ", which includes "
                t = t + includeChain(j)
            Next j
            If UBound(includeChain) = k Then t = t + " includes " Else t = t + ", which includes "
            IncludeChainText$ = t + path
            Exit Function
        End If
    Next k
End Function

Sub IncludeChainPush (path As String)
    Dim n As Integer
    n = UBound(includeChain) + 1
    ReDim _Preserve As String includeChain(n)
    includeChain(n) = path
End Sub

Sub IncludeChainPop
    If UBound(includeChain) > 0 Then ReDim _Preserve As String includeChain(UBound(includeChain) - 1)
End Sub

Function IsDataLine (fline As String)
    ' qbjs+: True for "DATA ..." and "10 DATA ..."
    Dim t As String
    Dim k As Integer
    IsDataLine = False
    t = UCase$(LTrim$(fline))
    k = 1
    While k <= Len(t) AndAlso Mid$(t, k, 1) >= "0" AndAlso Mid$(t, k, 1) <= "9"
        k = k + 1
    Wend
    If k > 1 Then t = LTrim$(Mid$(t, k))
    If Left$(t, 4) <> "DATA" Then Exit Function
    If Len(t) = 4 OrElse Mid$(t, 5, 1) = " " OrElse Mid$(t, 5, 1) = Chr$(9) Then IsDataLine = True
End Function

Function SplitDataItems (dstr As String, items() As String)
    ' qbjs+: splits the text after DATA into items, as JavaScript string literals.
    ' Items are separated by commas outside quotes, and an unquoted colon ends the list.
    ' A quoted item is the text between the quotes; an unquoted one is trimmed.
    Dim As Integer k, n, inQuote, quoted, atEnd
    Dim As String ch, cur, qtext
    n = 0
    cur = ""
    qtext = ""
    inQuote = False
    quoted = False
    atEnd = False
    ReDim As String items(0)
    For k = 1 To Len(dstr) + 1
        If k > Len(dstr) Then
            ch = ","
            atEnd = True
        Else
            ch = Mid$(dstr, k, 1)
        End If
        If inQuote AndAlso Not atEnd Then
            If ch = Chr$(34) Then
                inQuote = False
            Else
                qtext = qtext + ch
            End If
        ElseIf ch = Chr$(34) Then
            inQuote = True
            quoted = True
            qtext = ""
        ElseIf ch = "," Or ch = ":" Then
            n = n + 1
            ReDim _Preserve As String items(n)
            If quoted Then
                items(n) = JSStringLiteral(qtext)
            Else
                items(n) = JSStringLiteral(String.Trim(cur))
            End If
            cur = ""
            qtext = ""
            quoted = False
            If ch = ":" Then Exit For
        ElseIf Not quoted Then
            cur = cur + ch
        End If
    Next k
    SplitDataItems = n
End Function

Function JSStringLiteral$ (text As String)
    JSStringLiteral = Chr$(34) + String.Replace(String.Replace(text, "\", "\\"), Chr$(34), "\" + Chr$(34)) + Chr$(34)
End Function

Sub AddSubLines (lineIndex As Integer, fline As String)
    Dim quoteDepth As Integer
    quoteDepth = 0
    Dim i As Integer
    For i = 1 To Len(fline)
        Dim c As String
        c = Mid$(fline, i, 1)
        If c = Chr$(34) Then
            If quoteDepth = 0 Then
                quoteDepth = 1
            Else
                quoteDepth = 0
            End If
        End If
        If quoteDepth = 0 And c = ":" Then
            AddLine lineIndex, Left$(fline, i - 1)
            fline = Right$(fline, Len(fline) - i)
            i = 0
        End If
    Next i

    AddLine lineIndex, fline
End Sub

Sub FindMethods
    Dim i As Integer
    Dim pcount As Integer
    Dim rawJS As Integer
    ReDim As String parts(0)
    For i = 1 To UBound(lines)
        pcount = Split(lines(i).text, " ", parts())
        Dim word As String: word = UCase$(parts(1))


        If word = "$IF" And pcount > 1 Then
            If UCase$(parts(2)) = "JAVASCRIPT" Then rawJS = True
        End If
        If Left$(word, 4) = "$END" And rawJS Then rawJS = False
        If rawJS Then _Continue

        If word = "FUNCTION" Or word = "SUB" Then
            ' Find start and end parameters, if present to get argument list
            Dim mstr As String
            Dim argstr As String
            Dim pstart As Integer
            Dim mname As String
            Dim pend
            Dim mrtype As String ' qbjs+: the type in "FUNCTION f (...) AS type", or ""
            Dim mrest As String
            mrtype = ""
            mstr = Join(parts(), 2, -1, " ")
            pstart = InStr(mstr, "(")
            If pstart = 0 Then
                argstr = ""
                mname = mstr
                ' qbjs+: FUNCTION f AS type, without parentheses: the name is the first word
                If pcount >= 4 Then
                    If UCase$(parts(3)) = "AS" Then
                        mname = parts(2)
                        mrtype = Join(parts(), 4, -1, " ")
                    End If
                End If
            Else
                mname = String.Trim(Left$(mstr, pstart - 1))
                mstr = Mid$(mstr, pstart + 1)
                pend = _InStrRev(mstr, ")")
                argstr = Left$(mstr, pend - 1)
                mrest = String.Trim(Mid$(mstr, pend + 1))
                If UCase$(Left$(mrest, 3)) = "AS " Then mrtype = String.Trim(Mid$(mrest, 4))
            End If
            If mrtype <> "" Then
                mrtype = UCase$(mrtype)
                If Left$(mrtype, 9) = "UNSIGNED " Or Left$(mrtype, 10) = "_UNSIGNED " Then
                    mrtype = NormalizeType("_UNSIGNED " + String.Trim(Mid$(mrtype, InStr(mrtype, " ") + 1)))
                Else
                    mrtype = NormalizeType(mrtype)
                End If
            End If

            ReDim As String arga(0)

            Dim m As Method
            m.line = i
            m.lastLine = -1
            m.type = word
            m.name = mname
            m.argc = ListSplit(argstr, arga())
            m.args = ""
            ReDim As Argument args(0)

            If UBound(arga) > 0 Then
                Dim a As Integer
                Dim args As String
                args = ""
                For a = 1 To m.argc
                    ReDim As String aparts(0)
                    Dim apcount As Integer
                    Dim argname As String
                    Dim isArray As String: isArray = "false"
                    apcount = Split(arga(a), " ", aparts())
                    argname = aparts(1)
                    If String.EndsWith(argname, "()") Then
                        isArray = "true"
                        argname = Left$(argname, Len(argname) - 2)
                    End If
                    If apcount > 2 Then
                        Dim typeName As String
                        typeName = UCase$(aparts(3))
                        If apcount > 3 Then
                            If typeName = "UNSIGNED" Or typeName = "_UNSIGNED" Then
                                typeName = NormalizeType("_UNSIGNED " + UCase$(aparts(4)))
                            End If
                        End If
                        'args = args + argname + ":" + UCase$(aparts(3)) + ":" + isArray
                        args = args + argname + ":" + typeName + ":" + isArray
                    Else
                        If qbNames Then
                            args = args + argname + ":" + DataTypeFromName(argname) + ":" + isArray ' qbjs+: a$() is a STRING array
                        Else
                            args = args + argname + ":" + DataTypeFromName(aparts(1)) + ":" + isArray
                        End If
                    End If
                    If a <> m.argc Then
                        args = args + ","
                    End If
                Next a
                m.args = args
            End If

            AddMethod m, "", True
            ' qbjs+: the declared return type, if any (AddMethod takes it from the suffix)
            If word = "FUNCTION" AndAlso mrtype <> "" Then methods(UBound(methods)).returnType = mrtype
        ElseIf word = "END" AndAlso UBound(parts) > 1 Then
            word = UCase$(parts(2))
            If word = "FUNCTION" Or word = "SUB" Then
                If UBound(methods) > 0 Then
                    methods(UBound(methods)).lastLine = i
                End If
            End If
        End If
    Next i
End Sub

' TODO: look at refactoring this - do we really need 3 different variations of a split function?
Function Split (sourceString As String, delimiter As String, results() As String)
    ' Modified version of:
    ' https://www.qb64.org/forum/index.php?topic=1073.msg102711#msg102711
    Dim cstr As String
    Dim As Long p, curpos, arrpos, dpos

    ' Make a copy of the source string
    cstr = sourceString

    ' Special case if the delimiter is space, remove all excess space
    If delimiter = " " Then
        cstr = RTrim$(LTrim$(cstr))
        p = InStr(cstr, "  ")
        While p > 0
            cstr = Mid$(cstr, 1, p - 1) + Mid$(cstr, p + 1)
            p = InStr(cstr, "  ")
        Wend
    End If
    curpos = 1
    arrpos = 0
    dpos = InStr(curpos, cstr, delimiter)
    Do Until dpos = 0
        arrpos = arrpos + 1
        ReDim _Preserve As String results(arrpos)
        results(arrpos) = Mid$(cstr, curpos, dpos - curpos)
        curpos = dpos + Len(delimiter)
        dpos = InStr(curpos, cstr, delimiter)
    Loop
    arrpos = arrpos + 1
    ReDim _Preserve As String results(arrpos)
    results(arrpos) = Mid$(cstr, curpos)

    Split = arrpos
End Function


' String literal-aware split
Function SLSplit (sourceString As String, results() As String, escapeStrings As Integer)
    Dim cstr As String
    Dim As Long p, curpos, arrpos, dpos

    cstr = String.Trim(sourceString)

    ReDim As String results(0)

    Dim lastChar As String
    Dim quoteMode As Integer
    Dim result As String
    Dim count As Integer
    Dim i As Integer
    For i = 1 To Len(cstr)
        Dim As String c, c2
        c = Mid$(cstr, i, 1)
        c2 = Mid$(cstr, i, 2)

        Dim oplen As Integer
        oplen = FindOperator(c, c2)

        If c = Chr$(34) Then
            quoteMode = Not quoteMode
            result = result + c

            ' This is not the most intuitive place for this...
            ' If we find a string then escape any backslashes
            If Not quoteMode And escapeStrings Then
                result = String.Replace(result, "\", "\\")
            End If

        ElseIf c = " " Then
            If quoteMode Then
                result = result + c

            ElseIf lastChar = " " Then
                ' extra space, move along

            Else
                count = UBound(results) + 1
                ReDim _Preserve As String results(count)
                results(count) = result
                result = ""
            End If

        ElseIf oplen Then
            If quoteMode Then
                If oplen = 2 Then
                    result = result + c2
                    i = i + 1
                Else
                    result = result + c
                End If
            Else
                If result <> "" Then
                    count = UBound(results) + 1
                    ReDim _Preserve As String results(count)
                    results(count) = result
                End If
                count = UBound(results) + 1
                ReDim _Preserve As String results(count)
                If oplen = 2 Then
                    results(count) = c2
                    i = i + 1
                Else
                    results(count) = c
                End If
                result = ""
            End If

        Else
            result = result + c
        End If

        lastChar = c
    Next i

    ' add the leftover last segment
    If result <> "" Then
        count = UBound(results) + 1
        ReDim _Preserve As String results(count)
        results(count) = result
    End If

    SLSplit = UBound(results)
End Function

Function FindOperator (c As String, c2 As String)

    If c2 = ">=" Then
        FindOperator = 2
    ElseIf c2 = "<=" Then
        FindOperator = 2
    ElseIf c2 = "<>" Then
        FindOperator = 2
    ElseIf c = "=" Then
        FindOperator = 1
    ElseIf c = "+" Then
        FindOperator = 1
    ElseIf c = "-" Then
        FindOperator = 1
    ElseIf c = "/" Then
        FindOperator = 1
    ElseIf c = "\" Then
        FindOperator = 1
    ElseIf c = "*" Then
        FindOperator = 1
    ElseIf c = "^" Then
        FindOperator = 1
    ElseIf c = "," Then
        FindOperator = 1
    Else
        FindOperator = 0
    End If
End Function

Sub CheckParen (sourceString As String, lineNumber As Long)
    Dim i As Integer
    Dim quoteMode As Integer
    Dim paren As Integer
    For i = 1 To Len(sourceString)
        Dim c As String
        c = Mid$(sourceString, i, 1)

        If c = Chr$(34) Then
            quoteMode = Not quoteMode

        ElseIf quoteMode Then
            ' skip the remaining checks and move to the next char

        ElseIf c = "(" Then
            paren = paren + 1

        ElseIf c = ")" Then
            paren = paren - 1
        End If
    Next i

    If paren < 0 Then
        AddError lineNumber, "Missing ("
    ElseIf paren > 0 Then
        AddError lineNumber, "Missing )"
    End If
End Sub

' String literal-aware split - copy
Function SLSplit2 (sourceString As String, results() As String)
    Dim cstr As String
    Dim As Long p, curpos, arrpos, dpos

    cstr = String.Trim(sourceString)

    ReDim As String results(0)

    Dim lastChar As String
    Dim quoteMode As Integer
    Dim result As String
    Dim paren As Integer
    Dim count As Integer
    Dim i As Integer
    For i = 1 To Len(cstr)
        Dim c As String
        c = Mid$(cstr, i, 1)

        If c = Chr$(34) Then
            quoteMode = Not quoteMode
            result = result + c

        ElseIf quoteMode Then
            result = result + c

        ElseIf c = "(" Then
            paren = paren + 1
            result = result + c

        ElseIf c = ")" Then
            paren = paren - 1
            result = result + c

        ElseIf paren > 0 Then
            result = result + c

        ElseIf c = " " Then
            If lastChar = " " Then
                ' extra space, move along

            Else
                count = UBound(results) + 1
                ReDim _Preserve As String results(count)
                results(count) = result
                result = ""
            End If
        Else
            result = result + c
        End If

        lastChar = c
    Next i

    ' add the leftover last segment
    If result <> "" Then
        count = UBound(results) + 1
        ReDim _Preserve As String results(count)
        results(count) = result
    End If

    SLSplit2 = UBound(results)
End Function


' qbjs+: _IIF(condition, ifTrue, ifFalse) (QB64-PE 4.0; IIF without the prefix) as a JavaScript
' conditional. The condition is true when it is not zero, and only the value chosen is worked out,
' so IIF(n <> 0, 10 / n, 0) is safe and the other value's FUNCTIONs are not called.
Function ConvertIIf$ (fname As String, args As String, lineNumber As Integer)
    ReDim iifArgs(0) As String
    Dim As Integer iifCount
    iifCount = ListSplit(args, iifArgs())
    If iifCount <> 3 Or String.Trim(iifArgs(1)) = "" Or String.Trim(iifArgs(2)) = "" Or String.Trim(iifArgs(3)) = "" Then
        AddError lineNumber, UCase$(fname) + " needs 3 values: " + UCase$(fname) + "(condition, ifTrue, ifFalse)"
        ConvertIIf = "(0)"
        Exit Function
    End If
    ConvertIIf = "((" + ConvertExpression(iifArgs(1), lineNumber) + ") ? (" + ConvertExpression(iifArgs(2), lineNumber) + ") : (" + ConvertExpression(iifArgs(3), lineNumber) + "))"
End Function

Function ListSplit (sourceString As String, results() As String)
    Dim cstr As String
    Dim As Long p, curpos, arrpos, dpos

    cstr = String.Trim(sourceString)

    ReDim As String results(0)

    Dim quoteMode As Integer
    Dim result As String
    Dim count As Integer
    Dim paren As Integer
    Dim i As Integer
    For i = 1 To Len(cstr)
        Dim c As String
        c = Mid$(cstr, i, 1)

        If c = Chr$(34) Then
            quoteMode = Not quoteMode
            result = result + c

        ElseIf quoteMode Then
            result = result + c

        ElseIf c = "(" Then
            paren = paren + 1
            result = result + c

        ElseIf c = ")" Then
            paren = paren - 1
            result = result + c

        ElseIf paren > 0 Then
            result = result + c

        ElseIf c = "," Then

            count = UBound(results) + 1
            ReDim _Preserve As String results(count)
            results(count) = result
            result = ""
        Else
            result = result + c
        End If

    Next i

    ' add the leftover last segment
    If result <> "" Then
        count = UBound(results) + 1
        ReDim _Preserve As String results(count)
        results(count) = result
    End If

    ListSplit = UBound(results)
End Function

' TODO: This copy and paste approach has gotten completely out of hand.
'       I need to just bite the bullet and really implement a genericized
'       version that can be used for multiple scenarios
Function PrintSplit (sourceString As String, results() As String)
    Dim cstr As String
    Dim As Long p, curpos, arrpos, dpos

    cstr = String.Trim(sourceString)

    ReDim As String results(0)

    Dim quoteMode As Integer
    Dim result As String
    Dim count As Integer
    Dim paren As Integer
    Dim i As Integer
    For i = 1 To Len(cstr)
        Dim c As String
        c = Mid$(cstr, i, 1)

        If c = Chr$(34) Then
            quoteMode = Not quoteMode
            result = result + c

        ElseIf quoteMode Then
            result = result + c

        ElseIf c = "(" Then
            paren = paren + 1
            result = result + c

        ElseIf c = ")" Then
            paren = paren - 1
            result = result + c

        ElseIf paren > 0 Then
            result = result + c

        ElseIf c = "," Or c = ";" Then
            ' add the previous expression
            If result <> "" Then
                count = UBound(results) + 1
                ReDim _Preserve As String results(count)
                results(count) = result
                result = ""
            End If

            ' add the delimiter too
            count = UBound(results) + 1
            ReDim _Preserve As String results(count)
            results(count) = c
        Else
            result = result + c
            ' Handle the special case for the USING keyword
            If UCase(Trim$(result)) = "USING" Then
                count = UBound(results) + 1
                ReDim _Preserve As String results(count)
                results(count) = "USING"
                result = ""
            End If
        End If

    Next i

    ' add the leftover last segment
    If result <> "" Then
        count = UBound(results) + 1
        ReDim _Preserve As String results(count)
        results(count) = result
    End If

    PrintSplit = UBound(results)
End Function

Sub PrintMethods
    Print ""
    Print "Methods"
    Print "------------------------------------------------------------"
    Dim i As Integer
    For i = 1 To UBound(methods)
        Dim m As Method
        m = methods(i)
        Print Str$(m.line) + ": " + m.type + " - " + m.name + " [" + m.jsname + "] - " + m.returnType + " - " + m.args
    Next i
End Sub

Sub PrintTypes
    Print ""
    Print "Types"
    Print "------------------------------------------------------------"
    Dim i As Integer
    For i = 1 To UBound(types)
        Dim t As QBType
        t = types(i)
        Print Str$(t.line) + ": " + t.name ' + " - " + m.args
        Dim v As Integer
        For v = 1 To UBound(typeVars)
            If typeVars(i).typeId = i Then
                Print "  -> " + typeVars(v).name + ": " + typeVars(v).type
            End If
        Next v
    Next i
End Sub

Sub CopyMethod (fromMethod As Method, toMethod As Method)
    toMethod.type = fromMethod.type
    toMethod.name = fromMethod.name
    toMethod.returnType = fromMethod.returnType
    toMethod.name = fromMethod.name
    toMethod.uname = fromMethod.uname
    toMethod.argc = fromMethod.argc
    toMethod.args = fromMethod.args
    toMethod.jsname = fromMethod.jsname
    toMethod.sync = fromMethod.sync
End Sub

Sub AddMethod (m As Method, prefix As String, sync As Integer)
    Dim mcount: mcount = UBound(methods) + 1
    ReDim _Preserve As Method methods(mcount)
    If m.type = "FUNCTION" Then
        m.returnType = DataTypeFromName(m.name)
    End If
    m.uname = UCase$(RemoveSuffix(m.name))
    m.jsname = MethodJS(m, prefix)
    m.sync = sync
    methods(mcount) = m
End Sub

Sub AddLocalMethod (m As Method)
    Dim mcount: mcount = UBound(localMethods) + 1
    ReDim _Preserve As Method localMethods(mcount)
    m.uname = UCase$(RemoveSuffix(m.name))
    m.jsname = m.name
    m.sync = True
    localMethods(mcount) = m
End Sub

Sub AddExportMethod (om As Method, prefix As String)
    Dim m As Method
    OBJ.Assign m, om
    Dim mcount: mcount = UBound(exportMethods) + 1
    ReDim _Preserve As Method exportMethods(mcount)
    If m.type = "FUNCTION" Then
        m.returnType = DataTypeFromName(m.name)
    End If
    m.uname = UCase$(RemoveSuffix(m.name))
    m.jsname = MethodJS(m, prefix)
    m.uname = UCase$(prefix) + m.uname
    m.name = prefix + m.name
    m.sync = True
    exportMethods(mcount) = m
End Sub

Sub AddLibMethod (m As Method)
    If activeModule = undefined Then Exit Sub

    Dim libMethods(0) As Method
    libMethods = activeModule.exportMethods
    Dim mcount: mcount = UBound(libMethods) + 1
    ReDim _Preserve As Method libMethods(mcount)
    If m.type = "FUNCTION" Then
        m.returnType = DataTypeFromName(m.name)
    End If
    m.uname = UCase$(RemoveSuffix(m.name))
    m.sync = True 'sync
    libMethods(mcount) = m
End Sub

Sub AddExportConst (ov As Variable, prefix As String)
    Dim v As Variable
    OBJ.Assign v, ov
    v.name = prefix + v.name
    AddVariable v, exportConsts()
End Sub

Sub AddLibConst (vname As String)
    If activeModule = undefined Then Exit Sub

    Dim v As Variable
    v.type = "CONST"
    v.name = vname
    v.isConst = True
    AddVariable v, activeModule.exportConsts
End Sub

Sub AddGXMethod (mtype As String, mname As String, sync As Integer)
    Dim mcount: mcount = UBound(methods) + 1
    ReDim _Preserve As Method methods(mcount)
    Dim m As Method
    m.type = mtype
    m.name = mname
    m.uname = UCase$(m.name)
    m.sync = sync
    m.builtin = True
    m.jsname = GXMethodJS(RemoveSuffix(mname))
    If mtype = "FUNCTION" Then
        m.returnType = DataTypeFromName(mname)
    End If
    methods(mcount) = m
End Sub

Sub AddQBMethod (mtype As String, mname As String, sync As Integer)
    Dim m As Method
    m.type = mtype
    m.name = mname
    m.builtin = True
    AddMethod m, "QB.", sync
    If InStr(mname, "_") = 1 Then
        ' Register the method again without the "_" prefix
        Dim m2 As Method
        CopyMethod methods(UBound(methods)), m2
        m2.name = Mid$(mname, 2)
        m2.uname = UCase$(RemoveSuffix(m2.name))
        m2.builtin = True
        Dim mcount: mcount = UBound(methods) + 1
        ReDim _Preserve As Method methods(mcount)
        methods(mcount) = m2
    End If
End Sub

Sub AddNativeMethod (mtype As String, mname As String, jsname As String, sync As Integer)
    Dim m As Method
    m.type = mtype
    m.name = mname
    m.uname = UCase$(m.name)
    m.jsname = jsname
    m.sync = sync
    m.builtin = True

    Dim mcount: mcount = UBound(methods) + 1
    ReDim _Preserve As Method methods(mcount)
    methods(mcount) = m
End Sub

Sub AddLine (lineIndex As Integer, fline As String)
    __AddLine lineIndex, fline
End Sub

Sub __AddLine (lineIndex As Integer, fline As String)
    Dim lcount As Integer: lcount = UBound(lines) + 1
    ReDim _Preserve As CodeLine lines(lcount)
    lines(lcount).line = lineIndex
    lines(lcount).text = fline
    lines(lcount).module = activeModule
End Sub

Sub AddJSLine (sourceLine As Integer, jsline As String)
    Dim lcount As Integer: lcount = UBound(jsLines) + 1
    ReDim _Preserve As CodeLine jsLines(lcount)
    jsLines(lcount).line = sourceLine
    jsLines(lcount).text = jsline
    ' qbjs+: the source line's number and file (module or include, see SourceLocation), for
    ' getSourceLine and getSourceFile. They are found now: lines() is the file being compiled
    ' only until the next one is compiled, and all of them add to jsLines (the main program
    ' last), so after the compile a module's sourceLine would be read from the main program.
    If sourceLine > 0 AndAlso sourceLine <= UBound(lines) Then
        jsLines(lcount).srcLine = lines(sourceLine).line
        jsLines(lcount).module = lines(sourceLine).module
    End If
End Sub

Sub AddWarning (sourceLine As Integer, msgText As String)
    If errCopyMode Then Exit Sub ' qbjs+: the main program has reported it
    Dim lcount As Integer: lcount = UBound(warnings) + 1
    ReDim _Preserve As CodeLine warnings(lcount)
    Dim l As Integer
    If (sourceLine > 0) Then
        l = lines(sourceLine).line
    End If

    warnings(lcount).line = l
    warnings(lcount).text = msgText
    warnings(lcount).moduleId = currentModuleId
    warnings(lcount).module = lines(sourceLine).module
End Sub

' qbjs+: an error on a source line of the file being read (activeModule, undefined for the
' program), for a line that has no entry in lines(), such as an $INCLUDE line
Sub AddSourceError (lineNumber As Integer, msgText As String)
    If errCopyMode Then Exit Sub
    Dim lcount As Integer: lcount = UBound(warnings) + 1
    ReDim _Preserve As CodeLine warnings(lcount)
    warnings(lcount).line = lineNumber
    warnings(lcount).text = msgText
    warnings(lcount).moduleId = currentModuleId
    warnings(lcount).module = activeModule
    warnings(lcount).mtype = MERROR
End Sub

Sub AddError (sourceLine As Integer, msgText As String)
    If errCopyMode Then Exit Sub ' qbjs+: the main program has reported it
    AddWarning sourceLine, msgText
    warnings(UBound(warnings)).mtype = MERROR
End Sub

Sub AddConst (vname As String, methodName As String)
    Dim v As Variable
    v.type = "CONST"
    v.name = vname
    v.isConst = True
    If qbNames AndAlso RemoveSuffix(vname) <> vname Then
        ' qbjs+: FindVariable compares names without their suffix, so CONST HELLO$ = "hi"
        ' is kept as HELLO (suffixed, so a bare HELLO is another name), with the JavaScript
        ' name it is declared with (see ConstJSName)
        v.name = RemoveSuffix(vname)
        v.jsname = ConstJSName(vname)
        v.suffixed = True
    End If
    If methodName = "" Then
        AddVariable v, globalVars()
    Else
        AddVariable v, localVars()
    End If
End Sub

' qbjs+: the JavaScript name of a CONST. With qbNames a suffix becomes a tag, as for
' variables, so CONST N% = 3 is "const N$ci = 3" (N% is not a JavaScript name). Otherwise,
' and without a suffix, the name is used as it is.
Function ConstJSName$ (cname As String)
    ConstJSName = String.Replace(cname, ".", "$_")
    If qbNames AndAlso RemoveSuffix(cname) <> cname Then
        ConstJSName = VarJSName(cname) + "$c" + TypeTag(NormalizeType(DataTypeFromName(cname)))
    End If
End Function

Sub AddGXConst (vname As String)
    Dim v As Variable
    v.type = "CONST"
    v.name = vname
    If vname = "GX_TRUE" Then
        v.jsname = "GX.TRUE"
    ElseIf vname = "GX_FALSE" Then
        v.jsname = "GX.FALSE"
    Else
        Dim jsname As String
        jsname = Mid$(vname, 3, Len(vname) - 2)
        If Left$(jsname, 1) = "_" Then jsname = Right$(jsname, Len(jsname) - 1)
        v.jsname = "GX." + jsname
    End If
    v.isConst = True
    AddVariable v, globalVars()
End Sub

Sub AddQBConst (vname As String)
    Dim v As Variable
    v.type = "CONST"
    v.name = vname
    v.jsname = "QB." + vname
    v.isConst = True
    AddVariable v, globalVars()
    If InStr(vname, "_") = 1 Then
        Dim v2 As Variable
        v2.type = v.type
        v2.name = Mid$(v.name, 2)
        v2.jsname = v.jsname
        v2.isConst = v.isConst
        AddVariable v2, globalVars()
    End If
End Sub

Sub AddGlobal (vname As String, vtype As String, arraySize As Integer)
    Dim v As Variable
    v.type = vtype
    v.name = vname
    v.isArray = arraySize > -1
    v.arraySize = arraySize
    AddVariable v, globalVars()
End Sub

Sub AddLocal (vname As String, vtype As String, arraySize As Integer)
    Dim v As Variable
    v.type = vtype
    v.name = vname
    v.isArray = arraySize > -1
    v.arraySize = arraySize
    AddVariable v, localVars()
End Sub

Sub AddVariable (bvar As Variable, vlist() As Variable)
    Dim vcount: vcount = UBound(vlist) + 1
    ReDim _Preserve As Variable vlist(vcount)
    Dim nvar As Variable
    nvar.type = NormalizeType(bvar.type)
    nvar.name = bvar.name
    nvar.jsname = bvar.jsname
    nvar.isConst = bvar.isConst
    nvar.isArray = bvar.isArray
    nvar.arraySize = bvar.arraySize
    nvar.typeId = bvar.typeId
    nvar.fixedLen = bvar.fixedLen
    nvar.suffixed = bvar.suffixed
    nvar.dims = bvar.dims ' qbjs+

    If nvar.jsname = "" Then
        nvar.jsname = VarJSName(nvar.name)
        bvar.jsname = nvar.jsname
    End If
    If IsJSReservedWord(nvar.jsname) Then
        nvar.jsname = nvar.jsname + "_" + GenJSName$
        bvar.jsname = nvar.jsname
    End If

    vlist(vcount) = nvar
End Sub

Function NormalizeType$ (itype As String)
    ' Replace non-underscore prefixed type names with the underscore version
    Dim otype As String

    If itype = "BIT" Then
        otype = "_BIT"
    ElseIf itype = "_UNSIGNED BIT" Then
        otype = "_UNSIGNED _BIT"
    ElseIf itype = "UNSIGNED _BIT" Then
        otype = "_UNSIGNED _BIT"
    ElseIf itype = "UNSIGNED BIT" Then
        otype = "_UNSIGNED _BIT"
    ElseIf itype = "BYTE" Then
        otype = "_BYTE"
    ElseIf itype = "_UNSIGNED BYTE" Then
        otype = "_UNSIGNED _BYTE"
    ElseIf itype = "UNSIGNED _BYTE" Then
        otype = "_UNSIGNED _BYTE"
    ElseIf itype = "UNSIGNED BYTE" Then
        otype = "_UNSIGNED _BYTE"
    ElseIf itype = "UNSIGNED INTEGER" Then
        otype = "_UNSIGNED INTEGER"
    ElseIf itype = "UNSIGNED LONG" Then
        otype = "_UNSIGNED LONG"
    ElseIf itype = "INTEGER64" Then
        otype = "_INTEGER64"
    ElseIf itype = "_UNSIGNED INTEGER64" Then
        otype = "_UNSIGNED _INTEGER64"
    ElseIf itype = "UNSIGNED _INTEGER64" Then
        otype = "_UNSIGNED _INTEGER64"
    ElseIf itype = "UNSIGNED INTEGER64" Then
        otype = "_UNSIGNED _INTEGER64"
    ElseIf itype = "FLOAT" Then
        otype = "_FLOAT"
    ElseIf itype = "OFFSET" Then
        otype = "_OFFSET"
    ElseIf itype = "_UNSIGNED OFFSET" Then
        otype = "_UNSIGNED _OFFSET"
    ElseIf itype = "UNSIGNED _OFFSET" Then
        otype = "_UNSIGNED _OFFSET"
    ElseIf itype = "UNSIGNED OFFSET" Then
        otype = "_UNSIGNED _OFFSET"
    Else
        otype = itype
    End If

    NormalizeType = otype
End Function

Sub AddType (t As QBType)
    Dim tcount: tcount = UBound(types) + 1
    ReDim _Preserve As QBType types(tcount)
    types(tcount) = t
End Sub

Sub AddSystemType (tname As String, args As String)
    Dim t As QBType
    t.name = tname
    AddType t
    Dim typeId As Integer
    typeId = UBound(types)
    Dim count As Integer
    ReDim As String pairs(0)
    count = Split(args, ",", pairs())
    Dim i As Integer
    For i = 1 To UBound(pairs)
        ReDim As String nv(0)
        count = Split(pairs(i), ":", nv())
        Dim tvar As Variable
        tvar.typeId = typeId
        tvar.name = nv(1)
        tvar.type = UCase$(nv(2))
        AddVariable tvar, typeVars()
    Next i
End Sub

Function MainEnd
    If programMethods = 0 Then
        MainEnd = UBound(lines)
    Else
        MainEnd = methods(1).line - 1
    End If
End Function

Function RemoveSuffix$ (vname As String)
    Dim i As Integer
    Dim done As Integer
    Dim c As String
    vname = String.Trim(vname)
    i = Len(vname)
    While Not done
        c = Mid$(vname, i, 1)
        If c = "`" Or c = "%" Or c = "&" Or c = "$" Or c = "~" Or c = "!" Or c = "#" Then
            i = i - 1
        Else
            done = True
        End If
    Wend
    RemoveSuffix = Left$(vname, i)
End Function

Function IsJSReservedWord (vname As String)
    Dim As Integer found, i
    For i = 1 To UBound(jsReservedWords)
        If jsReservedWords(i) = vname Then
            found = True
            Exit For
        End If
    Next i
    IsJSReservedWord = found
End Function

Function DataTypeFromName$ (vname As String)
    Dim dt As String
    If String.EndsWith(vname, "$") Then
        dt = "STRING"
    ElseIf String.EndsWith(vname, "`") Then
        dt = "_BIT"
    ElseIf String.EndsWith(vname, "%%") Then
        dt = "_BYTE"
    ElseIf String.EndsWith(vname, "~%") Then
        dt = "_UNSIGNED INTEGER"
    ElseIf String.EndsWith(vname, "%") Then
        dt = "INTEGER"
    ElseIf String.EndsWith(vname, "~&&") Then
        dt = "_UNSIGNED INTEGER64"
    ElseIf String.EndsWith(vname, "&&") Then
        dt = "_INTEGER64"
    ElseIf String.EndsWith(vname, "~&") Then
        dt = "_UNSIGNED LONG"
    ElseIf String.EndsWith(vname, "##") Then
        dt = "_FLOAT"
    ElseIf String.EndsWith(vname, "#") Then
        dt = "DOUBLE"
    ElseIf String.EndsWith(vname, "~%&") Then
        dt = "_UNSIGNED _OFFSET"
    ElseIf String.EndsWith(vname, "%&") Then
        dt = "_OFFSET"
    ElseIf String.EndsWith(vname, "&") Then
        dt = "LONG"
    ElseIf String.EndsWith(vname, "!") Then
        dt = "SINGLE"
    Else
        dt = "SINGLE"
    End If

    DataTypeFromName = dt
End Function

Function Join$ (parts() As String, startIndex As Integer, endIndex As Integer, delimiter As String)
    If endIndex = -1 Then endIndex = UBound(parts)
    Dim s As String
    Dim i As Integer
    For i = startIndex To endIndex
        s = s + parts(i)
        If i <> UBound(parts) Then
            s = s + delimiter
        End If
    Next i
    Join = s
End Function

Function GetMapKeys (map)
    Dim keys(0) As Object
    keys = OBJ.Keys(map)
    Dim size As Integer
    size = UBound(keys) - 2
    Dim results(size) As String
    Dim i As Integer
    For i = 3 To UBound(keys)
        results(i-2) = keys(i)       
    Next i 
    GetMapKeys = results
End Function

Function MethodJS$ (m As Method, prefix As String)
    Dim jsname As String
    jsname = prefix
    If m.dynamic <> True Then
        If m.type = "FUNCTION" Then
            jsname = jsname + "func_"
        Else
            jsname = jsname + "sub_"
        End If
    End If

    Dim i As Integer
    Dim c As String
    Dim a As Integer
    For i = 1 To Len(m.name)
        c = Mid$(m.name, i, 1)
        a = Asc(c)

        If a = 46 Then
            ' replace period with underscore
            jsname = jsname + "_"

        ElseIf (a >= 65 And a <= 90) Or (a >= 97 And a <= 122) Or _
           (a >= 48 And a <= 57) Or a = 95 Then
            ' uppercase, lowercase, numbers, and -
            jsname = jsname + c
        End If
    Next i

    MethodJS = jsname
End Function

Function GXMethodJS$ (mname As String)
    Dim jsname As String
    Dim startIdx As Integer
    If InStr(mname, "GXSTR") = 1 Then
        jsname = "GXSTR."
        startIdx = 7
    Else
        jsname = "GX."
        startIdx = 3
    End If
    jsname = jsname + LCase$(Mid$(mname, startIdx, 1))

    Dim i As Integer
    Dim c As String
    Dim a As Integer
    For i = startIdx + 1 To Len(mname)
        c = Mid$(mname, i, 1)
        a = Asc(c)
        ' uppercase, lowercase, numbers, - and .
        If (a >= 65 And a <= 90) Or (a >= 97 And a <= 122) Or (a >= 48 And a <= 57) Or a = 95 Or a = 46 Then
            jsname = jsname + c
        End If
    Next i

    GXMethodJS = jsname
End Function

Sub InitJSReservedWords
    jsReservedWords(1) = "abstract"
    jsReservedWords(2) = "arguments"
    jsReservedWords(3) = "await"
    jsReservedWords(4) = "boolean"
    jsReservedWords(5) = "break"
    ' byte, case
    jsReservedWords(6) = "catch"
    jsReservedWords(7) = "char"
    jsReservedWords(8) = "class"
    ' const, continue
    jsReservedWords(9) = "debugger"
    jsReservedWords(10) = "default"
    jsReservedWords(11) = "delete"
    ' do, double, else
    jsReservedWords(12) = "enum"
    jsReservedWords(13) = "eval"
    ' export
    jsReservedWords(14) = "extends"
    jsReservedWords(15) = "false"
    jsReservedWords(16) = "final"
    jsReservedWords(17) = "finally"
    ' float, for, function, goto, if
    jsReservedWords(18) = "implements"
    ' import
    jsReservedWords(19) = "instanceof"
    ' int
    jsReservedWords(20) = "interface"
    ' let, long
    jsReservedWords(21) = "native"
    jsReservedWords(22) = "new"
    jsReservedWords(23) = "null"
    jsReservedWords(24) = "package"
    jsReservedWords(25) = "private"
    jsReservedWords(26) = "protected"
    jsReservedWords(27) = "public"
    ' return, short, static
    jsReservedWords(28) = "super"
    jsReservedWords(29) = "switch"
    jsReservedWords(30) = "synchronized"
    jsReservedWords(31) = "this"
    jsReservedWords(32) = "throw"
    jsReservedWords(33) = "throws"
    jsReservedWords(34) = "transient"
    jsReservedWords(35) = "true"
    jsReservedWords(36) = "try"
    jsReservedWords(37) = "typeof"
    jsReservedWords(38) = "var"
    jsReservedWords(39) = "void"
    jsReservedWords(40) = "volitile"
    ' while
    jsReservedWords(41) = "with"
    jsReservedWords(42) = "yield"
    jsReservedWords(43) = "window"
    jsReservedWords(44) = "document"
    jsReservedWords(45) = "location"
    jsReservedWords(46) = "global"
    jsReservedWords(47) = "history"
    jsReservedWords(48) = "setTimeout"
    jsReservedWords(49) = "setInterval"
    jsReservedWords(50) = "alert"
    jsReservedWords(51) = "confirm"
    jsReservedWords(52) = "prompt"
    jsReservedWords(53) = "require"
    jsReservedWords(54) = "process"
    jsReservedWords(55) = "in"
End Sub

Sub InitGX
    AddSystemType "GXPOSITION", "x:LONG,y:LONG"
    AddSystemType "GXDEVICEINPUT", "deviceId:INTEGER,deviceType:INTEGER,inputType:INTEGER,inputId:INTEGER,inputValue:INTEGER"


    AddGXConst "GX_FALSE"
    AddGXConst "GX_TRUE"
    AddGXConst "GXEVENT_INIT"
    AddGXConst "GXEVENT_UPDATE"
    AddGXConst "GXEVENT_DRAWBG"
    AddGXConst "GXEVENT_DRAWMAP"
    AddGXConst "GXEVENT_DRAWSCREEN"
    AddGXConst "GXEVENT_MOUSEINPUT"
    AddGXConst "GXEVENT_PAINTBEFORE"
    AddGXConst "GXEVENT_PAINTAFTER"
    AddGXConst "GXEVENT_COLLISION_TILE"
    AddGXConst "GXEVENT_COLLISION_ENTITY"
    AddGXConst "GXEVENT_PLAYER_ACTION"
    AddGXConst "GXEVENT_ANIMATE_COMPLETE"
    AddGXConst "GXANIMATE_LOOP"
    AddGXConst "GXANIMATE_SINGLE"
    AddGXConst "GXBG_STRETCH"
    AddGXConst "GXBG_SCROLL"
    AddGXConst "GXBG_WRAP"
    AddGXConst "GXKEY_ESC"
    AddGXConst "GXKEY_1"
    AddGXConst "GXKEY_2"
    AddGXConst "GXKEY_3"
    AddGXConst "GXKEY_4"
    AddGXConst "GXKEY_5"
    AddGXConst "GXKEY_6"
    AddGXConst "GXKEY_7"
    AddGXConst "GXKEY_8"
    AddGXConst "GXKEY_9"
    AddGXConst "GXKEY_0"
    AddGXConst "GXKEY_DASH"
    AddGXConst "GXKEY_EQUALS"
    AddGXConst "GXKEY_BACKSPACE"
    AddGXConst "GXKEY_TAB"
    AddGXConst "GXKEY_Q"
    AddGXConst "GXKEY_W"
    AddGXConst "GXKEY_E"
    AddGXConst "GXKEY_R"
    AddGXConst "GXKEY_T"
    AddGXConst "GXKEY_Y"
    AddGXConst "GXKEY_U"
    AddGXConst "GXKEY_I"
    AddGXConst "GXKEY_O"
    AddGXConst "GXKEY_P"
    AddGXConst "GXKEY_LBRACKET"
    AddGXConst "GXKEY_RBRACKET"
    AddGXConst "GXKEY_ENTER"
    AddGXConst "GXKEY_LCTRL"
    AddGXConst "GXKEY_A"
    AddGXConst "GXKEY_S"
    AddGXConst "GXKEY_D"
    AddGXConst "GXKEY_F"
    AddGXConst "GXKEY_G"
    AddGXConst "GXKEY_H"
    AddGXConst "GXKEY_J"
    AddGXConst "GXKEY_K"
    AddGXConst "GXKEY_L"
    AddGXConst "GXKEY_SEMICOLON"
    AddGXConst "GXKEY_QUOTE"
    AddGXConst "GXKEY_BACKQUOTE"
    AddGXConst "GXKEY_LSHIFT"
    AddGXConst "GXKEY_BACKSLASH"
    AddGXConst "GXKEY_Z"
    AddGXConst "GXKEY_X"
    AddGXConst "GXKEY_C"
    AddGXConst "GXKEY_V"
    AddGXConst "GXKEY_B"
    AddGXConst "GXKEY_N"
    AddGXConst "GXKEY_M"
    AddGXConst "GXKEY_COMMA"
    AddGXConst "GXKEY_PERIOD"
    AddGXConst "GXKEY_SLASH"
    AddGXConst "GXKEY_RSHIFT"
    AddGXConst "GXKEY_NUMPAD_MULTIPLY"
    AddGXConst "GXKEY_SPACEBAR"
    AddGXConst "GXKEY_CAPSLOCK"
    AddGXConst "GXKEY_F1"
    AddGXConst "GXKEY_F2"
    AddGXConst "GXKEY_F3"
    AddGXConst "GXKEY_F4"
    AddGXConst "GXKEY_F5"
    AddGXConst "GXKEY_F6"
    AddGXConst "GXKEY_F7"
    AddGXConst "GXKEY_F8"
    AddGXConst "GXKEY_F9"
    AddGXConst "GXKEY_PAUSE"
    AddGXConst "GXKEY_SCRLK"
    AddGXConst "GXKEY_NUMPAD_7"
    AddGXConst "GXKEY_NUMPAD_8"
    AddGXConst "GXKEY_NUMPAD_9"
    AddGXConst "GXKEY_NUMPAD_MINUS"
    AddGXConst "GXKEY_NUMPAD_4"
    AddGXConst "GXKEY_NUMPAD_5"
    AddGXConst "GXKEY_NUMPAD_6"
    AddGXConst "GXKEY_NUMPAD_PLUS"
    AddGXConst "GXKEY_NUMPAD_1"
    AddGXConst "GXKEY_NUMPAD_2"
    AddGXConst "GXKEY_NUMPAD_3"
    AddGXConst "GXKEY_NUMPAD_0"
    AddGXConst "GXKEY_NUMPAD_PERIOD"
    AddGXConst "GXKEY_F11"
    AddGXConst "GXKEY_F12"
    AddGXConst "GXKEY_NUMPAD_ENTER"
    AddGXConst "GXKEY_RCTRL"
    AddGXConst "GXKEY_NUMPAD_DIVIDE"
    AddGXConst "GXKEY_NUMLOCK"
    AddGXConst "GXKEY_HOME"
    AddGXConst "GXKEY_UP"
    AddGXConst "GXKEY_PAGEUP"
    AddGXConst "GXKEY_LEFT"
    AddGXConst "GXKEY_RIGHT"
    AddGXConst "GXKEY_END"
    AddGXConst "GXKEY_DOWN"
    AddGXConst "GXKEY_PAGEDOWN"
    AddGXConst "GXKEY_INSERT"
    AddGXConst "GXKEY_DELETE"
    AddGXConst "GXKEY_LWIN"
    AddGXConst "GXKEY_RWIN"
    AddGXConst "GXKEY_MENU"
    AddGXConst "GXACTION_MOVE_LEFT"
    AddGXConst "GXACTION_MOVE_RIGHT"
    AddGXConst "GXACTION_MOVE_UP"
    AddGXConst "GXACTION_MOVE_DOWN"
    AddGXConst "GXACTION_JUMP"
    AddGXConst "GXACTION_JUMP_RIGHT"
    AddGXConst "GXACTION_JUMP_LEFT"
    AddGXConst "GXSCENE_FOLLOW_NONE"
    AddGXConst "GXSCENE_FOLLOW_ENTITY_CENTER"
    AddGXConst "GXSCENE_FOLLOW_ENTITY_CENTER_X"
    AddGXConst "GXSCENE_FOLLOW_ENTITY_CENTER_Y"
    AddGXConst "GXSCENE_FOLLOW_ENTITY_CENTER_X_POS"
    AddGXConst "GXSCENE_FOLLOW_ENTITY_CENTER_X_NEG"
    AddGXConst "GXSCENE_CONSTRAIN_NONE"
    AddGXConst "GXSCENE_CONSTRAIN_TO_MAP"
    AddGXConst "GXFONT_DEFAULT"
    AddGXConst "GXFONT_DEFAULT_BLACK"
    AddGXConst "GXDEVICE_KEYBOARD"
    AddGXConst "GXDEVICE_MOUSE"
    AddGXConst "GXDEVICE_CONTROLLER"
    AddGXConst "GXDEVICE_BUTTON"
    AddGXConst "GXDEVICE_AXIS"
    AddGXConst "GXDEVICE_WHEEL"
    AddGXConst "GXENTITY_RENDER_DEFAULT"
    AddGXConst "GXENTITY_RENDER_TOPDOWN"
    AddGXConst "GXTYPE_ENTITY"
    AddGXConst "GXTYPE_FONT"

    AddGXMethod "SUB", "GXSleep", True
    AddGXMethod "FUNCTION", "GXMouseX", False
    AddGXMethod "FUNCTION", "GXMouseY", False
    AddGXMethod "FUNCTION", "GXSoundLoad", True
    AddGXMethod "SUB", "GXSoundPlay", False
    AddGXMethod "SUB", "GXSoundPlayCopy", False
    AddGXMethod "FUNCTION", "GXSoundPlaying", False
    AddGXMethod "SUB", "GXSoundRepeat", False
    AddGXMethod "SUB", "GXSoundVolume", False
    AddGXMethod "SUB", "GXSoundPause", False
    AddGXMethod "SUB", "GXSoundStop", False
    AddGXMethod "SUB", "GXSoundMuted", False
    AddGXMethod "FUNCTION", "GXSoundMuted", False
    AddGXMethod "SUB", "GXEntityAnimate", False
    AddGXMethod "SUB", "GXEntityAnimateStop", False
    AddGXMethod "SUB", "GXEntityAnimateMode", False
    AddGXMethod "FUNCTION", "GXEntityAnimateMode", False
    AddGXMethod "FUNCTION", "GXScreenEntityCreate", False
    AddGXMethod "FUNCTION", "GXEntityCreate", False
    AddGXMethod "FUNCTION", "GXEntityRenderMode", False
    AddGXMethod "SUB", "GXEntityRenderMode", False
    AddGXMethod "SUB", "GXEntityCreate", False
    AddGXMethod "FUNCTION", "GXEntityVisible", False
    AddGXMethod "SUB", "GXEntityVisible", False
    AddGXMethod "FUNCTION", "GXEntityMapLayer", False
    AddGXMethod "SUB", "GXEntityMapLayer", False
    AddGXMethod "SUB", "GXEntityMove", False
    AddGXMethod "SUB", "GXEntityPos", False
    AddGXMethod "SUB", "GXEntityVX", False
    AddGXMethod "FUNCTION", "GXEntityVX", False
    AddGXMethod "SUB", "GXEntityVY", False
    AddGXMethod "FUNCTION", "GXEntityVY", False
    AddGXMethod "FUNCTION", "GXEntityX", False
    AddGXMethod "FUNCTION", "GXEntityY", False
    AddGXMethod "FUNCTION", "GXEntityWidth", False
    AddGXMethod "FUNCTION", "GXEntityHeight", False
    AddGXMethod "SUB", "GXEntityFrameNext", False
    AddGXMethod "FUNCTION", "GXEntityFrame", False
    AddGXMethod "FUNCTION", "GXEntityFrames", False
    AddGXMethod "SUB", "GXEntityFrames", False
    AddGXMethod "SUB", "GXEntityFrameSet", False
    AddGXMethod "FUNCTION", "GXEntitySequence", False
    AddGXMethod "FUNCTION", "GXEntitySequences", False
    AddGXMethod "SUB", "GXEntityType", False
    AddGXMethod "FUNCTION", "GXEntityType", False
    AddGXMethod "FUNCTION", "GXEntityUID$", False
    AddGXMethod "FUNCTION", "GXFontUID$", False
    AddGXMethod "SUB", "GXEntityApplyGravity", False
    AddGXMethod "FUNCTION", "GXEntityApplyGravity", False
    AddGXMethod "FUNCTION", "GXEntityCollide", False
    AddGXMethod "SUB", "GXEntityCollisionOffset", False
    AddGXMethod "FUNCTION", "GXEntityCollisionOffsetLeft", False
    AddGXMethod "FUNCTION", "GXEntityCollisionOffsetTop", False
    AddGXMethod "FUNCTION", "GXEntityCollisionOffsetRight", False
    AddGXMethod "FUNCTION", "GXEntityCollisionOffsetBottom", False
    AddGXMethod "SUB", "GXFullScreen", False
    AddGXMethod "FUNCTION", "GXFullScreen", False
    AddGXMethod "FUNCTION", "GXBackgroundAdd", False
    AddGXMethod "SUB", "GXBackgroundWrapFactor", False
    AddGXMethod "SUB", "GXBackgroundClear", False
    AddGXMethod "SUB", "GXSceneEmbedded", False
    AddGXMethod "FUNCTION", "GXSceneEmbedded", False
    AddGXMethod "SUB", "GXSceneCreate", True
    AddGXMethod "SUB", "GXSceneWindowSize", False
    AddGXMethod "SUB", "GXSceneScale", False
    AddGXMethod "SUB", "GXSceneResize", False
    AddGXMethod "SUB", "GXSceneDestroy", False
    AddGXMethod "SUB", "GXCustomDraw", False
    AddGXMethod "FUNCTION", "GXCustomDraw", False
    AddGXMethod "SUB", "GXFrameRate", False
    AddGXMethod "FUNCTION", "GXFrameRate", False
    AddGXMethod "FUNCTION", "GXFrame", False
    AddGXMethod "SUB", "GXSceneDraw", True
    AddGXMethod "SUB", "GXSceneMove", False
    AddGXMethod "SUB", "GXScenePos", False
    AddGXMethod "FUNCTION", "GXSceneX", False
    AddGXMethod "FUNCTION", "GXSceneY", False
    AddGXMethod "FUNCTION", "GXSceneWidth", False
    AddGXMethod "FUNCTION", "GXSceneHeight", False
    AddGXMethod "FUNCTION", "GXSceneColumns", False
    AddGXMethod "FUNCTION", "GXSceneRows", False
    AddGXMethod "SUB", "GXSceneStart", True
    AddGXMethod "SUB", "GXSceneUpdate", True
    AddGXMethod "SUB", "GXSceneFollowEntity", False
    AddGXMethod "SUB", "GXSceneConstrain", False
    AddGXMethod "SUB", "GXSceneStop", False
    AddGXMethod "SUB", "GXMapCreate", False
    AddGXMethod "FUNCTION", "GXMapColumns", False
    AddGXMethod "FUNCTION", "GXMapRows", False
    AddGXMethod "FUNCTION", "GXMapLayers", False
    AddGXMethod "SUB", "GXMapLayerVisible", False
    AddGXMethod "FUNCTION", "GXMapLayerVisible", False
    AddGXMethod "SUB", "GXMapLayerAdd", False
    AddGXMethod "SUB", "GXMapLayerInsert", False
    AddGXMethod "SUB", "GXMapLayerRemove", False
    AddGXMethod "SUB", "GXMapResize", False
    AddGXMethod "SUB", "GXMapDraw", False
    AddGXMethod "SUB", "GXMapTilePosAt", False
    AddGXMethod "SUB", "GXMapTile", False
    AddGXMethod "FUNCTION", "GXMapTile", False
    AddGXMethod "FUNCTION", "GXMapTileDepth", False
    AddGXMethod "SUB", "GXMapTileAdd", False
    AddGXMethod "SUB", "GXMapTileRemove", False
    AddGXMethod "FUNCTION", "GXMapVersion", False
    AddGXMethod "SUB", "GXMapSave", True
    AddGXMethod "SUB", "GXMapLoad", True
    AddGXMethod "FUNCTION", "GXMapIsometric", False
    AddGXMethod "SUB", "GXMapIsometric", False
    AddGXMethod "SUB", "GXSpriteDraw", False
    AddGXMethod "SUB", "GXSpriteDrawScaled", False
    AddGXMethod "SUB", "GXTilesetCreate", True
    AddGXMethod "SUB", "GXTilesetReplaceImage", False
    AddGXMethod "SUB", "GXTilesetLoad", False
    AddGXMethod "SUB", "GXTilesetSave", False
    AddGXMethod "SUB", "GXTilesetPos", False
    AddGXMethod "FUNCTION", "GXTilesetWidth", False
    AddGXMethod "FUNCTION", "GXTilesetHeight", False
    AddGXMethod "FUNCTION", "GXTilesetColumns", False
    AddGXMethod "FUNCTION", "GXTilesetRows", False
    AddGXMethod "FUNCTION", "GXTilesetFilename", False
    AddGXMethod "FUNCTION", "GXTilesetImage", False
    AddGXMethod "SUB", "GXTilesetAnimationCreate", False
    AddGXMethod "SUB", "GXTilesetAnimationAdd", False
    AddGXMethod "SUB", "GXTilesetAnimationRemove", False
    AddGXMethod "FUNCTION", "GXTilesetAnimationFrames", False
    AddGXMethod "FUNCTION", "GXTilesetAnimationSpeed", False
    AddGXMethod "SUB", "GXTilesetAnimationSpeed", False
    AddGXMethod "FUNCTION", "GXFontCreate", False
    AddGXMethod "SUB", "GXFontCreate", False
    AddGXMethod "FUNCTION", "GXFontWidth", False
    AddGXMethod "FUNCTION", "GXFontHeight", False
    AddGXMethod "FUNCTION", "GXFontCharSpacing", False
    AddGXMethod "SUB", "GXFontCharSpacing", False
    AddGXMethod "FUNCTION", "GXFontLineSpacing", False
    AddGXMethod "SUB", "GXFontLineSpacing", False
    AddGXMethod "SUB", "GXDrawText", False
    AddGXMethod "FUNCTION", "GXDebug", False
    AddGXMethod "SUB", "GXDebug", False
    AddGXMethod "FUNCTION", "GXDebugScreenEntities", False
    AddGXMethod "SUB", "GXDebugScreenEntities", False
    AddGXMethod "FUNCTION", "GXDebugFont", False
    AddGXMethod "SUB", "GXDebugFont", False
    AddGXMethod "FUNCTION", "GXDebugTileBorderColor", False
    AddGXMethod "SUB", "GXDebugTileBorderColor", False
    AddGXMethod "FUNCTION", "GXDebugEntityBorderColor", False
    AddGXMethod "SUB", "GXDebugEntityBorderColor", False
    AddGXMethod "FUNCTION", "GXDebugEntityCollisionColor", False
    AddGXMethod "SUB", "GXDebugEntityCollisionColor", False
    AddGXMethod "SUB", "GXKeyInput", False
    AddGXMethod "FUNCTION", "GXKeyDown", False
    AddGXMethod "SUB", "GXDeviceInputDetect", True
    AddGXMethod "FUNCTION", "GXDeviceInputTest", False
    AddGXMethod "FUNCTION", "GXDeviceName", False
    AddGXMethod "FUNCTION", "GXDeviceTypeName", False
    AddGXMethod "FUNCTION", "GXInputTypeName", False
    AddGXMethod "FUNCTION", "GXKeyButtonName", False

    ' Supporting Libraries
    AddGXConst "GX_CR"
    AddGXConst "GX_LF"
    AddGXConst "GX_CRLF"

    AddGXMethod "FUNCTION", "GXSTR_LPad", False
    AddGXMethod "FUNCTION", "GXSTR_RPad", False
    AddGXMethod "FUNCTION", "GXSTR_Replace", False

End Sub

Sub InitQBMethods
    ' QB64 Constants
    ' ----------------------------------------------------------
    AddQBConst "_KEEPBACKGROUND"
    AddQBConst "_ONLYBACKGROUND"
    AddQBConst "_FILLBACKGROUND"
    AddQBConst "_OFF"
    AddQBConst "ON"
    AddQBConst "_STRETCH"
    AddQBConst "_SQUAREPIXELS"
    AddQBConst "_SMOOTH"

    ' QB64 Methods
    ' ----------------------------------------------------------
    AddQBMethod "FUNCTION", "_Alpha", False
    AddQBMethod "FUNCTION", "_Alpha32", False
    AddQBMethod "FUNCTION", "_Acos", False
    AddQBMethod "FUNCTION", "_Acosh", False
    AddQBMethod "FUNCTION", "_Arccot", False
    AddQBMethod "FUNCTION", "_Arccsc", False
    AddQBMethod "FUNCTION", "_Arcsec", False
    AddQBMethod "FUNCTION", "_Atanh", False
    AddQBMethod "FUNCTION", "_Asin", False
    AddQBMethod "FUNCTION", "_Asinh", False
    AddQBMethod "FUNCTION", "_Atan2", False
    AddQBMethod "FUNCTION", "_AutoDisplay", False
    AddQBMethod "SUB", "_AutoDisplay", False
    AddQBMethod "FUNCTION", "_BackgroundColor", False
    AddQBMethod "FUNCTION", "_Blue", False
    AddQBMethod "FUNCTION", "_Blue32", False
    AddQBMethod "FUNCTION", "_CapsLock", False
    AddQBMethod "FUNCTION", "_Ceil", False
    AddQBMethod "FUNCTION", "_Clipboard$", True
    AddQBMethod "SUB", "_Clipboard$", False
    AddQBMethod "FUNCTION", "_ClipboardImage", True
    AddQBMethod "SUB", "_ClipboardImage", True
    AddQBMethod "FUNCTION", "_CommandCount", False
    AddQBMethod "FUNCTION", "_ControlChr", False
    AddQBMethod "SUB", "_ControlChr", False
    AddQBMethod "FUNCTION", "_CopyImage", False
    AddQBMethod "FUNCTION", "_Cosh", False
    AddQBMethod "FUNCTION", "_Cot", False
    AddQBMethod "FUNCTION", "_Coth", False
    AddQBMethod "FUNCTION", "_Csc", False
    AddQBMethod "FUNCTION", "_Csch", False
    AddQBMethod "FUNCTION", "_CWD$", False
    AddQBMethod "FUNCTION", "_D2G", False
    AddQBMethod "FUNCTION", "_D2R", False
    AddQBMethod "FUNCTION", "_DefaultColor", False
    AddQBMethod "FUNCTION", "_Deflate", False
    AddQBMethod "SUB", "_Delay", True
    AddQBMethod "FUNCTION", "_DesktopHeight", False
    AddQBMethod "FUNCTION", "_DesktopWidth", False
    AddQBMethod "FUNCTION", "_Dest", False
    AddQBMethod "SUB", "_Dest", False
    AddQBMethod "FUNCTION", "_Dir", False
    AddQBMethod "FUNCTION", "_DirExists", False
    AddQBMethod "FUNCTION", "_Display", False
    AddQBMethod "SUB", "_Display", False
    AddQBMethod "SUB", "_Echo", False
    AddQBMethod "SUB", "_LogTrace", False ' qbjs+: QB64-PE logging, to the Messages tab
    AddQBMethod "SUB", "_LogInfo", False
    AddQBMethod "SUB", "_LogWarn", False
    AddQBMethod "SUB", "_LogError", False
    AddQBMethod "FUNCTION", "_EnvironCount", False
    AddQBMethod "FUNCTION", "_FileExists", True
    AddQBMethod "FUNCTION", "_Font", False
    AddQBMethod "SUB", "_Font", False
    AddQBMethod "FUNCTION", "_FontHeight", False
    AddQBMethod "FUNCTION", "_FontWidth", False
    AddQBMethod "SUB", "_FreeFont", False
    AddQBMethod "SUB", "_FreeImage", False
    AddQBMethod "SUB", "_FullScreen", False
    AddQBMethod "FUNCTION", "_FullScreen", False
    AddQBMethod "FUNCTION", "_G2D", False
    AddQBMethod "FUNCTION", "_G2R", False
    AddQBMethod "FUNCTION", "_Green", False
    AddQBMethod "FUNCTION", "_Green32", False
    AddQBMethod "FUNCTION", "_Height", False
    AddQBMethod "FUNCTION", "_Hypot", False
    AddQBMethod "FUNCTION", "_Inflate", False
    AddQBMethod "FUNCTION", "_InStrRev", False
    AddQBMethod "SUB", "_Limit", True
    AddQBMethod "SUB", "_KeyClear", False
    AddQBMethod "FUNCTION", "_KeyDown", False
    AddQBMethod "FUNCTION", "_KeyHit", False
    AddQBMethod "FUNCTION", "_LoadFont", True
    AddQBMethod "FUNCTION", "_LoadImage", True
    AddQBMethod "FUNCTION", "_MouseButton", False
    AddQBMethod "FUNCTION", "_MouseInput", False
    AddQBMethod "SUB", "_MouseShow", False
    AddQBMethod "SUB", "_MouseHide", False
    AddQBMethod "FUNCTION", "_MouseWheel", False
    AddQBMethod "FUNCTION", "_MouseX", False
    AddQBMethod "FUNCTION", "_MouseY", False
    AddQBMethod "FUNCTION", "_NewImage", False
    AddQBMethod "FUNCTION", "_NumLock", False
    AddQBMethod "FUNCTION", "_OS$", False
    AddQBMethod "FUNCTION", "_Pi", False
    AddQBMethod "SUB", "_PaletteColor", False
    AddQBMethod "FUNCTION", "_PrintMode", False
    AddQBMethod "SUB", "_PrintMode", False
    AddQBMethod "SUB", "_PrintString", False
    AddQBMethod "FUNCTION", "_PrintWidth", False
    AddQBMethod "SUB", "_PutImage", False
    AddQBMethod "FUNCTION", "_R2D", False
    AddQBMethod "FUNCTION", "_R2G", False
    AddQBMethod "FUNCTION", "_Readbit", False
    AddQBMethod "FUNCTION", "_Red", False
    AddQBMethod "FUNCTION", "_Red32", False
    AddQBMethod "FUNCTION", "_Resetbit", False
    AddQBMethod "FUNCTION", "_Resize", False
    AddQBMethod "FUNCTION", "_ResizeHeight", False
    AddQBMethod "FUNCTION", "_ResizeWidth", False
    AddQBMethod "FUNCTION", "_RGB", False
    AddQBMethod "FUNCTION", "_RGBA", False
    AddQBMethod "FUNCTION", "_RGB32", False
    AddQBMethod "FUNCTION", "_RGBA32", False
    AddQBMethod "FUNCTION", "_Round", False
    AddQBMethod "FUNCTION", "_ScreenExists", False
    AddQBMethod "SUB", "_ScreenMove", False
    AddQBMethod "FUNCTION", "_ScreenX", False
    AddQBMethod "FUNCTION", "_ScreenY", False
    AddQBMethod "FUNCTION", "_ScrollLock", False
    AddQBMethod "FUNCTION", "_Sec", False
    AddQBMethod "FUNCTION", "_Sech", False
    AddQBMethod "FUNCTION", "_Setbit", False
    AddQBMethod "FUNCTION", "_Shl", False
    AddQBMethod "FUNCTION", "_Shr", False
    AddQBMethod "FUNCTION", "_Sinh", False
    AddQBMethod "FUNCTION", "_Source", False
    AddQBMethod "SUB", "_Source", False
    AddQBMethod "SUB", "_SndClose", False
    AddQBMethod "FUNCTION", "_SndOpen", True
    AddQBMethod "SUB", "_SndPlay", False
    AddQBMethod "SUB", "_SndPlayCopy", False
    AddQBMethod "FUNCTION", "_SndPlaying", False
    AddQBMethod "SUB", "_SndLoop", False
    AddQBMethod "SUB", "_SndPause", False
    AddQBMethod "SUB", "_SndStop", False
    AddQBMethod "SUB", "_SndVol", False
    AddQBMethod "FUNCTION", "_StartDir$", False
    AddQBMethod "FUNCTION", "_Strcmp", False
    AddQBMethod "FUNCTION", "_Stricmp", False
    AddQBMethod "FUNCTION", "_Tanh", False
    AddQBMethod "FUNCTION", "_Title", False
    AddQBMethod "SUB", "_Title", False
    AddQBMethod "FUNCTION", "_Togglebit", False
    AddQBMethod "FUNCTION", "_Trim", False
    AddQBMethod "FUNCTION", "_Width", False

    ' QB 4.5 Methods
    ' ---------------------------------------------------------------------------
    AddQBMethod "FUNCTION", "Abs", False
    AddQBMethod "FUNCTION", "Asc", False
    AddQBMethod "FUNCTION", "Atn", False
    AddQBMethod "SUB", "Beep", False
    AddQBMethod "FUNCTION", "Chr$", False
    AddQBMethod "FUNCTION", "Cdbl", False
    AddQBMethod "SUB", "ChDir", False
    AddQBMethod "FUNCTION", "Cint", False
    AddQBMethod "FUNCTION", "Clng", False
    AddQBMethod "SUB", "Close", False
    AddQBMethod "FUNCTION", "Csng", False
    AddQBMethod "SUB", "Circle", False
    AddQBMethod "SUB", "Cls", False
    AddQBMethod "SUB", "Color", False
    AddQBMethod "FUNCTION", "Command$", False
    AddQBMethod "FUNCTION", "Cos", False
    AddQBMethod "FUNCTION", "Csrlin", False
    AddQBMethod "FUNCTION", "CVI", False
    AddQBMethod "FUNCTION", "CVL", False
    AddQBMethod "FUNCTION", "CVS", False
    AddQBMethod "FUNCTION", "CVD", False
    AddQBMethod "FUNCTION", "Date$", False
    AddQBMethod "SUB", "Draw", False
    AddQBMethod "FUNCTION", "Environ", False
    AddQBMethod "SUB", "Environ", False
    AddQBMethod "SUB", "Error", False
    AddQBMethod "SUB", "Run", False ' qbjs+: RUN ["program"]
    AddQBMethod "FUNCTION", "Err", False ' qbjs+
    AddQBMethod "FUNCTION", "Erl", False ' qbjs+
    AddQBMethod "FUNCTION", "_ErrorLine", False ' qbjs+
    AddQBMethod "FUNCTION", "_ErrorMessage$", False ' qbjs+
    AddQBMethod "FUNCTION", "EOF", False
    AddQBMethod "FUNCTION", "Exp", False
    AddQBMethod "SUB", "Files", True
    AddQBMethod "FUNCTION", "Fix", False
    AddQBMethod "FUNCTION", "FreeFile", False
    AddQBMethod "SUB", "Get", False
    AddQBMethod "FUNCTION", "Put", False
    AddQBMethod "FUNCTION", "Hex$", False
    AddQBMethod "SUB", "Input", True
    AddQBMethod "FUNCTION", "InKey$", False
    AddQBMethod "FUNCTION", "InStr", False
    AddQBMethod "FUNCTION", "Int", False
    AddQBMethod "FUNCTION", "LBound", False
    AddQBMethod "FUNCTION", "Left$", False
    AddQBMethod "FUNCTION", "LCase$", False
    AddQBMethod "FUNCTION", "Len", False
    AddQBMethod "SUB", "Line", False
    AddQBMethod "FUNCTION", "Loc", False
    AddQBMethod "SUB", "Locate", False
    AddQBMethod "FUNCTION", "LOF", False
    AddQBMethod "FUNCTION", "Log", False
    AddQBMethod "FUNCTION", "LTrim$", False
    AddQBMethod "SUB", "Kill", False
    AddQBMethod "FUNCTION", "Mid$", False
    AddQBMethod "SUB", "Mid$", False
    AddQBMethod "SUB", "MkDir", False
    AddQBMethod "FUNCTION", "MKI$", False
    AddQBMethod "FUNCTION", "MKL$", False
    AddQBMethod "FUNCTION", "MKS$", False
    AddQBMethod "FUNCTION", "MKD$", False
    AddQBMethod "SUB", "Name", False
    AddQBMethod "FUNCTION", "Oct$", False
    AddQBMethod "SUB", "Open", True
    AddQBMethod "SUB", "Paint", False
    AddQBMethod "SUB", "Play", True
    AddQBMethod "FUNCTION", "Point", False
    AddQBMethod "FUNCTION", "Pos", False
    AddQBMethod "SUB", "PReset", False
    AddQBMethod "SUB", "Print", True
    AddQBMethod "SUB", "?", True
    AddQBMethod "SUB", "PSet", False
    AddQBMethod "SUB", "Put", False
    AddQBMethod "SUB", "Randomize", False
    AddQBMethod "SUB", "Restore", False
    AddQBMethod "FUNCTION", "Right$", False
    AddQBMethod "FUNCTION", "RTrim$", False
    AddQBMethod "SUB", "Read", False
    AddQBMethod "SUB", "RmDir", False
    AddQBMethod "FUNCTION", "Rnd", False
    AddQBMethod "FUNCTION", "Screen", False
    AddQBMethod "SUB", "Screen", False
    AddQBMethod "FUNCTION", "Seek", False
    AddQBMethod "SUB", "Seek", False
    AddQBMethod "FUNCTION", "Sgn", False
    AddQBMethod "FUNCTION", "Sin", False
    AddQBMethod "SUB", "Sleep", True
    AddQBMethod "SUB", "Sound", True
    AddQBMethod "FUNCTION", "Space", False
    AddQBMethod "FUNCTION", "String", False
    AddQBMethod "FUNCTION", "Sqr", False
    AddQBMethod "FUNCTION", "Str$", False
    AddQBMethod "SUB", "Swap", False
    AddQBMethod "FUNCTION", "Tan", False
    AddQBMethod "FUNCTION", "Time$", False
    AddQBMethod "FUNCTION", "Timer", False
    AddQBMethod "FUNCTION", "UBound", False
    AddQBMethod "FUNCTION", "UCase$", False
    AddQBMethod "FUNCTION", "Val", False
    AddQBMethod "FUNCTION", "Varptr", False
    AddQBMethod "SUB", "Window", False
    AddQBMethod "SUB", "Write", True

    ' QBJS-only language features
    ' --------------------------------------------------------------------------------
    AddQBMethod "SUB", "IncludeJS", True

    AddNativeMethod "FUNCTION", "JSON.Parse", "JSON.parse", False
    AddNativeMethod "FUNCTION", "JSON.Stringify", "JSON.stringify", False

    ' Undocumented at present
    AddSystemType "FETCHRESPONSE", "ok:INTEGER,status:INTEGER,statusText:STRING,text:STRING"
    AddQBMethod "FUNCTION", "Fetch", True
    AddQBMethod "SUB", "Fetch", True

End Sub
