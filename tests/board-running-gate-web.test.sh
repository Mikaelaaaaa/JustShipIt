#!/usr/bin/env bash
# 進行中欄的卡 needs_you 時照樣畫出要你回的題與按鈕；歸協調者的題、等待中欄（也用 rowRunning 畫）不畫按鈕。
# 驗收：openspec/changes/dispatch-sandbox-error-hint/specs/board-web/spec.md「進行中的卡照樣列出要你回的題」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
command -v node >/dev/null || fail "需要 node 才能跑進行中列的網頁測試"

node - "$OPSX_ROOT/herdr-board/web/index.html" <<'JS' || fail "進行中列的 gate"
const fs = require('node:fs');
const assert = require('node:assert');
const html = fs.readFileSync(process.argv[2], 'utf8');
const body = name => { const i = html.indexOf(`function ${name}(`); return html.slice(i, html.indexOf('\nfunction ', i + 1)); };
const esc = x => String(x == null ? '' : x);
const rowRunning = new Function('esc', 'rowAttn', 'PHASE_LABEL', 'COND', 'herdrWhy', 'data', 'key', 'ui', 'cardFeatureLine', 'bot', 'joinDot', 'nw', 'since', 'priorityBadge', 'holdBadge', 'stoppedNote',
  body('rowRunning') + ';return rowRunning;')(esc, c => 'ATTN:' + c.slug, {}, [], () => '', {errors: []}, c => c.slug, {sel: null}, () => '', () => '', a => a.join(' · '), x => x, () => '', () => '', () => '', () => '');
const card = (section, waiting, needs_you) => ({slug: 's', title: 's', repo: 'r', section, waiting, needs_you, agent_status: 'working', status: null, stage: 'apply', mr: null});
const W = {type: '等待決定', question: '選哪個', recommended: '用 A'};

assert.strictEqual(rowRunning(card('進行中', W, true)), 'ATTN:s', '進行中＋needs_you：照待處理列畫題目與按鈕');
assert.ok(!rowRunning(card('進行中', W, false)).startsWith('ATTN:'), '進行中、題歸協調者：照舊畫進度，不給按鈕');
assert.ok(!rowRunning(card('進行中', null, false)).startsWith('ATTN:'), '進行中沒有 waiting：照舊畫進度');
assert.ok(!rowRunning(card('等待中', {type: '等待決定', question: '等 other', waits_on: 'other'}, false)).startsWith('ATTN:'), '等待中的卡照舊畫 hold');
JS
echo "board-running-gate-web ok"
