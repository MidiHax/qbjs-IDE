/* QBJS+ IDE: editor, runner and virtual file system UI around the QBJS engine
 * (engine/qb2js.js compiler, engine/qb.js + engine/gx/gx.js runtime, engine/vfs.js file system).
 */
(() => {
'use strict';

const $ = (id) => document.getElementById(id);
const vfs = GX.vfs();

const STARTER = `' Welcome to the QBJS+ IDE!
' Press Run (Ctrl+R or F5) to try this program.

CLS
COLOR 11
PRINT "Hello, World!"
COLOR 7
PRINT
INPUT "What is your name"; n$
PRINT "Nice to meet you, "; n$; "!"
PRINT
FOR i = 1 TO 15
    COLOR i
    PRINT STRING$(i * 2, 219)
NEXT i
COLOR 7
`;

// ---------------------------------------------------------------- storage
const store = {
  get(key, fallback) {
    try { const v = localStorage.getItem('qb64ide.' + key); return v === null ? fallback : JSON.parse(v); }
    catch { return fallback; }
  },
  set(key, value) {
    try { localStorage.setItem('qb64ide.' + key, JSON.stringify(value)); } catch { /* storage unavailable */ }
  },
};

function debounce(fn, ms) {
  let t = 0;
  const d = (...a) => { clearTimeout(t); t = setTimeout(() => { t = 0; fn(...a); }, ms); };
  d.flush = () => { clearTimeout(t); t = 0; return fn(); };
  d.pending = () => t !== 0;
  return d;
}

// ---------------------------------------------------------------- VFS persistence
// The VFS itself always lives in memory (programs use it synchronously). It is loaded from,
// and every change is saved back to, one of two places chosen on the Files tab:
//  - 'idb':   this browser's IndexedDB (the whole tree as one record)
//  - 'local': a folder on the user's computer (File System Access API, Chromium browsers).
//             Only what changed is written: file data is never changed in place (writeData
//             makes a new ArrayBuffer), so a file whose buffer is not the one last written
//             has changed.
const DB_NAME = 'qb64ide', DB_STORE = 'vfs', DB_KEY = 'tree', DB_FOLDER = 'folder';
const canUseFolders = typeof window.showDirectoryPicker === 'function';
let dbPromise = null;

function openDB() {
  if (!dbPromise) {
    dbPromise = new Promise((resolve, reject) => {
      const req = indexedDB.open(DB_NAME, 1);
      req.onupgradeneeded = () => req.result.createObjectStore(DB_STORE);
      req.onsuccess = () => resolve(req.result);
      req.onerror = () => reject(req.error);
    });
  }
  return dbPromise;
}

async function dbGet(key = DB_KEY) {
  const db = await openDB();
  return new Promise((resolve, reject) => {
    const req = db.transaction(DB_STORE).objectStore(DB_STORE).get(key);
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}

async function dbPut(value, key = DB_KEY) {
  const db = await openDB();
  return new Promise((resolve, reject) => {
    const tx = db.transaction(DB_STORE, 'readwrite');
    tx.objectStore(DB_STORE).put(value, key);
    tx.oncomplete = resolve;
    tx.onerror = () => reject(tx.error);
  });
}

// Every folder and file as { path, dir: true } or { path, data }, parents before children.
// copy: give copies of the file data rather than the VFS's own buffers.
function serializeVFS(copy = true) {
  const out = [];
  (function walk(dir) {
    for (const n of vfs.getChildren(dir)) {
      if (n.type === vfs.DIRECTORY) { out.push({ path: vfs.fullPath(n), dir: true }); walk(n); }
      else out.push({ path: vfs.fullPath(n), data: copy ? n.data.slice(0) : n.data });
    }
  })(vfs.rootDirectory());
  return out;
}

let backend = canUseFolders && store.get('fsBackend', 'idb') === 'local' ? 'local' : 'idb';
let folder = null;            // the FileSystemDirectoryHandle in use, or last used
// Local folder: what is known to be on disk. path -> 'dir', or for a file { data, size, mtime }:
// data is the VFS buffer last read or written, size and mtime the file's on disk at that time.
// A VFS file whose buffer is not that one was changed in the IDE; a file on disk whose size or
// time differ was changed by another program.
let diskState = new Map();
let loadingVFS = false;
let vfsChanges = 0;           // counts changes made in the IDE or by a program

// Fills the (empty) VFS from a list made by serializeVFS or loadVFS
function fillVFS(entries) {
  for (const e of entries) {
    if (e.dir) ensureDir(e.path);
    else {
      const f = vfs.createFile(baseName(e.path), ensureDir(parentPath(e.path)));
      f.data = e.data instanceof ArrayBuffer ? e.data : new ArrayBuffer(0);
    }
  }
}

// The node at exactly this path (vfs.getNode also matches names in another case)
function exactNode(p) {
  let n = vfs.rootDirectory();
  for (const s of p.split('/').filter(Boolean)) {
    if (!Object.prototype.hasOwnProperty.call(n, s)) return null;
    n = n[s];
    if (!n || (n.type !== vfs.FILE && n.type !== vfs.DIRECTORY)) return null;
  }
  return n;
}

const fileMeta = (file) => ({ size: file.size, mtime: file.lastModified });
const sameMeta = (a, b) => a.size === b.size && a.mtime === b.mtime;
const isGone = (e) => e.name === 'NotFoundError' || e.name === 'TypeMismatchError';

// Lists a folder on disk without reading the files: path -> 'dir' | File. Left out (never shown,
// changed or deleted): names the VFS can't hold ("data", "type", ...), folders starting with a
// dot (.git), and the .crswap files Chrome writes while saving.
const FOLDER_LIMIT = { files: 5000, bytes: 256 * 1024 * 1024 };
async function scanFolder(handle) {
  const out = new Map();
  let files = 0, bytes = 0;
  await (async function walk(dir, path) {
    for await (const [name, h] of dir.entries()) {
      const isDir = h.kind === 'directory';
      if (nameError(name) || (isDir && name.startsWith('.')) || name.endsWith('.crswap')) continue;
      const p = path + '/' + name;
      try {
        if (isDir) { out.set(p, 'dir'); await walk(h, p); continue; }
        const file = await h.getFile();
        files++; bytes += file.size;
        if (files > FOLDER_LIMIT.files || bytes > FOLDER_LIMIT.bytes) {
          throw new Error(`The folder "${handle.name}" is too big to open here (more than ${FOLDER_LIMIT.files} files or ${fmtSize(FOLDER_LIMIT.bytes)}).`);
        }
        out.set(p, file);
      } catch (e) { if (!isGone(e)) throw e; } // removed while being listed
    }
  })(handle, '');
  return out;
}

async function folderPermission(handle, ask) {
  const opts = { mode: 'readwrite' };
  if ((await handle.queryPermission(opts)) === 'granted') return true;
  return !!ask && (await handle.requestPermission(opts)) === 'granted';
}

// Replaces the VFS with the contents of the current backend. Throws if the folder can't be read.
async function loadVFS() {
  let entries = null;
  if (backend === 'local') {
    entries = [];
    for (const [p, v] of await scanFolder(folder)) {
      entries.push(v === 'dir' ? { path: p, dir: true } : { path: p, data: await v.arrayBuffer(), file: v });
    }
  } else {
    try { entries = await dbGet(); } catch (e) { console.warn('VFS storage unavailable', e); }
  }
  loadingVFS = true;
  try {
    vfs.reset();
    if (Array.isArray(entries)) fillVFS(entries);
    diskState = new Map();
    if (backend === 'local') {
      for (const e of entries) diskState.set(e.path, e.dir ? 'dir' : { data: exactNode(e.path).data, ...fileMeta(e.file) });
    }
  } finally { loadingVFS = false; }
}

async function folderHandle(path, create) {
  let h = folder;
  for (const s of path.split('/').filter(Boolean)) h = await h.getDirectoryHandle(s, { create });
  return h;
}
// The file on disk now, or null
async function diskFile(p) {
  try { return await (await (await folderHandle(parentPath(p), false)).getFileHandle(baseName(p))).getFile(); }
  catch (e) { if (isGone(e)) return null; throw e; }
}

// Writes the changes since the last sync to the local folder: removals first (so a rename
// that only changes the case of a name works on Windows), then new folders and changed files.
// A file that another program also changed (or created, or deleted) is left alone: the
// watcher finds it and asks which version to keep.
async function syncFolder() {
  const cur = new Map(serializeVFS(false).map((e) => [e.path, e.dir ? 'dir' : e.data]));
  for (const p of [...diskState.keys()].sort()) {
    if (!diskState.has(p)) continue; // inside a folder already removed
    const was = diskState.get(p), now = cur.get(p);
    if (now !== undefined && (now === 'dir') === (was === 'dir')) continue;
    if (was !== 'dir') {
      const f = await diskFile(p);
      if (f && !sameMeta(fileMeta(f), was)) continue;
    }
    try { await (await folderHandle(parentPath(p), false)).removeEntry(baseName(p), { recursive: true }); }
    catch (e) { if (!isGone(e)) throw e; }
    for (const q of [...diskState.keys()]) if (q === p || q.startsWith(p + '/')) diskState.delete(q);
  }
  for (const [p, v] of cur) {
    const was = diskState.get(p);
    if (v === 'dir') {
      if (was !== 'dir') { await folderHandle(p, true); diskState.set(p, 'dir'); }
      continue;
    }
    if (was && was.data === v) continue;
    const f = await diskFile(p);
    if (was ? !f || !sameMeta(fileMeta(f), was) : f) continue;
    const fh = await (await folderHandle(parentPath(p), true)).getFileHandle(baseName(p), { create: true });
    const w = await fh.createWritable();
    await w.write(v);
    await w.close();
    diskState.set(p, { data: v, ...fileMeta(await fh.getFile()) });
  }
}

// Saves run one after another; saveVFS.flush() returns a promise for the save it starts.
let saveChain = Promise.resolve();
function persistVFS() {
  saveChain = saveChain
    .then(() => (backend === 'local' ? syncFolder() : dbPut(serializeVFS())))
    .catch((e) => { console.warn('Could not save files', e); flashStatus('Could not save files: ' + e.message); });
  return saveChain;
}
const saveVFS = debounce(persistVFS, 400);
const refreshFilesSoon = debounce(() => { if (currentTab === 'files') renderFiles(); scanTasksSoon(); }, 250);

// Every change to the VFS (from the IDE or from a running program) schedules a save.
for (const m of ['createFile', 'createDirectory', 'writeData', 'writeText', 'renameNode', 'removeFile', 'removeDirectory', 'reset']) {
  const orig = vfs[m];
  vfs[m] = function (...args) {
    const r = orig.apply(this, args);
    if (!loadingVFS) { vfsChanges++; saveVFS(); refreshFilesSoon(); }
    return r;
  };
}
addEventListener('pagehide', () => saveVFS.flush());
document.addEventListener('visibilitychange', () => { if (document.hidden) saveVFS.flush(); });

// ---------------------------------------------------------------- path helpers
const RESERVED = new Set(['name', 'type', 'data', 'parent', 'toString', '__proto__', 'constructor', 'prototype', 'hasOwnProperty', 'valueOf']);
const BAD_CHARS = /[\\:*?"<>|\x00-\x1f]/;

function normPath(p) {
  const parts = [];
  for (const s of p.replaceAll('\\', '/').split('/')) {
    if (!s || s === '.') continue;
    if (s === '..') parts.pop(); else parts.push(s);
  }
  return '/' + parts.join('/');
}
function joinPath(dir, name) { return normPath(dir + '/' + name); }
function parentPath(p) { p = normPath(p); return p.slice(0, p.lastIndexOf('/')) || '/'; }
function baseName(p) { p = normPath(p); return p.slice(p.lastIndexOf('/') + 1); }
function extOf(p) { const b = baseName(p).toLowerCase(); const i = b.lastIndexOf('.'); return i > 0 ? b.slice(i + 1) : ''; }

function nameError(name) {
  if (!name) return 'Enter a name.';
  if (name === '.' || name === '..') return 'That name is not allowed.';
  if (BAD_CHARS.test(name)) return 'Names cannot contain \\ : * ? " < > |';
  if (RESERVED.has(name)) return `"${name}" is reserved. Choose another name.`;
  if (name.length > 100) return 'That name is too long.';
  return '';
}
function pathError(p) {
  const parts = p.replaceAll('\\', '/').split('/').filter((s) => s && s !== '.');
  if (!parts.length) return 'Enter a name.';
  for (const s of parts) { if (s === '..') continue; const e = nameError(s); if (e) return e; }
  return '';
}

function getNode(p) { return vfs.getNode(normPath(p)); }
function ensureDir(p) {
  let node = vfs.rootDirectory();
  for (const s of normPath(p).split('/').filter(Boolean)) {
    let next = vfs.findChild(node, s);
    if (!next || next.type !== vfs.DIRECTORY) {
      if (next) throw new Error(`"${s}" is a file, not a folder.`);
      next = vfs.createDirectory(s, node);
    }
    node = next;
  }
  return node;
}

function bytesToText(buf) {
  const view = new Uint8Array(buf);
  let s = '';
  for (let i = 0; i < view.length; i += 8192) s += String.fromCharCode.apply(null, view.subarray(i, i + 8192));
  return s;
}
function textToBytes(text) { return vfs.textToData(text); }

function writeTextFile(p, text) {
  p = normPath(p);
  const dir = ensureDir(parentPath(p));
  let f = vfs.findChild(dir, baseName(p));
  if (f && f.type === vfs.DIRECTORY) throw new Error('A folder with that name already exists.');
  if (!f) f = vfs.createFile(baseName(p), dir);
  f.data = new ArrayBuffer(0);
  vfs.writeData(f, textToBytes(text), 0);
  return f;
}
// The folder a program's relative paths start from: its own folder, or the root when it is untitled
function programFolder(path) {
  const dir = path && getNode(parentPath(path));
  return dir && dir.type === vfs.DIRECTORY ? dir : vfs.rootDirectory();
}

function readTextFile(p) { const f = getNode(p); return f && f.type === vfs.FILE ? bytesToText(f.data) : null; }

function looksBinary(buf) {
  const v = new Uint8Array(buf, 0, Math.min(buf.byteLength, 4096));
  let ctrl = 0;
  for (const b of v) { if (b === 0) return true; if (b < 9 || (b > 13 && b < 32)) ctrl++; }
  return v.length > 0 && ctrl / v.length > 0.1;
}

function downloadBlob(blob, name) {
  const a = document.createElement('a');
  a.href = URL.createObjectURL(blob);
  a.download = name;
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}

function fmtSize(n) {
  if (n < 1024) return n + ' B';
  if (n < 1024 * 1024) return (n / 1024).toFixed(1) + ' KB';
  return (n / 1024 / 1024).toFixed(1) + ' MB';
}

// ---------------------------------------------------------------- dialog
const dlg = $('dlg');
function ask({ title, message = '', value, okText = 'OK', cancelText = 'Cancel', danger = false, validate }) {
  return new Promise((resolve) => {
    $('dlg-title').textContent = title;
    $('dlg-msg').textContent = message;
    $('dlg-msg').hidden = !message;
    const input = $('dlg-input');
    const hasInput = value !== undefined;
    input.hidden = !hasInput;
    input.value = hasInput ? value : '';
    $('dlg-error').hidden = true;
    const ok = $('dlg-ok');
    ok.textContent = okText;
    ok.className = 'crt-btn ' + (danger ? 'crt-btn-danger' : 'crt-btn-primary');
    $('dlg-cancel').textContent = cancelText;
    $('dlg-cancel').hidden = cancelText === null;

    const onOk = (e) => {
      if (hasInput && validate) {
        const err = validate(input.value.trim());
        if (err) { e.preventDefault(); $('dlg-error').textContent = err; $('dlg-error').hidden = false; input.focus(); }
      }
    };
    ok.addEventListener('click', onOk);
    dlg.addEventListener('close', () => {
      ok.removeEventListener('click', onOk);
      if (dlg.returnValue !== 'ok') resolve(null);
      else resolve(hasInput ? input.value.trim() : true);
    }, { once: true });
    dlg.returnValue = '';
    dlg.showModal();
    if (hasInput) {
      input.focus();
      const dot = input.value.lastIndexOf('.');
      input.setSelectionRange(0, dot > 0 ? dot : input.value.length);
    } else ok.focus();
  });
}
const confirmBox = (title, message, okText = 'OK', danger = false) => ask({ title, message, okText, danger });
const alertBox = (title, message) => ask({ title, message, cancelText: null });

// ---------------------------------------------------------------- tabs
// The standard tabs (Files, Output, Messages, ...) and, after them, a tab for each file open in
// the editor (see "editor tabs"); those all have data-tab "edit".
let currentTab = 'files';
let debug = null; // the debugging session (see the debugger section)
const tabs = [];    // the open files: { path (null: not saved yet), name (an unsaved one's name), doc, saved, tab }
let active = null;  // the tab whose file is in the editor
// The startup program, the one Run starts: a file, by its path, which need not be open in a
// tab; or a tab not saved yet. At most one of the two is set (see setMain).
let mainPath = null;
let mainUnsaved = null;
function showTab(name) {
  currentTab = name;
  for (const b of document.querySelectorAll('.app-tab')) {
    b.setAttribute('aria-selected', String(b.dataset.tab === name && (name !== 'edit' || !!active && b === active.tab)));
  }
  for (const p of document.querySelectorAll('.app-panel')) p.hidden = p.id !== 'panel-' + name;
  updateRunButtons();
  updateTitle();
  if (name === 'edit') { editor.refresh(); refreshOutline(); refreshOutline.flush(); }
  if (name === 'files') { renderFiles(); checkFolder(); }
  if (name === 'tests') { scanTests(); renderTests(); }
  if (name === 'tasks') scanTasks();
  if (name === 'output') resizeScreen();
}
for (const b of document.querySelectorAll('.app-tab')) b.addEventListener('click', () => showTab(b.dataset.tab)); // file tabs add their own

// the step buttons are shown while debugging
function updateRunButtons() {
  $('dbg-controls').hidden = !debug;
}

function resizeScreen() {
  const c = $('gx-container');
  if (c.clientWidth) QB.resize(c.clientWidth, c.clientHeight);
}
addEventListener('resize', resizeScreen);

// ---------------------------------------------------------------- editor
const tabKeys = {
  Tab: (cm) => cm.somethingSelected() ? cm.indentSelection('add') : cm.replaceSelection('    ', 'end'),
  'Shift-Tab': (cm) => cm.indentSelection('subtract'),
};
const BP_GUTTER = 'qb-breakpoints';
const editor = CodeMirror($('editor'), {
  mode: 'qbjs', theme: 'crt', lineNumbers: true, styleActiveLine: true, gutters: [BP_GUTTER, 'CodeMirror-linenumbers'],
  indentUnit: 4, tabSize: 4, indentWithTabs: false, extraKeys: tabKeys,
});
// BASIC files get highlighting, keyword capitals, breakpoints and the outline; others are plain text
const isBasic = (name) => ['bas', 'bi', 'bm', 'inc', 'tst'].includes(extOf(name));
const modeFor = (name) => (isBasic(name) ? 'qbjs' : 'text/plain');
const basicInEditor = () => editor.getOption('mode') === 'qbjs';

// The editor's font size: A-/A+ in the editor bar, or Ctrl+= / Ctrl+- / Ctrl+0 (Cmd on a Mac)
// while the editor has focus. It is kept between sessions. The browser's own zoom still works
// everywhere else.
const FONT = { min: 9, max: 32, normal: 15 };
let editorFontSize = FONT.normal;
function setEditorFontSize(px) {
  editorFontSize = Math.min(FONT.max, Math.max(FONT.min, Math.round(Number(px)) || FONT.normal));
  $('editor').style.setProperty('--editor-font-size', editorFontSize + 'px');
  $('btn-font-reset').textContent = editorFontSize + 'px';
  $('btn-font-down').disabled = editorFontSize <= FONT.min;
  $('btn-font-up').disabled = editorFontSize >= FONT.max;
  store.set('editorFontSize', editorFontSize);
  editor.refresh(); // line heights and the cursor are measured
}
const fontKeys = {};
for (const mod of ['Ctrl', 'Cmd']) {
  fontKeys[mod + '-='] = fontKeys['Shift-' + mod + '-='] = () => setEditorFontSize(editorFontSize + 1);
  fontKeys[mod + '--'] = () => setEditorFontSize(editorFontSize - 1);
  fontKeys[mod + '-0'] = () => setEditorFontSize(FONT.normal);
}
editor.addKeyMap(fontKeys);
$('btn-font-up').addEventListener('click', () => setEditorFontSize(editorFontSize + 1));
$('btn-font-down').addEventListener('click', () => setEditorFontSize(editorFontSize - 1));
$('btn-font-reset').addEventListener('click', () => setEditorFontSize(FONT.normal));
setEditorFontSize(store.get('editorFontSize', FONT.normal));

// Breakpoints are gutter markers on the documents' lines, so they move with the text as it is
// edited. A file that is not open in a tab keeps its breakpoint line numbers in bpSaved until
// it is opened again. They are not kept on reload.
const bpSaved = new Map(); // path -> [line numbers]
function bpMarker() {
  const d = document.createElement('div');
  d.className = 'qb-bp-dot';
  d.title = 'Breakpoint (click to remove)';
  return d;
}
function toggleBreakpoint(cm, line) {
  const info = cm.lineInfo(line);
  if (!info) return;
  const on = !(info.gutterMarkers && info.gutterMarkers[BP_GUTTER]);
  cm.setGutterMarker(line, BP_GUTTER, on ? bpMarker() : null);
  if (debug) sendBreakpoints();
}
function docBreakpoints(doc) { // 1-based line numbers
  const lines = [];
  let n = 0;
  doc.eachLine((h) => { n++; if (h.gutterMarkers && h.gutterMarkers[BP_GUTTER]) lines.push(n); });
  return lines;
}
function saveBreakpoints(doc, path) {
  const lines = docBreakpoints(doc);
  if (lines.length) bpSaved.set(path, lines); else bpSaved.delete(path);
}
function restoreBreakpoints(doc, path) {
  for (const l of bpSaved.get(path) || []) if (l <= doc.lineCount()) doc.setGutterMarker(l - 1, BP_GUTTER, bpMarker());
  bpSaved.delete(path);
}

// ---------------------------------------------------------------- editor tabs
// Each open file has a tab of its own after the standard tabs. A file is opened with Open on the
// Files tab (or a click on its name), from the outline (a double-click on an $INCLUDE or
// IMPORT), from a message, a test or the debugger, or made with New or Open from Computer.
// Opening a file that is open already brings its tab to the front. The tabs share one editor
// but each keeps its own document (text, undo, cursor, breakpoints).
//
// One .bas file is the startup program, marked with a triangle: Run, Debug and Restart start it
// whichever tab is in front, so a module or include file can be edited and the program run from
// there. It need not be open in a tab (see mainPath). The first .bas file opened becomes the
// startup program; Set as Startup Program (File menu, a tab's right-click menu, the editor's bar
// or the Files tab) picks another. The open tabs, with their unsaved edits, are kept when the
// page is reloaded.
const tabName = (t) => (t.path ? baseName(t.path) : t.name);
const tabFull = (t) => t.path || t.name;
const tabDirty = (t) => t.doc.getValue() !== t.saved;
const isProgram = (t) => !!t && extOf(tabFull(t)) === 'bas';
// is q the path p or inside the folder p ("/" holds everything)?
const under = (q, p) => !!q && (p === '/' || q === p || q.startsWith(p + '/'));
function findTab(path) {
  if (!path) return null;
  const p = normPath(path).toLowerCase();
  return tabs.find((t) => t.path && t.path.toLowerCase() === p) || null;
}

function labelTab(t) {
  const main = isMain(t);
  t.tab.classList.toggle('app-tab-main', main);
  t.tab.querySelector('.app-tab-name').textContent = (main ? '▶ ' : '') + tabName(t) + (tabDirty(t) ? ' *' : '');
  t.tab.title = (t.path || t.name + ' (not saved yet)') + (main ? ' - the startup program, which Run starts' : '') + '. Right-click for more.';
}

// the startup program (see mainPath): is it this tab, or the file at this path?
function isMain(t) { return !!t && (t === mainUnsaved || isMainPath(t.path)); }
function isMainPath(p) { return !!p && !!mainPath && normPath(p).toLowerCase() === mainPath.toLowerCase(); }
function hasMain() { return !!(mainPath || mainUnsaved); }
// its tab, if it is open
function mainTabNow() { return mainUnsaved || findTab(mainPath); }
// its name: the file's path, or the unsaved tab's name
function mainName() { return mainPath || (mainUnsaved ? tabFull(mainUnsaved) : ''); }

function newTab(path, name, text, saved) {
  const t = { path, name, saved, doc: CodeMirror.Doc(text, modeFor(path || name)) };
  const b = document.createElement('button');
  b.type = 'button';
  b.className = 'crt-btn app-tab app-tab-file';
  b.setAttribute('role', 'tab');
  b.dataset.tab = 'edit';
  const label = document.createElement('span');
  label.className = 'app-tab-name';
  const x = document.createElement('span');
  x.className = 'app-tab-x';
  x.textContent = '×';
  x.title = 'Close';
  b.append(label, x);
  b.addEventListener('click', (e) => { if (e.target === x) closeTab(t); else showFile(t); });
  b.addEventListener('auxclick', (e) => { if (e.button === 1) { e.preventDefault(); closeTab(t); } }); // middle click
  b.addEventListener('contextmenu', (e) => { e.preventDefault(); closeFileMenu(); openFileMenu(b, tabActions(t)); });
  t.tab = b;
  document.querySelector('.app-tabs').appendChild(b);
  tabs.push(t);
  if (path) restoreBreakpoints(t.doc, path);
  labelTab(t);
  scanTasksSoon();
  return t;
}

function tabActions(t) {
  const running = isRunning();
  return [
    ['Set as Startup Program', () => setMain(t), false, isMain(t) || !isProgram(t)],
    ['Save', () => saveTab(t), false, running],
    ['Save As…', () => saveTab(t, true), false, running],
    ['Download', () => downloadTab(t)],
    ['Close', () => closeTab(t)],
  ];
}

// puts a tab's document in the editor, without bringing the editor to the front
function selectTab(t) {
  active = t;
  if (editor.getDoc() !== t.doc) editor.swapDoc(t.doc);
  syncMode();
  saveTabs();
}
// after a tab is shown, renamed or saved as another kind of file
function syncMode() {
  if (!active) return;
  const m = modeFor(tabFull(active));
  if (editor.getOption('mode') !== m) editor.setOption('mode', m);
  $('panel-edit').classList.toggle('app-plain', m !== 'qbjs');
}
function showFile(t, focus = true) {
  selectTab(t);
  showTab('edit');
  if (focus) editor.focus();
}

// Opens a file in a tab of its own, or brings its tab to the front if it is open already.
// Returns the tab, or null if there is no such file.
function openFile(path, show = true) {
  const node = getNode(path);
  if (!node || node.type !== vfs.FILE) { alertBox('File not found', `${path} is not in the file system.`); return null; }
  const full = vfs.fullPath(node);
  let t = findTab(full);
  if (!t) {
    const text = bytesToText(node.data);
    t = newTab(full, '', text, text);
    if (!hasMain() && isProgram(t)) setMain(t);
  }
  if (show) showFile(t);
  return t;
}

// Sets the startup program: a tab (a saved one stands for its file), a file's path, or null
// for none. A file stays the startup program when its tab is closed, or if it never had one.
function setMain(target) {
  mainPath = null;
  mainUnsaved = null;
  if (typeof target === 'string') {
    const node = getNode(target);
    mainPath = node && node.type === vfs.FILE ? vfs.fullPath(node) : normPath(target);
  } else if (target) {
    if (target.path) mainPath = target.path; else mainUnsaved = target;
  }
  for (const t of tabs) labelTab(t);
  updateTitle();
  saveTabs();
  if (currentTab === 'files') renderFiles();
}

async function closeTab(t, force = false) {
  if (!force && tabDirty(t) &&
      !(await confirmBox('Unsaved changes', `${tabFull(t)} has unsaved changes. Discard them?`, 'Discard', true))) return false;
  const i = tabs.indexOf(t);
  if (i < 0) return true;
  tabs.splice(i, 1);
  t.tab.remove();
  if (t.path) saveBreakpoints(t.doc, t.path);
  if (mainUnsaved === t) mainUnsaved = null; // a saved file stays the startup program
  if (active === t) {
    active = null;
    const next = tabs[i] || tabs[i - 1];
    if (next) selectTab(next); else editor.swapDoc(CodeMirror.Doc('', 'qbjs'));
    if (currentTab === 'edit') { if (next) showFile(next); else showTab('files'); }
  }
  updateTitle();
  saveTabs();
  scanTasksSoon();
  if (currentTab === 'files') renderFiles();
  return true;
}

// a name for a new tab that no other unsaved tab has: untitled.bas, untitled2.bas, ...
function untitledName() {
  for (let i = 1; ; i++) {
    const n = i === 1 ? 'untitled.bas' : `untitled${i}.bas`;
    if (!tabs.some((t) => !t.path && t.name.toLowerCase() === n)) return n;
  }
}
function withExt(p, ext) { return extOf(p) || !ext ? p : p + '.' + ext; }

async function saveTab(t, saveAs = false) {
  if (isRunning()) return false;
  let path = t.path;
  if (!path || saveAs) {
    const ext = extOf(tabFull(t));
    const answer = await ask({
      title: 'Save As', message: `File name (use folder/name${ext ? '.' + ext : ''} to save into a folder):`,
      value: (t.path || joinPath(fsCwd, t.name)).replace(/^\//, ''), okText: 'Save',
      validate: (v) => {
        const e = pathError(v); if (e) return e;
        const p = withExt(v, ext);
        const n = getNode(p);
        if (n && n.type === vfs.DIRECTORY) return 'A folder with that name already exists.';
        const o = findTab(p);
        if (o && o !== t) return 'That file is open in another tab.';
        return '';
      },
    });
    if (!answer) return false;
    path = normPath(withExt(answer, ext));
    const existing = getNode(path);
    if (existing && findTab(path) !== t &&
        !(await confirmBox('Replace file?', `${path} already exists. Replace it?`, 'Replace', true))) return false;
  }
  const text = t.doc.getValue();
  const wasMain = isMain(t);
  let node;
  try { node = writeTextFile(path, text); }
  catch (e) { await alertBox('Save failed', e.message); return false; }
  t.path = vfs.fullPath(node);
  t.saved = text;
  if (wasMain) setMain(t); // the startup program is the file it was saved as
  if (t === active) syncMode();
  labelTab(t);
  updateTitle();
  saveTabs();
  flashStatus('Saved ' + t.path);
  if (currentTab === 'files') renderFiles();
  return true;
}

function downloadTab(t) {
  downloadBlob(new Blob([textToBytes(t.doc.getValue())], { type: 'text/plain' }), tabName(t));
}

// The bar above the editor names the file in it and the startup program; the page title names the
// file in front
function updateTitle() {
  const t = active;
  const dirty = !!t && tabDirty(t);
  $('code-file').textContent = t ? tabFull(t) + (dirty ? ' *' : '') : '';
  $('code-file').title = t ? (t.path || t.name + ' (not saved yet)') + (dirty ? ' - has unsaved changes' : '') : '';
  $('main-file').textContent = hasMain() ? mainName() : 'none';
  $('main-file').title = hasMain() ? 'Run starts ' + mainName() : 'No startup program: Run starts the .bas file in front';
  $('btn-setmain').hidden = !isProgram(t) || isMain(t);
  $('btn-run').title = hasMain() ? `Run ${baseName(mainName())} (F5 or Ctrl+R)` : 'Run (F5 or Ctrl+R)';
  document.title = (currentTab === 'edit' && t ? tabName(t) + (dirty ? ' *' : '') + ' - ' : '') + 'QBJS+ IDE';
}
$('btn-setmain').addEventListener('click', () => { if (active) setMain(active); });

// The open tabs, kept for the next visit: a saved file's text only when it has unsaved edits
const saveTabs = debounce(() => store.set('tabs', {
  list: tabs.map((t) => ({ path: t.path, name: t.name, text: t.path && !tabDirty(t) ? undefined : t.doc.getValue(), clean: !tabDirty(t) })),
  active: tabs.indexOf(active), main: mainUnsaved ? tabs.indexOf(mainUnsaved) : -1, mainPath,
}), 400);
addEventListener('pagehide', () => saveTabs.flush());
editor.on('changes', () => { if (active) labelTab(active); updateTitle(); saveTabs(); clearErrorMarks(); });

// At startup: the tabs that were open. A file that is gone keeps its tab, unsaved, if it had
// edits. The first visit opens a starter program (so does a visit after an IDE without tabs,
// which kept the one program it had).
function restoreTabs() {
  const st = store.get('tabs', null);
  const made = [];
  if (st && Array.isArray(st.list)) {
    for (const e of st.list) {
      let t = null;
      const node = e.path && getNode(e.path);
      if (node && node.type === vfs.FILE) {
        const disk = bytesToText(node.data);
        t = newTab(vfs.fullPath(node), '', e.clean || typeof e.text !== 'string' ? disk : e.text, disk);
      } else if (typeof e.text === 'string' && (!e.path || !e.clean)) {
        t = newTab(null, e.path ? baseName(e.path) : e.name || untitledName(), e.text, e.clean && !e.path ? e.text : '');
      }
      made.push(t);
    }
    // the startup program: a file by its path, or an unsaved tab by its place in the list (an
    // older IDE kept the program's tab only, saved or not)
    const mt = made[st.main] || null;
    if (typeof st.mainPath === 'string' && st.mainPath) {
      const node = getNode(st.mainPath);
      if (node && node.type === vfs.FILE) mainPath = vfs.fullPath(node);
    } else if (mt) {
      if (mt.path) mainPath = mt.path; else mainUnsaved = mt;
    }
    if (!mainPath && mt && !mt.path) mainUnsaved = mt;
    const a = made[st.active] || made.find(Boolean);
    for (const t of made) if (t) labelTab(t);
    if (a) selectTab(a);
  } else {
    const buf = store.get('buffer', null); // the one program an IDE without tabs kept
    let t;
    if (buf && typeof buf.text === 'string') {
      const node = buf.path && getNode(buf.path);
      const disk = node && node.type === vfs.FILE ? bytesToText(node.data) : null;
      t = disk !== null ? newTab(vfs.fullPath(node), '', buf.text, disk)
        : newTab(null, buf.untitledName || (buf.path ? baseName(buf.path) : 'untitled.bas'), buf.text, buf.path ? '' : buf.savedText ?? '');
    } else t = newTab(null, 'hello.bas', STARTER, STARTER);
    setMain(t);
    selectTab(t);
  }
  updateTitle();
}

// The toolbar's File menu (disk icon) runs the hidden File commands, so they keep one place
// for their handlers and their disabled state (while a program runs). They act on the tab
// whose file is in the editor.
attachMenu($('btn-file'), () => [
  ['New', () => $('btn-new').click(), false, $('btn-new').disabled],
  ['Save', () => $('btn-save').click(), false, $('btn-save').disabled || !active, 'Ctrl+S'],
  ['Save As…', () => $('btn-saveas').click(), false, $('btn-saveas').disabled || !active, 'Ctrl+Shift+S'],
  ['Download', () => $('btn-download').click(), false, !active],
  ['Set as Startup Program', () => setMain(active), false, !isProgram(active) || isMain(active)],
  ['Open from Computer…', () => $('btn-open').click(), false, $('btn-open').disabled],
]);
$('btn-save').addEventListener('click', () => { if (active) saveTab(active); });
$('btn-saveas').addEventListener('click', () => { if (active) saveTab(active, true); });
$('btn-download').addEventListener('click', () => { if (active) downloadTab(active); });
// New starts a program in a tab of its own. It becomes the startup program only if there is
// none: a startup program that was set stays (Set as Startup Program changes it).
$('btn-new').addEventListener('click', () => {
  if (isRunning()) return;
  const t = newTab(null, untitledName(), '', '');
  if (!hasMain()) setMain(t);
  showFile(t);
});
$('btn-open').addEventListener('click', () => {
  if (isRunning()) return;
  $('open-input').value = '';
  $('open-input').click();
});
// a file from the computer opens in a new tab, unsaved (Save puts it in the file system); a .bas
// file becomes the startup program if there is none
$('open-input').addEventListener('change', async (e) => {
  const f = e.target.files[0];
  if (!f) return;
  const text = bytesToText(await f.arrayBuffer());
  const t = newTab(null, f.name, text, text);
  if (!hasMain() && isProgram(t)) setMain(t);
  showFile(t);
});

addEventListener('beforeunload', (e) => {
  if (rec && rec.dirty) { e.preventDefault(); e.returnValue = ''; }
});

// ---------------------------------------------------------------- record editor
// Edits a RANDOM file record by record. A dialog picks the TYPE of the records, from the TYPEs
// in the program and its $INCLUDE files, or from a pasted TYPE definition ("Custom"), and the
// record length. The fields are made from the TYPE's layout (records.js), nested TYPEs as
// indented groups. Changes are kept in a copy of the file until Save File.
let rec = null; // { path, typeName, custom, layout, recLen, data (Uint8Array), length, index, dirty }
const R = window.QBRecords;

// $INCLUDE file names in a program's comments
function includeNames(text) {
  const names = [];
  for (const line of text.split(/\r?\n/)) {
    const m = /^\s*\$INCLUDE\s*:\s*(?:'([^']*)'?|"([^"]*)"?|(\S+))/i.exec(splitComment(line)[1]);
    const n = m && (m[1] || m[2] || m[3] || '').trim();
    if (n) names.push(n);
  }
  return names;
}

// The TYPEs of the startup program and of the files it includes (and they include), then of the
// file in the editor (a module) and its includes. Open tabs are read first, so unsaved edits count.
function programTypes() {
  const types = new Map(), consts = new Map(), seen = new Set();
  const folder = vfs.fullPath(programFolder(mainPath));
  const scan = (text, label) => {
    R.parseTypes(text, types, consts, label);
    for (const name of includeNames(text)) {
      const rel = name.replaceAll('\\', '/');
      const node = getNode(rel.startsWith('/') ? rel : joinPath(folder, rel));
      if (!node || node.type !== vfs.FILE) continue;
      const path = vfs.fullPath(node);
      if (seen.has(path)) continue;
      seen.add(path);
      const tab = findTab(path);
      scan(tab ? tab.doc.getValue() : bytesToText(node.data), baseName(path));
    }
  };
  // the startup program, if it is not open in a tab
  const mainNode = mainPath && !mainTabNow() ? getNode(mainPath) : null;
  if (mainNode && mainNode.type === vfs.FILE) {
    seen.add(mainPath);
    scan(bytesToText(mainNode.data), baseName(mainPath));
  }
  for (const t of new Set([mainTabNow(), active])) {
    if (!t || (t.path && seen.has(t.path))) continue;
    if (t.path) seen.add(t.path);
    scan(t.doc.getValue(), tabName(t));
  }
  return types;
}

// The record TYPE for a custom definition: the last TYPE in the text. Its nested TYPEs may
// come from the text or from the program.
function customType(text) {
  const own = R.parseTypes(text);
  if (!own.size) return { error: 'No TYPE ... END TYPE found.' };
  const all = programTypes();
  for (const [k, v] of own) all.set(k, v);
  const name = [...own.values()].pop().name;
  return { name, types: all, layout: R.layoutType(name, all) };
}

// Shows the dialog; resolves to { typeName, custom, layout, recLen } or null.
function chooseRecordType(path, prev) {
  return new Promise((resolve) => {
    const d = $('rec-dlg'), sel = $('rec-dlg-type'), text = $('rec-dlg-text'), len = $('rec-dlg-len');
    const node = getNode(path), fileSize = node ? node.data.byteLength : 0;
    const types = programTypes();
    const remembered = prev || store.get('recTypes', {})[path] || {};
    $('rec-dlg-file').textContent = `${path} (${fileSize} bytes)`;
    sel.textContent = '';
    for (const t of types.values()) {
      const lay = R.layoutType(t.name, types);
      const o = new Option(lay.error ? `${t.name} (${lay.error})` : `${t.name}: ${lay.size} bytes (${t.source})`, t.name);
      o.disabled = !!lay.error;
      sel.appendChild(o);
    }
    sel.appendChild(new Option('Custom: paste a TYPE definition', '*custom'));
    const usable = [...sel.options].filter((o) => !o.disabled);
    if (remembered.custom) { sel.value = '*custom'; text.value = remembered.custom; }
    else if (remembered.typeName && types.has(remembered.typeName.toUpperCase())) sel.value = types.get(remembered.typeName.toUpperCase()).name;
    else {
      // first time for this file: the largest TYPE whose size divides the file size, as a guess
      const fits = [...types.values()].map((t) => R.layoutType(t.name, types))
        .map((lay, k) => ({ lay, name: [...types.values()][k].name }))
        .filter(({ lay }) => !lay.error && lay.size && fileSize && fileSize % lay.size === 0)
        .sort((a, b) => b.lay.size - a.lay.size);
      sel.value = fits.length ? fits[0].name : usable[0].value;
    }
    let lenTouched = !!remembered.recLen;
    len.value = remembered.recLen || '';

    let current = null; // { typeName, custom, layout }
    const update = () => {
      const custom = sel.value === '*custom';
      $('rec-dlg-custom').hidden = !custom;
      let err = '';
      if (custom) {
        const c = customType(text.value);
        current = c.error ? null : { typeName: c.name, custom: text.value, layout: c.layout };
        err = c.error || (c.layout.error ? c.layout.error : '');
      } else {
        const lay = R.layoutType(sel.value, types);
        current = { typeName: types.get(sel.value.toUpperCase()).name, custom: '', layout: lay };
        err = lay.error;
      }
      if (err) current = null;
      if (current && !lenTouched) len.value = current.layout.size;
      const recLen = Math.floor(+len.value);
      if (!err && current) {
        if (!(recLen >= current.layout.size && recLen <= 32767)) err = `The record length must be from ${current.layout.size} (the size of ${current.typeName}) to 32767.`;
      }
      let info = '';
      if (current && !err) {
        const fields = current.layout.items.filter((i) => i.kind === 'field').length;
        const full = Math.floor(fileSize / recLen), part = fileSize % recLen;
        info = `${current.typeName}: ${fields} field${fields === 1 ? '' : 's'}, ${current.layout.size} bytes per record.\n` +
          (fileSize ? `The file holds ${full} record${full === 1 ? '' : 's'}` + (part ? ` and part of another (${part} bytes).` : '.') : 'The file is empty.');
      }
      $('rec-dlg-info').textContent = info;
      $('rec-dlg-error').textContent = err;
      $('rec-dlg-error').hidden = !err;
      $('rec-dlg-ok').disabled = !!err || !current;
    };
    sel.onchange = () => { lenTouched = false; update(); if (sel.value === '*custom') text.focus(); };
    text.oninput = () => { lenTouched = false; update(); };
    len.oninput = () => { lenTouched = true; update(); };
    d.onclose = () => {
      sel.onchange = text.oninput = len.oninput = d.onclose = null;
      if (d.returnValue !== 'ok' || !current) { resolve(null); return; }
      const result = { ...current, recLen: Math.floor(+len.value) };
      const all = store.get('recTypes', {});
      all[path] = { typeName: result.typeName, custom: result.custom, recLen: result.recLen };
      store.set('recTypes', all);
      resolve(result);
    };
    update();
    d.returnValue = '';
    d.showModal();
    (sel.value === '*custom' ? text : sel).focus();
  });
}

async function openRecordEditor(path, retype = false) {
  path = normPath(path);
  if (!retype && rec && rec.path !== path && rec.dirty &&
      !(await confirmBox('Unsaved changes', `${rec.path} has unsaved changes. Discard them?`, 'Discard', true))) return;
  const keep = retype && rec && rec.path === path ? rec : null;
  const choice = await chooseRecordType(path, keep && { typeName: keep.typeName, custom: keep.custom, recLen: keep.recLen });
  if (!choice) return;
  if (keep) Object.assign(rec, choice, { index: 0 });  // read the same bytes (with any changes) another way
  else {
    const node = getNode(path);
    if (!node || node.type !== vfs.FILE) { await alertBox('File not found', path); return; }
    rec = { path: vfs.fullPath(node), ...choice, data: new Uint8Array(node.data.slice(0)), length: node.data.byteLength, index: 0, dirty: false };
  }
  document.querySelector('.app-tab[data-tab="records"]').hidden = false;
  setRecordDirty(rec.dirty);
  buildRecordFields();
  showRecord(0);
  showTab('records');
}

const recCount = () => (rec.length ? Math.ceil(rec.length / rec.recLen) : 0);

// a DataView over record i, zero-filled where it runs past the end of the file
function recordView(i) {
  const start = i * rec.recLen, size = rec.layout.size;
  if (start + size <= rec.length) return new DataView(rec.data.buffer, rec.data.byteOffset + start, size);
  const tmp = new Uint8Array(size);
  if (start < rec.length) tmp.set(rec.data.subarray(start, rec.length));
  return new DataView(tmp.buffer);
}

// makes the file at least n bytes long (new bytes are 0), as PUT does
function recordGrow(n) {
  if (n > rec.data.length) {
    const d = new Uint8Array(Math.max(n, rec.data.length * 2));
    d.set(rec.data.subarray(0, rec.length));
    rec.data = d;
  }
  if (n > rec.length) { rec.data.fill(0, rec.length, n); rec.length = n; }
}

function recordLabel(i) {
  const f = rec.layout.items.find((it) => it.base === 'STRING');
  const preview = f && i < 3000 ? R.readField(recordView(i), f.offset, f).trim().slice(0, 24) : '';
  return String(i + 1) + (preview ? ' · ' + preview : '');
}

function buildRecordFields() {
  const box = $('rec-fields');
  box.textContent = '';
  $('rec-path').textContent = rec.path;
  $('rec-typeinfo').textContent = `TYPE ${rec.typeName}${rec.custom ? ' (custom)' : ''} · ${rec.layout.size} bytes` +
    (rec.recLen !== rec.layout.size ? ` · LEN ${rec.recLen}` : '');
  for (const it of rec.layout.items) {
    if (it.kind === 'group') {
      const g = document.createElement('div');
      g.className = 'rec-group';
      g.style.setProperty('--d', it.depth);
      const n = document.createElement('span'); n.textContent = it.name;
      const t = document.createElement('span'); t.className = 'rec-type'; t.textContent = 'AS ' + it.type;
      g.append(n, t);
      box.appendChild(g);
      continue;
    }
    const id = 'recf-' + it.path.replace(/\W/g, '_');
    const name = document.createElement('label');
    name.className = 'rec-name';
    name.htmlFor = id;
    name.style.setProperty('--d', it.depth);
    name.textContent = it.name;
    name.title = `${it.path}: bytes ${it.offset + 1}-${it.offset + it.size} of the record`;
    const type = document.createElement('span');
    type.className = 'rec-type';
    type.textContent = it.type;
    const cell = document.createElement('div');
    cell.className = 'rec-cell';
    const input = document.createElement('input');
    input.className = 'crt-field';
    input.id = id;
    input.spellcheck = false;
    input.autocomplete = 'off';
    if (it.base === 'STRING') input.maxLength = it.size;
    else input.inputMode = /SINGLE|DOUBLE/.test(it.base) ? 'decimal' : 'numeric';
    const err = document.createElement('span');
    err.className = 'rec-err';
    err.hidden = true;
    input.addEventListener('input', () => {
      const msg = R.checkField(it, input.value);
      input.classList.toggle('bad', !!msg);
      err.textContent = msg; err.hidden = !msg;
      if (msg) return;
      recordGrow(rec.index * rec.recLen + rec.layout.size);
      R.writeField(new DataView(rec.data.buffer), rec.data.byteOffset + rec.index * rec.recLen + it.offset, it, input.value);
      input.classList.add('changed');
      setRecordDirty(true);
      const opt = $('rec-select').options[rec.index];
      if (opt) opt.textContent = recordLabel(rec.index);
    });
    input.dataset.path = it.path;
    cell.append(input, err);
    box.append(name, type, cell);
  }
}

function showRecord(i) {
  const n = recCount();
  rec.index = Math.max(0, Math.min(i, Math.max(n - 1, 0)));
  const sel = $('rec-select');
  if (sel.options.length !== n || sel.dataset.path !== rec.path + '|' + rec.recLen + '|' + rec.typeName) {
    sel.textContent = '';
    for (let k = 0; k < n; k++) sel.appendChild(new Option(recordLabel(k), k));
    sel.dataset.path = rec.path + '|' + rec.recLen + '|' + rec.typeName;
  }
  sel.value = String(rec.index);
  sel.disabled = !n;
  $('rec-prev').disabled = rec.index <= 0;
  $('rec-next').disabled = rec.index >= n - 1;
  const part = rec.length % rec.recLen;
  $('rec-count').textContent = `of ${n}` + (part && rec.index === n - 1 && rec.length - rec.index * rec.recLen < rec.layout.size ? ' (this record is cut short in the file)' : '');
  $('rec-note').hidden = !!n;
  $('rec-note').textContent = n ? '' : 'The file is empty. Add Record creates record 1.';
  $('rec-fields').hidden = !n;
  if (!n) return;
  const view = recordView(rec.index);
  for (const it of rec.layout.items) {
    if (it.kind !== 'field') continue;
    const input = document.getElementById('recf-' + it.path.replace(/\W/g, '_'));
    input.value = R.readField(view, it.offset, it);
    input.classList.remove('bad', 'changed');
    input.nextSibling.hidden = true;
  }
}

function setRecordDirty(d) {
  rec.dirty = d;
  $('records-label').textContent = 'Records: ' + baseName(rec.path) + (d ? ' *' : '');
}

function saveRecordFile() {
  if (!rec) return;
  if (document.querySelector('#rec-fields .bad')) {
    alertBox('Not saved', 'Some fields have values that cannot be stored (marked in red). Fix or undo them first.');
    return;
  }
  try {
    const p = normPath(rec.path);
    const dir = ensureDir(parentPath(p));
    let f = vfs.findChild(dir, baseName(p));
    if (f && f.type === vfs.DIRECTORY) throw new Error('A folder with that name already exists.');
    if (!f) f = vfs.createFile(baseName(p), dir);
    f.data = new ArrayBuffer(0);
    vfs.writeData(f, rec.data.slice(0, rec.length).buffer, 0);
  } catch (e) { alertBox('Save failed', e.message); return; }
  setRecordDirty(false);
  for (const el of document.querySelectorAll('#rec-fields .changed')) el.classList.remove('changed');
  flashStatus('Saved ' + rec.path);
}

async function closeRecordEditor(force = false) {
  if (!rec) return;
  if (!force && rec.dirty &&
      !(await confirmBox('Unsaved changes', `${rec.path} has unsaved changes. Discard them?`, 'Discard', true))) return;
  rec = null;
  document.querySelector('.app-tab[data-tab="records"]').hidden = true;
  if (currentTab === 'records') showTab('files');
}

$('rec-select').addEventListener('change', (e) => showRecord(+e.target.value));
$('rec-prev').addEventListener('click', () => showRecord(rec.index - 1));
$('rec-next').addEventListener('click', () => showRecord(rec.index + 1));
$('rec-add').addEventListener('click', () => {
  const n = recCount();
  recordGrow(n * rec.recLen + rec.layout.size);
  setRecordDirty(true);
  showRecord(n);
  const first = $('rec-fields').querySelector('input');
  if (first) first.focus();
});
$('rec-save').addEventListener('click', saveRecordFile);
$('rec-close').addEventListener('click', () => closeRecordEditor());
$('rec-retype').addEventListener('click', () => rec && openRecordEditor(rec.path, true));
// Enter in the dialog opens (the form's first button is Cancel, which a plain Enter would press)
$('rec-dlg').addEventListener('keydown', (e) => {
  if (e.key === 'Enter' && e.target.tagName !== 'TEXTAREA' && e.target.tagName !== 'BUTTON') {
    e.preventDefault();
    if (!$('rec-dlg-ok').disabled) $('rec-dlg-ok').click();
  }
});

// ---------------------------------------------------------------- messages
let errorMarks = []; // [doc, line handle]
function clearErrorMarks() {
  for (const [doc, h] of errorMarks) doc.removeLineClass(h, 'background', 'cm-error-line');
  errorMarks = [];
}
let messageLog = []; // the rows, for Copy: { label, line, text, module }
function clearMessages() {
  programMessages = 0;
  messageLog = [];
  $('msg-copy').disabled = true;
  $('msg-rows').innerHTML = '';
  $('msg-table').hidden = true;
  $('msg-empty').hidden = false;
  $('msg-count').hidden = true;
  clearErrorMarks();
}
// kind: "error" and "warn" (the compiler, runtime errors), or what the program wrote with
// _ECHO ("echo") and _LOGTRACE / _LOGINFO / _LOGWARN / _LOGERROR ("trace", "info",
// "logwarn", "logerror"). module is the file for a line in an include file or module (or in a
// program started with RUN), named as the program names it; it is empty for the program that
// was run. A click on the row opens the file at that line.
const MSG_KINDS = {
  error: ['ERROR', 'error'], warn: ['WARN', 'warn'], echo: ['ECHO', 'echo'], trace: ['TRACE', 'trace'],
  info: ['INFO', 'info'], logwarn: ['WARN', 'warn log'], logerror: ['ERROR', 'error log'],
};
// The program's own messages (_ECHO, _LOG...). A program that writes many in a loop would
// make the tab slow, so after MAX_PROGRAM_MESSAGES the rest are only counted (they still go
// to the browser's console).
const MAX_PROGRAM_MESSAGES = 2000;
let programMessages = 0;
function programMessage(kind, text, line, file, runLabel) {
  programMessages++;
  if (programMessages <= MAX_PROGRAM_MESSAGES) { addMessage(kind, line, text, file || runLabel); return; }
  let more = $('msg-more');
  if (!more) {
    more = document.createElement('tr');
    more.id = 'msg-more';
    more.className = 'more';
    more.innerHTML = '<td></td><td></td><td></td>';
    $('msg-rows').appendChild(more);
  }
  more.lastChild.textContent = `${programMessages - MAX_PROGRAM_MESSAGES} more messages from the program are not shown here (the browser's console has them all).`;
}
function addMessage(kind, line, text, module) {
  const [label, cls] = MSG_KINDS[kind] || MSG_KINDS.warn;
  const tr = document.createElement('tr');
  tr.className = cls;
  const cells = [label, module ? `${module}:${line}` : (line > 0 ? String(line) : ''), text];
  for (const c of cells) { const td = document.createElement('td'); td.textContent = c; tr.appendChild(td); }
  messageLog.push({ label, line, text, module });
  $('msg-copy').disabled = false;
  if (line > 0) {
    tr.addEventListener('click', () => gotoSource(module, line));
    const t = kind === 'error' && sourceTab(module);
    if (t) {
      const h = t.doc.addLineClass(line - 1, 'background', 'cm-error-line');
      if (h) errorMarks.push([t.doc, h]);
    }
  }
  $('msg-rows').appendChild(tr);
  $('msg-table').hidden = false;
  $('msg-empty').hidden = true;
  const rows = $('msg-rows').children.length;
  const errs = $('msg-rows').querySelectorAll('tr.error').length;
  const badge = $('msg-count');
  badge.textContent = rows;
  badge.classList.toggle('warn', errs === 0);
  badge.hidden = false;
}

// A name in the program ($INCLUDE, IMPORT, a message's file) as a path: a relative name is
// looked up from a program's folder (the startup program's by default), as the compiler does.
function resolveName(name, from = mainPath) {
  const rel = name.replaceAll('\\', '/');
  if (rel.startsWith('/')) return normPath(rel);
  return joinPath(vfs.fullPath(programFolder(from)), rel);
}
// the file a message is about: the program that was run, or the module it names
function messagePath(module) {
  if (!module) return runPath;
  const node = getNode(resolveName(module, runPath));
  return node && node.type === vfs.FILE ? vfs.fullPath(node) : null;
}
// the open tab of a message's file, if it is open
function sourceTab(module) {
  if (!module && runTab && tabs.includes(runTab)) return runTab;
  return findTab(messagePath(module));
}
// a message's row was clicked: open its file at the line
async function gotoSource(module, line) {
  let t = sourceTab(module);
  if (!t) {
    const p = messagePath(module);
    if (!p) { if (module) await alertBox('File not found', `${module} was not found in the file system (looked for ${resolveName(module, runPath)}).`); return; }
    t = openFile(p, false);
    if (!t) return;
  }
  showFile(t);
  jumpTo(editor, line);
}
function jumpTo(cm, line) {
  cm.setCursor({ line: line - 1, ch: 0 });
  const top = cm.charCoords({ line: line - 1, ch: 0 }, 'local').top;
  cm.scrollTo(null, top - cm.getScrollerElement().offsetHeight / 2);
  cm.focus();
}

// Copy puts every message on the clipboard as plain text, for a bug report or an AI assistant:
// each with its file and line, and the text of that line in the source.
async function copyMessages() {
  if (!messageLog.length) return;
  const prog = runPath || (runTab ? runTab.name + ' (not saved)' : '');
  const texts = new Map(); // path or tab -> its lines
  const sourceLine = (m) => {
    const t = sourceTab(m.module);
    const p = t ? null : messagePath(m.module);
    const key = t || p;
    if (!key) return null;
    if (!texts.has(key)) texts.set(key, (t ? t.doc.getValue() : readTextFile(p) ?? '').split(/\r?\n/));
    return texts.get(key)[m.line - 1] ?? null;
  };
  const out = [`QBJS+ IDE messages${prog ? ' from running ' + prog : ''} (QBasic / QB64 BASIC compiled to JavaScript by QBJS+)`, ''];
  for (const m of messageLog) {
    const where = m.module ? messagePath(m.module) || m.module : prog;
    out.push(`${m.label}${where || m.line > 0 ? ' ' + (where || 'line') + (m.line > 0 ? ':' + m.line : '') : ''}: ${m.text}`);
    const src = m.line > 0 ? sourceLine(m) : null;
    if (src && src.trim()) out.push(`    ${m.line} | ${src.trimEnd()}`);
  }
  if ($('msg-more')) out.push($('msg-more').lastChild.textContent);
  try {
    await navigator.clipboard.writeText(out.join('\n'));
  } catch {
    const ta = document.createElement('textarea'); // a page without clipboard permission
    ta.value = out.join('\n');
    document.body.appendChild(ta);
    ta.select();
    document.execCommand('copy');
    ta.remove();
  }
  flashStatus(`Copied ${messageLog.length} message${messageLog.length === 1 ? '' : 's'}`);
}
$('msg-copy').addEventListener('click', copyMessages);

// ---------------------------------------------------------------- outline
// The right-hand pane of the Code tab lists the program's SUBs, FUNCTIONs, TYPEs, constants,
// labels and imports. It comes from a quick scan of the text (parseOutline), not the
// compiler, so it updates as you type and also works while the program has errors.
const OUTLINE_GROUPS = [
  ['import', 'Imports'], ['type', 'Types'], ['const', 'Constants'],
  ['sub', 'Subs'], ['function', 'Functions'], ['label', 'Labels'],
];
// words that end with ':' at the start of a statement but are not labels ("ELSE: x = 1")
const NOT_LABELS = new Set(['ELSE', 'END', 'CASE', 'THEN', 'DO', 'LOOP', 'NEXT', 'WEND', 'REM', 'PRINT', 'CLS',
  'BEEP', 'RETURN', 'STOP', 'SYSTEM', 'RANDOMIZE', 'RESTORE', 'RESUME', 'CLOSE', 'RUN', 'EXIT']);

// splits a line into code and comment, at the first ' or REM outside a string
function splitComment(line) {
  let quoted = false;
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (c === '"') quoted = !quoted;
    else if (!quoted) {
      if (c === "'") return [line.slice(0, i), line.slice(i + 1)];
      if ((c === 'R' || c === 'r') && (i === 0 || /[\s:]/.test(line[i - 1])) && /^REM(\s|$)/i.test(line.slice(i))) {
        return [line.slice(0, i), line.slice(i + 3)];
      }
    }
  }
  return [line, ''];
}

// splits at commas that are outside quotes and parentheses
function splitTopLevel(text) {
  const parts = [];
  let depth = 0, quoted = false, start = 0;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (c === '"') quoted = !quoted;
    else if (!quoted && c === '(') depth++;
    else if (!quoted && c === ')') depth--;
    else if (!quoted && depth === 0 && c === ',') { parts.push(text.slice(start, i)); start = i + 1; }
  }
  parts.push(text.slice(start));
  return parts;
}

function parseOutline(text) {
  const lines = text.split(/\r?\n/);
  const items = [];
  const stmts = [];          // [line number, code] outside $IF JAVASCRIPT blocks
  let inJs = false;
  for (let i = 0; i < lines.length; i++) {
    const [code, comment] = splitComment(lines[i]);
    const t = code.trim();
    const u = t.toUpperCase();
    if (inJs) { if (/^\$END/.test(u)) inJs = false; continue; }
    if (/^\$IF\s+JAVASCRIPT\b/.test(u)) { inJs = true; continue; }
    // '$INCLUDE: 'file.bi' (QB64), or without quotes ('$include:vars.bas), which QBJS also accepts
    const inc = /^\s*\$INCLUDE\s*:\s*(?:'([^']*)'?|"([^"]*)"?|(\S+))/i.exec(comment);
    const incName = inc && (inc[1] || inc[2] || inc[3] || '').trim();
    if (incName) items.push({ kind: 'import', name: incName, detail: '$INCLUDE', line: i + 1 });
    if (t) stmts.push([i + 1, t]);
  }

  // names that GOTO, GOSUB, RESTORE, ... jump to, so line numbers can be listed only when used
  const targets = new Set();
  const handlers = new Set();
  for (const [, t] of stmts) {
    const s = t.replace(/"[^"]*"?/g, '""');
    for (const m of s.matchAll(/\bGO(?:TO|SUB)\s+([^:]+)/gi)) {
      for (const part of m[1].split(',')) { const w = /^\s*([A-Za-z][\w.]*|\d+)/.exec(part); if (w) targets.add(w[1].toUpperCase()); }
    }
    for (const m of s.matchAll(/\b(?:RESTORE|RESUME|RETURN|THEN|ELSE)\s+([A-Za-z][\w.]*|\d+)/gi)) targets.add(m[1].toUpperCase());
    for (const m of s.matchAll(/\bON\s+ERROR\s+GOTO\s+([A-Za-z][\w.]*|\d+)/gi)) handlers.add(m[1].toUpperCase());
  }
  targets.delete('NEXT'); targets.delete('0');

  // names given to EXPORT (QBJS modules): "EXPORT a, b AS alias", alias or '' by upper-case name
  const exported = new Map();
  for (const [, t] of stmts) {
    if (!/^EXPORT\s/i.test(t)) continue;
    for (const part of splitTopLevel(t.slice(7))) {
      const e = /^\s*([A-Za-z_][\w.]*[$%&!#~`]*)(?:\s+AS\s+([A-Za-z_]\w*))?\s*$/i.exec(part);
      if (e) exported.set(e[1].toUpperCase(), e[2] || '');
    }
  }

  let inProc = null, inType = null;
  for (const [ln, text0] of stmts) {
    let t = text0;
    // a label at the start of the line: "name:" or a line number used by a jump
    let m = /^([A-Za-z][\w.]*):(?!=)\s*/.exec(t);
    if (m && (!NOT_LABELS.has(m[1].toUpperCase()) || targets.has(m[1].toUpperCase()))) {
      const up = m[1].toUpperCase();
      items.push({ kind: 'label', name: m[1], line: ln,
        detail: handlers.has(up) ? 'error handler' : (inProc ? 'in ' + inProc : '') });
      t = t.slice(m[0].length);
    } else if ((m = /^(\d+)(?=[\s:]|$):?\s*/.exec(t))) {
      if (targets.has(m[1])) {
        items.push({ kind: 'label', name: m[1], line: ln,
          detail: handlers.has(m[1]) ? 'error handler' : (inProc ? 'in ' + inProc : '') });
      }
      t = t.slice(m[0].length);
    }
    if (!t) continue;
    const u = t.toUpperCase();

    if (inType) {
      if (/^END\s+TYPE\b/.test(u)) { inType.detail = inType.fields + (inType.fields === 1 ? ' field' : ' fields'); inType = null; }
      else inType.fields += splitTopLevel(t.replace(/^AS\s+\S+(\s*\*\s*\S+)?\s+/i, '')).length;
      continue;
    }
    if ((m = /^(SUB|FUNCTION)\s+([A-Za-z_][\w.]*[$%&!#~`]*)\s*(\(([^)]*)\))?/i.exec(t))) {
      const params = (m[4] || '').replace(/\s+/g, ' ').trim();
      items.push({ kind: m[1].toLowerCase(), name: m[2], detail: params ? '(' + params + ')' : '', line: ln });
      inProc = m[2];
    } else if (/^END\s+(SUB|FUNCTION)\b/.test(u)) {
      inProc = null;
    } else if ((m = /^TYPE\s+([A-Za-z_]\w*)\s*$/i.exec(t))) {
      inType = { kind: 'type', name: m[1], detail: '', line: ln, fields: 0 };
      items.push(inType);
    } else if ((m = /^IMPORT\s+(\w+)\s+FROM\s+"([^"]*)"/i.exec(t))) {
      items.push({ kind: 'import', name: m[1], detail: m[2], line: ln });
    } else if (/^CONST\s/i.test(u)) {
      for (const part of splitTopLevel(t.slice(5))) {
        const c = /^\s*([A-Za-z_][\w.]*[$%&!#~`]*)\s*=\s*(.*?)\s*$/.exec(part);
        if (c) items.push({ kind: 'const', name: c[1], detail: c[2].length > 24 ? c[2].slice(0, 23) + '…' : c[2], line: ln });
      }
    }
  }
  for (const it of items) {
    delete it.fields;
    const up = it.name.toUpperCase();
    if (['sub', 'function', 'const'].includes(it.kind) && exported.has(up)) it.exportAs = exported.get(up) || it.name;
  }
  return items.sort((a, b) => a.line - b.line);
}

const outline = { items: [], collapsed: new Set(store.get('outlineCollapsed', [])) };
const narrowScreen = matchMedia('(max-width: 700px)');

function renderOutline() {
  const list = $('outline-list');
  const filter = $('outline-filter').value.trim().toUpperCase();
  const shown = outline.items.filter((it) => !filter || it.name.toUpperCase().includes(filter));
  list.textContent = '';
  $('outline-count').textContent = outline.items.length ? String(outline.items.length) : '';
  if (!shown.length) {
    const p = document.createElement('div');
    p.className = 'app-outline-empty';
    p.textContent = outline.items.length ? 'Nothing matches.' : 'No SUBs, FUNCTIONs, TYPEs, constants, labels or imports.';
    list.appendChild(p);
    return;
  }
  for (const [kind, title] of OUTLINE_GROUPS) {
    const group = shown.filter((it) => it.kind === kind);
    if (!group.length) continue;
    const open = !!filter || !outline.collapsed.has(kind);
    const head = document.createElement('button');
    head.type = 'button';
    head.className = 'ol-group';
    head.setAttribute('aria-expanded', String(open));
    head.append(title + ' ');
    const n = document.createElement('span');
    n.className = 'ol-group-n';
    n.textContent = group.length;
    head.appendChild(n);
    head.addEventListener('click', () => {
      if (outline.collapsed.has(kind)) outline.collapsed.delete(kind); else outline.collapsed.add(kind);
      store.set('outlineCollapsed', [...outline.collapsed]);
      renderOutline();
    });
    list.appendChild(head);
    if (!open) continue;
    for (const it of group) {
      const b = document.createElement('button');
      b.type = 'button';
      b.className = 'ol-item';
      b.dataset.line = it.line;
      b.title = `${it.name}${it.detail ? ' ' + it.detail : ''} (line ${it.line})`;
      if (it.exportAs) b.title += it.exportAs === it.name ? ' - exported' : ` - exported as ${it.exportAs}`;
      const name = document.createElement('span');
      name.className = 'ol-name';
      name.textContent = it.name;
      if (it.detail) {
        const d = document.createElement('span');
        d.className = 'ol-detail';
        d.textContent = ' ' + it.detail;
        name.appendChild(d);
      }
      const line = document.createElement('span');
      line.className = 'ol-line';
      line.textContent = it.line;
      if (it.exportAs) {
        const x = document.createElement('span');
        x.className = 'ol-export';
        x.textContent = it.exportAs === it.name ? 'export' : 'export as ' + it.exportAs;
        b.append(name, x, line);
      } else b.append(name, line);
      b.addEventListener('click', () => {
        jumpTo(editor, it.line);
        // on a phone the pane closes, a moment later so that a double-click can still reach it
        clearTimeout(outlineHideTimer);
        if (narrowScreen.matches) outlineHideTimer = setTimeout(() => setOutlineVisible(false), 350);
      });
      if (it.kind === 'import') { // $INCLUDE 'name', or IMPORT alias FROM "path"
        b.title += ' - double-click to open the file';
        b.addEventListener('dblclick', () => {
          clearTimeout(outlineHideTimer);
          if (narrowScreen.matches) setOutlineVisible(false);
          openNamed(it.detail === '$INCLUDE' ? it.name : it.detail);
        });
      }
      list.appendChild(b);
    }
  }
  markOutlineCursor();
}

// highlights the last item at or above the cursor (usually the SUB or FUNCTION it is in)
function markOutlineCursor() {
  const cur = editor.getCursor().line + 1;
  let best = null;
  for (const b of $('outline-list').querySelectorAll('.ol-item')) {
    b.classList.remove('active');
    const l = +b.dataset.line;
    if (l <= cur && (!best || l >= +best.dataset.line)) best = b;
  }
  if (best) best.classList.add('active');
}

let outlineHideTimer = null;

// Double-click on an $INCLUDE or IMPORT in the outline: open the file in a tab. A relative
// name is looked up from the startup program's folder, as the compiler does (names ignore case).
async function openNamed(name, from) {
  const want = resolveName(name, from);
  const node = getNode(want);
  if (!node || node.type !== vfs.FILE) {
    await alertBox('File not found', `${name} was not found in the file system (looked for ${want}). Add it on the Files tab.`);
    return null;
  }
  return openFile(vfs.fullPath(node));
}

const refreshOutline = debounce(() => { outline.items = parseOutline(editor.getValue()); renderOutline(); }, 300);

function setOutlineVisible(show) {
  if (show && narrowScreen.matches && !$('watch').hidden) setWatchVisible(false);
  $('outline').hidden = !show;
  $('btn-outline').setAttribute('aria-pressed', String(show));
  if (!narrowScreen.matches) store.set('outline', show);
  editor.refresh();
}

editor.on('changes', () => refreshOutline());
editor.on('swapDoc', () => refreshOutline());
editor.on('cursorActivity', debounce(() => markOutlineCursor(), 100));
$('outline-filter').addEventListener('input', renderOutline);
$('outline-filter').addEventListener('keydown', (e) => { if (e.key === 'Escape') { e.target.value = ''; renderOutline(); } });
$('outline-close').addEventListener('click', () => setOutlineVisible(false));
$('btn-outline').addEventListener('click', () => {
  const show = $('outline').hidden;
  setOutlineVisible(show);
  if (show && active && currentTab !== 'edit') showTab('edit');
});
setOutlineVisible(!narrowScreen.matches && store.get('outline', true));
refreshOutline.flush();

// ---------------------------------------------------------------- run / stop
// Compiling and running is done by engine/runner.js (QBRunner), shared with the embedded
// player; this part shows what happens in the IDE's tabs, status and debugger.
let lastRunFailed = false;
const fontsReady = Promise.all([
  document.fonts.load('16px dosvga'),
  document.fonts.load('8px dosvga8'),
]).catch(() => {});

// always true or false: classList.toggle(name, undefined) flips the class instead of removing it
function isRunning() { return QBRunner.running(); }

// The Output tab's bar names the program that is running, or ran last
function setRunLabel(state, name) {
  $('run-label').textContent = state;
  $('run-file').textContent = name || '';
  $('run-file').title = name || '';
  $('run-file').hidden = !name;
}

// Run starts the startup program. Restart runs the last program again as it was run (Run, Debug
// or Step); its text is read again (from its tab, or the file for a program run from the Files
// tab), so a change made since it stopped is included.
let lastRun = null;  // { tab, source, path, mode } as it was started
let runDone = null;  // settles when the current run has finished
let runTab = null;   // the tab of the program running or run last (null: run from the Files tab)
let runPath = null;  // its file (null: not saved)

// Run starts the startup program; with none, the .bas file in the editor becomes it
function runTarget() {
  if (!hasMain() && isProgram(active)) setMain(active);
  return hasMain();
}
// mode: "run", "debug" (stop at breakpoints) or "step" (debug, stopping at the first line).
// The startup program as it is in its tab if it is open (unsaved edits count), as saved if not.
function runProgram(mode = 'run') {
  if (isRunning() || ut.run) return;
  if (!runTarget()) { flashStatus('Open a .bas program to run it'); showTab('files'); return; }
  const t = mainTabNow();
  if (t) return startRun({ tab: t, source: t.doc.getValue(), path: t.path, mode });
  const source = readTextFile(mainPath);
  if (source === null) { flashStatus(`The startup program ${mainPath} is not in the file system`); showTab('files'); return; }
  return startRun({ tab: null, source, path: mainPath, mode });
}
// Run on the Files tab: the file as it is in its tab if it is open, as saved otherwise
function runFile(path) {
  const t = findTab(path);
  if (t) return startRun({ tab: t, source: t.doc.getValue(), path: t.path, mode: 'run' });
  return startRun({ tab: null, source: readTextFile(path) ?? '', path: normPath(path), mode: 'run' });
}
function startRun(r) {
  if (isRunning() || ut.run) return;
  lastRun = r;
  runDone = runProgramNow(r);
  return runDone;
}

async function restartProgram() {
  if (!lastRun || ut.run) return;
  if (isRunning()) {
    QBRunner.stop();
    await runDone;
  }
  const r = lastRun;
  const t = r.tab && tabs.includes(r.tab) ? r.tab : findTab(r.path);
  if (t) startRun({ ...r, tab: t, source: t.doc.getValue(), path: t.path });
  else startRun({ ...r, source: (r.path && readTextFile(r.path)) ?? r.source });
}

async function runProgramNow({ tab, source, path, mode }) {
  runTab = tab;
  runPath = path;
  const name = path || tab.name;
  setRunLabel('Running:', name);
  if (mode !== 'run') startDebug();
  lastRunFailed = false;
  // A program started by RUN "name" is compiled and run by QBRunner too; label is its path,
  // shown with its messages, and is empty for the program that was started here.
  const running = QBRunner.run({
    source, path,
    debug: !!debug,
    ready: fontsReady,
    onCompile: () => setStatus('Compiling', 'amber blink'),
    onCompiled: (js) => { $('js-code').textContent = js; },
    onCompileMessage: (kind, line, text, file) => addMessage(kind, line, text, file),
    onMessage: programMessage,
    onStart: (js, cwd, label) => {
      setRunLabel('Running:', label || name); // label: a program started by RUN "name"
      if (debug) debugProgram(js, label || path, cwd, mode === 'step' && !label);
      setTimeout(() => ($('gx-canvas') || $('gx-container')).focus(), 0);
    },
  });
  // QBRunner.run marks itself compiling at once, so the run state shows it
  updateRunState();
  clearMessages();
  showTab('output');
  setStatus('Compiling', 'amber blink');
  try {
    const result = await running;
    if (result.reason === 'compile-error') {
      lastRunFailed = true;
      showTab('messages');
    } else if (result.reason === 'error') {
      lastRunFailed = true;
      addMessage('error', result.line, result.message, result.file);
      showTab('messages');
    }
  } finally {
    setRunLabel('Last run:', $('run-file').textContent);
    endDebug();
    updateRunState();
  }
}

function stopProgram() {
  if (ut.run) { stopTests(); updateRunState(); return; }
  QBRunner.stop();
  updateRunState();
}

$('btn-run').addEventListener('click', () => runProgram());
$('btn-stop').addEventListener('click', stopProgram);
$('btn-restart').addEventListener('click', restartProgram);
// ---------------------------------------------------------------- debugger
// Debug (or F8) compiles the program with a hook before each line (see DebugHook in
// engine/tools/qb2js.bas and QB.dbgHit in qb.js). The program stops at a breakpoint, after Step, or
// at the next line after Pause; the line about to run is highlighted, in the program's editor
// or in an include tab. Continue and Step go on from there. An include file is compiled from
// the file system, so its tab should be saved for its lines to match.
//
// debug = { files: Map hook file name -> VFS path, mark: { doc, handle }, where, stepTimer }
function startDebug() {
  debug = { files: new Map(), mark: null, where: '', stepTimer: 0, pause: null };
  watchState.prev = new Map();
  watchState.cur = new Map();
  watchState.userClosed = false;
  updateRunButtons();
  renderWatch();
}
function endDebug() {
  if (!debug) return;
  clearDebugMark();
  clearTimeout(debug.stepTimer);
  debug = null;
  QB.dbgStart(null);
  updateRunButtons();
  renderWatch();
}
// Called when the compiled program is about to start. The hooks name the program "" and each
// include file as its $INCLUDE line does; those names are found in the JavaScript and looked
// up from the folder the compiler read them from.
function debugProgram(js, path, cwd, stepFirst) {
  const folder = vfs.fullPath(cwd);
  debug.files = new Map([['', path ? normPath(path) : '']]);
  for (const m of js.matchAll(/QB\.dbgHit\(\d+, ("(?:[^"\\]|\\.)*")\)/g)) {
    const name = JSON.parse(m[1]);
    if (debug.files.has(name)) continue;
    const rel = name.replaceAll('\\', '/');
    const want = rel.startsWith('/') ? normPath(rel) : joinPath(folder, rel);
    const node = getNode(want);
    debug.files.set(name, node ? vfs.fullPath(node) : want);
  }
  QB.dbgStart(debugPaused);
  sendBreakpoints();
  if (stepFirst) QB.dbgStepNext();
}
// the breakpoints of a file ("": the program run, not saved): from its tab if it is open,
// otherwise as saved
function fileBreakpoints(path) {
  const t = path ? findTab(path) : runTab;
  return t ? docBreakpoints(t.doc) : bpSaved.get(path) || [];
}
function sendBreakpoints() {
  if (!debug) return;
  const list = [];
  for (const [file, path] of debug.files) for (const line of fileBreakpoints(path)) list.push({ line, file });
  QB.dbgSetBreakpoints(list);
}
function debugPaused({ line, file, evalFn, scope }) {
  if (!debug) return;
  debug.pause = { evalFn, scope };
  debug.pauseId = (debug.pauseId || 0) + 1;
  clearTimeout(debug.stepTimer);
  const path = debug.files.get(file) ?? '';
  // the file's tab, opened if needed
  const t = path ? findTab(path) || (getNode(path) ? openFile(path, false) : null) : runTab && tabs.includes(runTab) ? runTab : null;
  clearDebugMark();
  if (t) {
    showFile(t);
    if (narrowScreen.matches && !$('outline').hidden) setOutlineVisible(false); // it would cover the line
    const doc = t.doc;
    const handle = doc.addLineClass(line - 1, 'background', 'cm-debug-line');
    doc.addLineClass(handle, 'gutter', 'cm-debug-gutter');
    debug.mark = { doc, handle };
    jumpTo(editor, line);
  }
  debug.where = (path ? baseName(path) : runTab ? runTab.name : '') + ':' + line;
  // the Watch pane opens on the first stop, unless it was closed while debugging
  if ($('watch').hidden && !watchState.userClosed && !narrowScreen.matches) setWatchVisible(true);
  renderWatch();
  clearTimeout(statusTimer); // "Pausing at the next line" is done
  statusTimer = 0;
  updateRunState(true);
}
function clearDebugMark() {
  if (!debug || !debug.mark) return;
  const { doc, handle } = debug.mark;
  doc.removeLineClass(handle, 'background', 'cm-debug-line');
  doc.removeLineClass(handle, 'gutter', 'cm-debug-gutter');
  debug.mark = null;
}
// Continue shows the program's output. Step stays with the code, unless the program has not
// stopped again soon after (it is waiting for INPUT, say).
function debugResume(action) {
  if (!debug || !QB.dbgPaused()) return;
  clearDebugMark();
  debug.pause = null;
  QB.dbgResume(action);
  // the values stay until the next stop; dimmed if the program is still running a moment later
  setTimeout(() => { if (debug && !QB.dbgPaused()) renderWatch(); }, 300);
  if (action === 'continue') showTab('output');
  else debug.stepTimer = setTimeout(() => { if (debug && !QB.dbgPaused() && isRunning()) showTab('output'); }, 400);
  updateRunState(true);
}
function debugPause() {
  if (!debug || QB.dbgPaused() || !isRunning()) return;
  QB.dbgStepNext();
  flashStatus('Pausing at the next line');
}
function startDebugging(step) {
  if (isRunning()) return;
  runProgram(step ? 'step' : 'debug');
}
$('btn-debug').addEventListener('click', () => startDebugging(false));
$('btn-continue').addEventListener('click', () => debugResume('continue'));
$('btn-step').addEventListener('click', () => debugResume('step'));
$('btn-pause').addEventListener('click', debugPause);
editor.on('gutterClick', (cm, line, gutter) => {
  if (basicInEditor() && (gutter === BP_GUTTER || gutter === 'CodeMirror-linenumbers')) toggleBreakpoint(cm, line);
});

// ---------------------------------------------------------------- watch
// The Watch pane, right of the code editor like the outline, lists the variables while the
// program is paused in the debugger: those of the SUB or FUNCTION it is in, then the main
// program's (shared variables included). The compiler lists each scope's variables
// (QB.dbgScopes) and the debugger hooks give a function that reads them in their scope.
// TYPE variables open into their fields and arrays into their elements; a value that changed
// since the last stop is highlighted. What is open stays open from stop to stop.
const watchState = {
  open: new Set(),       // paths of open TYPE variables and arrays
  closed: new Set(),     // sections (scopes) that are closed
  prev: new Map(),       // path -> value text at the previous stop
  cur: new Map(),        // ... and at this one
  pauseId: 0,
  userClosed: false,     // the pane was closed during this debugging session
};
const WATCH_LIMIT = 100; // array elements shown per level

function setWatchVisible(show, byUser = false) {
  if (show && narrowScreen.matches && !$('outline').hidden) setOutlineVisible(false);
  $('watch').hidden = !show;
  $('btn-watch').setAttribute('aria-pressed', String(show));
  if (byUser && !show && debug) watchState.userClosed = true;
  if (byUser && !narrowScreen.matches) store.set('watch', show);
  editor.refresh();
  if (show) renderWatch();
}
$('watch-close').addEventListener('click', () => setWatchVisible(false, true));
// both panes fit beside the editor on a wide screen; on a phone they cover it, so one at a time
narrowScreen.addEventListener('change', () => { if (narrowScreen.matches && !$('watch').hidden && !$('outline').hidden) setOutlineVisible(false); });
$('btn-watch').addEventListener('click', () => {
  const show = $('watch').hidden;
  setWatchVisible(show, true);
  if (show && active && currentTab !== 'edit') showTab('edit');
});
setWatchVisible(!narrowScreen.matches && store.get('watch', false));

// a TYPE's name as declared and its fields, from the type map the compiler gives the runtime
function watchType(type) {
  const map = QB.dbgTypeMap() || {};
  const key = Object.keys(map).find((k) => k.toUpperCase() === String(type).toUpperCase());
  return key ? { name: typeSpelling(key), fields: map[key] } : null;
}
// The compiler gives TYPE names in capitals; show them as the program spells them (Monster),
// from the TYPE lines of the program and its includes (looked up once per stop).
function typeSpelling(type) {
  if (!debug) return type;
  if (!debug.typeNames) {
    debug.typeNames = new Map();
    try { for (const [k, t] of programTypes()) debug.typeNames.set(k.toUpperCase(), t.name); } catch { /* keep capitals */ }
  }
  return debug.typeNames.get(String(type).toUpperCase()) || type;
}
const NUMERIC = /^(_UNSIGNED )?(_BIT|_BYTE|INTEGER|LONG|_INTEGER64|INTEGER64|SINGLE|DOUBLE|_FLOAT|_OFFSET)$/;
function watchText(type, v) {
  type = String(type || '').toUpperCase();
  if (v === undefined || v === null) {   // not assigned yet: QBasic's starting value
    if (type === 'STRING') v = '';
    else if (NUMERIC.test(type)) v = 0;
    else return '(not set)';
  }
  if (typeof v === 'string') return '"' + v.replace(/[\x00-\x1f]/g, (c) => '\\x' + c.charCodeAt(0).toString(16).padStart(2, '0')) + '"';
  if (typeof v === 'number') {
    if (type === 'SINGLE') return String(Number(v.toPrecision(7)));
    return String(v);
  }
  if (typeof v === 'bigint' || typeof v === 'boolean') return String(v);
  if (typeof v === 'function') return '(function)';
  return null; // an object: a TYPE value or an array
}
function arrayDims(a) { return (a && a._dimensions) || []; }
function dimsText(dims) { return '(' + dims.map((d) => d.l + ' TO ' + d.u).join(', ') + ')'; }

// One variable, field or element: a row, and its children when it is open.
// node: { label, type, value, isArray, dims (array levels left), index (indexes so far) }
function watchRow(parent, path, node, depth, resultName) {
  const { label, type } = node;
  let text, kids = null;
  if (node.isArray) {
    const dims = node.dims;
    if (!node.value || typeof node.value !== 'object') text = '(not dimensioned)';
    else {
      text = (node.index.length ? '' : typeSpelling(type) + ' array ') + dimsText(dims);
      kids = () => {
        const d = dims[0], out = [];
        const n = d.u - d.l + 1;
        for (let i = d.l; i <= d.u && i < d.l + WATCH_LIMIT; i++) {
          const index = [...node.index, i];
          const at = node.value[i];
          if (dims.length > 1) out.push({ label: '(' + index.join(', ') + ', …)', type, value: at || {}, isArray: true, dims: dims.slice(1), index, root: node.root });
          else out.push({ label: '(' + index.join(', ') + ')', type, value: at ? at.value : (node.root._newObj && node.root._newObj.value) });
        }
        if (n > WATCH_LIMIT) out.push({ more: n - WATCH_LIMIT });
        return out;
      };
    }
  } else {
    text = watchText(type, node.value);
    if (text === null) {
      const t = watchType(type);
      const v = node.value;
      const names = t ? t.fields.map((f) => [f.name, f.type, !!f.dims]) : Object.keys(v).map((k) => [k, '', false]);
      text = t ? t.name : 'object';
      // an array field (scores(1 TO 5) AS INTEGER) opens like an array variable
      kids = () => names.map(([n, t, isArray]) => isArray
        ? { label: '.' + n, type: t, value: v[n], isArray: true, dims: arrayDims(v[n]), index: [], root: v[n] }
        : { label: '.' + n, type: t, value: v[n] });
    }
  }
  const open = kids && watchState.open.has(path);
  const row = document.createElement(kids ? 'button' : 'div');
  if (kids) { row.type = 'button'; row.setAttribute('aria-expanded', String(open)); row.dataset.path = path; }
  row.className = 'w-row';
  row.setAttribute('role', 'treeitem');
  row.style.setProperty('--d', depth);
  const name = document.createElement('span');
  name.className = 'w-name';
  name.textContent = label + (resultName ? ' (result)' : '');
  const val = document.createElement('span');
  val.className = 'w-val';
  val.textContent = text;
  row.title = label.replace(/^\./, '') + (type ? ' AS ' + typeSpelling(type) + (node.isArray && !node.index.length ? ' array' : '') : '') + (kids ? '' : ' = ' + text);
  if (!kids && watchState.prev.has(path) && watchState.prev.get(path) !== text) row.classList.add('changed');
  if (!kids) watchState.cur.set(path, text);
  row.append(name, val);
  if (kids) row.addEventListener('click', () => {
    if (watchState.open.has(path)) watchState.open.delete(path); else watchState.open.add(path);
    renderWatch(true);
  });
  parent.appendChild(row);
  if (open) {
    for (const k of kids()) {
      if (k.more) {
        const more = document.createElement('div');
        more.className = 'w-row w-more';
        more.style.setProperty('--d', depth + 1);
        more.textContent = '… ' + k.more + ' more';
        parent.appendChild(more);
      } else watchRow(parent, path + k.label, k, depth + 1);
    }
  }
}

function renderWatch(keepFocus) {
  if ($('watch').hidden) return;
  const list = $('watch-list');
  const focusPath = keepFocus && document.activeElement && document.activeElement.dataset ? document.activeElement.dataset.path : null;
  const scroll = list.scrollTop;
  const p = debug && QB.dbgPaused() && debug.pause;
  $('watch-where').textContent = p ? debug.where : '';
  list.classList.toggle('stale', !!debug && !p);
  if (!p) {
    if (debug && list.querySelector('.w-row')) return; // running: the last values stay, dimmed
    list.innerHTML = '';
    const msg = document.createElement('div');
    msg.className = 'app-outline-empty';
    msg.textContent = debug ? 'The program is running. Its variables are shown when it stops (Pause, Step or a breakpoint).'
      : 'Variables are shown here while the program is paused in the debugger. Set a breakpoint (click a line number) and click Debug, or press F8 to start at the first line.';
    list.appendChild(msg);
    return;
  }
  list.innerHTML = '';
  const info = QB.dbgInfo() || { scopes: {} };
  const sections = [];
  if (p.scope) sections.push([p.scope, info.scopes[p.scope], p.evalFn]);
  sections.push(['', info.scopes[''], p.scope ? info.main : p.evalFn]);
  // values are compared with those at the previous stop (not with a redraw at this one)
  if (watchState.pauseId !== debug.pauseId) {
    watchState.pauseId = debug.pauseId;
    watchState.prev = watchState.cur;
    watchState.cur = new Map();
  }
  for (const [key, scope, evalFn] of sections) {
    if (!scope) continue;
    const seen = new Set();
    const vars = scope.vars.filter((v) => !seen.has(v.j) && seen.add(v.j));
    const closed = watchState.closed.has(key);
    const head = document.createElement('button');
    head.type = 'button';
    head.className = 'ol-group';
    head.setAttribute('aria-expanded', String(!closed));
    head.dataset.path = 'scope:' + key;
    head.innerHTML = '<span></span> <span class="ol-group-n"></span>';
    head.firstChild.textContent = scope.name;
    head.lastChild.textContent = vars.length;
    head.addEventListener('click', () => {
      if (watchState.closed.has(key)) watchState.closed.delete(key); else watchState.closed.add(key);
      renderWatch(true);
    });
    list.appendChild(head);
    if (closed) continue;
    if (!vars.length) {
      const none = document.createElement('div');
      none.className = 'w-row w-more';
      none.style.setProperty('--d', 0);
      none.textContent = 'No variables';
      list.appendChild(none);
    }
    const resultName = key.startsWith('func_') ? key.slice(5) : null;
    for (const v of vars) {
      let value;
      try { value = evalFn ? evalFn(v.j) : undefined; } catch { value = undefined; }
      const node = { label: v.n, type: v.t, value, isArray: !!v.a, dims: v.a ? arrayDims(value) : null, index: [], root: value };
      watchRow(list, key + '/' + v.n, node, 0, resultName && v.j === resultName);
    }
  }
  list.scrollTop = scroll;
  if (focusPath) { const el = list.querySelector('[data-path="' + CSS.escape(focusPath) + '"]'); if (el) el.focus(); }
}

$('btn-fullscreen').addEventListener('click', () => { if ($('gx-canvas')) GX.fullScreen(true); });

// ---------------------------------------------------------------- status
let statusTimer = 0;
function setStatus(text, led = '') {
  $('status-text').textContent = text;
  $('status-led').className = 'crt-led ' + led;
}
function flashStatus(text) {
  clearTimeout(statusTimer);
  setStatus(text);
  statusTimer = setTimeout(() => { statusTimer = 0; updateRunState(true); }, 2000);
}

let lastState = '';
function updateRunState(force) {
  const testing = !!ut.run;
  const running = isRunning();
  const paused = running && QB.dbgPaused();
  const compiling = QBRunner.compiling();
  const state = testing ? 'testing' : compiling ? 'compiling' : paused ? 'paused ' + (debug && debug.where) : running ? 'running' : lastRunFailed ? 'error' : 'ready';
  if (state === lastState && !force) return;
  lastState = state;
  updateTestSummary();
  $('btn-run').disabled = running || testing;
  $('btn-debug').disabled = running || testing;
  $('btn-stop').disabled = !running && !testing;
  $('btn-restart').disabled = !lastRun || testing || compiling;
  $('btn-continue').disabled = !paused;
  $('btn-step').disabled = !paused;
  $('btn-pause').disabled = !running || paused || compiling;
  for (const id of ['btn-new', 'btn-save', 'btn-saveas', 'btn-open']) $(id).disabled = running;
  editor.setOption('readOnly', running);
  editor.getWrapperElement().classList.toggle('CodeMirror-readonly', running);
  if (statusTimer && !running) return;
  if (testing) setStatus('Running tests', 'amber blink');
  else if (compiling) setStatus('Compiling', 'amber blink');
  else if (paused) setStatus('Paused at ' + (debug && debug.where || ''), 'amber');
  else if (running) setStatus(debug ? 'Debugging' : 'Running', 'amber blink');
  else if (lastRunFailed) setStatus('Error', 'red');
  else setStatus('Ready');
}
setInterval(updateRunState, 150);

// ---------------------------------------------------------------- tasks
// The Tasks tab lists comment tokens: a comment that starts with a word in capitals and a colon
// (' TODO: ..., REM FIXME: ..., x = 0 ' KLUDGE: ...), grouped by that word, from every BASIC
// file in the file system and every unsaved tab. An open tab's text is used, unsaved edits
// included, so the list follows typing. $IF JAVASCRIPT blocks are skipped. A click on a task
// opens its file at that line. The files are scanned again after a change (a file written, a
// tab edited, opened or closed); a file whose text hasn't changed keeps its list.
const TASK_TOKEN = /^\s*([A-Z][A-Z0-9_]*[A-Z0-9]):(.*)$/;
const tasks = {
  files: new Map(), // key (path, or a tab for an unsaved one) -> { label, path, tab, text or sig, items: [{ tag, text, line }] }
  closed: new Set(store.get('tasksClosed', [])), // collapsed groups
};

function findTasks(text) {
  const items = [];
  let inJs = false;
  const lines = text.split(/\r?\n/);
  for (let i = 0; i < lines.length; i++) {
    const [code, comment] = splitComment(lines[i]);
    const u = code.trim().toUpperCase();
    if (inJs) { if (/^\$END/.test(u)) inJs = false; continue; }
    if (/^\$IF\s+JAVASCRIPT\b/.test(u)) { inJs = true; continue; }
    const m = comment && TASK_TOKEN.exec(comment);
    if (m) items.push({ tag: m[1], text: m[2].trim(), line: i + 1 });
  }
  return items;
}

function scanTasks() {
  const next = new Map();
  const add = (key, entry, sameAs) => {
    const old = tasks.files.get(key);
    next.set(key, old && sameAs(old) ? Object.assign(old, entry) : { ...entry, items: findTasks(entry.text ?? bytesToText(entry.node.data)) });
  };
  const walk = (dir) => {
    for (const n of vfs.getChildren(dir)) {
      if (n.type === vfs.DIRECTORY) { walk(n); continue; }
      if (!isBasic(n.name)) continue;
      const path = vfs.fullPath(n);
      const t = findTab(path);
      if (t) {
        const text = t.doc.getValue();
        add(path, { label: path, path, tab: null, text, sig: null }, (o) => o.text === text);
      } else {
        const sig = UT.signature(new Uint8Array(n.data));
        add(path, { label: path, path, tab: null, text: null, sig, node: n }, (o) => o.sig === sig);
      }
    }
  };
  walk(vfs.rootDirectory());
  for (const t of tabs) {
    if (t.path || !isBasic(t.name)) continue;
    const text = t.doc.getValue();
    add(t, { label: t.name + ' (not saved)', path: null, tab: t, text, sig: null }, (o) => o.text === text);
  }
  for (const e of next.values()) delete e.node; // no need to keep the file's data
  tasks.files = next;
  renderTasks();
}
const scanTasksSoon = debounce(scanTasks, 500);

function renderTasks() {
  const q = $('task-filter').value.trim().toLowerCase();
  const groups = new Map(); // tag -> [{ file, item }]
  let total = 0, files = 0;
  for (const f of tasks.files.values()) {
    if (f.items.length) files++;
    for (const item of f.items) {
      total++;
      if (q && !`${item.tag} ${item.text} ${f.label}`.toLowerCase().includes(q)) continue;
      if (!groups.has(item.tag)) groups.set(item.tag, []);
      groups.get(item.tag).push({ f, item });
    }
  }
  const badge = $('task-count');
  badge.textContent = total;
  badge.hidden = !total;
  $('task-summary').textContent = total ? `${total} task${total === 1 ? '' : 's'} in ${files} file${files === 1 ? '' : 's'}` : '';
  if (currentTab !== 'tasks') return;

  const rows = $('task-rows');
  rows.innerHTML = '';
  $('task-table').hidden = !groups.size;
  $('task-empty').hidden = !!total;
  for (const tag of [...groups.keys()].sort()) {
    const list = groups.get(tag).sort((a, b) => (a.f.label < b.f.label ? -1 : a.f.label > b.f.label ? 1 : a.item.line - b.item.line));
    const open = !tasks.closed.has(tag) || !!q;
    const head = document.createElement('tr');
    head.className = 'task-group';
    const td = document.createElement('td');
    td.colSpan = 3;
    const n = document.createElement('span');
    n.className = 'task-n';
    n.textContent = ` (${list.length})`;
    td.append((open ? '▾ ' : '▸ ') + tag, n);
    head.appendChild(td);
    head.title = open ? 'Click to hide these' : 'Click to show these';
    head.addEventListener('click', () => {
      if (tasks.closed.has(tag)) tasks.closed.delete(tag); else tasks.closed.add(tag);
      store.set('tasksClosed', [...tasks.closed]);
      renderTasks();
    });
    rows.appendChild(head);
    if (!open) continue;
    for (const { f, item } of list) {
      const tr = document.createElement('tr');
      const cells = [[item.text, 'task-text'], [f.label, 'task-file'], [String(item.line), 'num']];
      for (const [text, cls] of cells) { const c = document.createElement('td'); c.className = cls; c.textContent = text; tr.appendChild(c); }
      tr.title = `${tag}: ${item.text} - click to open ${f.label} at line ${item.line}`;
      tr.addEventListener('click', () => openTask(f, item.line));
      rows.appendChild(tr);
    }
  }
}

function openTask(f, line) {
  const t = f.tab && tabs.includes(f.tab) ? f.tab : f.path ? openFile(f.path, false) : null;
  if (!t) return;
  showFile(t);
  jumpTo(editor, line);
}
$('task-filter').addEventListener('input', renderTasks);
$('task-filter').addEventListener('keydown', (e) => { if (e.key === 'Escape') { e.target.value = ''; renderTasks(); } });
editor.on('changes', () => scanTasksSoon());

// ---------------------------------------------------------------- unit tests
// The Unit Tests tab: every .tst file in the VFS, with its tests (FUNCTIONs without
// parameters, see unittests.js), and the result and output of each. The VFS is scanned every
// 2 seconds while the tab is shown (every 10 otherwise, for the failure count on the tab), so
// files saved in the IDE, written by programs or changed in a local folder show up; a file
// whose text changed loses its results. A test file runs as one program (QBRunner.run) with
// a call to each test inserted where its main module ends; markers sent with _ECHO tell
// which test is running, and QB.setPrintHandler (onPrint) gives its PRINT output.
const UT = window.QBUnitTests;
const ut = {
  files: new Map(),    // path -> { sig, tests: [{ name, line }], firstProc }
  results: new Map(),  // utKey -> { state, out, result, error: { line, file } | null, ms }
  tree: UT.buildTree([]),
  closed: new Set(),   // ids of folders and files shown closed
  sel: null,           // id of the selected row
  run: null,           // the run in progress: { stopped, timedOut, timer }
  ticks: 0,
};
const UT_OUTPUT_LIMIT = 64 * 1024;
const utKey = (path, name) => path + '\0' + name;
const utId = (kind, path, name) => kind + ':' + path + (name ? '\0' + name : '');
const utState = (path, name) => (ut.results.get(utKey(path, name)) || {}).state || 'notrun';
const utLimit = () => Math.min(120, Math.max(1, Number(store.get('utLimit', 10)) || 10));
$('ut-limit').value = utLimit();
$('ut-limit').addEventListener('change', (e) => { store.set('utLimit', Math.min(120, Math.max(1, Math.round(Number(e.target.value)) || 10))); e.target.value = utLimit(); });

function scanTests() {
  const found = new Map();
  const walk = (dir, at) => {
    for (const n of vfs.getChildren(dir)) {
      const p = at + '/' + n.name;
      if (n.type === vfs.DIRECTORY) walk(n, p);
      else if (UT.isTestFile(n.name)) found.set(p, n);
    }
  };
  walk(vfs.rootDirectory(), '');
  let changed = false;
  for (const p of [...ut.files.keys()]) if (!found.has(p)) { ut.files.delete(p); forgetTestResults(p); changed = true; }
  for (const [p, node] of found) {
    const sig = UT.signature(new Uint8Array(node.data));
    const old = ut.files.get(p);
    if (old && old.sig === sig) continue;
    ut.files.set(p, { sig, ...UT.findTests(parseOutline(bytesToText(node.data))) });
    if (old) forgetTestResults(p); // the results were for the old text
    changed = true;
  }
  if (changed) { ut.tree = UT.buildTree([...ut.files.keys()]); renderTests(); }
  updateTestBadge();
}
function forgetTestResults(path) {
  for (const k of [...ut.results.keys()]) if (k.startsWith(path + '\0')) ut.results.delete(k);
}
setInterval(() => {
  ut.ticks++;
  if (!document.hidden && (currentTab === 'tests' || ut.ticks % 5 === 0)) scanTests();
}, 2000);

// The visible tree: rows for folders, files and tests that match the filter, with their state
function testRows() {
  const q = $('ut-filter').value.trim().toLowerCase();
  const rows = [];
  const visit = (node, depth) => {
    if (node.kind === 'folder') {
      const id = utId('d', node.path);
      const kids = [], states = [];
      for (const c of node.children) {
        const r = visit(c, depth + 1);
        if (r) { kids.push(...r.rows); states.push(r.state); }
      }
      if (!kids.length && node.path !== '/') return null;
      const state = UT.rollUp(states);
      const row = { id, kind: 'folder', path: node.path, name: node.path === '/' ? '/' : node.name, depth, state, open: !ut.closed.has(id), parent: null };
      return { rows: [row, ...(row.open ? kids : [])], state, row };
    }
    const f = ut.files.get(node.path);
    const id = utId('f', node.path);
    const nameHit = !q || node.name.toLowerCase().includes(q);
    const tests = f.tests.filter((t) => nameHit || t.name.toLowerCase().includes(q));
    if (!tests.length && !(nameHit && !f.tests.length)) return null;
    const states = tests.map((t) => utState(node.path, t.name));
    const state = UT.rollUp(states);
    const row = { id, kind: 'file', path: node.path, name: node.name, depth, state, open: !ut.closed.has(id), count: tests.length,
      passed: states.filter((s) => s === 'pass').length };
    const kids = row.open ? tests.map((t, i) => ({ id: utId('t', node.path, t.name), kind: 'test', path: node.path, name: t.name, line: t.line, depth: depth + 1, state: states[i] })) : [];
    return { rows: [row, ...kids], state };
  };
  const top = visit(ut.tree, 0);
  return top ? top.rows : [];
}

// the tests under a row (all of them if no row is given), as [{ path, names }], filter applied
function testTargets(id, onlyFailed = false) {
  const q = $('ut-filter').value.trim().toLowerCase();
  const out = [];
  const [kind, rest] = id ? [id[0], id.slice(2)] : ['d', '/'];
  const [path, name] = rest.split('\0');
  const paths = [...ut.files.keys()].sort((a, b) => a.toLowerCase() < b.toLowerCase() ? -1 : 1);
  for (const p of paths) {
    if (kind === 'f' || kind === 't' ? p !== path : !(path === '/' || p.startsWith(path + '/'))) continue;
    const fileHit = !q || baseName(p).toLowerCase().includes(q);
    const names = ut.files.get(p).tests.map((t) => t.name)
      .filter((n) => kind === 't' ? n === name : (fileHit || n.toLowerCase().includes(q)))
      .filter((n) => !onlyFailed || utState(p, n) === 'fail');
    if (names.length) out.push({ path: p, names });
  }
  return out;
}

const UT_ICONS = {
  pass: ['passed', '<path d="M3 8.5l3.2 3.2L13 4.8"/>'],
  fail: ['failed', '<path d="M4 4l8 8M12 4l-8 8"/>'],
  running: ['running', '<path d="M8 2.5a5.5 5.5 0 1 1-5.5 5.5"/>'],
  notrun: ['not run', '<circle cx="8" cy="8" r="2" fill="currentColor" stroke="none"/>'],
};
function testIcon(state) {
  const [label, path] = UT_ICONS[state] || UT_ICONS.notrun;
  const s = document.createElement('span');
  s.className = 'ut-icon ut-' + state;
  s.setAttribute('role', 'img');
  s.setAttribute('aria-label', label);
  s.title = label;
  s.innerHTML = `<svg viewBox="0 0 16 16" aria-hidden="true" focusable="false">${path}</svg>`;
  return s;
}

function renderTests() {
  const tree = $('ut-tree');
  const rows = testRows();
  const hadFocus = tree.contains(document.activeElement);
  const scroll = tree.scrollTop;
  tree.innerHTML = '';
  if (!ut.files.size) {
    const msg = document.createElement('div');
    msg.className = 'app-outline-empty';
    msg.textContent = 'No test files. A test file is a program whose name ends in .tst; each FUNCTION in it without parameters is a test, which passes when it returns true (non-zero). Its PRINT output is shown here when you select it.';
    tree.appendChild(msg);
  }
  if (ut.sel && !rows.some((r) => r.id === ut.sel)) ut.sel = null;
  for (const r of rows) {
    const el = document.createElement('div');
    el.className = 'ut-row ut-' + r.kind;
    el.setAttribute('role', 'treeitem');
    el.setAttribute('aria-level', r.depth + 1);
    el.setAttribute('aria-selected', String(r.id === ut.sel));
    if (r.kind !== 'test') el.setAttribute('aria-expanded', String(r.open));
    el.dataset.id = r.id;
    el.style.setProperty('--d', r.depth);
    const caret = document.createElement('span');
    caret.className = 'ut-caret';
    const name = document.createElement('span');
    name.className = 'ut-name';
    name.textContent = r.name;
    el.append(caret, testIcon(r.state), name);
    if (r.kind === 'file') {
      const meta = document.createElement('span');
      meta.className = 'ut-meta';
      meta.textContent = r.count ? `${r.passed}/${r.count}` : 'no tests';
      el.appendChild(meta);
    }
    const play = document.createElement('button');
    play.type = 'button';
    play.className = 'ut-play';
    play.tabIndex = -1;
    play.title = r.kind === 'test' ? 'Run this test' : 'Run the tests in ' + (r.kind === 'file' ? 'this file' : r.path === '/' ? 'every folder' : 'this folder');
    play.setAttribute('aria-label', play.title);
    play.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true" focusable="false"><path d="M7 4.5v15l12.5-7.5z" fill="currentColor"/></svg>';
    play.addEventListener('click', (e) => { e.stopPropagation(); selectTestRow(r.id); runTests(testTargets(r.id)); });
    el.appendChild(play);
    el.addEventListener('click', (e) => {
      if (r.kind !== 'test' && (e.target === caret || ut.sel === r.id)) toggleTestRow(r.id);
      selectTestRow(r.id);
    });
    el.addEventListener('dblclick', (e) => { if (r.kind !== 'folder' && e.target !== play) openTestSource(r.path, r.line); });
    tree.appendChild(el);
  }
  tree.scrollTop = scroll;
  if (hadFocus) tree.focus();
  const sel = tree.querySelector('[aria-selected="true"]');
  tree.setAttribute('aria-activedescendant', '');
  if (sel) { sel.id = 'ut-sel'; tree.setAttribute('aria-activedescendant', 'ut-sel'); }
  updateTestSummary();
  renderTestOutput();
}

function selectTestRow(id) {
  ut.sel = id;
  for (const el of $('ut-tree').querySelectorAll('.ut-row')) {
    const on = el.dataset.id === id;
    el.setAttribute('aria-selected', String(on));
    if (on) { el.id = 'ut-sel'; el.scrollIntoView({ block: 'nearest' }); } else el.removeAttribute('id');
  }
  $('ut-tree').setAttribute('aria-activedescendant', id ? 'ut-sel' : '');
  renderTestOutput();
}
function toggleTestRow(id, open) {
  if (open === undefined) open = ut.closed.has(id);
  if (open) ut.closed.delete(id); else ut.closed.add(id);
  renderTests();
}

function openTestSource(path, line) {
  const t = openFile(path);
  if (t && line > 0) jumpTo(editor, line);
}

// The right-hand pane: a test's output and result, or a summary of the tests under a row
function renderTestOutput() {
  const head = $('ut-out-head'), out = $('ut-out'), res = $('ut-out-result');
  head.innerHTML = ''; out.textContent = ''; res.innerHTML = '';
  const id = ut.sel;
  if (!id) {
    head.textContent = 'Output';
    out.textContent = ut.files.size ? 'Select a test to see what it printed and why it passed or failed.' : '';
    out.classList.add('empty');
    return;
  }
  out.classList.remove('empty');
  const [path, name] = id.slice(2).split('\0');
  if (id[0] === 't') {
    const r = ut.results.get(utKey(path, name)) || { state: 'notrun', out: '', result: '' };
    head.append(testIcon(r.state), document.createTextNode(` ${baseName(path)} › ${name}`));
    out.textContent = r.out || (r.state === 'notrun' ? '' : '(no output)');
    if (!r.out) out.classList.add('empty');
    const text = document.createElement('span');
    text.className = 'ut-res-' + r.state;
    text.textContent = r.state === 'notrun' ? (r.result || 'Not run yet.') : r.state === 'running' ? 'Running…' : r.result;
    res.appendChild(text);
    if (r.error && r.error.line > 0) {
      const a = document.createElement('a');
      a.href = '#';
      a.textContent = ` (${r.error.file ? r.error.file + ':' : 'line '}${r.error.line})`;
      a.addEventListener('click', (e) => {
        e.preventDefault();
        if (r.error.file) openNamed(r.error.file, path).then((t) => { if (t) jumpTo(editor, r.error.line); });
        else openTestSource(path, r.error.line);
      });
      res.appendChild(a);
    }
    if (r.ms !== undefined && r.state !== 'running') {
      const ms = document.createElement('span');
      ms.className = 'ut-ms';
      ms.textContent = r.ms < 1000 ? Math.round(r.ms) + ' ms' : (r.ms / 1000).toFixed(1) + ' s';
      res.appendChild(ms);
    }
    return;
  }
  // a file or folder: its counts, and the tests that failed
  const targets = testTargets(id);
  let passed = 0, failed = 0, notrun = 0;
  const lines = [];
  for (const t of targets) for (const n of t.names) {
    const r = ut.results.get(utKey(t.path, n));
    const s = r ? r.state : 'notrun';
    if (s === 'pass') passed++;
    else if (s === 'fail') { failed++; lines.push(`✗ ${id[0] === 'f' ? '' : t.path.slice(path === '/' ? 1 : path.length + 1) + ' › '}${n}: ${r.result.replace(/^Failed: /, "")}`); }
    else notrun++;
  }
  head.append(testIcon(UT.rollUp(targets.flatMap((t) => t.names.map((n) => utState(t.path, n))))), document.createTextNode(' ' + (id[0] === 'f' ? baseName(path) : path)));
  out.textContent = lines.length ? 'Failed:\n' + lines.join('\n') : (passed && !notrun ? 'Every test passed.' : '');
  if (!lines.length) out.classList.add('empty');
  res.textContent = `${passed} passed · ${failed} failed · ${notrun} not run`;
}

function updateTestSummary() {
  let passed = 0, failed = 0, notrun = 0;
  for (const [p, f] of ut.files) for (const t of f.tests) {
    const s = utState(p, t.name);
    if (s === 'pass') passed++; else if (s === 'fail') failed++; else notrun++;
  }
  $('ut-summary').textContent = ut.files.size ? `${passed} passed · ${failed} failed · ${notrun} not run` : '';
  $('ut-run-failed').disabled = !failed || !!ut.run || isRunning();
  $('ut-run').disabled = !(passed + failed + notrun) || !!ut.run || isRunning();
  $('ut-stop').disabled = !ut.run;
  return failed;
}
function updateTestBadge() {
  const failed = updateTestSummary();
  const badge = $('ut-count');
  badge.textContent = failed;
  badge.hidden = !failed;
}

// One test's result: state, what it printed (cut short past UT_OUTPUT_LIMIT), result text
function testResult(path, name) {
  const k = utKey(path, name);
  let r = ut.results.get(k);
  if (!r) { r = { state: 'notrun', out: '', result: '', error: null }; ut.results.set(k, r); }
  return r;
}
function testOutput(r, text) {
  if (r.out.length >= UT_OUTPUT_LIMIT) return;
  r.out += text;
  if (r.out.length >= UT_OUTPUT_LIMIT) r.out = r.out.slice(0, UT_OUTPUT_LIMIT) + '\n… output cut short';
}
const refreshTestsSoon = debounce(() => { renderTests(); updateTestBadge(); }, 100);

// targets: [{ path, names }], from testTargets. Files run one after the other.
async function runTests(targets) {
  if (!targets.length || ut.run || isRunning()) return;
  ut.run = { stopped: false, timedOut: false, timer: 0 };
  for (const t of targets) for (const n of t.names) Object.assign(testResult(t.path, n), { state: 'notrun', out: '', result: 'Waiting to run.', error: null, ms: undefined });
  renderTests();
  updateRunState(true);
  try {
    for (const t of targets) {
      if (ut.run.stopped) break;
      await runTestFile(t.path, t.names);
    }
  } finally {
    clearTimeout(ut.run.timer);
    const stopped = ut.run.stopped;
    ut.run = null;
    for (const t of targets) for (const n of t.names) {
      const r = testResult(t.path, n);
      if (r.state === 'notrun' && r.result === 'Waiting to run.') r.result = stopped ? 'Not run: the tests were stopped.' : 'Not run yet.';
    }
    renderTests();
    updateTestBadge();
    updateRunState(true);
  }
}

async function runTestFile(path, names) {
  let pending = names.slice();
  while (pending.length && ut.run && !ut.run.stopped) {
    const f = ut.files.get(path);
    const text = readTextFile(path);
    if (!f || text === null) return;
    const h = UT.buildHarness(text, pending, f.firstProc);
    const compileErrors = [];
    let cur = null, t0 = 0;
    // END in a test, the time limit and Stop halt the runtime: the test returns at once, and
    // so does every test after it, so markers after a halt are ignored and the test running
    // when it came stays the current one (failed below, the rest run again)
    let halted = false;
    const done = new Set();
    const arm = () => {
      clearTimeout(ut.run.timer);
      ut.run.timer = setTimeout(() => { if (ut.run) { ut.run.timedOut = true; QBRunner.stop(); } }, utLimit() * 1000);
    };
    const begin = (name) => {
      cur = name; t0 = performance.now();
      Object.assign(testResult(path, name), { state: 'running', out: '', result: '', error: null, ms: undefined });
      arm();
      refreshTestsSoon();
    };
    const end = (name, value) => {
      clearTimeout(ut.run.timer);
      const ok = !isNaN(value) && value !== 0;
      Object.assign(testResult(path, name), { state: ok ? 'pass' : 'fail', ms: performance.now() - t0,
        result: (ok ? 'Passed: returned ' : 'Failed: returned ') + value + (value === -1 ? ' (true)' : value === 0 ? ' (false)' : '') });
      done.add(name); cur = null;
      refreshTestsSoon();
    };
    const result = await QBRunner.run({
      source: h.source, path,
      ready: fontsReady,
      onCompileMessage: (kind, line, msg, file) => { if (kind === 'error') compileErrors.push({ line: file ? line : UT.mapLine(line, h), file, msg }); },
      onMessage: (kind, msg) => {
        const m = UT.parseMarker(msg);
        if (m) {
          if (halted || QB.halted()) { halted = true; return; }
          if (m.kind === 'begin') begin(m.name); else end(m.name, m.value);
          return;
        }
        if (!cur) return;
        const r = testResult(path, cur);
        if (r.out && !r.out.endsWith('\n')) testOutput(r, '\n');
        testOutput(r, `[${(MSG_KINDS[kind] || MSG_KINDS.echo)[0]}] ${msg}\n`);
        refreshTestsSoon();
      },
      onPrint: (msg) => { if (cur) { testOutput(testResult(path, cur), msg); refreshTestsSoon(); } },
    });
    clearTimeout(ut.run.timer);
    const errorAt = result.reason === 'error' ? { line: result.file ? result.line : UT.mapLine(result.line, h), file: result.file } : null;
    if (result.reason === 'compile-error') {
      const e = compileErrors[0] || { line: 0, file: '', msg: 'The file does not compile.' };
      for (const n of pending) Object.assign(testResult(path, n), { state: 'fail', result: 'Failed: the file does not compile: ' + e.msg, error: e.line ? { line: e.line, file: e.file } : null });
      return;
    }
    if (cur) {
      // the test didn't return: an error, END, the time limit, or Stop
      const r = testResult(path, cur);
      r.ms = performance.now() - t0;
      if (ut.run.stopped) Object.assign(r, { state: 'notrun', result: 'Stopped while running.' });
      else if (ut.run.timedOut) Object.assign(r, { state: 'fail', result: `Failed: still running after the time limit (${utLimit()} s). Is it waiting for a key, or in an endless loop?` });
      else if (errorAt) Object.assign(r, { state: 'fail', result: 'Failed: ' + result.message, error: errorAt.line ? errorAt : null });
      else Object.assign(r, { state: 'fail', result: 'Failed: the program ended inside the test (END, SYSTEM or STOP).' });
      done.add(cur);
      ut.run.timedOut = false;
      pending = pending.filter((n) => !done.has(n));
      continue; // the rest of the file's tests, in a new run
    }
    pending = pending.filter((n) => !done.has(n));
    if (pending.length && !ut.run.stopped) {
      // no test was running: the file's own module-level code ended the program
      const why = errorAt ? 'Failed: the file\'s module-level code failed before this test ran: ' + result.message
        : 'Failed: the program ended before this test ran. Does the file\'s module-level code end with END or SYSTEM?';
      for (const n of pending) Object.assign(testResult(path, n), { state: 'fail', result: why, error: errorAt && errorAt.line ? errorAt : null });
    }
    return;
  }
}

function stopTests() {
  if (!ut.run) return;
  ut.run.stopped = true;
  QBRunner.stop();
}

$('ut-run').addEventListener('click', () => runTests(testTargets(ut.sel)));
$('ut-run-failed').addEventListener('click', () => runTests(testTargets(null, true)));
$('ut-stop').addEventListener('click', stopTests);
$('ut-filter').addEventListener('input', debounce(renderTests, 150));
$('ut-tree').addEventListener('keydown', (e) => {
  const rows = [...$('ut-tree').querySelectorAll('.ut-row')];
  if (!rows.length) return;
  const i = rows.findIndex((el) => el.dataset.id === ut.sel);
  const row = rows[i];
  const id = row && row.dataset.id;
  const expandable = row && row.hasAttribute('aria-expanded');
  const open = expandable && row.getAttribute('aria-expanded') === 'true';
  let to = -1;
  if (e.key === 'ArrowDown') to = Math.min(rows.length - 1, i + 1);
  else if (e.key === 'ArrowUp') to = Math.max(0, i - 1);
  else if (e.key === 'Home') to = 0;
  else if (e.key === 'End') to = rows.length - 1;
  else if (e.key === 'ArrowRight' && row) { if (expandable && !open) toggleTestRow(id, true); else if (open) to = i + 1; }
  else if (e.key === 'ArrowLeft' && row) {
    if (open) toggleTestRow(id, false);
    else { const d = Number(row.getAttribute('aria-level')); for (let j = i - 1; j >= 0; j--) if (Number(rows[j].getAttribute('aria-level')) < d) { to = j; break; } }
  }
  else if (e.key === 'Enter') runTests(testTargets(ut.sel));
  else return;
  e.preventDefault();
  if (to >= 0) selectTestRow(rows[to].dataset.id);
});

// ---------------------------------------------------------------- keyboard shortcuts
addEventListener('keydown', (e) => {
  if (dlg.open || $('rec-dlg').open) return;
  const mod = e.ctrlKey || e.metaKey;
  const key = e.key.toLowerCase();
  if (e.key === 'F5' || (mod && key === 'r' && !e.shiftKey)) {
    e.preventDefault();
    e.stopPropagation(); // not a key for the running program
    if (e.key === 'F5' && e.shiftKey) stopProgram();
    else if (e.key === 'F5' && QB.dbgPaused()) debugResume('continue');
    else if (!isRunning()) runProgram();
  } else if (e.key === 'F8' && !mod) { // QBasic's Step
    e.preventDefault();
    e.stopPropagation();
    if (QB.dbgPaused()) debugResume('step');
    else startDebugging(true);
  } else if (e.key === 'F9' && !mod && currentTab === 'edit' && basicInEditor()) { // QBasic's Toggle Breakpoint
    e.preventDefault();
    e.stopPropagation();
    toggleBreakpoint(editor, editor.getCursor().line);
  } else if (mod && key === 's') {
    e.preventDefault();
    if (currentTab === 'records') saveRecordFile();
    else if (active) saveTab(active, e.shiftKey);
  }
}, true);

// ---------------------------------------------------------------- files
let fsCwd = store.get('fsCwd', '/');

function renderFiles() {
  let dir = getNode(fsCwd);
  if (!dir || (dir !== vfs.rootDirectory() && dir.type !== vfs.DIRECTORY)) { fsCwd = '/'; dir = vfs.rootDirectory(); }
  store.set('fsCwd', fsCwd);
  $('fs-path').textContent = fsCwd;
  $('fs-up').disabled = fsCwd === '/';

  const rows = $('fs-rows');
  rows.innerHTML = '';
  const dirs = vfs.getChildren(dir, vfs.DIRECTORY);
  const files = vfs.getChildren(dir, vfs.FILE);

  for (const d of dirs) {
    const p = vfs.fullPath(d);
    const count = vfs.getChildren(d).length;
    rows.appendChild(fileRow(d.name + '/', 'dir', count + (count === 1 ? ' item' : ' items'), [
      ['Open', () => { fsCwd = p; renderFiles(); }],
      ['Rename', () => renameNode(d)],
      ['Delete', () => deleteNode(d), true],
    ], () => { fsCwd = p; renderFiles(); }));
  }
  for (const f of files) {
    const p = vfs.fullPath(f);
    const ext = extOf(p);
    const actions = [];
    const t = findTab(p);
    const canOpen = isBasic(p) || !looksBinary(f.data);
    if (ext === 'bas') actions.push(['Run', () => runFromFiles(p)]);
    if (canOpen) actions.push(['Open', () => openFile(p)]);
    if (ext === 'bas') actions.push(['Set as Startup Program', () => setMain(p), false, isMainPath(p)]);
    if (!['bas', 'bi', 'bm'].includes(ext)) actions.push(['Record Editor', () => openRecordEditor(p)]);
    actions.push(['Download', () => downloadBlob(new Blob([f.data]), f.name)]);
    actions.push(['Rename', () => renameNode(f)]);
    actions.push(['Delete', () => deleteNode(f), true]);
    // a file open in a tab is highlighted, the startup program marked; a click on the name opens it
    const kind = 'file' + (t ? ' open' : '') + (isMainPath(p) ? ' main' : '');
    rows.appendChild(fileRow(f.name, kind, fmtSize(f.data.byteLength), actions, canOpen ? () => openFile(p) : null));
  }
  $('fs-empty').hidden = dirs.length + files.length > 0;
}

function fileRow(name, kind, size, actions, onNameClick) {
  const tr = document.createElement('tr');
  const tdName = document.createElement('td');
  const span = document.createElement('span');
  span.className = 'fs-name ' + kind;
  span.textContent = name;
  if (kind.startsWith('file') && onNameClick) {
    span.classList.add('link');
    span.title = kind.includes('main') ? 'The startup program (Run starts it). Click to ' + (kind.includes('open') ? 'show' : 'open') + ' it.' : kind.includes('open') ? 'Open in a tab. Click to show it.' : 'Click to open it in a tab';
  }
  if (onNameClick) span.addEventListener('click', onNameClick);
  tdName.appendChild(span);
  const tdSize = document.createElement('td');
  tdSize.className = 'num';
  tdSize.textContent = size;
  const tdAct = document.createElement('td');
  const b = document.createElement('button');
  b.type = 'button';
  b.className = 'crt-btn fs-menu-btn';
  b.textContent = 'Actions ▾';
  b.setAttribute('aria-haspopup', 'menu');
  b.setAttribute('aria-expanded', 'false');
  b.setAttribute('aria-label', 'Actions for ' + name);
  attachMenu(b, () => actions);
  tdAct.appendChild(b);
  tr.append(tdName, tdSize, tdAct);
  return tr;
}

// Drop-down menus (the Files tab's Actions, the toolbar's File menu): one at a time, placed
// on <body> so the table's scrolling can't clip them. getActions() gives the items as
// [label, fn, danger, disabled, shortcut]; it is called each time the menu opens.
let fsMenu = null;
function attachMenu(button, getActions) {
  button.addEventListener('click', () => {
    const wasOpen = fsMenu && fsMenu.button === button;
    closeFileMenu();
    if (!wasOpen) openFileMenu(button, getActions());
  });
  button.addEventListener('keydown', (e) => {
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); closeFileMenu(); openFileMenu(button, getActions(), e.key === 'ArrowUp' ? -1 : 0); }
  });
}
function openFileMenu(button, actions, focusIndex = 0) {
  const menu = document.createElement('div');
  menu.className = 'crt-menu fs-menu';
  menu.setAttribute('role', 'menu');
  for (const [label, fn, danger, disabled, shortcut] of actions) {
    const item = document.createElement('button');
    item.type = 'button';
    item.setAttribute('role', 'menuitem');
    item.tabIndex = -1;
    item.textContent = label;
    if (shortcut) {
      const k = document.createElement('span');
      k.className = 'fs-menu-key';
      k.textContent = shortcut;
      item.appendChild(k);
    }
    if (danger) item.classList.add('danger');
    if (disabled) item.disabled = true;
    item.addEventListener('click', () => { closeFileMenu(true); fn(); });
    menu.appendChild(item);
  }
  menu.addEventListener('keydown', (e) => {
    const items = [...menu.children].filter((x) => !x.disabled);
    const i = items.indexOf(document.activeElement);
    const go = (n) => { e.preventDefault(); items[(n + items.length) % items.length].focus(); };
    if (e.key === 'ArrowDown') go(i + 1);
    else if (e.key === 'ArrowUp') go(i - 1);
    else if (e.key === 'Home') go(0);
    else if (e.key === 'End') go(-1);
    else if (e.key === 'Escape') { e.preventDefault(); closeFileMenu(true); }
    else if (e.key === 'Tab') closeFileMenu();
  });
  document.body.appendChild(menu);
  button.setAttribute('aria-expanded', 'true');
  fsMenu = { menu, button };
  placeFileMenu();
  const items = [...menu.children].filter((x) => !x.disabled);
  if (items.length) items[(focusIndex + items.length) % items.length].focus({ preventScroll: true });
  else { menu.tabIndex = -1; menu.focus({ preventScroll: true }); } // every item disabled: Escape still works
}
// Below the button, right-aligned to it; flipped above or shifted left when it won't fit.
// Scrolling moves the menu with its button, and closes it once the button is out of sight.
function placeFileMenu() {
  const { menu, button } = fsMenu;
  const r = button.getBoundingClientRect(), mw = menu.offsetWidth, mh = menu.offsetHeight;
  if (r.bottom < 0 || r.top > innerHeight) { closeFileMenu(); return; }
  menu.style.left = Math.max(4, Math.min(r.right - mw, innerWidth - mw - 4)) + 'px';
  menu.style.top = (r.bottom + 2 + mh <= innerHeight - 4 ? r.bottom + 2 : Math.max(4, r.top - 2 - mh)) + 'px';
}
function closeFileMenu(refocus) {
  if (!fsMenu) return;
  const { menu, button } = fsMenu;
  fsMenu = null;
  menu.remove();
  button.setAttribute('aria-expanded', 'false');
  if (refocus && button.isConnected) button.focus();
}
document.addEventListener('pointerdown', (e) => {
  if (fsMenu && !fsMenu.menu.contains(e.target) && !fsMenu.button.contains(e.target)) closeFileMenu();
}, true);
window.addEventListener('resize', () => closeFileMenu());
document.addEventListener('scroll', (e) => { if (fsMenu && !fsMenu.menu.contains(e.target)) placeFileMenu(); }, true);

function runFromFiles(p) {
  if (isRunning()) return;
  runFile(p);
}

function remapPath(oldP, newP, p) {
  if (!p) return p;
  if (p === oldP) return newP;
  if (p.startsWith(oldP + '/')) return newP + p.slice(oldP.length);
  return p;
}

async function renameNode(node) {
  const oldPath = vfs.fullPath(node);
  const parent = node.parent;
  const name = await ask({
    title: 'Rename', message: `New name for ${oldPath}:`, value: node.name, okText: 'Rename',
    validate: (v) => { const other = vfs.findChild(parent, v); return nameError(v) || (other && other !== node ? 'Something with that name already exists here.' : ''); },
  });
  if (!name || name === node.name) return;
  vfs.renameNode(node, name);
  const newPath = vfs.fullPath(node);
  mainPath = remapPath(oldPath, newPath, mainPath);
  for (const t of tabs) { t.path = remapPath(oldPath, newPath, t.path); labelTab(t); }
  syncMode(); // a file renamed to another kind (.txt to .bas, say)
  runPath = remapPath(oldPath, newPath, runPath);
  if (lastRun) lastRun.path = remapPath(oldPath, newPath, lastRun.path);
  if (rec) { rec.path = remapPath(oldPath, newPath, rec.path); $('rec-path').textContent = rec.path; setRecordDirty(rec.dirty); }
  fsCwd = remapPath(oldPath, newPath, fsCwd);
  updateTitle(); saveTabs();
  renderFiles();
}

function removeTree(node) {
  if (node.type === vfs.DIRECTORY) {
    for (const c of vfs.getChildren(node)) removeTree(c);
    vfs.removeDirectory(node);
  } else vfs.removeFile(node);
}

// After p (a file, a folder or "/" for everything) was deleted: the tabs of its files close,
// except one with unsaved edits, which stays open, now not saved anywhere
function forgetPath(p) {
  for (const t of [...tabs]) {
    if (!under(t.path, p)) continue;
    if (!tabDirty(t)) { closeTab(t, true); continue; }
    if (isMainPath(t.path)) mainUnsaved = t; // the startup program, now not saved
    t.name = baseName(t.path);
    t.path = null;
    t.saved = '';
    labelTab(t);
  }
  if (under(mainPath, p)) mainPath = null;
  if (mainUnsaved) mainPath = null;
  for (const t of tabs) labelTab(t);
  updateTitle(); saveTabs();
  if (rec && under(rec.path, p)) closeRecordEditor(true);
}

async function deleteNode(node) {
  const p = vfs.fullPath(node);
  const isDir = node.type === vfs.DIRECTORY;
  const n = isDir ? vfs.getChildren(node).length : 0;
  const msg = isDir && n ? `Delete the folder ${p} and everything in it?` : `Delete ${p}?`;
  if (!(await confirmBox('Delete', msg, 'Delete', true))) return;
  removeTree(node);
  forgetPath(p);
  renderFiles();
}

$('fs-up').addEventListener('click', () => { fsCwd = parentPath(fsCwd); renderFiles(); });

$('fs-newfolder').addEventListener('click', async () => {
  const dir = getNode(fsCwd) || vfs.rootDirectory();
  const name = await ask({
    title: 'New Folder', message: `Create a folder in ${fsCwd}:`, value: 'new-folder', okText: 'Create',
    validate: (v) => nameError(v) || (vfs.findChild(dir, v) ? 'Something with that name already exists here.' : ''),
  });
  if (!name) return;
  vfs.createDirectory(name, dir);
  renderFiles();
});

$('fs-newfile').addEventListener('click', async () => {
  const dir = getNode(fsCwd) || vfs.rootDirectory();
  const name = await ask({
    title: 'New File', message: `Create a file in ${fsCwd}:`, value: 'data.txt', okText: 'Create',
    validate: (v) => nameError(v) || (vfs.findChild(dir, v) ? 'Something with that name already exists here.' : ''),
  });
  if (!name) return;
  vfs.createFile(name, dir);
  const p = joinPath(fsCwd, name);
  renderFiles();
  openFile(p); // in a tab of its own (a new .bas file becomes the startup program if there is none)
});

async function addFiles(fileList, destPath) {
  const list = [...fileList];
  if (!list.length) return;
  const dir = ensureDir(destPath);
  const bad = list.filter((f) => nameError(f.name));
  if (bad.length) { await alertBox('Cannot upload', `These names are not allowed: ${bad.map((f) => f.name).join(', ')}`); return; }
  const clashes = list.filter((f) => vfs.findChild(dir, f.name));
  if (clashes.some((f) => vfs.findChild(dir, f.name).type === vfs.DIRECTORY)) { await alertBox('Cannot upload', 'A folder already has one of those names.'); return; }
  if (clashes.length && !(await confirmBox('Replace files?', `Replace ${clashes.length} existing file(s) in ${destPath}?\n${clashes.map((f) => f.name).join(', ')}`, 'Replace', true))) return;
  for (const f of list) {
    const node = vfs.findChild(dir, f.name) || vfs.createFile(f.name, dir);
    node.data = new ArrayBuffer(0);
    vfs.writeData(node, await f.arrayBuffer(), 0);
  }
  renderFiles();
  flashStatus(`Added ${list.length} file(s)`);
}

// The Files tab's package menu (box icon) runs the hidden commands next to it
attachMenu($('fs-more'), () => [
  ['Upload Files…', () => $('fs-upload').click()],
  ['Download Package', () => $('fs-zip-down').click()],
  ['Upload Package…', () => $('fs-zip-up').click()],
  ['Clear All…', () => $('fs-clear').click(), true],
]);
$('fs-upload').addEventListener('click', () => { $('upload-input').value = ''; $('upload-input').click(); });
$('upload-input').addEventListener('change', (e) => addFiles(e.target.files, fsCwd));

const drop = $('fs-drop');
drop.addEventListener('dragover', (e) => { if (e.dataTransfer.types.includes('Files')) { e.preventDefault(); drop.classList.add('drag'); } });
drop.addEventListener('dragleave', (e) => { if (!drop.contains(e.relatedTarget)) drop.classList.remove('drag'); });
drop.addEventListener('drop', (e) => { e.preventDefault(); drop.classList.remove('drag'); addFiles(e.dataTransfer.files, fsCwd); });

$('fs-zip-down').addEventListener('click', async () => {
  const entries = serializeVFS();
  if (!entries.length) { await alertBox('Nothing to download', 'There are no files yet.'); return; }
  const zip = new JSZip();
  for (const e of entries) {
    const rel = e.path.slice(1);
    if (e.dir) zip.folder(rel); else zip.file(rel, e.data);
  }
  downloadBlob(await zip.generateAsync({ type: 'blob', compression: 'DEFLATE' }), 'qb64-files.zip');
});

$('fs-zip-up').addEventListener('click', () => { $('zip-input').value = ''; $('zip-input').click(); });
$('zip-input').addEventListener('change', async (e) => {
  const file = e.target.files[0];
  if (!file) return;
  let zip;
  try { zip = await JSZip.loadAsync(file); }
  catch { await alertBox('Upload Package', 'That file is not a readable ZIP.'); return; }
  const items = Object.values(zip.files).filter((z) => !z.name.startsWith('__MACOSX/'));
  for (const z of items) {
    const err = pathError(z.name);
    if (err) { await alertBox('Upload Package', `Cannot add "${z.name}": ${err}`); return; }
  }
  const files = items.filter((z) => !z.dir);
  const clashes = files.filter((z) => getNode('/' + z.name));
  if (clashes.length && !(await confirmBox('Upload Package', `This will replace ${clashes.length} existing file(s). Continue?`, 'Replace', true))) return;
  try {
    for (const z of items) {
      if (z.dir) { ensureDir('/' + z.name); continue; }
      const p = normPath('/' + z.name);
      const dir = ensureDir(parentPath(p));
      let node = vfs.findChild(dir, baseName(p));
      if (node && node.type === vfs.DIRECTORY) throw new Error(`${p} is a folder.`);
      if (!node) node = vfs.createFile(baseName(p), dir);
      node.data = new ArrayBuffer(0);
      vfs.writeData(node, await z.async('arraybuffer'), 0);
    }
  } catch (err) { await alertBox('Upload Package', err.message); }
  renderFiles();
  flashStatus(`Added ${files.length} file(s) from ${file.name}`);
});

$('fs-clear').addEventListener('click', async () => {
  const msg = backend === 'local'
    ? `Delete every file and folder in "${folder.name}" on your computer? This cannot be undone.`
    : 'Delete every file and folder? This cannot be undone.';
  if (!(await confirmBox('Clear All', msg, 'Delete All', true))) return;
  vfs.reset();
  forgetPath('/');
  fsCwd = '/';
  renderFiles();
});

// ---------------------------------------------------------------- file storage (browser or local folder)
function updateBackendUI() {
  const sel = $('fs-backend');
  const local = sel.querySelector('option[value="local"]'), pick = sel.querySelector('option[value="pick"]');
  local.textContent = folder ? 'Folder: ' + folder.name : 'Local folder…';
  pick.hidden = !folder;
  local.disabled = pick.disabled = !canUseFolders;
  sel.title = canUseFolders ? 'Where files are kept' : 'Local folders need a Chromium-based browser (Chrome, Edge)';
  sel.value = backend;
  $('fs-where').textContent = backend === 'local'
    ? `Files are kept in the folder "${folder.name}" on your computer. Changes are written straight back to it, and changes made there by other programs show up here.`
    : 'Files are stored in this browser only.';
}

// After the VFS has been replaced (the other storage): a tab without unsaved edits shows its
// file's new text, or closes if there is no such file there; one with edits keeps them (and is
// unsaved if its file is gone).
function reconcileTabs() {
  for (const t of [...tabs]) {
    if (!t.path) continue;
    const node = getNode(t.path);
    if (!node || node.type !== vfs.FILE) { forgetPath(t.path); continue; }
    const text = bytesToText(node.data);
    if (text === t.saved) continue;
    if (!tabDirty(t)) setKeepingCursor(t.doc, text);
    t.saved = text;
    labelTab(t);
  }
  updateTitle(); saveTabs();
}

let switching = false;
async function switchBackend(to, pickNew) {
  if (switching) return;
  switching = true;
  try {
    if (isRunning()) { await alertBox('File storage', 'Stop the program before changing where files are kept.'); return; }
    let handle = folder;
    if (to === 'local' && (pickNew || !handle)) {
      try { handle = await window.showDirectoryPicker({ id: 'qb64ide', mode: 'readwrite' }); }
      catch (e) { if (e.name !== 'AbortError') await alertBox('Local folder', e.message); return; }
    }
    if (to === 'local') {
      let allowed;
      try { allowed = await folderPermission(handle, true); }
      catch (e) {
        if (e.name === 'NotFoundError') await forgetMissingFolder(handle);
        else await alertBox('Local folder', e.message);
        return;
      }
      if (!allowed) { await alertBox('Local folder', `The IDE was not allowed to change files in "${handle.name}".`); return; }
      if (!(await folderExists(handle))) { await forgetMissingFolder(handle); return; }
    }
    if (to === backend && handle === folder) return;
    // the record editor shows a file that may not exist in the new place (tabs: reconcileTabs)
    await closeRecordEditor(); if (rec) return;

    stopWatching();
    await saveVFS.flush(); // finish writing to the old place
    const prev = { backend, folder };
    backend = to;
    if (to === 'local') folder = handle;
    try { await loadVFS(); }
    catch (e) {
      ({ backend, folder } = prev);
      await loadVFS().catch(() => {});
      if (backend === 'local') startWatching();
      await alertBox('Local folder', e.message);
      return;
    }
    store.set('fsBackend', backend);
    if (backend === 'local') startWatching(); else stopWatching();
    if (to === 'local') dbPut(folder, DB_FOLDER).catch((e) => console.warn('Could not remember the folder', e));
    fsCwd = '/';
    reconcileTabs();
    flashStatus(backend === 'local' ? 'Using the folder ' + folder.name : 'Using browser storage');
  } finally {
    switching = false;
    updateBackendUI();
    if (currentTab === 'files') renderFiles();
  }
}
$('fs-backend').addEventListener('change', (e) => {
  const v = e.target.value;
  updateBackendUI(); // shows the current choice until the switch is done
  switchBackend(v === 'idb' ? 'idb' : 'local', v === 'pick');
});

// ---------------------------------------------------------------- folder watcher
// While a local folder is in use, changes made to it by other programs are brought into the
// VFS: FileSystemObserver reports them where the browser has it, otherwise the folder is
// checked every 2 seconds while the page is visible. Files are updated in place (a running
// program sees the new data), and open editors follow their files. When a file was changed
// both in the folder and in the IDE, the user chooses which version to keep.
let watcher = null, watchTimer = 0, checking = false;

function stopWatching() {
  if (watcher) { watcher.disconnect(); watcher = null; }
  clearInterval(watchTimer); watchTimer = 0;
}
function startWatching() {
  stopWatching();
  if (backend !== 'local' || !folder) return;
  const poll = () => { watchTimer = setInterval(() => { if (!document.hidden) checkFolder(); }, 2000); };
  if (typeof FileSystemObserver !== 'function') { poll(); return; }
  try {
    const obs = new FileSystemObserver(() => checkFolderSoon());
    watcher = obs;
    obs.observe(folder, { recursive: true }).catch(() => { if (watcher === obs) { watcher = null; poll(); } });
  } catch { watcher = null; poll(); }
}
const checkFolderSoon = debounce(() => checkFolder(), 250);
document.addEventListener('visibilitychange', () => { if (!document.hidden) checkFolderSoon(); });

// Runs fn after any save in progress, so the two never overlap
function inSaveOrder(fn) {
  const step = saveChain.then(fn);
  saveChain = step.catch((e) => { console.warn('Folder update failed', e); flashStatus('Could not read the folder: ' + e.message); });
  return step;
}
const quietly = (fn) => { loadingVFS = true; try { return fn(); } finally { loadingVFS = false; } };

async function checkFolder() {
  if (backend !== 'local' || switching || checking) return;
  checking = true;
  try {
    if (saveVFS.pending()) saveVFS.flush(); // write the IDE's changes first
    const result = await inSaveOrder(applyDiskChanges).catch(() => null);
    if (result && backend === 'local') await afterDiskChanges(result);
  } finally { checking = false; }
}

// Compares the folder with diskState and brings what changed on disk into the VFS. Returns the
// paths changed and removed, and the conflicts (changed on disk and in the IDE) for the user.
async function applyDiskChanges() {
  if (backend !== 'local') return null;
  const scan = await scanFolder(folder);
  const changed = [], removed = [], conflicts = [];
  const changedInIDE = (node, was) => (node ? node.type !== vfs.FILE || !was || was === 'dir' || node.data !== was.data : !!was);

  for (const p of [...diskState.keys()].sort()) {
    if (!diskState.has(p)) continue;
    const was = diskState.get(p), now = scan.get(p);
    if (now !== undefined && (now === 'dir') === (was === 'dir')) continue;
    const node = exactNode(p);
    if (was === 'dir') {
      if (node && node.type === vfs.DIRECTORY) quietly(() => removeTree(node));
      for (const q of [...diskState.keys()]) if (q === p || q.startsWith(p + '/')) diskState.delete(q);
      removed.push(p);
    } else if (node && changedInIDE(node, was)) {
      conflicts.push({ path: p, deleted: true });
    } else {
      if (node) quietly(() => vfs.removeFile(node));
      diskState.delete(p);
      removed.push(p);
    }
  }
  for (const [p, now] of [...scan].sort((a, b) => (a[0] < b[0] ? -1 : 1))) {
    const was = diskState.get(p);
    if (now === 'dir') {
      if (was !== 'dir') {
        const node = exactNode(p);
        if (node && node.type !== vfs.DIRECTORY) continue; // a file in the IDE: it will replace the folder when saved
        quietly(() => ensureDir(p));
        diskState.set(p, 'dir');
        changed.push(p);
      }
      continue;
    }
    if (was && was !== 'dir' && sameMeta(fileMeta(now), was)) continue;
    const node = exactNode(p);
    if (changedInIDE(node, was)) {
      if (!conflicts.some((c) => c.path === p)) conflicts.push({ path: p });
      continue;
    }
    let data;
    try { data = await now.arrayBuffer(); }
    catch { continue; } // still being written: the next check reads it
    quietly(() => { (node || vfs.createFile(baseName(p), ensureDir(parentPath(p)))).data = data; });
    diskState.set(p, { data, ...fileMeta(now) });
    changed.push(p);
  }
  return { changed, removed, conflicts };
}

// The watcher's questions wait until no other dialog is open (they share the one dialog)
async function askWhenFree(opts) {
  while (document.querySelector('dialog[open]')) await new Promise((r) => setTimeout(r, 300));
  return ask(opts);
}

async function afterDiskChanges({ changed, removed, conflicts }) {
  for (const c of conflicts) {
    const useDisk = await askWhenFree(c.deleted
      ? { title: 'File deleted in the folder', message: `${c.path} was deleted in the folder "${folder.name}", but it was also changed in the IDE. Delete it here too, or keep the IDE's version?`, okText: 'Delete It', cancelText: 'Keep IDE Version', danger: true }
      : { title: 'File changed in two places', message: `${c.path} was changed in the folder "${folder.name}" and also in the IDE. Which version do you want to keep?`, okText: 'Use Folder Version', cancelText: 'Keep IDE Version' });
    if (backend !== 'local') return;
    await inSaveOrder(async () => {
      const f = await diskFile(c.path);
      const node = exactNode(c.path);
      if (useDisk) {
        if (f) {
          const data = await f.arrayBuffer();
          quietly(() => { (node && node.type === vfs.FILE ? node : vfs.createFile(baseName(c.path), ensureDir(parentPath(c.path)))).data = data; });
          diskState.set(c.path, { data, ...fileMeta(f) });
          changed.push(c.path);
        } else {
          if (node && node.type === vfs.FILE) quietly(() => vfs.removeFile(node));
          diskState.delete(c.path);
          removed.push(c.path);
        }
      } else if (f) diskState.set(c.path, { data: null, ...fileMeta(f) }); // the next save writes the IDE's version over it
      else diskState.delete(c.path);
    }).catch(() => {});
    if (!useDisk) saveVFS();
  }
  if (!changed.length && !removed.length) return;
  if (currentTab === 'files') renderFiles();
  const n = changed.length + removed.length;
  flashStatus(`Updated from the folder: ${n} change${n === 1 ? '' : 's'}`);
  for (const p of changed) await reloadEditors(p);
  for (const p of removed) editorsLostFile(p);
}

// An editor showing a file that changed in the folder: reloaded if it has no unsaved edits,
// otherwise the user chooses.
async function reloadAsked(path) {
  return !!(await askWhenFree({
    title: 'File changed in the folder', message: `${path} was changed outside the IDE. Reload it and lose your unsaved edits?`,
    okText: 'Reload', cancelText: 'Keep My Edits', danger: true,
  }));
}
// cm: an editor or a document
function setKeepingCursor(cm, text) { const c = cm.getCursor(); cm.setValue(text); cm.setCursor(c); }

async function reloadEditors(p) {
  const node = exactNode(p);
  if (!node || node.type !== vfs.FILE) return;
  const text = bytesToText(node.data);
  for (const t of tabs) {
    if (t.path !== p || text === t.saved) continue;
    if (!tabDirty(t) || await reloadAsked(p)) setKeepingCursor(t.doc, text);
    t.saved = text;
    labelTab(t);
  }
  saveTabs();
  if (rec && rec.path === p && (!rec.dirty || await reloadAsked(p))) {
    rec.data = new Uint8Array(node.data.slice(0));
    rec.length = node.data.byteLength;
    setRecordDirty(false);
    showRecord(Math.max(0, Math.min(rec.index, recCount() - 1)));
  }
  updateTitle();
}

// Editors showing a file deleted in the folder stay open, now unsaved: Save writes it again.
function editorsLostFile(p) {
  let any = false;
  for (const t of tabs) if (under(t.path, p)) { t.saved = ''; any = true; labelTab(t); }
  if (any) { updateTitle(); saveTabs(); }
  if (rec && under(rec.path, p)) { setRecordDirty(true); any = true; }
  if (any) flashStatus(`${p} was deleted in the folder: Save to keep it`);
}

// A remembered folder can be moved, renamed or deleted after it was chosen: its handle stays,
// but reading it fails with NotFoundError. (Other errors are left to the caller's reading.)
async function folderExists(handle) {
  try { for await (const _ of handle.keys()) break; return true; }
  catch (e) { return e.name !== 'NotFoundError'; }
}
// Takes a folder that no longer exists out of the drop-down (and the saved state), and says so
async function forgetMissingFolder(handle) {
  if (folder === handle) folder = null;
  dbPut(null, DB_FOLDER).catch((e) => console.warn('Could not forget the folder', e));
  updateBackendUI();
  await alertBox('Folder not found', `The folder "${handle.name}" no longer exists on your computer: it may have been moved, renamed or deleted. It has been removed from the list. Choose "Local folder…" to pick a folder again.`);
}

// At startup: the folder used last time, if the browser still allows it (Chrome may ask again).
async function restoreFolder() {
  if (backend !== 'local') return;
  try { folder = await dbGet(DB_FOLDER); } catch { folder = null; }
  let ok = false;
  let missing = false;
  if (folder) {
    try {
      ok = await folderPermission(folder, false) ||
        (await confirmBox('Local folder', `Open the folder "${folder.name}" again? Your browser will ask for permission.`, 'Open Folder')) &&
        await folderPermission(folder, true);
    } catch (e) { ok = false; if (e.name === 'NotFoundError') missing = true; }
    if (ok && !(await folderExists(folder))) { ok = false; missing = true; }
  }
  if (!ok) { backend = 'idb'; store.set('fsBackend', 'idb'); }
  if (missing) await forgetMissingFolder(folder);
}

// ---------------------------------------------------------------- keyword capitals
// As in the QB64 IDE, keywords are written in capitals: a word as soon as it is finished (by a
// space, bracket, operator, colon or new line), the rest of a line when the cursor leaves it,
// and pasted text. Strings, comments, DATA items and $IF JAVASCRIPT blocks are left alone, and
// so are names joined by a dot (r.name, EDX.Main.Menu, Dom.Create).
const kwWords = (s) => new Set(s.trim().split(/\s+/));
const QB64_WORDS = // QB64 keywords, with or without a $ suffix (_TRIM$, _LIMIT)
  '_ACOS _ACOSH _ALPHA _ALPHA32 _ANDALSO _ARCCOT _ARCCSC _ARCSEC _ASIN _ASINH _ATAN2 _ATANH _AUTODISPLAY ' +
  '_BACKGROUNDCOLOR _BIT _BLEND _BLUE _BLUE32 _BYTE _CAPSLOCK _CEIL _CLEARCOLOR _CLIPBOARD _CLIPBOARDIMAGE ' +
  '_COMMANDCOUNT _CONSOLE _CONTINUE _CONTROLCHR _COPYIMAGE _COSH _COT _COTH _CSC _CSCH _CWD _D2G _D2R _DEFAULTCOLOR ' +
  '_DEFINE _DEFLATE _DELAY _DESKTOPHEIGHT _DESKTOPWIDTH _DEST _DIR _DIREXISTS _DISPLAY _DONTBLEND _ECHO ' +
  '_ENVIRONCOUNT _ERRORLINE _ERRORMESSAGE _EXPLICIT _EXPLICITARRAY _FILEEXISTS _FILLBACKGROUND _FLOAT _FONT ' +
  '_FONTHEIGHT _FONTWIDTH _FREEFONT _FREEIMAGE _FULLSCREEN _G2D _G2R _GREEN _GREEN32 _HEIGHT _HYPOT _ICON ' +
  '_INFLATE _INSTRREV _INTEGER64 _KEEPBACKGROUND _KEYCLEAR _KEYDOWN _KEYHIT _LIMIT _LOADFONT _LOADIMAGE _LOGERROR _LOGINFO _LOGTRACE _LOGWARN ' +
  '_MAPUNICODE _MEM _MOUSEBUTTON _MOUSEHIDE _MOUSEINPUT _MOUSESHOW _MOUSEWHEEL _MOUSEX _MOUSEY _NEGATE ' +
  '_NEWIMAGE _NUMLOCK _OFF _OFFSET _ONLYBACKGROUND _ORELSE _OS _PALETTECOLOR _PI _PRESERVE _PRINTMODE ' +
  '_PRINTSTRING _PRINTWIDTH _PUTIMAGE _R2D _R2G _READBIT _RED _RED32 _RESETBIT _RESIZE _RESIZEHEIGHT ' +
  '_RESIZEWIDTH _RGB _RGB32 _RGBA _RGBA32 _ROUND _SCREENEXISTS _SCREENIMAGE _SCREENMOVE _SCREENX _SCREENY ' +
  '_SCROLLLOCK _SEC _SECH _SETALPHA _SETBIT _SHL _SHR _SINH _SMOOTH _SNDCLOSE _SNDLOOP _SNDOPEN _SNDPAUSE ' +
  '_SNDPLAY _SNDPLAYCOPY _SNDPLAYING _SNDSTOP _SNDVOL _SOURCE _SQUAREPIXELS _STARTDIR _STRCMP _STRETCH ' +
  '_STRICMP _TANH _TITLE _TOGGLEBIT _TRIM _UNSIGNED _WIDTH';
const KW_PLAIN = kwWords( // keywords written without a suffix
  'ABS ABSOLUTE ACCESS ALIAS AND ANDALSO ANY APPEND AS ASC ATN BASE BEEP BINARY BLOAD BSAVE BYVAL CALL CASE ' +
  'CDBL CDECL CHAIN CHDIR CINT CIRCLE CLEAR CLNG CLOSE CLS COLOR COM COMMON CONST COS CSNG CSRLIN CVD CVDMBF ' +
  'CVI CVL CVS CVSMBF DATA DECLARE DEF DEFDBL DEFINT DEFLNG DEFSNG DEFSTR DIM DO DOUBLE DRAW ELSE ELSEIF END ' +
  'ENDIF ENVIRON EOF EQV ERASE ERDEV ERL ERR ERROR EXIT EXP FIELD FILEATTR FILES FIX FOR FRE FREEFILE ' +
  'FUNCTION GET GOSUB GOTO IF IMP INP INPUT INSTR INT INTEGER INTERRUPT IOCTL IS KEY KILL LBOUND LEN LET ' +
  'LINE LOC LOCATE LOCK LOF LOG LONG LOOP LPOS LPRINT LSET MKDIR MOD NAME NEXT NOT OFF ON OPEN OPTION OR ' +
  'ORELSE OUT OUTPUT PAINT PALETTE PCOPY PEEK PEN PLAY PMAP POINT POKE POS PRESET PRINT PSET PUT RANDOM ' +
  'RANDOMIZE READ REDIM REM RESET RESTORE RESUME RETURN RMDIR RND RSET RUN SADD SCREEN SEEK SEG SELECT ' +
  'SETMEM SGN SHARED SHELL SIN SINGLE SLEEP SOUND SPC SQR STATIC STEP STICK STOP STRIG STRING SUB SWAP ' +
  'SYSTEM TAB TAN THEN TIMER TO TROFF TRON TYPE UBOUND UNLOCK UNTIL USING VAL VARPTR VARSEG VIEW WAIT WEND ' +
  'WHILE WIDTH WINDOW WRITE XOR ' +
  'EXPORT FROM IMPORT ' + // QBJS modules
  '$CHECKING $CONSOLE $DYNAMIC $ELSE $ELSEIF $END $ENDIF $IF $INCLUDE $INCLUDEONCE $LET $NOPREFIX $RESIZE $SCREENHIDE ' +
  '$SCREENSHOW $STATIC ' + QB64_WORDS);
const KW_DOLLAR = kwWords( // keywords written with a $ suffix (LEFT$), given without it
  'CHR COMMAND DATE ENVIRON ERDEV HEX INKEY INPUT IOCTL LCASE LEFT LTRIM MID MKD MKDMBF MKI MKL MKS MKSMBF ' +
  'OCT RIGHT RTRIM SPACE STR STRING TIME UCASE VARPTR ' + QB64_WORDS);

// Returns the line with its keywords in capitals. The word around column keepAt (being typed) is
// left as it is.
function capitalizeLine(text, keepAt = -1) {
  let out = '', i = 0;
  const n = text.length;
  while (i < n) {
    const c = text[i];
    if (c === '"') {                                        // string
      const j = text.indexOf('"', i + 1) < 0 ? n : text.indexOf('"', i + 1) + 1;
      out += text.slice(i, j); i = j; continue;
    }
    if (c === "'") { out += text.slice(i); break; }         // comment
    if (/[A-Za-z_$]/.test(c) && !/[A-Za-z0-9_.&$%!#]/.test(text[i - 1] || '')) {
      let j = i + 1;
      while (j < n && /[A-Za-z0-9_]/.test(text[j])) j++;
      const word = text.slice(i, j), up = word.toUpperCase(), next = text[j] || '';
      const dotted = next === '.' && /[A-Za-z_]/.test(text[j + 1] || '');
      // a type suffix makes it a variable (name%), but PRINT#1 is a keyword
      const known = !dotted && (next === '$' ? KW_DOLLAR.has(up) : !/[%&!]/.test(next) && KW_PLAIN.has(up));
      out += known && !(keepAt > i && keepAt <= j) ? up : word;
      i = j;
      if (known && (up === 'REM' || up === 'DATA')) { out += text.slice(i); break; } // the rest is text
      continue;
    }
    out += c; i++;
  }
  return out;
}

// Is line n inside a $IF JAVASCRIPT ... $END IF block (native JavaScript)?
function inJavaScriptBlock(cm, n) {
  let inJs = false;
  for (let l = 0; l < n; l++) {
    const t = cm.getLine(l);
    if (/^\s*\$IF\s+JAVASCRIPT\b/i.test(t)) inJs = true;
    else if (/^\s*\$END\s*IF\b/i.test(t)) inJs = false;
  }
  return inJs;
}

let capKeywords = store.get('capKeywords', true);
let capBusy = false;
let capPending = null; // { doc, line handle } of the line being typed on, capitalized when the cursor leaves it

function capitalizeEditorLine(cm, n, keepAt = -1) {
  const text = cm.getLine(n);
  if (text == null || (inJavaScriptBlock(cm, n) && !/^\s*\$END\s*IF\b/i.test(text))) return;
  const out = capitalizeLine(text, keepAt);
  if (out === text) return;
  // replace only the words that change (same length), so the cursor and selection stay put
  capBusy = true;
  cm.operation(() => {
    for (let i = 0; i < text.length; i++) {
      if (text[i] === out[i]) continue;
      let j = i;
      while (j < text.length && text[j] !== out[j]) j++;
      cm.replaceRange(out.slice(i, j), { line: n, ch: i }, { line: n, ch: j }, '+input');
      i = j;
    }
  });
  capBusy = false;
}

// Used by the editor, for BASIC files only
function attachKeywordCaps(ed) {
ed.on('changes', (cm, changes) => {
  if (!capKeywords || capBusy || cm.getOption('mode') !== 'qbjs') return;
  const cur = cm.getCursor();
  for (const ch of changes) {
    if (!ch.origin || ch.origin === 'setValue' || ch.origin === 'undo' || ch.origin === 'redo') continue;
    const first = ch.from.line, last = first + ch.text.length - 1, typed = ch.text.join('\n');
    if (ch.origin === '+input' && /^[A-Za-z0-9_]*$/.test(typed)) {
      capPending = { doc: cm.getDoc(), line: cm.getLineHandle(cur.line) }; // still typing a word
    }
    else if (ch.origin === '+input' || ch.origin === 'paste' || ch.origin === 'drop' || ch.origin === '+delete') {
      const typing = ch.origin === '+input';
      for (let l = first; l <= last && l < cm.lineCount(); l++) capitalizeEditorLine(cm, l, typing && l === cur.line ? cur.ch : -1);
      if (ch.origin === '+delete' || cur.line >= first && cur.line <= last) capPending = { doc: cm.getDoc(), line: cm.getLineHandle(cur.line) };
    }
  }
});
ed.on('cursorActivity', (cm) => {
  if (!capKeywords || !capPending) return;
  if (capPending.doc !== cm.getDoc()) { capPending = null; return; } // another file is now in the editor
  const n = cm.getLineNumber(capPending.line);
  if (n === null) { capPending = null; return; }            // the line was deleted
  if (n !== cm.getCursor().line) { capPending = null; capitalizeEditorLine(cm, n); }
});
}
attachKeywordCaps(editor);

// ---------------------------------------------------------------- display settings
function applyHue(h) { document.documentElement.style.setProperty('--crt-h', h); }
function applyScan(on) { document.body.classList.toggle('crt-scanlines', on); }
const hue = String(store.get('hue', '190'));
$('hue-select').value = hue; applyHue(hue);
$('hue-select').addEventListener('change', (e) => { applyHue(e.target.value); store.set('hue', e.target.value); });
const scan = store.get('scanlines', true);
$('scan-toggle').checked = scan; applyScan(scan);
$('scan-toggle').addEventListener('change', (e) => { applyScan(e.target.checked); store.set('scanlines', e.target.checked); });
$('caps-toggle').checked = capKeywords;
$('caps-toggle').addEventListener('change', (e) => { capKeywords = e.target.checked; capPending = null; store.set('capKeywords', capKeywords); });

// ---------------------------------------------------------------- startup
(async () => {
  await restoreFolder();
  try { await loadVFS(); }
  catch (e) { // the folder can't be read: use the browser's files
    await alertBox('Local folder', e.message);
    backend = 'idb';
    await loadVFS();
  }
  startWatching();
  if (!folder && canUseFolders) folder = await dbGet(DB_FOLDER).catch(() => null) || null;
  updateBackendUI();
  restoreTabs();
  scanTasks();
  showTab('files'); // the Files tab is the one shown first
  updateRunState(true);
})();
})();
