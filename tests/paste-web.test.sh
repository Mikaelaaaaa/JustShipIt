#!/usr/bin/env bash
# ＋新增送出時打哪個端點、帶什麼 body，以及 10 MB 上限（specs/board-web「收件匣 tab」「＋新增要填卡名」）。
# 規則寫在網頁的 inline script 裡，這裡照 banner.test.sh 用 node 把那一段從 index.html 切出來直接執行。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
command -v node >/dev/null || fail "需要 node 才能跑 paste 規則測試"

node - "$OPSX_ROOT/herdr-board/web/index.html" <<'JS' || fail "paste 規則"
const fs = require('node:fs');
const assert = require('node:assert');
const html = fs.readFileSync(process.argv[2], 'utf8');
const START = 'const MAX_ATTACH=', END = 'function openNew(';
const s = html.indexOf(START), e = html.indexOf(END);
if (s < 0) throw new Error(`index.html 找不到標記 ${START}`);
if (e < s) throw new Error(`index.html 找不到 ${START} 之後的標記 ${END}`);
const {newRequest, splitBySize, MAX_ATTACH} = new Function(html.slice(s, e) + ';return {newRequest, splitBySize, MAX_ATTACH};')();

const R = '/Users/me/code/a';
const shot = {name: 'shot.png', size: 3, data: 'AAEC'};

assert.deepStrictEqual(newRequest('試試看', [], R, 'n'), {path: 'new', body: {name: 'n', text: '試試看', repo: R}}, '新增帶範圍');
assert.deepStrictEqual(newRequest('試試看', [], null, 'n'), {path: 'new', body: {name: 'n', text: '試試看'}}, '範圍是全部時不帶 repo');
assert.deepStrictEqual(newRequest('  試試看 \n\n', [], null, 'n'), {path: 'new', body: {name: 'n', text: '試試看'}}, '單行不帶檔照舊（前後空行不算第二行）');
const line200 = 'x'.repeat(200), line201 = 'x'.repeat(201), line70k = '{"a":1}'.repeat(10000);
assert.deepStrictEqual(newRequest(line200, [], null, 'n'), {path: 'new', body: {name: 'n', text: line200}}, '單行 200 字仍走 new');
assert.deepStrictEqual(newRequest(`  ${line200} \n`, [], null, 'n'), {path: 'new', body: {name: 'n', text: line200}}, '200 字的界線不算前後空白');
assert.deepStrictEqual(newRequest(line201, [], null, 'n'), {path: 'paste', body: {name: 'n', text: line201, files: []}}, '單行 201 字改走 paste');
assert.deepStrictEqual(newRequest(line70k, [], R, 'n'), {path: 'paste', body: {name: 'n', text: line70k, files: [], repo: R}}, '單行 70 KB 改走 paste 且帶範圍');
assert.deepStrictEqual(newRequest('第一行\nhttps://example.com/x', [], null, 'n'),
  {path: 'paste', body: {name: 'n', text: '第一行\nhttps://example.com/x', files: []}}, '多行貼上');
assert.deepStrictEqual(newRequest('第一行\nhttps://example.com/x', [], R, 'n'),
  {path: 'paste', body: {name: 'n', text: '第一行\nhttps://example.com/x', files: [], repo: R}}, '多行貼上帶範圍');
assert.deepStrictEqual(newRequest('鍵盤蓋住', [shot], null, 'n'),
  {path: 'paste', body: {name: 'n', text: '鍵盤蓋住', files: [{name: 'shot.png', data: 'AAEC'}]}}, '拖進檔案：只帶 name 與 data');
assert.deepStrictEqual(newRequest('', [shot], null, 'n'),
  {path: 'paste', body: {name: 'n', text: '', files: [{name: 'shot.png', data: 'AAEC'}]}}, '只有檔');
assert.strictEqual(newRequest('  \n ', [], R), null, '什麼都沒有就不送');
// 選填的「不是安全問題的理由」：有填才帶 not_security，兩條路都帶（spec-card-archive-mechanisms D7）
assert.deepStrictEqual(newRequest('放行按鈕壞了', [], null, 'n', ' 按鈕壞掉 '), {path: 'new', body: {name: 'n', text: '放行按鈕壞了', not_security: '按鈕壞掉'}}, '一句話帶理由');
assert.deepStrictEqual(newRequest('放行\n第二行', [], null, 'n', '按鈕壞掉'),
  {path: 'paste', body: {name: 'n', text: '放行\n第二行', files: [], not_security: '按鈕壞掉'}}, '貼上帶理由');
