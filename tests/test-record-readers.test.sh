#!/usr/bin/env bash
# 讀測試紀錄的那一端：apply／review／lead 的文字、rules.sh 注入的規則、CLAUDE.md 的規則對照表。specs/test-record-readers/spec.md。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
APPLY="$OPSX_ROOT/skills/apply/SKILL.md"
REVIEW="$OPSX_ROOT/skills/review/SKILL.md"
LEAD="$OPSX_ROOT/skills/lead/SKILL.md"

# ---------- 判站別與 Stop 閘門讀紀錄，不讀 status.json 的 tests ----------
export CLAUDE_PLUGIN_ROOT="$OPSX_ROOT"
F="$OPSX_ROOT/tests/fixtures/test-run-record"
R="$(mk_repo demo)"
printf 'openspec/\n' >> "$R/.git/info/exclude"
C="$R/openspec/changes/demo-card"; mk_change "$R" demo-card
printf 'schema: opsx\nkind: dev\n' > "$C/.openspec.yaml"
printf '## 1. x\n\n- [x] 1.1 a\n  - 驗收：R\n  - 測試：tests/a.test.sh\n' > "$C/tasks.md"
self_report() { printf '{"phase":"apply","step":1,"total":1,"label":"x","tests":"%s","at":"2026-12-10T15:00:00+08:00"}' "$1" > "$C/status.json"; }
stage() { ( source "$OPSX_ROOT/bin/lib/common.sh"; source "$OPSX_ROOT/bin/lib/stage.sh"; stage_of "$R" demo-card ); }
sg() { printf '{"cwd":"%s","stop_hook_active":false}' "$R" | bash "$OPSX_ROOT/hooks/openspec-stop-gate.sh" 2>/dev/null; true; }
board_tests() { opsx collect --root "$FX" | jq -r '.cards[] | select(.slug == "demo-card") | .status.tests // "none"'; }

# 自報綠但沒紀錄：留在 apply，說明寫出沒紀錄的檔
self_report green
s="$(stage)"
case "$s" in "apply · demo-card"*) ;; *) fail "沒紀錄要留在 apply：$s" ;; esac
printf '%s' "$s" | grep -q 'tests/a.test.sh' || fail "說明要寫出沒紀錄的檔：$s"
# 看板不信自報
b="$(board_tests)"
[ "$b" != green ] || fail "自報綠但沒紀錄，看板不能顯示 green"
[ -n "$b" ] || fail "看板裡找不到 demo-card"
out="$(sg)"
assert_eq "$(printf '%s' "$out" | jq -r '.decision // "allow"')" block "自報綠但沒紀錄，Stop 要擋：$out"
# 紀錄全綠、自報 unknown：往 review 走
printf 'START a\nPASS a (1s)\n----\npass=1 fail=0\n' > "$FX/a-pass.txt"
opsx test-record add --source hook --card demo-card --repo "$R" --cmd 'bash tests/run.sh a' < "$FX/a-pass.txt" || fail "寫綠紀錄失敗"
self_report unknown
s="$(stage)"
case "$s" in "review · demo-card"*) ;; *) fail "紀錄全綠要往 review：$s" ;; esac
assert_eq "$(board_tests)" green "紀錄全綠、自報 unknown，看板顯示 green"
# 自報綠但同一個檔最新的紀錄是 skip（vitest 的 skip 列，跟上一筆同指紋）：Stop 閘門擋，訊息寫出 skipped 5
"$(cat "$OPSX_STATE_DIR/python")" -I -c '
import json, sys
p = sys.argv[1]
rec = json.loads(open(p, encoding="utf-8").read().splitlines()[-1])
rec["files"] = {"tests/a.test.sh": {"passed": 0, "skipped": 5, "failed": 0}}
open(p, "a", encoding="utf-8").write(json.dumps(rec, ensure_ascii=False) + "\n")' "$OPSX_STATE_DIR-protected/test-runs/demo/demo-card.jsonl"
self_report green
out="$(sg)"
assert_eq "$(printf '%s' "$out" | jq -r '.decision // "allow"')" block "紀錄是 skip，Stop 要擋：$out"
printf '%s' "$out" | jq -r .reason | grep -q 'skipped 5' || fail "Stop 訊息要寫出 skipped 5：$out"

# ---------- 自己開 worktree 做的卡：Stop 閘門與 hook 判站別照 session 所在的 worktree 算指紋 ----------
mk_change "$R" own-card; git -C "$R" checkout -q feat/demo-card/mikaela
OC="$R/openspec/changes/own-card"
printf 'schema: opsx\nkind: dev\n' > "$OC/.openspec.yaml"
printf '## 1. x\n\n- [x] 1.1 a\n  - 驗收：R\n  - 測試：tests/a.test.sh\n' > "$OC/tasks.md"
OW="$FX/own-wt"; git -C "$R" worktree add -q "$OW" feat/own-card/mikaela
echo own > "$OW/own.txt"   # 內容跟主 checkout 不同，指紋就不同
own_sg() { printf '{"cwd":"%s","stop_hook_active":false}' "$OW" | bash "$OPSX_ROOT/hooks/openspec-stop-gate.sh" 2>/dev/null | jq -r '.reason // "放行"'; }
own_stage() { printf '{"cwd":"%s"}' "$OW" | bash -c 'source "$1/hooks/_lib.sh"; card_stage' _ "$OPSX_ROOT"; }
opsx test-record add --source hook --card own-card --repo "$OW" --cmd 'bash tests/run.sh a' < "$FX/a-pass.txt" || fail "own-card 寫綠紀錄失敗"
for entry in '{}' "{\"demo/own-card\":{\"mode\":\"interactive\",\"worktree\":\"$R\"}}"; do
  printf '%s' "$entry" > "$OPSX_STATE_DIR/dispatch.json"
  s="$(own_stage)"; case "$s" in "review · own-card"*) ;; *) fail "session 的 worktree 綠，hook 判站別要是 review（dispatch：${entry}）：$s" ;; esac
  s="$(own_sg)"; printf '%s' "$s" | grep -q '還沒 review' || fail "session 的 worktree 綠，Stop 要往 review 推（dispatch：${entry}）：$s"
