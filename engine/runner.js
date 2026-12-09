/* qbjs+: compiles and runs a program with the QBJS+ engine.
 *
 * Shared by the QBJS+ IDE and the embedded player (embed/player.js), so both run programs the
 * same way. Needs vfs.js, gx/gx.js, qb.js and qb2js.js loaded first. Knows nothing
 * about the page around it: what to show is left to the callbacks.
 *
 *   const result = await QBRunner.run({
 *     source,            program text
 *     path,              its VFS path ('' if untitled): names the program and sets the folder
 *                        it starts in (relative OPEN, $INCLUDE, RUN "x" are resolved there)
 *     debug,             compile with a debugger hook before each line (QB.dbgHit)
 *     ready,             optional promise awaited before the first compile (fonts, say)
 *     decodeSource(bytes), optional: turns a source file's bytes (a Uint8Array) into text, for
 *                        $INCLUDE files and programs started by RUN "name". Without it, one
 *                        character per byte, as the QBJS+ IDE stores files.
 *     args,              optional: COMMAND$ (the arguments, as typed after the program name)
 *     onTitle(text),     optional: _TITLE calls this instead of renaming the page
 *     webFiles,          optional: false keeps OPEN, _FILEEXISTS and the like from fetching a
 *                        file that isn't in the VFS from the web server (default true)
 *     onCompile(label),                       before each compile
 *     onCompiled(js, label),                  after each compile, errors or not
 *     onCompileMessage(kind, line, text, file),  compiler errors ('error') and warnings ('warn')
 *     onMessage(kind, text, line, file, label),  what the program writes with _ECHO, _LOG...
 *     onPrint(text, label),                   the text PRINT and INPUT put on the screen, in
 *                                             pieces, with "\n" at each new line
 *     onStart(js, cwd, label),                just before a compiled program starts
 *   });
 *
 * label is '' for the program passed in, and the VFS path of the program a RUN "name"
 * started (RUN ends the program with a signal, and the program named is compiled and run
 * here, in the folder that was current, as in QBasic).
 *
 * result.reason is one of:
 *   'end'            the program ended (or was stopped with QBRunner.stop())
 *   'stop'           it was stopped while paused in the debugger, or while compiling
 *   'compile-error'  the compiler reported an error (see onCompileMessage)
 *   'error'          it failed while running: result.error, result.line (BASIC line, 0 if
 *                    unknown), result.message, result.file (the module or $INCLUDE file the
 *                    line is in, named as compile messages name it, or the program's label)
 */
