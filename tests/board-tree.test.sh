#!/usr/bin/env bash
# 卡片細節頁的 session 摘要與樹（specs/board-pages「session 樹」）的純函式部分。
# 函式寫在網頁的 inline script 裡，這裡用 node 把它們從 index.html 切出來直接執行，DOM 接線手動驗。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
command -v node >/dev/null || fail "需要 node 才能跑 session 樹測試"

node - "$OPSX_ROOT/herdr-board/web/index.html" <<'JS' || fail "session 樹"
const fs = require('node:fs');
const assert = require('node:assert');
const html = fs.readFileSync(process.argv[2], 'utf8');
const START = '/* session 樹 start */', END = '/* session 樹 end */';
const s = html.indexOf(START), e = html.indexOf(END);
if (s < 0) throw new Error(`index.html 找不到標記 ${START}`);
if (e < s) throw new Error(`index.html 找不到 ${START} 之後的標記 ${END}`);
const esc = x => String(x == null ? '' : x).replace(/[&<>"]/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;'}[c]));
const GRANT_OF = {'這次': 'this', '這張卡': 'card', '這個 repo 永遠': 'repo'};
const {sessionLine, cardFeatureLine, treeRows, answerBody, sessionOf, treeSection} =
  new Function('esc', 'GRANT_OF', 'pendSession', 'live', html.slice(s, e) + ';return {sessionLine, cardFeatureLine, treeRows, answerBody, sessionOf, treeSection};')(
    esc, GRANT_OF, x => x, {pending: []});

// 整段 inline script 要能編譯：DOM 接線不在這裡跑，至少不能有語法錯
new Function(html.slice(html.indexOf('<script>') + 8, html.lastIndexOf('</script>')));

const sub = (slug, more) => ({slug, status: 'pending', stage: 'apply', worker: null, open_gates: [], waiting: null, ...more});
const SESSION = {
  repo: 'r', feature: 'fb', section: '進行中', main_done: 1, main_total: 2, sub_done: 5, sub_total: 7,
  current: {slug: 'bt', stage: 'review'},
  mains: [{
    slug: 'bt', pr_status: 'in-progress', stage: 'apply', section: '進行中',
    dispatch: {pane: 'w1:p2', herdr_name: 'fb'}, agent_status: 'working', open_gates: [], waiting: null,
    subs: [
      sub('ct', {worker: 'subagent-1'}),
      sub('as', {stage: 'propose', open_gates: [{id: 'g1', opened_at: null}],
                 waiting: {type: '等待決定', gate_id: 'g1', question: '要不要 X', options: ['第一項', '第二項']}}),
    ],
  }],
};

// Scenario session 摘要的文字
assert.strictEqual(sessionLine(SESSION), 'fb · 主 change 1/2 · 子 change 5/7 · bt review', 'session 一行的文字');
assert.ok(sessionLine({...SESSION, current: null}).endsWith('已合併'), '全部合併：結尾是已合併');
assert.strictEqual(sessionLine({...SESSION, current: {slug: 'bt', stage: null}}),
  'fb · 主 change 1/2 · 子 change 5/7 · bt', '目前站沒有 stage 就只寫 slug');

// Scenario 卡片行開頭的文字（card-feature-line specs/board-plugin）：預期字串跟 herdr-board/tests/test_tui.py 的 test_card_line_starts_with_slug_ends_with_feature 的行尾摘要同一組
const feat = (feature, md, mt, sd, st, current) => ({feature: {feature, main_done: md, main_total: mt, sub_done: sd, sub_total: st, current}});
const text = h => h.replace(/<[^>]*>/g, '').replace(/&amp;/g, '&');
for (const [c, want] of [
  [feat('fb', 1, 2, 1, 3, {slug: 'pb', stage: 'apply'}), 'fb · 主 change 1/2 · 子 change 1/3 · pb apply'],
  [feat('lone', 0, 1, 0, 0, {slug: 'lone', stage: 'grill'}), 'lone · 主 change 0/1 · 子 change 0/0 · lone grill'],
  [feat('ff', 1, 1, 0, 0, null), 'ff · 主 change 1/1 · 子 change 0/0 · 已合併'],
  [feat('fb', 1, 2, 1, 3, {slug: 'pb', stage: null}), 'fb · 主 change 1/2 · 子 change 1/3 · pb'],
  [{feature: {...feat('gone', 1, 1, 0, 0, null).feature, standalone: true}}, 'gone · 主 change 1/1 · 子 change 0/0 · 已封存'],
  [{feature: {...feat('ff', 1, 1, 0, 0, null).feature, standalone: false}}, 'ff · 主 change 1/1 · 子 change 0/0 · 已合併'],
]) assert.strictEqual(text(cardFeatureLine(c)), want, '卡片行開頭的 feature 摘要');
assert.strictEqual(text(cardFeatureLine(feat('a<b', 0, 1, 0, 0, null))), 'a<b · 主 change 0/1 · 子 change 0/0 · 已合併'.replace('<', '&lt;'), 'feature 名照樣跳脫');
// 每一欄的卡都以 feature 摘要開頭，在精靈與標題那排之前
for (const r of ['rowAttn', 'rowRunning', 'rowReady', 'rowDone', 'rowInbox']) {
  const rs = html.indexOf(`function ${r}(`), body = html.slice(rs, html.indexOf('\n}', rs));
  assert.ok(/aria-selected="\$\{[^}]*\}">\n\s*\$\{cardFeatureLine\(c\)\}<div class="c-top">/.test(body), `${r} 的卡以 cardFeatureLine 開頭：${body.slice(0, 400)}`);
}

// 卡的 session 是 <repo>/<feature>：細節頁找它的 session 畫樹（D6：樹從首頁搬到卡片細節頁）
const main = {repo: 'r', slug: 'bt', section: '進行中', session: 'r/fb'};
assert.strictEqual(sessionOf(main, [SESSION]), SESSION, '帶 session 的卡找到自己的 session');
assert.strictEqual(sessionOf({repo: 'r', slug: 'solo'}, [SESSION]), null, '沒有 session 的卡');
// Scenario 沒有 session 不畫樹
assert.strictEqual(treeSection({repo: 'r', slug: 'solo', section: '進行中'}, [SESSION]), '', '沒有 session 不畫摘要與樹');
assert.strictEqual(treeSection({...main, session: 'r/other'}, [SESSION]), '', 'session 不在 collect 裡也不畫');
const tree = treeSection(main, [SESSION]);
assert.ok(tree.includes('fb · 主 change 1/2 · 子 change 5/7 · bt review'), '樹上方是 session 摘要：' + tree);
const lines = [...tree.matchAll(/<div class="tree( sub)?[^"]*"><span class="slug">([^<]*)<\/span><span class="t">([^<]*)<\/span>/g)].map(m => [m[2], m[3]]);
assert.deepStrictEqual(lines, [['bt', 'fb working · apply'], ['ct', 'subagent-1 · apply'], ['as', '— · propose · g1 要不要 X']], '畫出的樹依序三行：' + tree);
// Scenario 從樹上回子 change 的 gate：as 那行的選項按鈕帶主 change、子 change、gate 與選項文字，接線把 dataset 交給 answerBody
const btn = /<button[^>]*data-act="tree-answer"[^>]*>第一項<\/button>/.exec(tree);
assert.ok(btn, '有 waiting 的子 change 行畫回答選項：' + tree);
for (const attr of ['data-main="bt"', 'data-sub="as"', 'data-gate="g1"', 'data-text="第一項"']) assert.ok(btn[0].includes(attr), `按鈕帶 ${attr}：${btn[0]}`);
assert.ok(html.includes("if(a==='tree-answer'){const s=c&&sessionOf(c,data.sessions);if(s)answerTree(s,btn.dataset);return;}"), 'tree-answer 接到 answerTree');
assert.ok(html.includes('${treeSection(c,data.sessions)}'), '細節頁畫 session 樹');

// 樹的行
const rows = treeRows(SESSION);
assert.deepStrictEqual(rows.map(r => [r.main, r.sub, r.text]), [
  ['bt', null, 'fb working · apply'],
  ['bt', 'ct', 'subagent-1 · apply'],
  ['bt', 'as', '— · propose · g1 要不要 X'],
], '樹依序三行');
assert.strictEqual(rows[2].waiting.gate_id, 'g1', '有 waiting 的行帶著 waiting，畫回答選項');
// 子 change 列：hold 有值印 hold、不印 gate；hold 是 null 照印 gate（sub-coordinator-gates-todo specs/board-web）
const r3 = {type: '等待決定', gate_id: 'r3', question: '跑 ring3', options: []};
const withHold = h => ({...SESSION, mains: [{...SESSION.mains[0], subs: [sub('as', {open_gates: [{id: 'r3', opened_at: null}], waiting: r3, hold: h})]}]});
const held = treeRows(withHold('程式在跑'))[1].text;
assert.ok(held.includes('程式在跑') && !held.includes('跑 ring3'), '子 change 列有 hold 時印 hold：' + held);
assert.ok(treeRows(withHold(null))[1].text.includes('r3 跑 ring3'), '子 change 列沒有 hold 時印 gate');
// 有 hold 的列不畫回答按鈕：代跑中按下會先把題關掉，ring3 結果落空（design D6）
const r3opts = {...r3, options: ['跑完了', '不跑']};
const holdTree = h => treeSection(main, [{...SESSION, mains: [{...SESSION.mains[0], subs: [sub('as', {open_gates: [{id: 'r3', opened_at: null}], waiting: r3opts, hold: h})]}]}]);
assert.ok(!holdTree('程式在跑').includes('data-gate="r3"'), '有 hold 的子 change 列不畫回答按鈕');
assert.ok(holdTree(null).includes('data-gate="r3"'), '沒有 hold 的子 change 列照常畫回答按鈕');
const noDispatch = {...SESSION, mains: [{...SESSION.mains[0], dispatch: null, agent_status: null, subs: []}]};
assert.strictEqual(treeRows(noDispatch)[0].text, '— · apply', '主 change 沒派出寫 —');
const unnamed = {...SESSION, mains: [{...SESSION.mains[0], dispatch: {pane: 'w1:p2'}, subs: []}]};
assert.strictEqual(treeRows(unnamed)[0].text, 'bt working · apply', 'dispatch 沒有 herdr_name 用主 change slug');

// 從樹上回子 change 的 gate；主 change 不帶 sub
assert.deepStrictEqual(answerBody('bt', 'as', 'g1', '第一項'), {slug: 'bt', sub: 'as', gate: 'g1', text: '第一項'});
assert.deepStrictEqual(answerBody('bt', null, 'G2', '好'), {slug: 'bt', gate: 'G2', text: '好'});
JS
