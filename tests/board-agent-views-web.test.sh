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

// 側欄的三個按鈕與它們代表的 agent 篩選值；按鈕裡只有文字，不放精靈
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

// specs/board-tui-fixes「沒記 agent 的卡」：有派工條目、沒記 agent，篩選與圖示都當 Claude
const noAgent = {...card('a', 'blank', null), dispatch: {pane: 'w1:p3'}};
assert.deepStrictEqual(shown(roundTrip(pick('claude')), [noAgent]), ['blank'], 'Claude 視圖列出沒記 agent 的派工卡');
assert.deepStrictEqual(shown(roundTrip(pick('codex')), [noAgent]), [], 'Codex 視圖不列');
assert.deepStrictEqual(shown({...emptyF(), agent: ['none']}, [noAgent]), [], '有派工條目就不算沒派');
const botAgent = new Function(fn('bot').replace(/\n  const col=[\s\S]*$/, '\n  return agent;}') + ';return bot;')();
assert.strictEqual(botAgent(noAgent), 'claude', '圖示也是 Claude');

// Scenario Codex 視圖沒有符合的卡：只有 Claude 與未指派卡
const noCodex = [card('a', 'cl', 'claude'), card('b', 'none', null)];
assert.deepStrictEqual(shown(roundTrip(pick('codex')), noCodex), [], 'Codex 視圖一張卡都沒有');
assert.ok(fn('pageBoard').includes("'沒有符合篩選的卡'"), '有篩選條件時空欄寫「沒有符合篩選的卡」');

// 側欄按鈕的亮燈跟著 F.agent；既有 URL 帶多個 agent 時三個都不亮
const el = () => ({attrs: {}, setAttribute(k, x) { this.attrs[k] = x; }});
const sidebar = {hidden: true, buttons: views.map(([, v]) => ({...el(), dataset: {agentView: v}})), toggle: el(),
  cls: new Set(), classList: {toggle(c, on) { if (on) sidebar.cls.add(c); else sidebar.cls.delete(c); }}};
sidebar.querySelectorAll = sel => sel === '[data-agent-view]' ? sidebar.buttons : [];
sidebar.querySelector = sel => sel === '[data-sidebar-toggle]' ? sidebar.toggle : null;
const renderAgentSidebar = (F, open = true) => new Function('$', 'F', 'sidebarOpen', fn('renderAgentSidebar') + ';return renderAgentSidebar;')(() => sidebar, F, open);
const pressed = (F, page) => { renderAgentSidebar(F)(page); return sidebar.buttons.map(b => b.attrs['aria-pressed']); };
assert.deepStrictEqual(pressed(pick(''), 'board'), ['true', 'false', 'false'], '全部亮');
assert.strictEqual(sidebar.hidden, false, '看板頁顯示側欄');
assert.deepStrictEqual(pressed(pick('codex'), 'board'), ['false', 'false', 'true'], 'Codex 亮');
assert.deepStrictEqual(pressed({...emptyF(), agent: ['claude', 'codex']}, 'board'), ['false', 'false', 'false'], '多個 agent 條件時沒有一個側欄選項亮');
pressed(emptyF(), 'log');
assert.strictEqual(sidebar.hidden, true, '看板以外的頁不顯示側欄');

// 側欄在 #view 之外，重畫 #view 不碰它；收合鈕在側欄頂端，靜態標記是展開
const aside = html.indexOf('<aside id="agent-sidebar"'), asideEnd = html.indexOf('</aside>', aside), view = html.indexOf('<div id="view">');
assert.ok(aside > 0 && asideEnd < view, '側欄在 #view 之前、不在 #view 裡');
const asideHtml = html.slice(aside, asideEnd);
assert.ok(!asideHtml.includes('<details'), '側欄不再用 details 收合');
assert.ok(/<button type="button" class="sb-toggle" data-sidebar-toggle aria-expanded="true"/.test(asideHtml), '側欄頂端有收合鈕，靜態標記是展開：' + asideHtml);
assert.ok(asideHtml.indexOf('data-sidebar-toggle') < asideHtml.indexOf('data-agent-view'), '收合鈕在三個視圖按鈕前面');
const onToggle = html.slice(html.indexOf("addEventListener('toggle'"), html.indexOf('\n},', html.indexOf("addEventListener('toggle'")));
assert.ok(onToggle.length > 0 && !/\bF\b|applyF/.test(onToggle), '既有的 details 開合 listener 不碰篩選：' + onToggle);

