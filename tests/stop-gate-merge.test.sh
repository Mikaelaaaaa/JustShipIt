#!/usr/bin/env bash
# Stop hook 與併入項目：tasks.md 寫完之後才併進來的項目（propose 寫 tasks.md 的空窗）不能被帶過。
# 驗收：openspec/changes/agent-20261111-2326/specs/inbox-write-lock/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
H="$OPSX_ROOT/hooks"
export CLAUDE_PLUGIN_ROOT="$OPSX_ROOT"

R="$(mk_repo Acmecorp-AI git@gitlab.example.com:acmecorp/Acmecorp-AI.git)"
C="$R/openspec/changes/eval-core"; mk_change "$R" eval-core
printf 'schema: opsx\ncreated: 2026-11-05\nkind: bug-fix\n' > "$C/.openspec.yaml"
printf '## 已知\n- x\n\n## 待決\n\n## 不做\n' > "$C/explore.md"
printf '## 1. x\n\n- [x] 1.1 a\n  - 驗收：R\n  - 測試：tests/a.test.sh\n' > "$C/tasks.md"
printf '{"phase":"apply","step":2,"total":2,"label":"x","tests":"green","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json"
green_records "$R" eval-core
printf -- '---\nsource: me\nkind_of_work: planned\n---\n\n## 一句話\n\nx\n\n## 併入：2026-11-06T10:00:00+08:00 agent:foo\n\n- id: late-item\n- kind_of_work: planned\n- type: bug\n\n晚到的項目\n' > "$C/inbox.md"
STOP_STATE="$OPSX_STATE_DIR/stop-chain"
sg() { printf '{"cwd":"%s","stop_hook_active":false}' "$R" | bash "$H/openspec-stop-gate.sh" 2>/dev/null; true; }
reason() { printf '%s' "$1" | jq -r '.reason // ""'; }

# tasks.md 沒提到併入的 id：擋，點名 id
rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *late-item*) ;; *) fail "沒有去處的併入項目要擋並點名 late-item：$out" ;; esac

# tasks.md 提到它：不再因為併入擋（其餘照原本的站，這裡是 review）
printf '%s\n- [x] 1.2 處理 late-item\n  - 驗收：R\n  - 測試：無 · 文件\n' "$(cat "$C/tasks.md")" > "$C/tasks.md"
rm -rf "$STOP_STATE"
out="$(sg)"
case "$(reason "$out")" in *late-item*) fail "tasks.md 已提到 id 不能再因併入擋：$out" ;; esac

# 卡在 babysit 站、MR 全綠、邏輯表對得上，但 Review Findings 有沒開卡的列：Stop hook 報的第一條是它
# 驗收：specs/logic-map-merge-check「Review Findings 列擋合併」「舊格式邏輯表擋合併」（opsx merge 與 Stop hook 擋同一條）
use_fakes glab; export OPSX_FAKE_LOG="$FX/glab.log" OPSX_TEST_GLAB_JSON="$FX/mr.json" OPSX_MR_CACHE_TTL=0
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
printf '# report\n\n## MR\nhttps://gitlab.example.com/a/b/-/merge_requests/212 · opened 2026-11-10 · auto-merge: no\nbabysit: 2026-11-10T14:00:00+08:00\n\n## 邏輯表\nopenspec/changes/eval-core/logic-map.md · abc1234\n' > "$C/report.md"
said() { sed -n 1p "$OPSX_STATE_DIR/stop-said/Acmecorp-AI-eval-core"; }
OK_SHA="$(git -C "$R" rev-parse HEAD)"
perl -pi -e "s/^babysit: .*\$/\$&\n審過：$OK_SHA 2026-11-10T13:00:00+08:00\n審後：abc1234def · 沒變/" "$C/report.md"
FINDINGS='# PR Review｜x\n\n### Review Findings\n\n| ID | 功能 | 問題 | 影響 | 決定 |\n|---|---|---|---|---|\n| R01 | F01 D4 | 以後都照這個判斷。 | 管理員看不到。 | %s |\n'
printf "$FINDINGS" '待決定' > "$C/logic-map.md"
rm -rf "$STOP_STATE"; sg >/dev/null
assert_eq "$(said)" "babysit 做完，邏輯表有沒經過決定的項目沒處理" "沒開卡的列要是 Stop hook 的第一條 blocker"
printf "$FINDINGS" '待決定 · gate logic-map-undecided-r3' > "$C/logic-map.md"
printf '## logic-map-undecided-r3\ntype: decision\nstatus: answered\nanswer: 1A\n' > "$C/gates.md"
rm -rf "$STOP_STATE"; sg >/dev/null
assert_eq "$(said)" "babysit 做完，邏輯表有沒經過決定的項目沒處理" "gate 答了還沒寫回，標記不算處理過"
printf '寫回: 2026-11-23 · D10\n' >> "$C/gates.md"
rm -rf "$STOP_STATE"; sg >/dev/null
assert_eq "$(said)" "babysit 做完，邏輯表有沒經過決定的項目沒處理" "gate 寫回了也擋（design D4，寫回後要重產）"
# gates.md 寫到一半、結尾切在中文字中間：hook 照樣推，不吞掉
printf '\xe4\xbd' >> "$C/gates.md"
rm -rf "$STOP_STATE"; LC_ALL=en_US.UTF-8 sg >/dev/null
assert_eq "$(said)" "babysit 做完，邏輯表有沒經過決定的項目沒處理" "讀不了的 gates.md 照樣推"
rm -f "$C/gates.md"
printf "$FINDINGS" '待決定 · 開卡 agent-20261207-1800' > "$C/logic-map.md"
rm -rf "$STOP_STATE"; sg >/dev/null
assert_eq "$(said)" "babysit 一輪做完，等 MR 合併" "決定欄行尾開卡的列不擋"
# 舊格式（沒有 Review Findings）：推要重產
printf '# 邏輯表\n\n### ⚠ 要看的地方\n- 沒經過決定。D4：以後都 判斷 · 開卡 a-1\n' > "$C/logic-map.md"
rm -rf "$STOP_STATE"; sg >/dev/null
assert_eq "$(said)" "babysit 做完，邏輯表格式不對，要重產" "舊格式邏輯表要重產"
# 表寫到一半、結尾切在中文字中間：跟 collect 一樣當沒有表，推還沒產好，不吞掉
printf '# PR Review｜x\n\n### Review Findings\n\n| R01 | F01 D4 | 以後\xe4\xbd' > "$C/logic-map.md"
rm -rf "$STOP_STATE"; sg >/dev/null
assert_eq "$(said)" "babysit 做完，邏輯表還沒產好" "讀不了的表當沒有表"

