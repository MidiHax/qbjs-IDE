/* QBJS+ IDE: unit tests, the parts that don't touch the page.
 *
 * A test file is a program whose name ends in .tst. Its tests are its FUNCTIONs without
 * parameters (a FUNCTION with parameters, a string FUNCTION (Name$) and every SUB are
 * helpers). A test passes when it returns non-zero (QBasic's true is -1) and fails when it
 * returns 0 or the program fails while it runs.
 *
 * findTests(items)       the tests in a file, from the IDE's outline scan (parseOutline)
 * buildHarness(text, names, firstProc)
 *                        the file with a call to each test inserted where the main module
 *                        ends (before the first SUB or FUNCTION), then END. Each call is
 *                        framed by _ECHO markers that the IDE reads (parseMarker) and hides.
 * mapLine(line, h)       a line of the harness back to the line of the file (0 if it is one
 *                        of the inserted lines)
 * signature(bytes)       length and hash of a file's bytes, to tell when it changed
 * buildTree(paths)       folders and test files as a tree, sorted by name
 * rollUp(states)         a folder's or file's state from its children's
 *
 * Plain script: defines window.QBUnitTests (or module.exports under node, for tests).
 */
(function (root) {
'use strict';

const MARK = '\x01UT:';

function isTestFile(name) { return /\.tst$/i.test(name); }

// FNV-1a over the bytes, with the length: cheap, and enough to notice an edit
function signature(bytes) {
  let h = 0x811c9dc5;
  for (let i = 0; i < bytes.length; i++) { h ^= bytes[i]; h = Math.imul(h, 0x01000193); }
  return bytes.length + ':' + (h >>> 0).toString(16);
}

// items: parseOutline's result. firstProc is the line of the first SUB or FUNCTION (0 if none)
function findTests(items) {
  const tests = [];
  let firstProc = 0;
  for (const it of items) {
    if (it.kind !== 'sub' && it.kind !== 'function') continue;
    if (!firstProc || it.line < firstProc) firstProc = it.line;
    if (it.kind === 'function' && !it.detail && !/\$$/.test(it.name)) tests.push({ name: it.name, line: it.line });
  }
  return { tests, firstProc };
}

function buildHarness(text, names, firstProc) {
  const lines = text.split(/\r?\n/);
  const at = firstProc > 0 ? firstProc - 1 : lines.length; // index of the first inserted line
  const add = [];
  for (const n of names) {
    add.push(`_ECHO CHR$(1) + "UT:B:${n}"`);
    add.push(`_ECHO CHR$(1) + "UT:E:${n}:" + STR$(${n})`);
  }
  add.push('END');
  lines.splice(at, 0, ...add);
  return { source: lines.join('\n'), insertAt: at + 1, count: add.length };
}

function mapLine(line, h) {
  if (!(line > 0)) return 0;
  if (line < h.insertAt) return line;
  if (line < h.insertAt + h.count) return 0;
  return line - h.count;
}

// "\x01UT:B:Name" (a test starts) or "\x01UT:E:Name: -1" (it returned -1); null for others
function parseMarker(text) {
  if (typeof text !== 'string' || !text.startsWith(MARK)) return null;
  const m = /^(B|E):([^:]*)(?::(.*))?$/.exec(text.slice(MARK.length));
  if (!m) return null;
  return m[1] === 'B' ? { kind: 'begin', name: m[2] } : { kind: 'end', name: m[2], value: Number(m[3]) };
}

const byName = (a, b) => a.name.toLowerCase() < b.name.toLowerCase() ? -1 : a.name.toLowerCase() > b.name.toLowerCase() ? 1 : 0;

// paths: VFS paths of test files ("/lib/math.tst"). Returns the root folder node:
// { kind: 'folder', path, name, children } with { kind: 'file', path, name } leaves; only
// folders that hold a test file somewhere below are made. Folders come before files.
function buildTree(paths) {
  const rootNode = { kind: 'folder', path: '/', name: '/', children: [] };
  const folders = new Map([['/', rootNode]]);
  for (const p of paths) {
    const parts = p.split('/').filter(Boolean);
    let node = rootNode, at = '';
    for (let i = 0; i < parts.length - 1; i++) {
      at += '/' + parts[i];
      let f = folders.get(at);
      if (!f) { f = { kind: 'folder', path: at, name: parts[i], children: [] }; folders.set(at, f); node.children.push(f); }
      node = f;
    }
    node.children.push({ kind: 'file', path: p, name: parts[parts.length - 1] });
  }
  const sort = (n) => {
    n.children.sort((a, b) => (a.kind === b.kind ? byName(a, b) : a.kind === 'folder' ? -1 : 1));
    for (const c of n.children) if (c.kind === 'folder') sort(c);
  };
  sort(rootNode);
  return rootNode;
}

// states: 'pass', 'fail', 'running', 'notrun'. A failure anywhere below shows, then a test
// running, then one not run; only all passed is a pass. No children is "not run".
function rollUp(states) {
  let any = false, running = false, notrun = false;
  for (const s of states) {
    any = true;
    if (s === 'fail') return 'fail';
    if (s === 'running') running = true;
    else if (s !== 'pass') notrun = true;
  }
  return !any ? 'notrun' : running ? 'running' : notrun ? 'notrun' : 'pass';
}

const api = { isTestFile, signature, findTests, buildHarness, mapLine, parseMarker, buildTree, rollUp, MARK };
if (typeof module === 'object' && module.exports) module.exports = api;
else root.QBUnitTests = api;
})(typeof window !== 'undefined' ? window : globalThis);