done
# 反過來：紀錄跑在主 checkout 的內容上，session 的 worktree 沒跑過，就不算
rm "$OPSX_STATE_DIR-protected/test-runs/demo/own-card.jsonl" "$OPSX_STATE_DIR/dispatch.json"
opsx test-record add --source hook --card own-card --repo "$R" --cmd 'bash tests/run.sh a' < "$FX/a-pass.txt" || fail "own-card 寫主 checkout 的紀錄失敗"
s="$(own_sg)"; printf '%s' "$s" | grep -q 'tests/a.test.sh missing' || fail "紀錄不在 session 的內容上，Stop 要擋：$s"
git -C "$R" worktree remove --force "$OW"

# ---------- apply 與 review 讀 verdict、skip 算 FAIL ----------
assert_grep 'opsx test-record verdict' "$APPLY"
assert_grep 'opsx test-record verdict' "$REVIEW"
assert_grep 'a skipped test or zero cases is FAIL' "$APPLY"
assert_grep 'a skipped test or zero cases is FAIL' "$REVIEW"
assert_grep 'a commit with a checked task cannot use `\[no-change\]`' "$APPLY"
# 背景執行時 hook 拿不到輸出，卡上的測試要前景跑
assert_grep 'run the test files tasks.md names in the foreground' "$APPLY"
assert_not_grep 'status.json.tests` must be `green`' "$REVIEW"

# ---------- lead 第 13 條與 rules.sh：卡上測試要有紀錄才能 commit，只有全套交 CI ----------
rule="$(grep -E '^13\. ' "$LEAD")"
printf '%s' "$rule" | grep -q '要有 hook 寫的測試紀錄才能 commit' || fail "lead 第 13 條要寫卡上測試要有紀錄才能 commit：$rule"
printf '%s' "$rule" | grep -q '只有全套交給 CI' || fail "lead 第 13 條要寫只有全套交給 CI：$rule"
mkdir -p "$FX/plain"
for root in "$OPSX_ROOT" "$FX/plain"; do
  injected="$(bash -c 'source "$1/bin/lib/rules.sh"; rule_autopilot "$2"; printf "\n"; rule_tests_both' _ "$OPSX_ROOT" "$root")"
  printf '%s' "$injected" | grep -q '要有 hook 寫的測試紀錄才能 commit' || fail "rules.sh 注入文字要寫卡上測試要有紀錄才能 commit（${root}）"
  printf '%s' "$injected" | grep -q '只有全套交給 CI' || fail "rules.sh 注入文字要寫只有全套交給 CI（${root}）"
  # 「交給 CI」只能接在「全套」後面
  printf '%s\n%s\n' "$rule" "$injected" | grep -oE '.{0,4}交給 ?CI' > "$FX/ci"
  [ ! -s "$FX/ci" ] || ! grep -qv '全套' "$FX/ci" || fail "不能有允許卡上測試交給 CI 的句子：$(cat "$FX/ci")"
done

# ---------- CLAUDE.md 的規則對照表（CLAUDE.md 不進 git，只在主 checkout）----------
main_top="$(cd "$OPSX_ROOT" && cd "$(git rev-parse --git-common-dir)/.." && pwd -P)"
CM="$main_top/CLAUDE.md"
if [ -f "$CM" ]; then
  assert_grep '規則 ↔ 由什麼擋' "$CM"
  grep -E '^\| 卡上測試要有紀錄才能 commit \|' "$CM" | grep -q 'openspec-commit-gate.sh' || fail "表要列卡上測試要有紀錄，由 commit 閘門擋"
  # 表寫的要跟 hook 真的做的一樣：[no-change] 在查紀錄之前就放行，AI 署名由 security-guard 擋
  row="$(grep -E '^\| 卡上測試要有紀錄才能 commit \|' "$CM")"
  case "$row" in *也過不了*) fail "[no-change] 會放行，表不能寫過不了：$row" ;; *'[no-change]'*bypass.log*) ;; *) fail "表要寫 [no-change] 放行並記 bypass.log：$row" ;; esac
  grep -E '^\| commit 不加 AI 署名 \|' "$CM" | grep -q 'hooks/security-guard.sh' || fail "表要寫 AI 署名由 hooks/security-guard.sh 擋"
  # 每列的「由什麼擋」是存在的 hook／腳本，或「無」
  sed -n '/^## 規則 ↔ 由什麼擋/,/^## 慣例/p' "$CM" | grep -E '^\| ' | tail -n +2 | awk -F'|' '{print $3}' > "$FX/blockers"
  [ -s "$FX/blockers" ] || fail "對照表沒有資料列"
  while IFS= read -r b; do
    b="$(printf '%s' "$b" | sed 's/^ *//; s/ *$//')"
    [ "$b" = 無 ] && continue
    printf '%s' "$b" | grep -oE '`[^`]+`' | tr -d '`' > "$FX/names"
    [ -s "$FX/names" ] || fail "「由什麼擋」要是檔名或「無」：$b"
    while IFS= read -r n; do [ -e "$OPSX_ROOT/$n" ] || fail "對照表列的 $n 不存在"; done < "$FX/names"
  done < "$FX/blockers"
else
  echo "skip: $CM 不存在（CLAUDE.md 不進 git）"
fi

echo "test-record-readers ok"