// 渲染側欄照開合設收合鈕的 aria-expanded 與收起的 class，亮燈照舊跟著 F.agent
assert.deepStrictEqual((renderAgentSidebar(pick('codex'), false)('board'), [sidebar.toggle.attrs['aria-expanded'], sidebar.cls.has('is-collapsed')]), ['false', true], '收起：aria-expanded=false、加 is-collapsed');
assert.deepStrictEqual(sidebar.buttons.map(b => b.attrs['aria-pressed']), ['false', 'false', 'true'], '收起時 Codex 仍亮');
assert.deepStrictEqual((renderAgentSidebar(pick('codex'), true)('board'), [sidebar.toggle.attrs['aria-expanded'], sidebar.cls.has('is-collapsed')]), ['true', false], '展開：aria-expanded=true、拿掉 is-collapsed');

// 點收合鈕：只翻開合、存起來、重畫側欄；不碰 F、不呼叫 applyF，所以 hash 與卡片都不動；篩選面板開著就關，跟側欄視圖按鈕一樣
const makeToggle = (ctx, save, store) => new Function('ctx', 'saveSidebarOpen', 'lsStore',
  'let F=ctx.F,sidebarOpen=ctx.open,panelOpen=ctx.panelOpen;const setPanel=o=>{panelOpen=o;};const applyF=()=>{ctx.applied++;};'
  + 'const renderAgentSidebar=page=>{ctx.rendered.push([page,sidebarOpen]);};'
  + fn('sidebarToggleClick') + ';return e=>{const r=sidebarToggleClick(e);ctx.F=F;ctx.open=sidebarOpen;ctx.panelOpen=panelOpen;return r;};')(ctx, save, store);
const toggleCtx = {F: inWs, open: true, panelOpen: true, applied: 0, saved: [], rendered: []};
const sidebarToggleClick = makeToggle(toggleCtx, (store, open) => { toggleCtx.saved.push(open); return true; }, () => null);
const hit = on => ({target: {closest: sel => sel === '[data-sidebar-toggle]' && on ? {} : null}});
const before = qs(inWs);
assert.strictEqual(sidebarToggleClick(hit(true)), true);
assert.deepStrictEqual([toggleCtx.open, toggleCtx.saved, toggleCtx.rendered, toggleCtx.applied], [false, [false], [['board', false]], 0], '收起：存 false、重畫側欄、不重畫看板');
assert.strictEqual(toggleCtx.panelOpen, false, '點收合鈕時關掉開著的篩選面板');
assert.strictEqual(toggleCtx.F, inWs, '收起不換篩選');
assert.deepStrictEqual([toggleCtx.F.scope, toggleCtx.F.ws, toggleCtx.F.q, toggleCtx.F.agent], ['ws', 'w1', 'cx', ['claude', 'codex']], 'Scenario 收合不改變篩選');
assert.strictEqual(qs(toggleCtx.F), before, 'Scenario 分享的網址不帶開合：網址跟收起前一樣');
assert.strictEqual(sidebarToggleClick(hit(true)), true);
assert.deepStrictEqual([toggleCtx.open, toggleCtx.saved, toggleCtx.applied], [true, [false, true], 0], '再點展開：存 true');
assert.strictEqual(qs(toggleCtx.F), before, 'Scenario 收合側欄保留視圖：收起再展開後網址仍是原來的視圖');
assert.strictEqual(sidebarToggleClick(hit(false)), false, '點到收合鈕以外交給其他點擊處理');
assert.ok(!/location|hash|\bqs\(/.test(fn('sidebarToggleClick')), '收合不寫網址');
assert.ok(/sidebarToggleClick\(e\)\)return;\s*if\(agentViewClick\(e\)\)return;/.test(html), '全域點擊先走收合鈕，再走側欄視圖');

