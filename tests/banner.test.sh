#!/usr/bin/env bash
# 離開期間 banner 的列入／排除規則（specs/board-log「離開期間 banner」）。
# 規則寫在網頁的 inline script 裡，這裡用 node 把 after 與 bannerItems 從 index.html 切出來直接執行。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
command -v node >/dev/null || fail "需要 node 才能跑 banner 規則測試"

node - "$OPSX_ROOT/herdr-board/web/index.html" <<'JS' || fail "banner 規則"
const fs = require('node:fs');
const assert = require('node:assert');
const html = fs.readFileSync(process.argv[2], 'utf8');
const START = 'const after=', END = 'function renderBanner';
const s = html.indexOf(START), e = html.indexOf(END);
if (s < 0) throw new Error(`index.html 找不到標記 ${START}`);
if (e < s) throw new Error(`index.html 找不到 ${START} 之後的標記 ${END}`);
const bannerItems = new Function(html.slice(s, e) + ';return bannerItems;')();

const LS = '2026-11-06T10:00:00+08:00';
const T = '2026-11-06T11:00:00+08:00';
const BEFORE = '2026-11-06T09:00:00+08:00';
const ev = (who, tag, text) => ({ts: T, source: 'decisions', repo: 'r', slug: 'x', who, tag, text});
const card = (more) => ({repo: 'r', slug: 'x', section: '進行中', open_gates: [], mr: null,
                         dispatch: null, agent_status: null, ...more});
const check = (name, events, cards, want) =>
  assert.deepStrictEqual(bannerItems(events, cards, LS), want, name);

check('替你做的決定進 banner', [ev('claude', '替你決定', '選 B')], [],
  [{key: 'r/x', text: 'x：claude 替你決定「選 B」'}]);
check('自動採用的決定也進 banner（design D28）', [ev('claude', '自動採用', '選 A')], [],
  [{key: 'r/x', text: 'x：claude 自動採用「選 A」'}]);
check('一般的已決定不進 banner', [ev('claude', '已決定', '照做')], [], []);
check('你自己的動作不進 banner',[ev('你', '已指派', 'claude'), ev('你', '已允許', 'push')], [], []);
check('你自己的合併與決定不進 banner', [ev('你', '已合併', 'abc'), ev('你', '替你決定', '選 B')], [], []);
check('空同步不進 banner', [{ts: T, source: 'sync', new: 0, evidence: 'debt'}], [], []);
check('有新卡的同步進 banner', [{ts: T, source: 'sync', new: 2, evidence: 'debt'}], [],
  [{text: '同步 debt：2 張新卡'}]);
check('自動派出進 banner', [ev('系統', '已指派', 'claude')], [],
  [{key: 'r/x', text: 'x 自動派出：claude'}]);
check('不是系統的已指派不進 banner', [ev('claude', '已指派', 'codex')], [], []);
check('last-seen 之前的事不進 banner', [{...ev('claude', '替你決定', '選 B'), ts: BEFORE}], [], []);
check('新開的 gate',
  [], [card({open_gates: [{id: 'G0', opened_at: BEFORE}, {id: 'G1', opened_at: T}]})],
  [{key: 'r/x', text: 'x 開了 gate G1'}]);
check('沒有時間的 gate 不進 banner', [], [card({open_gates: [{id: 'G2', opened_at: null}]})], []);
check('新開的 MR', [], [card({mr: {created_at: T, merged_at: null}})],
  [{key: 'r/x', text: 'x 開了 MR'}]);
check('合併只列一次',
  [ev('系統', '已合併', 'abc')], [card({mr: {created_at: BEFORE, merged_at: T}})],
  [{key: 'r/x', text: 'x 已合併'}]);
check('只有 mr.merged_at 也列合併', [], [card({mr: {created_at: BEFORE, merged_at: T}})],
  [{key: 'r/x', text: 'x 已合併'}]);
check('blocked 不帶時間', [], [card({dispatch: {pane: 'w1:p2'}, agent_status: 'blocked'})],
  [{key: 'r/x', now: true, text: 'x 的 agent 卡在終端機'}]);