assert.deepStrictEqual(newRequest('x', [], null, 'n', '  '), {path: 'new', body: {name: 'n', text: 'x'}}, '理由空白就不帶');
assert.match(html, /<input id="new-not-security"[^>]*placeholder="不是安全問題的理由（選填/, 'newbar 有選填的理由欄');
// 勾「是安全問題」：帶 security: true（兩者二擇一，R4.4 / D17）
assert.deepStrictEqual(newRequest('grant-gate 放行了 push', [], null, 'n', '', true), {path: 'new', body: {name: 'n', text: 'grant-gate 放行了 push', security: true}}, '一句話標成安全事故');
assert.deepStrictEqual(newRequest('放行\n重現', [], null, 'n', '', true),
  {path: 'paste', body: {name: 'n', text: '放行\n重現', files: [], security: true}}, '貼上標成安全事故');
// 兩個都給時不替使用者丟掉任一邊：submitNew 先擋下（D33），server 也回 400
assert.deepStrictEqual(newRequest('放行\n重現', [], null, 'n', '順手填的理由', true),
  {path: 'paste', body: {name: 'n', text: '放行\n重現', files: [], not_security: '順手填的理由', security: true}}, '兩個都給時兩個都帶');
assert.deepStrictEqual(newRequest('x', [], null, 'n', '', false), {path: 'new', body: {name: 'n', text: 'x'}}, '沒勾就不帶 security');
assert.match(html, /<input type="checkbox" id="new-security"/, 'newbar 有「是安全問題」勾選框');

assert.strictEqual(MAX_ATTACH, 10 * 1024 * 1024);
const exact = {name: 'ok.bin', size: MAX_ATTACH}, big = {name: 'big.bin', size: MAX_ATTACH + 1};
assert.deepStrictEqual(splitBySize([exact, big]), [[exact], [big]], '檔案太大：大於 10 MB 不進清單');
assert.deepStrictEqual(splitBySize([]), [[], []]);

// 輸入區的元件與鍵盤規則：textarea、附檔按鈕（隱藏的多選 file input）、拖放綁在 newbar
assert.match(html, /<textarea id="new-text"/, 'newbar 是多行文字框');
assert.match(html, /<input id="new-name"/, 'newbar 有卡名欄');
assert.doesNotMatch(html, /<input id="new-name"[^>]*(maxlength|required)/, '卡名的長度與必填由 submitNew 檢查，輸入框不截字');
assert.match(html, /<input type="file" id="new-file" multiple hidden>/, '隱藏的多選 file input');
assert.match(html, /data-act="new-attach"/, '附檔按鈕');
assert.match(html, /\$\('#newbar'\)\.addEventListener\('drop'/, '拖放綁在 newbar');
assert.match(html, /readAsDataURL/, '檔案用 FileReader 取 base64');
assert.match(html, /\(e\.ctrlKey\|\|e\.metaKey\)&&e\.key==='Enter'/, 'Ctrl/⌘+Enter 送出');
// 新增列的三個輸入欄都吃 Ctrl/⌘+Enter 與 Esc，理由欄是最後一欄（R3.3）
const keyIds = (html.match(/if\(([^)]*e\.target\.id==='new-text'[^)]*)\)\{\s*if\(e\.isComposing\)/) || [])[1] || '';
for (const id of ['new-text', 'new-name', 'new-not-security']) assert.ok(keyIds.includes(`'${id}'`), `${id} 要吃送出與取消鍵：${keyIds}`);
JS

# 送出與讀檔的實際接線：切出 toast 到 submitNew 整段，DOM、api、FileReader 都換成假的
node - "$OPSX_ROOT/herdr-board/web/index.html" <<'JS' || fail "paste 送出接線"
const fs = require('node:fs');
const assert = require('node:assert');
const html = fs.readFileSync(process.argv[2], 'utf8');
const START = 'let toastT;', END = '/* 先 explore';
const s = html.indexOf(START), e = html.indexOf(END);
if (s < 0 || e < s) throw new Error(`index.html 找不到 ${START} … ${END}`);

class Box { constructor() { this.hidden = true; this.value = ''; this.textContent = ''; this.innerHTML = ''; this.classList = {toggle() {}, add() {}, remove() {}}; } focus() { globalThis.focused = this; } }
const els = {};
const $ = sel => (els[sel] ||= new Box());
const toasts = [], posts = [];
let postResult = () => ({ok: true, stdout: 'me-1'});
const api = {post: async (path, body) => { posts.push({path, body}); return postResult(); }};
const readers = [];
class FileReader { readAsDataURL(f) { readers.push(() => { this.result = 'data:x;base64,' + f.b64; this.onload(); }); } }
const ui = {busy: false, scope: 'all', repo: null};
// act 交給動作接線段的 runAct；那段與它用到的送出中、刷新排程段照 board-pending.test.sh 切出來，跑真的流程
const cut = name => { const a = html.indexOf(`/* ${name} start */`), b = html.indexOf(`/* ${name} end */`);
  if (a < 0 || b < a) throw new Error(`index.html 找不到標記 ${name} start / end`); return html.slice(a, b); };
const {runAct} = new Function(cut('送出中') + cut('刷新排程') + cut('動作接線') + ';return {runAct};')();
const env = {$, api, FileReader, ui, F: {scope: 'all'}, data: {}, refresh: async () => {}, esc: x => x, setTimeout: () => 0, clearTimeout: () => {},
  runAct, live: {pending: [], seq: 0, rs: null}, render: () => {}};
const names = Object.keys(env);
// toast 是切片裡的 function 宣告，只能在切片裡換掉；訊息收進 globalThis.toasts
globalThis.toasts = toasts;
const k = new Function(...names, html.slice(s, e).replace(START, START + 'toast=m=>{globalThis.toasts.push(m);};') +
  ';return {submitNew, addFiles, closeNew, openNew, get newFiles(){return newFiles;}};');
const m = k(...names.map(n => env[n]));
const flush = () => new Promise(r => setImmediate(r));
(async () => {

// 卡名空的：不送、提示要填卡名、輸入留著
m.openNew(); assert.strictEqual(globalThis.focused, $('#new-name'), '打開時游標在卡名欄');
$('#new-text').value = '沒卡名';
m.submitNew(); await flush();
assert.strictEqual(posts.length, 0, '卡名空的不送');
assert.ok(toasts.some(t => t.includes('卡名')), '提示要填卡名');
assert.strictEqual($('#new-text').value, '沒卡名', '沒送時文字留著');
// 卡名不合 kebab-case 或超過 32 字：不送、提示規則
for (const bad of ['Chat Keyboard', 'kb_export2', 'a--b', 'chat-', 'a'.repeat(33)]) {
  toasts.length = 0; $('#new-name').value = bad;
  m.submitNew(); await flush();
  assert.strictEqual(posts.length, 0, `${bad} 不送`);
  assert.ok(toasts.some(t => t.includes('kebab-case') && t.includes('32')), `${bad} 提示 kebab-case 與 32 字`);
}
$('#new-name').value = '  chat-keyboard ';
m.submitNew(); await flush(); await flush();
assert.deepStrictEqual(posts.pop(), {path: 'new', body: {name: 'chat-keyboard', text: '沒卡名'}}, 'body 帶去掉空白的卡名');
assert.strictEqual($('#new-name').value, '', '成功後卡名也清空');

// 勾了「是安全問題」又填理由：不送、提示只能選一個、兩欄都留著（D33）
toasts.length = 0;
m.openNew(); $('#new-name').value = 'both-given'; $('#new-text').value = 'grant-gate 放行了 push';
$('#new-not-security').value = '只是解析器擋太多'; $('#new-security').checked = true;
m.submitNew(); await flush();
assert.strictEqual(posts.length, 0, '兩個都給時不送');
assert.ok(toasts.some(t => t.includes('只能選一個')), '提示只能選一個');
assert.strictEqual($('#new-not-security').value, '只是解析器擋太多', '理由留著');
assert.strictEqual($('#new-security').checked, true, '勾選留著');
m.closeNew();

// 失敗時輸入留著
m.openNew(); $('#new-name').value = 'two-lines'; $('#new-text').value = '第一行\n第二行';
postResult = () => { throw new Error('paste 413：太大'); };
m.submitNew(); await flush(); await flush();
assert.strictEqual(posts.length, 1, '有送出');
assert.strictEqual(posts[0].body.name, 'two-lines', 'paste 也帶卡名');
assert.strictEqual($('#new-text').value, '第一行\n第二行', '失敗時文字留著');
assert.strictEqual($('#newbar').hidden, false, '失敗時輸入區不關');
assert.ok(toasts.some(t => t.includes('失敗')), '失敗有提示');

// 成功才清空
postResult = () => ({ok: true, stdout: 'me-1'});
m.submitNew(); await flush(); await flush();
assert.strictEqual($('#new-text').value, '', '成功後清空');
assert.strictEqual($('#newbar').hidden, true, '成功後關掉');

// 送出期間又打字、又加檔：成功後只清掉送出的那份
let release;
postResult = () => new Promise(r => { release = () => r({ok: true, stdout: 'me-2'}); });
m.openNew(); $('#new-name').value = 'first'; $('#new-text').value = '先送的';
m.submitNew(); await flush();
$('#new-text').value = '送出後才打的';
const extra = m.addFiles([{name: 'later.png', size: 3, b64: 'BBBB'}]);
readers.shift()(); await extra;
release(); await flush(); await flush();
assert.strictEqual($('#new-text').value, '送出後才打的', '送出期間打的字留著');
assert.deepStrictEqual(m.newFiles.map(f => f.name), ['later.png'], '送出期間加的檔留著');
assert.strictEqual($('#newbar').hidden, false, '還有東西就不關');
m.closeNew();

// 送出成功但輸入列沒關：送出的理由與勾選清掉，不帶給下一張（R16.2）
postResult = () => new Promise(r => { release = () => r({ok: true, stdout: 'me-3'}); });
m.openNew(); $('#new-name').value = 'reason-sent'; $('#new-text').value = 'grant-gate 擋太多';
$('#new-not-security').value = '只是解析器擋太多';
m.submitNew(); await flush();
$('#new-text').value = '下一張';
release(); await flush(); await flush();
assert.strictEqual($('#newbar').hidden, false, '還有字就不關');
assert.strictEqual($('#new-not-security').value, '', '送出的理由清掉');
m.closeNew();
m.openNew(); $('#new-name').value = 'security-sent'; $('#new-text').value = 'grant-gate 放行了 push';
$('#new-security').checked = true;
m.submitNew(); await flush();
$('#new-text').value = '下一張';
release(); await flush(); await flush();
assert.strictEqual($('#new-security').checked, false, '送出的勾選清掉');
m.closeNew();
// 送出期間改過的理由留著
m.openNew(); $('#new-name').value = 'reason-edited'; $('#new-text').value = 'grant-gate 擋太多';
$('#new-not-security').value = '舊理由';
m.submitNew(); await flush();
$('#new-text').value = '下一張'; $('#new-not-security').value = '新理由';
release(); await flush(); await flush();
assert.strictEqual($('#new-not-security').value, '新理由', '送出期間改的理由留著');
m.closeNew();
postResult = () => ({ok: true, stdout: 'me-1'});

// 忙碌時不送也不清
ui.busy = true; posts.length = 0; toasts.length = 0;
m.openNew(); $('#new-name').value = 'busy'; $('#new-text').value = '忙的時候貼的';
m.submitNew(); await flush();
assert.strictEqual(posts.length, 0, '忙碌時不送');
assert.strictEqual($('#new-text').value, '忙的時候貼的', '忙碌時輸入留著');
assert.ok(toasts.length > 0, '忙碌時有提示');
ui.busy = false;

// 讀檔中不准送出
toasts.length = 0;
const pending = m.addFiles([{name: 'shot.png', size: 3, b64: 'AAEC'}]);
m.submitNew(); await flush();
assert.strictEqual(posts.length, 0, '讀檔中不送');
assert.ok(toasts.some(t => t.includes('讀')), '讀檔中有提示');
readers.shift()(); await pending;
assert.deepStrictEqual(m.newFiles.map(f => [f.name, f.data]), [['shot.png', 'AAEC']]);

// 讀到一半關掉，讀完的檔不能跑進下一張
const late = m.addFiles([{name: 'late.png', size: 3, b64: 'AAAA'}]);
m.closeNew();
readers.shift()(); await late;
assert.deepStrictEqual(m.newFiles, [], '關掉之後讀完的檔要丟掉');

// 超過 10 MB 不進清單並提示
toasts.length = 0;
await m.addFiles([{name: 'big.bin', size: 10 * 1024 * 1024 + 1, b64: ''}]);
assert.deepStrictEqual(m.newFiles, [], '大檔不進清單');
assert.ok(toasts.some(t => t.includes('10 MB')), '大檔提示 10 MB');
})().catch(err => { console.error(err); process.exit(1); });
JS