# 全套行沒對到 MR head：babysit 站停手時推停住，不默默卡著（specs/babysit-full-suite「全套行沒對到 head 時 Stop hook 推停住」）
printf '# PR Review｜x\n\n### Review Findings\n\n沒有待改的項目\n' > "$C/logic-map.md"
SUITE_REPORT='# report\n\n## MR\nhttps://gitlab.example.com/a/b/-/merge_requests/212 · opened 2026-11-10 · auto-merge: no\nbabysit: 2026-11-10T14:00:00+08:00\n審過：'"$OK_SHA"' 2026-11-10T13:00:00+08:00\n審後：abc1234def · 沒變\n%s\n\n## 邏輯表\nopenspec/changes/eval-core/logic-map.md · abc1234\n'
printf "$SUITE_REPORT" '全套：pass=140 fail=0 · 9f8e7d6' > "$C/report.md"
rm -rf "$STOP_STATE"; sg >/dev/null
assert_eq "$(said)" "babysit 做完，全套沒跑完、沒過或不是 MR 最新 head" "全套行的 sha 舊了要推停住"
printf "$SUITE_REPORT" '全套：pass=140 fail=0 · abc1234' > "$C/report.md"
rm -rf "$STOP_STATE"; sg >/dev/null
assert_eq "$(said)" "babysit 一輪做完，等 MR 合併" "全套行對到 head 且通過不推"
# 讀不懂的全套行：推的停住帶出那一行，不說成沒跑完（specs/babysit-full-suite「讀不懂的全套行報出那一行」）
printf "$SUITE_REPORT" '全套：跑到一半 · abc1234' > "$C/report.md"
rm -rf "$STOP_STATE"; sg >/dev/null
assert_eq "$(said)" "babysit 做完，全套行讀不懂：「全套：跑到一半 · abc1234」" "讀不懂的全套行要包在「」裡帶出那一行"
# sha 後面帶一段（…）備註：照不帶備註判斷，通過就不推
printf "$SUITE_REPORT" '全套：pass=140 fail=0 · abc1234（skip=1，run-candidate）' > "$C/report.md"
rm -rf "$STOP_STATE"; sg >/dev/null
assert_eq "$(said)" "babysit 一輪做完，等 MR 合併" "sha 後面帶括號備註且通過不推"
# Examples 的 running 列：沒有背景工作時推停住；背景還在跑全套時不推，停住紀錄是等背景工作
printf "$SUITE_REPORT" '全套：running · abc1234' > "$C/report.md"
rm -rf "$STOP_STATE"; sg >/dev/null
assert_eq "$(said)" "babysit 做完，全套沒跑完、沒過或不是 MR 最新 head" "running 行沒有背景工作要推停住"
T="$FX/transcript-suite.jsonl"
NOW_MINUS_5="$(python3 -I -c 'import datetime; print((datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(minutes=5)).strftime("%Y-%m-%dT%H:%M:%S.000Z"))')"
printf '{"type":"user","timestamp":"%s","toolUseResult":{"stdout":"","stderr":"","interrupted":false,"backgroundTaskId":"suite1"}}\n' "$NOW_MINUS_5" > "$T"
rm -rf "$STOP_STATE"
printf '{"cwd":"%s","stop_hook_active":false,"transcript_path":"%s"}' "$R" "$T" | bash "$H/openspec-stop-gate.sh" >/dev/null 2>&1
assert_eq "$(said)" "等背景工作（babysit 站）" "running 行且背景還在跑全套時不推停住"

# mr_json 失敗的訊息：兩者皆空寫退出碼與沒有輸出；有錯誤文字照印（hook 的 babysit 站用這一句）
source "$OPSX_ROOT/bin/lib/mr.sh"
assert_eq "$(mr_fail_text 3 '' '')" "mr_json 退出碼 3，沒有輸出" "失敗又沒輸出要寫明原因"
assert_eq "$(mr_fail_text 1 'glab: 401' '')" "mr_json 失敗：glab: 401" "有 stderr 照印"
case "$(mr_fail_text 1 'glab: 401' '')" in *沒有輸出*) fail "有錯誤文字時不寫沒有輸出" ;; esac
assert_eq "$(mr_fail_text 1 '' 'partial')" "mr_json 失敗：partial" "stderr 空時印 stdout"
grep -q 'mr_err="$(mr_fail_text "$mr_rc" "$mr_stderr" "$mr_out")"' "$H/openspec-stop-gate.sh" || fail "hook 的 babysit 站要用 mr_fail_text"

echo "stop-gate-merge ok"