check('失聯的 agent', [], [card({dispatch: {pane: 'w1:p2'}, agent_status: 'unknown'})],
  [{key: 'r/x', now: true, text: 'x 的 agent 不在 herdr 裡（停了或掛了）'}]);
check('已完成的卡不列現在',
  [], [card({section: '已完成', dispatch: {pane: 'w1:p2'}, agent_status: 'unknown'})], []);
// collect 對 mode 是 stopped 的卡把 dispatch 設成 null
check('沒有 dispatch 的 unknown 不算失聯', [], [card({agent_status: 'unknown'})], []);

// 協調者停了（D26）：collect 標 coordinator_stale 才出 banner，沒有關閉鈕
const coordinatorStaleHtml = new Function(html.slice(s, e) + ';return coordinatorStaleHtml;')();
const stale = coordinatorStaleHtml({coordinator_stale: true});
assert.ok(stale.includes('協調者停了'), `stale 時要有 banner：${stale}`);
assert.ok(!stale.includes('banner-close'), `協調者停了的 banner 不能關：${stale}`);
// 門檻是 collect 的 3×REDISPATCH_MINUTES，banner 顯示 collect 給的分鐘數，不寫死（D26）
const stale45 = coordinatorStaleHtml({coordinator_stale: true, coordinator_stale_minutes: 45});
assert.ok(stale45.includes('超過 45 分鐘'), `banner 顯示 collect 給的分鐘數：${stale45}`);
assert.ok(!stale45.includes('30'), `banner 不寫死 30：${stale45}`);
assert.strictEqual(coordinatorStaleHtml({coordinator_stale: false}), '', '沒停不出 banner');
assert.strictEqual(coordinatorStaleHtml({coordinator_stale: null}), '', '沒有 coordinator_stale 值不出 banner');
assert.ok(html.includes('${coordinatorStaleHtml(data)}${dispatchPausedHtml(data)}'), '首頁要放協調者停了的 banner');
// dispatch-paused 在時（使用者 2026-12-23 題 9A）：collect 標 dispatch_paused，看板顯示「暫停派新卡」，沒有關閉鈕
const dispatchPausedHtml = new Function(html.slice(s, e) + ';return dispatchPausedHtml;')();
const dp = dispatchPausedHtml({dispatch_paused: true});
assert.ok(dp.includes('暫停派新卡'), `dispatch_paused 時要有 banner：${dp}`);
assert.ok(!dp.includes('banner-close'), `暫停派新卡的 banner 不能關：${dp}`);
assert.strictEqual(dispatchPausedHtml({dispatch_paused: false}), '', '沒暫停不出 banner');
assert.strictEqual(dispatchPausedHtml({}), '', '沒有 dispatch_paused 值不出 banner');
assert.ok(html.includes('${coordinatorStaleHtml(data)}${dispatchPausedHtml(data)}'), '首頁要放暫停派新卡的 banner');
// 主 checkout 落後（main-checkout-freshness「看板顯示主 checkout 落後」）：collect 的 main_checkout_stale 有 repo 就出 banner
const mainStaleHtml = new Function('esc', html.slice(s, e) + ';return mainStaleHtml;')(
  t => String(t).replace(/[&<>"]/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;'}[c])));
const ms = mainStaleHtml({main_checkout_stale: {'opsx-workflow': {behind: 19, reason: '沒 commit 的改動擋住 pull',
  files: ['bin/lib/coordinate.py'], since: '2026-12-23T10:00:00+08:00'}}});
for (const want of ['主 checkout 落後', 'opsx-workflow', '19', 'bin/lib/coordinate.py', '沒 commit 的改動擋住 pull'])
  assert.ok(ms.includes(want), `落後 banner 要有 ${want}：${ms}`);
assert.ok(ms.includes('git status'), '改動擋住時提示看 git status：' + ms);
// 別的原因（分岔、連不上）沒有改動可看，不提示 git status（design D11）
const diverged = mainStaleHtml({main_checkout_stale: {'opsx-workflow': {behind: 2, reason: 'pull --ff-only 失敗：fatal: Not possible to fast-forward, aborting.', files: []}}});
assert.ok(diverged.includes('fatal: Not possible') && !diverged.includes('git status'), '非改動擋住不提示 git status：' + diverged);
assert.ok(mainStaleHtml({main_checkout_stale: {'<x>': {behind: 1, reason: 'r', files: [], since: ''}}}).includes('&lt;x&gt;'), '檔裡的字要 escape');
const badFiles = mainStaleHtml({main_checkout_stale: {'opsx-workflow': {behind: 1, reason: 'r', files: 'x'}}});
assert.ok(badFiles.includes('opsx-workflow 落後 1 個 commit：r') && !badFiles.includes('（'), 'files 不是陣列時當成空的：' + badFiles);
assert.strictEqual(mainStaleHtml({main_checkout_stale: {}}), '', '沒落後不出 banner');
assert.strictEqual(mainStaleHtml({}), '', '沒有 main_checkout_stale 不出 banner');
assert.ok(html.includes('${dispatchPausedHtml(data)}${mainStaleHtml(data)}${renderBanner()}'), '首頁要放主 checkout 落後的 banner');

// 協調者斷線（coordinator-reachability「看板顯示協調者斷線」）：collect 標 coordinator_unreachable 才出紅 banner，寫開始時間
const coordinatorUnreachableHtml = new Function(html.slice(s, e) + ';return coordinatorUnreachableHtml;')();
const down = coordinatorUnreachableHtml({coordinator_unreachable: true, coordinator_unreachable_since: '2026-12-10T11:53:00+08:00'});
assert.ok(down.includes('協調者斷線') && down.includes('11:53'), `斷線要有 banner 與開始時間：${down}`);
assert.ok(down.includes('class="banner down"'), `斷線 banner 是紅的：${down}`);
assert.strictEqual(coordinatorUnreachableHtml({coordinator_unreachable: false, coordinator_unreachable_since: null}), '', '沒斷線不出 banner');
// 說法跟桌面通知一樣分兩種：session 還開著才叫人關 pane（design D39）
const up = coordinatorUnreachableHtml({coordinator_unreachable: true, coordinator_unreachable_since: '2026-12-10T11:53:00+08:00', coordinator_session_up: true});
assert.ok(up.includes('關掉它的 pane') && up.includes('opsx lead'), `session 還開著要叫人關 pane 再跑：${up}`);
const gone = coordinatorUnreachableHtml({coordinator_unreachable: true, coordinator_unreachable_since: '2026-12-10T11:53:00+08:00', coordinator_session_up: false});
assert.ok(!gone.includes('關掉它的 pane') && gone.includes('opsx lead'), `session 不在只叫人跑 opsx lead：${gone}`);
assert.ok(html.includes('${coordinatorUnreachableHtml(data)}${coordinatorStaleHtml(data)}'), '斷線 banner 放在首頁最上方');
assert.ok(/\.banner\.down\{[^}]*var\(--danger\)/.test(html), '斷線 banner 用 --danger 紅');

// renderBanner 組 banner 時傳哪些卡：首頁範圍篩選不能把卡擋在 banner 外（last-seen 是全域的）
const RSTART = 'function renderBanner', REND = 'async function closeBanner';
const rs = html.indexOf(RSTART), re = html.indexOf(REND);
if (rs < 0) throw new Error(`index.html 找不到標記 ${RSTART}`);
if (re < rs) throw new Error(`index.html 找不到 ${RSTART} 之後的標記 ${REND}`);
const renderBanner = new Function('bannerClosed', 'tl', 'data', 'inScope', 'esc', 'ago', 'bannerItems',
  html.slice(rs, re) + ';return renderBanner();');
const outOfScope = () => false;
const banner = renderBanner(false, {events: [], last_seen: LS}, {cards: [card({open_gates: [{id: 'G1', opened_at: T}]})]},
  outOfScope, String, () => '', bannerItems);
assert.ok(banner.includes('x 開了 gate G1'), `範圍外的卡也進 banner：${banner}`);
JS
