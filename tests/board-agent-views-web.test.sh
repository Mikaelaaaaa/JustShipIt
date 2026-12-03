#!/usr/bin/env bash
# 看板的 agent 側欄：全部、Claude、Codex 三個視圖走既有的 agent 篩選；收合側欄不動篩選（specs/board-agent-views「網頁依 agent 切換視圖」）。
# 函式寫在網頁的 inline script 裡，這裡用 node 切出來直接執行；收合與點擊的手感在瀏覽器實測。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
command -v node >/dev/null || fail "需要 node 才能跑 agent 側欄的網頁測試"

node - "$OPSX_ROOT/herdr-board/web/index.html" <<'JS' || fail "agent 側欄"
const fs = require('node:fs');
const assert = require('node:assert');
const html = fs.readFileSync(process.argv[2], 'utf8');
const cut = name => { const s = html.indexOf(`/* ${name} start */`), e = html.indexOf(`/* ${name} end */`);
  if (s < 0 || e < s) throw new Error(`index.html 找不到標記 ${name} start / end`); return html.slice(s, e); };
const fn = name => { const a = html.indexOf(`function ${name}(`); if (a < 0) throw new Error(`index.html 找不到 function ${name}(`); return html.slice(a, html.indexOf('\n}', a) + 2); };
const esc = x => String(x == null ? '' : x).replace(/[&<>"]/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;'}[c]));
const {emptyF, parseF, qs, matchF, facetOf, agentView} = new Function('esc', cut('篩選') + ';return {emptyF, parseF, qs, matchF, facetOf, agentView};')(esc);

// 側欄的三個按鈕與它們代表的 agent 篩選值
const views = [...html.matchAll(/<button type="button" data-agent-view="([^"]*)"[^>]*>([^<]+)<\/button>/g)].map(m => [m[2], m[1]]);
assert.deepStrictEqual(views, [['全部', ''], ['Claude', 'claude'], ['Codex', 'codex']], '側欄依序是全部、Claude、Codex');
const pick = value => agentView(emptyF(), value);

const known = {repos: ['a', 'b'], wss: ['w1', 'w2'], kinds: ['dev'], pcs: []};
const scopes = [];
const card = (repo, slug, agent) => ({repo, slug, title: slug, kind: 'dev', priority: null, dispatch: agent ? {agent} : null, waiting: null, progress_class: null});
const shown = (f, cards) => cards.filter(c => matchF(f, facetOf(c), scopes)).map(c => c.slug);
const roundTrip = f => parseF(qs(f).replace(/^\?/, ''), known);

// Scenario Outline 切換服務商視圖：Claude、Codex 及未指派卡
const mixed = [card('a', 'cl', 'claude'), card('a', 'cx', 'codex'), card('b', 'none', null)];
for (const [view, value, want] of [['全部', '', ['cl', 'cx', 'none']], ['Claude', 'claude', ['cl']], ['Codex', 'codex', ['cx']]]) {
  const f = roundTrip(pick(value));
  assert.deepStrictEqual(shown(f, mixed), want, `${view} 視圖`);
}
assert.strictEqual(qs(pick('')), '', '全部視圖的 hash 不帶 agent');
assert.strictEqual(qs(pick('codex')), '?agent=codex');

// 切視圖只換 agent：目前的 workspace 範圍與搜尋留著，看板只顯示這個 workspace 裡的卡
const inWs = {...emptyF(), scope: 'ws', ws: 'w1', q: 'cx', agent: ['claude', 'codex']};
const toCodex = agentView(inWs, 'codex');
assert.deepStrictEqual([toCodex.scope, toCodex.ws, toCodex.q, toCodex.agent], ['ws', 'w1', 'cx', ['codex']], '切到 Codex 保留 workspace 與搜尋');
assert.strictEqual(qs(toCodex), '?sc=ws%3Aw1&agent=codex&q=cx');
assert.deepStrictEqual(agentView(inWs, '').agent, [], '切到全部清掉 agent 條件');
assert.deepStrictEqual(inWs.agent, ['claude', 'codex'], '不改傳進來的篩選');
const wsScopes = [{workspace: 'w1', repos: ['a']}, {workspace: 'w2', repos: ['b']}];
const twoWs = [card('a', 'cx-a', 'codex'), card('b', 'cx-b', 'codex'), card('a', 'cl-a', 'claude')];
assert.deepStrictEqual(twoWs.filter(c => matchF(roundTrip(toCodex), facetOf(c), wsScopes)).map(c => c.slug), ['cx-a'], 'Codex 視圖只顯示目前 workspace 的 Codex 卡');

// 點側欄按鈕：篩選面板開著就先關，再換視圖寫回 hash；點到側欄以外不處理
const clickCtx = {F: inWs, panelOpen: true, applied: 0};
const agentViewClick = new Function('ctx', 'agentView',
  'let F=ctx.F,panelOpen=ctx.panelOpen;const setPanel=o=>{panelOpen=o;};const applyF=full=>{ctx.applied++;ctx.full=full;};'
  + fn('agentViewClick') + ';return e=>{const r=agentViewClick(e);ctx.F=F;ctx.panelOpen=panelOpen;return r;};')(clickCtx, agentView);
const target = view => ({target: {closest: sel => sel === '[data-agent-view]' && view != null ? {dataset: {agentView: view}} : null}});
assert.strictEqual(agentViewClick(target('codex')), true);
assert.deepStrictEqual([clickCtx.panelOpen, clickCtx.F.agent, clickCtx.F.ws, clickCtx.applied, clickCtx.full], [false, ['codex'], 'w1', 1, true], '點 Codex 關面板、換視圖、整頁重畫');
assert.strictEqual(agentViewClick(target(null)), false, '點到側欄以外交給其他點擊處理');
assert.strictEqual(clickCtx.applied, 1);
assert.ok(/agentViewClick\(e\)\)return;\s*if\(filterClick\(e\)\)return;/.test(html), '全域點擊先走側欄，再走篩選');

// Scenario Codex 視圖沒有符合的卡：只有 Claude 與未指派卡
const noCodex = [card('a', 'cl', 'claude'), card('b', 'none', null)];
assert.deepStrictEqual(shown(roundTrip(pick('codex')), noCodex), [], 'Codex 視圖一張卡都沒有');
assert.ok(fn('pageBoard').includes("'沒有符合篩選的卡'"), '有篩選條件時空欄寫「沒有符合篩選的卡」');

// 側欄按鈕的亮燈跟著 F.agent；既有 URL 帶多個 agent 時三個都不亮
const sidebar = {hidden: true, buttons: views.map(([, v]) => ({dataset: {agentView: v}, attrs: {}, setAttribute(k, x) { this.attrs[k] = x; }}))};
sidebar.querySelectorAll = () => sidebar.buttons;
const renderAgentSidebar = (F) => new Function('$', 'F', fn('renderAgentSidebar') + ';return renderAgentSidebar;')(() => sidebar, F);
const pressed = (F, page) => { renderAgentSidebar(F)(page); return sidebar.buttons.map(b => b.attrs['aria-pressed']); };
assert.deepStrictEqual(pressed(pick(''), 'board'), ['true', 'false', 'false'], '全部亮');
assert.strictEqual(sidebar.hidden, false, '看板頁顯示側欄');
assert.deepStrictEqual(pressed(pick('codex'), 'board'), ['false', 'false', 'true'], 'Codex 亮');
assert.deepStrictEqual(pressed({...emptyF(), agent: ['claude', 'codex']}, 'board'), ['false', 'false', 'false'], '多個 agent 條件時沒有一個側欄選項亮');
pressed(emptyF(), 'log');
assert.strictEqual(sidebar.hidden, true, '看板以外的頁不顯示側欄');

// Scenario 收合側欄保留視圖：收合用原生 details，在 #view 之外，重畫 #view 不碰它，篩選只在 hash 裡
const aside = html.indexOf('<aside id="agent-sidebar"'), asideEnd = html.indexOf('</aside>', aside), view = html.indexOf('<div id="view">');
assert.ok(aside > 0 && asideEnd < view, '側欄在 #view 之前、不在 #view 裡');
assert.ok(html.slice(aside, asideEnd).includes('<details open>'), '側欄用 details 收合，預設展開');
const onToggle = html.slice(html.indexOf("addEventListener('toggle'"), html.indexOf('\n},', html.indexOf("addEventListener('toggle'")));
assert.ok(onToggle.length > 0 && !/\bF\b|applyF/.test(onToggle), '既有的 details 開合 listener 不碰篩選：' + onToggle);
assert.ok(!fn('renderAgentSidebar').includes('.open'), '重畫側欄不動它的開合');
JS
echo ok