// Scenario 收起成窄邊：寬螢幕收起時側欄縮成窄邊，藏「Agent」字樣與三個視圖按鈕，只留收合鈕；版面仍左右並排，#view 往左補滿；側欄裡沒有精靈
assert.ok(/<span class="sb-title">Agent<\/span><button type="button" class="sb-toggle" data-sidebar-toggle aria-expanded="true" aria-label="[^"]+"/.test(asideHtml), '頂列是「Agent」字樣，收合鈕貼在右邊邊緣：' + asideHtml);
// 寬窄兩條 media 互補：小數寬度（縮放後的 900.9px）也一定落在其中一邊
assert.ok(!html.includes('min-width:901px'), '寬螢幕不用 min-width:901px，免得 900～901px 之間兩邊都不中');
assert.ok(html.includes('@media (max-width:900px){.board-layout{display:block}'), '窄螢幕是 ≤900px');
const wide = (html.match(/@media \(width>900px\)\{([^\n]*)\}\n/) || [])[1] || '';
assert.ok(wide, '寬螢幕是 >900px，跟窄螢幕互補');
// 收起時是一條細細的白色直條，整條就是展開鈕
assert.ok(wide.includes('.agent-sidebar.is-collapsed{width:12px;padding:0;background:var(--panel)}'), '收起時縮成白色細條：' + wide);
assert.ok(wide.includes('.agent-sidebar.is-collapsed .sb-head,.agent-sidebar.is-collapsed .sb-toggle{width:100%;height:100%;border-radius:0}'), '收起時整條都能按、按鈕沒有圓角：' + wide);
// 側欄是左緣一條，不是卡片：滿高、黏在頂列下、只留右邊分隔線，沒有四邊框、圓角或白底
const rail = (wide.match(/\.agent-sidebar\{([^}]*)\}/) || [])[1] || '';
for (const want of ['position:sticky', 'top:var(--topbar-h,52px)', 'height:calc(100vh - var(--topbar-h,52px))', 'border-right:1px solid var(--line)']) {
  assert.ok(rail.includes(want), `寬螢幕側欄要有 ${want}：` + rail);
}
// 側欄用負 margin 抵掉 main 的上、下、左 padding：上抵掉才貼在頂列下，下抵掉才不會讓短看板多出可捲的空白、捲到底時側欄仍滿到視窗底，左抵掉才貼齊視窗左緣
const mainPad = ((html.match(/\nmain\{[^}]*padding:([^;}]+)/) || [])[1] || '').split(' ');
const railMargin = ((rail.match(/(?:^|;)margin:([^;]+)/) || [])[1] || '').split(' ');
assert.strictEqual(mainPad.length, 4, 'main 的 padding 是上右下左四個值：' + mainPad);
assert.deepStrictEqual(railMargin, [`calc(-1*${mainPad[0]})`, '0', `-${mainPad[2]}`, `calc(-1*${mainPad[3]})`], `側欄 margin 抵掉 main 的上、下、左 padding（main padding：${mainPad.join(' ')}）`);
// #errors 或 #newbar 顯示時，側欄排在它們下面，不往上疊住它們
assert.ok(wide.includes('#errors:not([hidden])~.board-layout .agent-sidebar,#newbar:not([hidden])~.board-layout .agent-sidebar{margin-top:0}'), '錯誤列或新增列顯示時側欄不往上拉：' + wide);
// 收起時側欄會裁掉超出的部分，收合鈕的焦點框要往內畫才看得到
assert.ok(wide.includes('.agent-sidebar.is-collapsed .sb-toggle:focus-visible{outline-offset:-2px}'), '收起時鍵盤聚焦看得到焦點框：' + wide);
const sidebarRules = [...html.matchAll(/\.agent-sidebar(?:\.is-collapsed)?\{([^}]*)\}/g)].map(m => m[1]).join(';');
assert.ok(!/border:|border-radius/.test(sidebarRules), '側欄沒有四邊框或圓角：' + sidebarRules);
const openRules = [...html.matchAll(/\.agent-sidebar\{([^}]*)\}/g)].map(m => m[1]).join(';');
assert.ok(!/background:var\(--panel\)/.test(openRules), '展開時背景跟頁面一樣，不是白底卡片：' + openRules);
assert.ok(/setProperty\('--topbar-h',/.test(html), '頂列高度寫進 --topbar-h，側欄貼在頂列下方');
assert.ok(wide.includes('.agent-sidebar.is-collapsed nav,.agent-sidebar.is-collapsed .sb-title{display:none}'), '收起時藏字樣與三個視圖按鈕：' + wide);
assert.ok(!/board-layout[^{]*\{[^}]*display:block/.test(wide), '收起時版面不改上下排、不另占一列：' + wide);
assert.ok(/#view\{min-width:0;flex:1\}/.test(html), '#view 是 flex:1，側欄變窄時往左補滿');
assert.ok(!/bot\(|data-agent-bot|class="bot/.test(asideHtml) && !html.includes('data-agent-bot'), '側欄不放精靈');

// Scenario 記住側欄開合／讀不到開合記錄時展開／存不了開合記錄時照樣收合
const {SIDEBAR_KEY, loadSidebarOpen, saveSidebarOpen} = new Function(cut('側欄開合') + ';return {SIDEBAR_KEY, loadSidebarOpen, saveSidebarOpen};')();
assert.notStrictEqual(SIDEBAR_KEY, 'opsx-board-collapsed', '不跟分組收合共用 key');
const memStore = init => { const m = new Map(Object.entries(init)); return () => ({getItem: k => m.has(k) ? m.get(k) : null, setItem: (k, v) => m.set(k, v), m}); };
for (const [last, want] of [['收起', false], ['展開', true]]) {
  const store = memStore({});
  assert.strictEqual(saveSidebarOpen(store, want), true, `存「${last}」`);
  assert.strictEqual(loadSidebarOpen(store), want, `上次「${last}」，這次也是「${last}」`);
}
const throwing = () => ({getItem() { throw new Error('SecurityError'); }, setItem() { throw new Error('QuotaExceededError'); }});
for (const [record, store] of [['沒存過', memStore({})], ['無法辨識的值', memStore({[SIDEBAR_KEY]: '{bad'})], ['瀏覽器不讓讀', throwing]]) {
  assert.strictEqual(loadSidebarOpen(store), true, `記錄是「${record}」時展開`);
}
assert.strictEqual(saveSidebarOpen(throwing, false), false, '存不了時回 false、不丟例外');
// Scenario 存不了開合記錄時照樣收合：用真的寫入函式加會丟例外的 store 點收合鈕
const failCtx = {F: inWs, open: true, panelOpen: false, applied: 0, rendered: []};
assert.strictEqual(makeToggle(failCtx, saveSidebarOpen, throwing)(hit(true)), true);
assert.deepStrictEqual([failCtx.open, failCtx.rendered, failCtx.applied], [false, [['board', false]], 0], '存不了時側欄照樣收起、重畫成收起');
assert.ok(/let sidebarOpen=loadSidebarOpen\(lsStore\);/.test(html), '頁面載入時照記錄決定開合');
assert.ok(fn('sidebarToggleClick').includes('saveSidebarOpen(lsStore,sidebarOpen)'), '點收合鈕時寫回記錄');
JS
echo ok