var QBRunner = new function() {
    'use strict';
    const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
    let _compiler = null;
    let _compiling = false;
    let _stopRequested = false; // stop() while compiling: QB.start() clears QB's halt flag
    let _stopCalled = false;    // stop() during this run: errors on the way out are part of stopping

    // A program's relative paths start from its own folder, or the root when it is untitled
    function programFolder(path) {
        const vfs = GX.vfs();
        const dir = path ? vfs.getNode(vfs.getParentPath(path)) : null;
        return dir && dir.type === vfs.DIRECTORY ? dir : vfs.rootDirectory();
    }

    // A program started by RUN "name": decoded by decodeSource, or one character per byte, as
    // the IDE reads programs
    function readSource(path, decodeSource) {
        const vfs = GX.vfs();
        const f = vfs.getNode(path);
        if (!f || f.type !== vfs.FILE) return null;
        const view = new Uint8Array(f.data);
        if (decodeSource) return decodeSource(view);
        let s = '';
        for (let i = 0; i < view.length; i += 8192) s += String.fromCharCode.apply(null, view.subarray(i, i + 8192));
        return s;
    }

    // Where a run-time error happened: { line, file }, from the JavaScript line in its stack.
    // line is 0 if unknown; file is the module or $INCLUDE file the line is in, as compile
    // messages name it, or "" for the main program. An error thrown by an Import library's
    // JavaScript (UT.AssertEquals, FS.ReadFile...) has _stackDepth: how many frames of the
    // compiled program to skip, so the line is that of the statement that called the library,
    // not a line inside it.
    function errorLocation(error) {
        let line = NaN;
        if (error && error.line) line = error.line - 1;                      // Safari
        const stack = (error && error.stack) || '';
        let frames = [...stack.matchAll(/<anonymous>:(\d+):\d+/g)];          // Chrome / Edge
        if (!frames.length) frames = [...stack.matchAll(/> AsyncFunction:(\d+):\d+/g)]; // Firefox
        const depth = Math.max(0, Number(error && error._stackDepth) || 0);
        const m = frames[Math.min(depth, frames.length - 1)];
        if (m) line = Number(m[1]) - 2;                                       // AsyncFunction wraps the body in 2 lines
        if (isNaN(line) || !_compiler) return { line: 0, file: '' };
        try {
            return {
                line: Number(_compiler.getSourceLine(line)) || 0,
                file: (_compiler.getSourceFile && _compiler.getSourceFile(line)) || '',
            };
        } catch (e) { return { line: 0, file: '' }; }
    }
    // The BASIC line of a run-time error (0 if unknown), in the file errorLocation gives
    function errorLine(error) { return errorLocation(error).line; }

    function running() { return !!(_compiling || QB.running() || GX.sceneActive()); }

    async function run(opts) {
        let source = opts.source;
        let path = opts.path || '';
        const call = (name, ...args) => { if (opts[name]) opts[name](...args); };
        // set before the first await, so running() is true as soon as run() is called
        _compiling = true;
        _stopRequested = false;
        _stopCalled = false;
        QB.setSourceDecoder(opts.decodeSource || null);
        QB.setTitleHandler(opts.onTitle || null);
        QB.setWebFiles(opts.webFiles !== false);

        let runCwd = null;
        let label = '';
        try {
            if (opts.ready) await opts.ready;
            if (!_compiler) _compiler = await _QBCompiler();
            for (;;) {
                call('onCompile', label);
                GX.reset();
                const runLabel = label;
                QB.setMessageHandler((kind, text, line, file) => call('onMessage', kind, text, line, file, runLabel));
                QB.setPrintHandler(opts.onPrint ? (text) => opts.onPrint(text, runLabel) : null);
                QB.start();
                QB.setCommand(opts.args || '', path);
                // $INCLUDE files are looked up from the program's folder, not from whatever
                // folder the last program left current
                const cwd = runCwd || programFolder(path);
                GX.vfsCwd(cwd);
                const js = await _compiler.compile(source, !!opts.debug);
                call('onCompiled', js, label);

                let hasError = false;
                for (const w of _compiler.getWarnings() || []) {
                    const isErr = w.mtype == 1;
                    hasError = hasError || isErr;
                    call('onCompileMessage', isErr ? 'error' : 'warn', w.line, w.text, w.module && w.module.path ? w.module.path : label);
                }
                if (hasError) {
                    QB.halt(); GX.sceneStop();
                    return { reason: 'compile-error' };
                }

                // Programs start in their own folder, so relative paths in OPEN, _LOADIMAGE
                // etc. resolve next to the .bas file. A program started by RUN starts in the
                // folder that was current, as in QBasic.
                const body = js.replace('QB.start();', 'QB.start(); GX.vfsCwd(__cwd);');
                const fn = new AsyncFunction('__cwd', body);
                if (_stopRequested) { QB.halt(); GX.sceneStop(); return { reason: 'stop' }; }
                if (!opts.debug) QB.dbgStart(null);
                call('onStart', js, cwd, label);
                _compiling = false;
                try {
                    await fn(cwd);
                    return { reason: 'end' };
                } catch (error) {
                    if (error && error._qbStop) return { reason: 'stop' }; // Stop while paused in the debugger
                    if (!(error && error._qbRun)) throw error;
                    runCwd = GX.vfsCwd();
                    if (error.runPath) {
                        path = error.runPath;
                        source = readSource(path, opts.decodeSource);
                        label = path;
                        if (source === null) throw new Error('File not found: ' + path);
                    }
                    _compiling = true;
                }
            }
        } catch (error) {
            QB.halt(); GX.sceneStop();
            // Stopped: the program may throw on its way out (a FUNCTION cut short returns no
            // value, and its caller then fails), which is part of stopping, not an error.
            if (_stopCalled) return { reason: 'stop' };
            console.error(error);
            const loc = errorLocation(error);
            return {
                reason: 'error', error,
                line: loc.line,
                message: error && error.message ? error.message : String(error),
                file: loc.file || label, // a module or include file, or the program
            };
        } finally {
            _compiling = false;
        }
    }

    function stop() {
        _stopCalled = true;
        // While compiling, only note it: the compiler runs on the QB runtime too, and halting
        // QB would cut the compile short. run() stops before starting the program.
        if (_compiling) { _stopRequested = true; return; }
        QB.halt();
        GX.sceneStop();
        QB.dbgResume('stop');
    }

    this.run = run;
    this.stop = stop;
    this.running = running;
    this.compiling = function() { return _compiling; };
    this.programFolder = programFolder;
    this.errorLine = errorLine;
    this.errorLocation = errorLocation;
};
