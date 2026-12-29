#!/usr/bin/env bash
# 五支 hook：router / commit-gate / grant-gate / mr-format-gate / stop-gate。要求檔 §8.5。
# 每個 case 餵一段 hook JSON 到 stdin，看輸出的 JSON 決定。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
H="$OPSX_ROOT/hooks"
export CLAUDE_PLUGIN_ROOT="$OPSX_ROOT"

run_hook() { # <hook> <json> → stdout
  printf '%s' "$2" | bash "$H/$1" 2>/dev/null; true
}
j() { python3 -I -c 'import json,sys;print(json.dumps(dict(cwd=sys.argv[1],tool_name=sys.argv[2],tool_input=json.loads(sys.argv[3]),prompt=sys.argv[4],hook_event_name=sys.argv[5])))' "$1" "$2" "${3:-{\}}" "${4:-}" "${5:-UserPromptSubmit}"; }
decision() { [ -z "$1" ] && { echo allow; return; }; printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecision // .decision // "allow"'; }
reason()   { printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecisionReason // .reason // .hookSpecificOutput.additionalContext // ""'; }

R="$(mk_repo Acmecorp-AI git@gitlab.example.com:acmecorp/Acmecorp-AI.git)"
mkdir -p "$R/openspec/changes/archive"
C="$R/openspec/changes/eval-core"; mk_change "$R" eval-core
printf 'schema: opsx\ncreated: 2026-11-05\nkind: bug-fix\n' > "$C/.openspec.yaml"

# ---------- router ----------
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "繼續")")"
reason "$out" | grep -q '^opsx：explore · eval-core · bug-fix' || fail "router: inbox-only → explore: $(reason "$out")"
printf '## 已知\n- x\n\n## 待決\n- 選 A 還是 B\n\n## 不做\n' > "$C/explore.md"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; reason "$out" | grep -q '^opsx：propose · eval-core · bug-fix' || fail "router: bug-fix 待決非空 → propose（不經 grill）: $(reason "$out")"
printf 'schema: opsx\ncreated: 2026-11-05\nkind: dev\n' > "$C/.openspec.yaml"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; reason "$out" | grep -q '^opsx：grill · eval-core' || fail "router: dev 待決非空 → grill: $(reason "$out")"
printf 'schema: opsx\ncreated: 2026-11-05\nkind: bug-fix\n' > "$C/.openspec.yaml"
printf '## 已知\n- x\n\n## 待決\n\n## 不做\n' > "$C/explore.md"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; reason "$out" | grep -q '^opsx：propose · eval-core' || fail "router: bug-fix 待決空 → propose: $(reason "$out")"
printf 'schema: opsx\ncreated: 2026-11-05\nkind: dev\n' > "$C/.openspec.yaml"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; reason "$out" | grep -q '^opsx：grill · eval-core' || fail "router: dev 待決空 → grill: $(reason "$out")"
printf 'schema: opsx\ncreated: 2026-11-05\nkind: bug-fix\n' > "$C/.openspec.yaml"
printf '## 1. x\n\n- [ ] 1.1 a\n  - 驗收：R1\n  - 測試：tests/a.test.ts\n- [ ] 1.2 b\n' > "$C/tasks.md"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "做")")"
reason "$out" | grep -q '^opsx：apply · eval-core · bug-fix · skills/apply/SKILL.md · skills/apply/references/playbooks/bug-fix.md · skills/tdd/SKILL.md' || fail "router: apply + playbook + tdd: $(reason "$out")"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "先 tdd 把測試寫出來")")"; reason "$out" | grep -q '^opsx：tdd · eval-core' || fail "router: tdd 關鍵詞: $(reason "$out")"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "/babysit 看一下 MR")")"; reason "$out" | grep -q '平行流程：babysit' || fail "router: 平行流程關鍵詞: $(reason "$out")"
reason "$out" | grep -qF "Read $OPSX_ROOT/skills/babysit/SKILL.md" || fail "router: 平行流程的 Read 路徑要帶 plugin 根目錄: $(reason "$out")"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "幫我反思一下")")"; reason "$out" | grep -q '平行流程：reflect' || fail "router: 反思 → reflect: $(reason "$out")"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "糾正這個重複犯的錯")")"; reason "$out" | grep -q '平行流程：correct' || fail "router: 糾正 → correct: $(reason "$out")"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "修正這個 bug")")"; reason "$out" | grep -q '平行流程' && fail "router: 一般句子不誤觸平行流程: $(reason "$out")"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "/opsx-workflow:babysit 看一下 MR")")"; reason "$out" | grep -q '平行流程：babysit' || fail "router: 帶前綴的平行流程關鍵詞: $(reason "$out")"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "/opsx-workflow:pickup")")"; reason "$out" | grep -q '平行流程：pickup' || fail "router: 帶前綴、後面沒有空白: $(reason "$out")"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "為什麼 Foo::pause() 和 EventBus::dispatch 沒被呼叫")")"; reason "$out" | grep -q '平行流程' && fail "router: 程式碼裡的 ::kw 不該進平行流程: $(reason "$out")"
# status-router-check：背景通知內文有關鍵字不觸發平行流程與 tdd；使用者打的照舊觸發
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "<task-notification>agent reflect done</task-notification>")")"
reason "$out" | grep -q '平行流程' && fail "router: 背景通知不觸發平行流程: $(reason "$out")"
case "$(reason "$out")" in "opsx："*) ;; *) fail "router: 背景通知照一般階段注入: $(reason "$out")" ;; esac
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "  <task-notification>tdd 跑完</task-notification>")")"
reason "$out" | grep -q 'opsx：tdd' && fail "router: 背景通知不觸發 tdd: $(reason "$out")"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "reflect")")"; reason "$out" | grep -q '平行流程：reflect' || fail "router: 使用者打 reflect 照舊觸發: $(reason "$out")"
# reflect-sub-and-interactive specs/parallel-flow-card：平行流程行點名這個 pane 的卡
reason "$out" | grep -q '^opsx 平行流程：reflect · 卡 eval-core · Read ' || fail "router: 卡上的平行流程行點名卡: $(reason "$out")"
SR="$(mk_repo SubCard)"; mkdir -p "$SR/openspec/changes/m/subs/s"
git -C "$SR" checkout -q -b "feat/m--s/u"
out="$(run_hook openspec-router.sh "$(j "$SR" "" '{}' "reflect")")"
reason "$out" | grep -q '^opsx 平行流程：reflect · 卡 m--s · Read ' || fail "router: 子 change 分支點名子 change 卡名: $(reason "$out")"
git -C "$SR" checkout -q -b "feat/gone/u"
out="$(run_hook openspec-router.sh "$(j "$SR" "" '{}' "reflect")")"
reason "$out" | grep -q '平行流程：reflect' || fail "router: 對不到卡也照舊進平行流程: $(reason "$out")"
reason "$out" | grep -q '卡 ' && fail "router: 分支推出的卡沒有資料夾時不點名: $(reason "$out")"
NR="$(mk_repo NoCard)"; mkdir -p "$NR/openspec/changes"
out="$(run_hook openspec-router.sh "$(j "$NR" "" '{}' "reflect")")"
reason "$out" | grep -q '平行流程：reflect' || fail "router: 沒卡時照舊進平行流程: $(reason "$out")"
reason "$out" | grep -q '卡 ' && fail "router: 沒卡時平行流程行不點名: $(reason "$out")"
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：tests/a.test.sh\n- [x] 1.2 b\n  - 測試：無 · fixture\n' > "$C/tasks.md"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; reason "$out" | grep -q '測試紀錄不是全綠' || fail "router: 全勾但沒 tests: $(reason "$out")"
printf '{"phase":"apply","step":8,"total":8,"label":"x","tests":"green","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json"
green_records "$R" eval-core
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; reason "$out" | grep -q '^opsx：review · eval-core' || fail "router: review: $(reason "$out")"
printf '# report\n四桶…\n' > "$C/report.md"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; reason "$out" | grep -q '^opsx：pr · eval-core' || fail "router: pr: $(reason "$out")"
printf '# report\n## MR\nMR: https://gitlab.example.com/a/b/-/merge_requests/212\n\n## 邏輯表\nopenspec/changes/eval-core/logic-map.md · abc1234\n\n## 給使用者審\n看這支\n' > "$C/report.md"; printf '# map\n' > "$C/logic-map.md"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; reason "$out" | grep -q '^opsx：wait · eval-core · bug-fix · 等你審' || fail "router: 表產好、沒審過 → 等你審: $(reason "$out")"; rm "$C/logic-map.md"
printf '# report\n## MR\nMR: https://gitlab.example.com/a/b/-/merge_requests/212\n審過：%s 2026-12-16T12:00:00+08:00\n\n## 邏輯表\nopenspec/changes/eval-core/logic-map.md · abc1234\n' "$(git -C "$R" rev-parse HEAD)" > "$C/report.md"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; reason "$out" | grep -q '^opsx：babysit · eval-core' || fail "router: 審過 → babysit: $(reason "$out")"
# 模式規則：照 dispatch.json 該卡的 mode 附在那行後面；drive 讀成 autopilot；沒派過不附
mkdir -p "$OPSX_STATE_DIR"
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; r="$(reason "$out")"
case "$r" in *"autopilot："*"不用 AskUserQuestion"*) ;; *) fail "router: autopilot 規則: $r" ;; esac
case "$r" in *'approval | decision'*'needs: run'*) ;; *) fail "router: autopilot 規則要寫合法 type 與 needs: run: $r" ;; esac
case "$r" in *'waits-on:'*) ;; *) fail "router: autopilot 規則要教等別張卡的 gate 寫 waits-on: $r" ;; esac
case "$r" in *'action:'*'deny 訊息'*) ;; *) fail "router: autopilot 規則要教授權 gate 寫 action:、值取自 deny 訊息: $r" ;; esac
case "$r" in *"等待決定 / 等待授權"*) fail "router: 不能把看板標籤當 type 值教給 agent: $r" ;; esac
case "$r" in *"interactive："*) fail "router: autopilot 卡不該有 interactive 規則: $r" ;; esac
for tok in "不寫迴圈" "賦值" "命令替換" "{ } 群組" "source" "bash -c" '印 $?' "一個 Bash 呼叫做一件事" "opsx log"; do
  case "$r" in *"$tok"*) ;; *) fail "router: autopilot 的 Bash 寫法規則缺「${tok}」: $r" ;; esac
done
# reflect-sub-and-interactive D3、D7：reflect 從同一行讀卡名與派工模式，點名卡時不能掉規則
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "reflect")")"
reason "$out" | grep -q '^opsx 平行流程：reflect · 卡 eval-core · Read .*autopilot：要問人的事寫 gates.md' || fail "router: autopilot 卡的平行流程行同一行帶卡名與 autopilot 規則: $(reason "$out")"
printf '{"Acmecorp-AI/eval-core":{"mode":"drive"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; reason "$out" | grep -q 'autopilot：' || fail "router: drive 讀成 autopilot: $(reason "$out")"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "/babysit 看一下 MR")")"; reason "$out" | grep -q 'autopilot：' || fail "router: 平行流程也要附規則: $(reason "$out")"
printf '{"Acmecorp-AI/eval-core":{"mode":"interactive"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; reason "$out" | grep -q 'interactive：要授權就直接問' || fail "router: interactive 規則: $(reason "$out")"
reason "$out" | grep -q '不寫迴圈' && fail "router: interactive 卡不附 Bash 寫法規則: $(reason "$out")"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "reflect")")"
reason "$out" | grep -q '^opsx 平行流程：reflect · 卡 eval-core · Read .*interactive：要授權就直接問' || fail "router: interactive 卡的平行流程行同一行帶卡名與 interactive 規則: $(reason "$out")"
printf '{}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; r="$(reason "$out")"
case "$r" in *"autopilot："*|*"interactive："*|*"不寫迴圈"*) fail "router: 沒派過不附規則: $r" ;; esac
rm -f "$OPSX_STATE_DIR/dispatch.json"
# 派工指示（dispatch-note-cli note-router）：段裡有條目就每句帶「派工指示 N 條 · Read <inbox.md> …」
printf -- '---\ntype: 功能\n---\n\n## 一句話\n\n- 不算\n- 不算\n' > "$C/inbox.md"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; reason "$out" | grep -q '^opsx：babysit' || fail "router: 沒有段落照常注入: $(reason "$out")"
reason "$out" | grep -q '派工指示' && fail "router: 沒有段落不帶派工指示: $(reason "$out")"
printf '\n## 派工指示\n\n' >> "$C/inbox.md"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; reason "$out" | grep -q '^opsx：babysit' || fail "router: 空段落照常注入: $(reason "$out")"
reason "$out" | grep -q '派工指示' && fail "router: 空段落不帶派工指示: $(reason "$out")"
printf -- '- 2026-11-10T12:00:00+08:00 先跑 lint\n- 2026-11-10T12:05:00+08:00 撤銷上一條\n\n## 備註\n\n- 不算\n- 不算\n' >> "$C/inbox.md"
NOTE="派工指示 2 條 · Read $R/openspec/changes/eval-core/inbox.md ## 派工指示 · 跟 D 衝突開 gate"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; r="$(reason "$out")"
case "$r" in "opsx："*"$NOTE"*) ;; *) fail "router: 主流程行要帶派工指示: $r" ;; esac
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "" SessionStart)")"; r="$(reason "$out")"
case "$r" in *"$NOTE"*) ;; *) fail "router: SessionStart 要帶派工指示: $r" ;; esac
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "/babysit 看一下 MR")")"; r="$(reason "$out")"
case "$r" in *"平行流程：babysit"*"$NOTE"*) ;; *) fail "router: 平行流程行要帶派工指示: $r" ;; esac
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "先 tdd 把測試寫出來")")"; r="$(reason "$out")"
case "$r" in "opsx：tdd"*"$NOTE"*) ;; *) fail "router: tdd 行要帶派工指示: $r" ;; esac
rm -f "$C/inbox.md"
# 不是 opsx repo → 不印
P="$(mk_repo plain)"; out="$(run_hook openspec-router.sh "$(j "$P" "" '{}' "hi")")"; assert_eq "$out" "" "router: 非 opsx repo 要安靜"
# 沒對到卡的 branch
git -C "$R" checkout -q -b main 2>/dev/null || git -C "$R" checkout -q main
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "hi")")"; reason "$out" | grep -q '沒有對到卡' || fail "router: no card: $(reason "$out")"
git -C "$R" checkout -q feat/eval-core/mikaela

# 沒對到卡時只印進行中 change 的張數（session-change-list）
L="$(mk_repo Listing)"; LC="$L/openspec/changes"
git -C "$L" checkout -q -b main 2>/dev/null || git -C "$L" checkout -q main
mkdir -p "$LC/archive"
lr() { reason "$(run_hook openspec-router.sh "$(j "$L" "" '{}' "hi" "${1:-UserPromptSubmit}")")"; }
assert_eq "$(lr)" "opsx：explore · 沒有對到卡 · 未封存 0 張 · 新工作先建殼 · skills/explore/SKILL.md" "router: 沒有進行中 change"
mkdir -p "$LC/eval-core" "$LC/kb-export"
printf 'schema: opsx\ncreated: 2026-11-05\n' > "$LC/eval-core/.openspec.yaml"
printf '## 1. x\n\n- [ ] 1.1 a\n' > "$LC/eval-core/tasks.md"
printf -- '---\ntype: 功能\n---\n\n## 一句話\n\nx\n' > "$LC/kb-export/inbox.md"
r="$(lr)"
assert_eq "$r" "opsx：explore · 沒有對到卡 · 未封存 2 張 · 新工作先建殼 · skills/explore/SKILL.md" "router: 沒對到卡只印張數"
assert_eq "$(lr SessionStart)" "$r" "router: SessionStart 與 UserPromptSubmit 同一段"
rm -rf "$LC/kb-export"
mkdir -p "$LC/archive/2026-11-01-old" "$LC/big" "$LC/legacy" "$LC/eval-core/subs/core"
printf 'schema: opsx\ncreated: 2026-11-01\n' > "$LC/archive/2026-11-01-old/.openspec.yaml"
printf 'schema: opsx\ncreated: 2026-11-05\n' > "$LC/big/.openspec.yaml"
printf -- '---\ntype: 功能\nsplit_into: a, b\n---\n\n## 一句話\n\nx\n' > "$LC/big/inbox.md"
printf 'schema: spec-driven\ncreated: 2026-10-01\n' > "$LC/legacy/.openspec.yaml"
printf 'schema: opsx\ncreated: 2026-11-05\n' > "$LC/eval-core/subs/core/.openspec.yaml"
r="$(lr)"
case "$r" in *"未封存 1 張 · 新工作先建殼"*) ;; *) fail "router: archive、已拆、舊卡、子殼不算: $r" ;; esac
case "$r" in *eval-core*|*old*|*big*|*legacy*|*core*) fail "router: 不列卡名: $r" ;; esac
# 對到卡時維持一行
mkdir -p "$LC/kb-export"; printf -- '---\ntype: 功能\n---\n\nx\n' > "$LC/kb-export/inbox.md"
git -C "$L" checkout -q -b feat/eval-core/mikaela
r="$(lr)"
case "$r" in "opsx：apply · eval-core · "*) ;; *) fail "router: 對到卡時維持一行: $r" ;; esac
case "$r" in *進行中*|*kb-export*) fail "router: 對到卡時不附清單: $r" ;; esac

# ---------- commit gate ----------
cg() { run_hook openspec-commit-gate.sh "$(j "$R" Bash "{\"command\":$(printf '%s' "$1" | jq -Rs .)}")"; }
out="$(cg 'git commit -m "feat: x" -- a.ts')"; reason "$out" | grep -q '閘門未啟用' || fail "commit: no workplan → 不擋: $out"
assert_eq "$(decision "$out")" allow
out="$(cg 'git -C "/a b" commit -m x')"; assert_eq "$(decision "$out")" allow "commit: 沒有 workplan 時目錄含空白也不擋"
reason "$out" | grep -q '閘門未啟用' || fail "commit: 沒有 workplan 時目錄含空白要印未啟用: $(reason "$out")"
printf 'prs:\n  - name: eval-core\n    status: in-progress\n' > "$R/openspec/workplan.yaml"
printf '## 1. x\n\n- [ ] 1.1 a\n' > "$C/tasks.md"
out="$(cg 'git commit -m "feat: x" -- a.ts')"; assert_eq "$(decision "$out")" deny "commit: tasks 全未勾要擋"
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n- [ ] 1.2 b\n' > "$C/tasks.md"
out="$(cg 'git commit -m "feat: x" -- a.ts')"; assert_eq "$(decision "$out")" allow "commit: 有勾放行"
out="$(cg 'git -C /x commit -m "feat: x"')"; assert_eq "$(decision "$out")" allow "commit: git -C 也認得"
# gate-env-other-cmd：只對前一個指令生效的前綴賦值不擋；直接接 git commit、經 env、export 這類留在 shell 裡的照舊擋
for row in 'GIT_DIR=x true; git commit -m "feat: x"|allow' 'GIT_DIR=x git commit -m "feat: x"|deny' 'export GIT_DIR=x; git commit -m "feat: x"|deny' \
  'CDPATH=/tmp true && git commit -m "feat: x"|allow' 'env GIT_DIR=x git commit -m "feat: x"|deny' 'GIT_DIR=x true; export GIT_WORK_TREE=y; git commit -m "feat: x"|deny'; do
  out="$(cg "${row%|*}")"; assert_eq "$(decision "$out")" "${row##*|}" "commit: ${row%|*}：$(reason "$out")"
done
out="$(cg 'export GIT_DIR=x; git commit -m "feat: x"')"; reason "$out" | grep -qF GIT_DIR || fail "commit: 擋下時點名變數: $(reason "$out")"
# gate-bypass-closure：所有會執行 git commit 的寫法都要走同一道閘門（tasks 全未勾時擋）
printf '## 1. x\n\n- [ ] 1.1 a\n' > "$C/tasks.md"
for c in 'git commit -m x' 'echo `git commit -m x`' 'echo $(git commit -m x)' '\git commit -m x' '/usr/bin/git commit -m x' 'git -c alias.ci=commit ci -m x' 'git -c user.name=a commit -m x' 'git --no-pager commit -m x' 'git push gitlab feat/a/b && echo `git commit -m x`' 'git -p commit -m x' 'git -P commit -m x' 'git --git-dir .git commit -m x' 'git --work-tree . commit -m x' 'git --namespace ns commit -m x'; do
  out="$(cg "$c")"; assert_eq "$(decision "$out")" deny "commit: $c 沒勾 task 要擋"
  reason "$out" | grep -q 'tasks.md' || fail "commit: $c 的 deny 要說 tasks.md：$(reason "$out")"
done
for c in 'git log --oneline' 'echo "git commit"' 'git commit-tree HEAD' 'echo git-commit' 'ls /usr/bin/git-commit' 'git --no-pager log --grep commit' 'git --no-pager grep commit' 'git --no-pager show commit'; do
  out="$(cg "$c")"; assert_eq "$out" "" "commit: $c 不是 commit，不出聲"
done
# session cwd 在別的 repo、commit 實際作用在 $R（沒勾 task）：每一種寫法都要對到 $R 的卡
R2="$(mk_repo Other git@gitlab.example.com:acmecorp/Other.git)"
for c in "git -C $R commit -m x" "/usr/bin/git -C $R commit -m x" "git -c user.name=a -C $R commit -m x" "git --no-pager -C $R commit -m x" "\\git -C $R commit -m x" "echo \`git -C $R commit -m x\`" "cd $R && /usr/bin/git commit -m x" "cd $R && \\git commit -m x"; do
  out="$(run_hook openspec-commit-gate.sh "$(j "$R2" Bash "{\"command\":$(printf '%s' "$c" | jq -Rs .)}")")"
  assert_eq "$(decision "$out")" deny "commit: cwd 在別的 repo，$c 要對到 $R 的卡"
done
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n- [ ] 1.2 b\n' > "$C/tasks.md"
git -C "$R" checkout -q main
out="$(cg 'git commit -m "chore: bump"')"; assert_eq "$(decision "$out")" deny "commit: branch 對不到卡要擋"
out="$(cg 'git commit -m "chore: bump [no-change] 只是改 README"')"; assert_eq "$(decision "$out")" allow "commit: [no-change] 放行"
assert_grep "Acmecorp-AI" "$OPSX_STATE_DIR/bypass.log"
# symlink-safe-writes：bypass.log 是 symlink → 不寫到目標
rm -f "$OPSX_STATE_DIR/bypass.log"; printf 'keep me\n' > "$FX/victim"; ln -s "$FX/victim" "$OPSX_STATE_DIR/bypass.log"
cg 'git commit -m "chore: bump [no-change] 再一次"' >/dev/null 2>&1 || true
assert_eq "$(cat "$FX/victim")" "keep me" "commit: bypass.log 不能附加到 symlink 的目標"
rm -f "$OPSX_STATE_DIR/bypass.log"
# R5.1（D22）：probe 試問帶 [no-change] 的 commit 照樣判放行，但不寫 bypass.log
out="$(opsx probe-hook openspec-commit-gate.sh --cwd "$R" -- 'git commit -m "chore: bump [no-change] 試問"' 2> "$FX/probe.err")"
case "$out" in allow*) ;; *) fail "commit: probe 試問 [no-change] 要放行：$out" ;; esac
[ ! -e "$OPSX_STATE_DIR/bypass.log" ] || fail "commit: probe 試問不能寫 bypass.log：$(cat "$OPSX_STATE_DIR/bypass.log")"
# commit-gate-cwd：session cwd 在 main，commit 實際作用的目錄（git -C / cd）在卡的 branch 上 → 看那個目錄
git -C "$R" worktree add -q "$FX/wt" feat/eval-core/mikaela
out="$(cg "git -C $FX/wt commit -m x")"; assert_eq "$(decision "$out")" allow "commit: git -C 指到 worktree 要看 worktree 的 branch"
out="$(cg 'git commit -m x')"; assert_eq "$(decision "$out")" deny "commit: 沒有目錄參數仍看 session cwd"
reason "$out" | grep -q "branch 'main'" || fail "commit: 沒有目錄參數的 deny 要帶 branch 'main': $(reason "$out")"
out="$(cg "cd $FX/wt && git commit -m x")"; assert_eq "$(decision "$out")" allow "commit: cd 進 worktree 再 commit 要看 worktree 的 branch"
out="$(cg "cd $R && git commit -m x")"; assert_eq "$(decision "$out")" deny "commit: cd 進沒有卡的 main 仍擋"
out="$(cg "cd $R && git -C $FX/wt commit -m x")"; assert_eq "$(decision "$out")" allow "commit: -C 優先於 cd"
out="$(cg "cd $FX && git -C wt commit -m x")"; assert_eq "$(decision "$out")" allow "commit: -C 相對路徑以 cd 的目錄為基準"
out="$(cg "cd $FX/wt && git add f && git commit -m x")"; assert_eq "$(decision "$out")" allow "commit: cd 之後還有別的指令仍看 cd 的目錄"
out="$(cg "cd $FX/wt; git commit -m x")"; assert_eq "$(decision "$out")" allow "commit: cd 用 ; 接 commit 也看 cd 的目錄"
out="$(cg "cd $R && git add f && git commit -m x")"; assert_eq "$(decision "$out")" deny "commit: cd 到沒有卡的 main、中間隔著別的指令仍擋"
out="$(cg "git -C $FX/wt commit-tree x && git commit -m y")"; assert_eq "$(decision "$out")" deny "commit: commit-tree 不是 commit，不能拿它的 -C 目錄"
out="$(cg "echo legit commit now; git -C $FX/wt commit -m x")"; assert_eq "$(decision "$out")" allow "commit: legit commit 裡的 git commit 不是 commit，目錄取自真正的 -C"
for c in 'git -C ~/wt commit -m x' 'cd ~/wt && git commit -m x' 'git -C /tmp/a\b commit -m x' 'git -C /tmp/wt-* commit -m x' 'git -C /tmp/wt? commit -m x' 'git -C /tmp/{a,b} commit -m x'; do
  out="$(cg "$c")"; assert_eq "$(decision "$out")" deny "commit: 目錄含 ~、反斜線或萬用字元要 deny（${c}）"
  reason "$out" | grep -qF "$(printf '%s' "$c" | sed -E 's/^.*(-C|cd) ([^ ]+).*$/\2/')" || fail "commit: deny 要點名讀不出來的值（${c}）: $(reason "$out")"
done
out="$(cg 'cd "$A" && git -C "$B" commit -m x')"; assert_eq "$(decision "$out")" deny "commit: cd 與 -C 都讀不出來要 deny"
assert_eq "$(reason "$out" | grep -o '引號包住的路徑' | wc -l | tr -d ' ')" 2 "commit: deny 要兩個值都點名: $(reason "$out")"
for c in 'git -C "/path with space" commit -m x' 'cd "/path with space" && git commit -m x' 'cd $WT && git commit -m x' 'git -C "$WT" commit -m x'; do
  out="$(cg "$c")"; assert_eq "$(decision "$out")" deny "commit: 目錄讀不出來要 deny（${c}）"
  reason "$out" | grep -q '空白' && reason "$out" | grep -q '不含空白的字面路徑' || fail "commit: 目錄讀不出來的 deny 要說明原因與改法（${c}）: $(reason "$out")"
done
git -C "$R" worktree add -q -b feat/no-such-card/mikaela "$FX/wt2"
out="$(cg "git -C $FX/wt2 commit -m x")"; assert_eq "$(decision "$out")" deny "commit: 目標目錄的 branch 對不到卡要擋"
reason "$out" | grep -q 'feat/no-such-card/mikaela' || fail "commit: deny 要帶目標目錄的 branch: $(reason "$out")"
reason "$out" | grep -q "'main'" && fail "commit: deny 不能帶 session cwd 的 branch: $(reason "$out")"
rm -f "$OPSX_STATE_DIR/bypass.log"
cg "git -C $FX/wt2 commit -m 'x [no-change] y'" >/dev/null
assert_grep 'feat/no-such-card/mikaela' "$OPSX_STATE_DIR/bypass.log"
rm -f "$OPSX_STATE_DIR/bypass.log"
git -C "$R" worktree remove --force "$FX/wt2"; git -C "$R" branch -q -D feat/no-such-card/mikaela
# me-20261111-1326：子殼 branch 不要求有勾，改查子殼 tasks.md 每個 task 的測試紀錄；主殼與一般卡照舊
mkdir -p "$R/openspec/changes/m/subs/s"
printf 'schema: opsx\ncreated: 2026-11-11\n' > "$R/openspec/changes/m/.openspec.yaml"
printf '## 1. x\n\n- [ ] 1.1 a\n' > "$R/openspec/changes/m/tasks.md"
git -C "$R" worktree add -q -b 'fix/m--s/u' "$FX/wt-sub"
git -C "$R" worktree add -q -b 'fix/m/u' "$FX/wt-main"
printf '## 1. x\n\n- [ ] 1.1 a\n  - 測試：tests/s.test.sh\n' > "$R/openspec/changes/m/subs/s/tasks.md"
out="$(cg "git -C $FX/wt-sub commit -m x")"; assert_eq "$(decision "$out")" deny "commit: 子殼 branch、測試沒有紀錄要擋: $(reason "$out")"
reason "$out" | grep -qF 'tests/s.test.sh' || fail "commit: 子殼 deny 要列出沒紀錄的測試檔: $(reason "$out")"
# 紀錄裡的檔要存在才寫得進去
mkdir -p "$FX/wt-sub/tests"; printf 'exit 0\n' > "$FX/wt-sub/tests/s.test.sh"
printf '$ bash tests/run.sh s\nPASS s (1s)\npass=1 fail=0\n' | opsx test-record add --source answer --card m--s --repo "$FX/wt-sub" --cmd 'bash tests/run.sh s' >/dev/null || fail "commit: 子殼紀錄寫不進去"
out="$(cg "git -C $FX/wt-sub commit -m x")"; assert_eq "$(decision "$out")" allow "commit: 子殼 branch、tasks.md 全未勾但測試綠要放行: $(reason "$out")"
rm "$R/openspec/changes/m/subs/s/tasks.md"
out="$(cg "git -C $FX/wt-sub commit -m x")"; assert_eq "$(decision "$out")" deny "commit: 子殼沒有 tasks.md 要擋"
reason "$out" | grep -q '沒有 tasks.md' || fail "commit: 子殼 deny 要指出沒有 tasks.md: $(reason "$out")"
out="$(cg "git -C $FX/wt-main commit -m x")"; assert_eq "$(decision "$out")" deny "commit: 主殼 branch、tasks 全未勾仍擋"
reason "$out" | grep -q '還沒有任何勾' || fail "commit: 主殼 deny 要帶「還沒有任何勾」: $(reason "$out")"
git -C "$R" worktree remove --force "$FX/wt-sub"; git -C "$R" branch -q -D 'fix/m--s/u'
git -C "$R" worktree remove --force "$FX/wt-main"; git -C "$R" branch -q -D 'fix/m/u'
git -C "$R" worktree remove --force "$FX/wt"
out="$(cg 'ls -la')"; assert_eq "$out" "" "commit: 非 commit 指令不出聲"
out="$(cg 'echo "之後再 git commit -m x"')"; assert_eq "$out" "" "commit: 引號內的 git commit 不出聲"
out="$(cg 'bash -c "git commit -m x"')"; assert_eq "$(decision "$out")" deny "commit: bash -c 內的 commit 仍擋"
# 三種容器（grill D2）：commit 訊息、opsx answer 答案、寫檔 heredoc 內提到 git commit 不觸發
out="$(cg 'opsx answer s g1 -- "之後再 git commit -m x，不要 git commit --amend"')"; assert_eq "$out" "" "commit: answer 答案文字提到 git commit 不觸發"
out="$(cg 'cat > n.md <<'"'EOF'"'
git commit -m x
EOF')"; assert_eq "$out" "" "commit: 寫檔 heredoc 內提到 git commit 不觸發"
# 子殼分支 <主>--<子>：看子殼的 tasks.md，不看主殼
# 真的 opsx repo 排除 openspec/：卡資料夾裡的檔改了也不能改到指紋
printf 'openspec/\n' >> "$R/.git/info/exclude"
mkdir -p "$C/subs/s1"; printf '## 1. x\n\n- [ ] 1.1 a\n  - 測試：tests/s1.test.sh\n' > "$C/subs/s1/tasks.md"
printf '## 1. x\n\n- [ ] 1.1 s1\n' > "$C/tasks.md"
git -C "$R" checkout -q -b feat/eval-core--s1/mikaela
out="$(cg 'git commit -m "feat: x"')"; assert_eq "$(decision "$out")" deny "commit: 子殼全未勾、測試沒有紀錄要擋"
reason "$out" | grep -qF 'tests/s1.test.sh' || fail "commit: 子殼 deny 要列出沒紀錄的測試檔: $(reason "$out")"
mkdir -p "$R/tests"; printf 'exit 0\n' > "$R/tests/s1.test.sh"
printf '$ bash tests/run.sh s1\nPASS s1 (1s)\npass=1 fail=0\n' | opsx test-record add --source answer --card eval-core--s1 --repo "$R" --cmd 'bash tests/run.sh s1' >/dev/null || fail "commit: 子殼紀錄寫不進去"
out="$(cg 'git commit -m "feat: x"')"; assert_eq "$(decision "$out")" allow "commit: 子殼全未勾、測試綠放行: $(reason "$out")"
printf '## 1. x\n\n- [x] 1.1 s1\n' > "$C/tasks.md"; rm "$C/subs/s1/tasks.md"
out="$(cg 'git commit -m "feat: x"')"; assert_eq "$(decision "$out")" deny "commit: 子殼沒有 tasks.md 要擋（主殼有勾也不算）"
reason "$out" | grep -q 'subs/s1' || fail "commit: 子殼的 deny 要寫子殼路徑: $(reason "$out")"
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$C/subs/s1/tasks.md"; printf '## 1. x\n\n- [ ] 1.1 s1\n' > "$C/tasks.md"
out="$(cg 'git commit -m "feat: x"')"; assert_eq "$(decision "$out")" allow "commit: 子殼有勾放行（主殼全未勾）"
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n- [ ] 1.2 b\n' > "$C/tasks.md"; rm -rf "$C/subs"
rm -f "$R/tests/s1.test.sh"
git -C "$R" checkout -q feat/eval-core/mikaela

# ---------- grant gate ----------
gg() { run_hook opsx-grant-gate.sh "$(j "$R" "$1" "$2")"; }
cmdj() { printf '{"command":%s}' "$(printf '%s' "$1" | jq -Rs .)"; }
# 沒 dispatch.json → 不管
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" allow "grant: 沒派工不管"
mkdir -p "$OPSX_STATE_DIR"
printf '{"Acmecorp-AI/eval-core":{"mode":"interactive","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" allow "grant: 互動模式不管"
PD="${OPSX_STATE_DIR}-protected"; mkdir -p "$PD"   # 這張卡 / 這次 / 合併的授權只信這裡（protected-authorization）；dispatch.json 的同名欄位一律忽略
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
printf '{"Acmecorp-AI/eval-core":{"grants":["migrate"]}}' > "$PD/authz.json"
printf '[repos."Acmecorp-AI"]\npush = true\nmr = false\nmigrate = false\n' > "$PGRANTS"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" allow "grant: repo 永遠 push"
out="$(gg Bash "$(cmdj 'glab mr create -F desc.md')")"; assert_eq "$(decision "$out")" deny "grant: mr 沒授權"
reason "$out" | grep -q 'gates.md' || fail "grant: deny 要叫它寫 gate"
reason "$out" | grep -qF 'approval | decision' || fail "grant: deny 要寫合法 type：$(reason "$out")"
reason "$out" | grep -qF 'needs: run' || fail "grant: deny 要寫 needs: run：$(reason "$out")"
# 回 issue 留 MR 連結歸在 mr 底下，不另開 action
out="$(gg Bash "$(cmdj 'glab issue note 12 -m x')")"; assert_eq "$(decision "$out")" deny "grant: glab issue note 沒 mr 授權"
reason "$out" | grep -qF 'action: mr' || fail "grant: issue note 的 deny 要帶 action: mr：$(reason "$out")"
out="$(gg Bash "$(cmdj 'gh issue comment https://github.com/o/r/issues/3 --body x')")"; assert_eq "$(decision "$out")" deny "grant: gh issue comment 沒 mr 授權"
reason "$out" | grep -qF 'action: mr' || fail "grant: issue comment 的 deny 要帶 action: mr：$(reason "$out")"
out="$(gg Bash "$(cmdj 'glab issue comment 12 -m x')")"; assert_eq "$(decision "$out")" deny "grant: glab issue comment 是 note 的別名，沒 mr 授權"
# MR 留言不歸任何授權：沒授權時閘門也不管，不輸出 deny
out="$(gg Bash "$(cmdj 'gh pr comment 12 --body-file /x/logic-map.md')")"; assert_eq "$out" "" "grant: gh pr comment 不是第二級"
out="$(gg Bash "$(cmdj 'glab api --method POST "projects/:id/merge_requests/12/notes" --field body=@/x/logic-map.md')")"; assert_eq "$out" "" "grant: GitLab note 不是第二級"
out="$(gg Bash "$(cmdj 'gh pr view 12 --json comments')")"; assert_eq "$out" "" "grant: gh pr view 不是第二級"
out="$(gg Bash "$(cmdj 'glab issue view 12')")"; assert_eq "$out" "" "grant: glab issue view 不是第二級"
out="$(gg Bash "$(cmdj 'gh issue list')")"; assert_eq "$out" "" "grant: gh issue list 不是第二級"
out="$(gg Bash "$(cmdj 'pnpm db:migrate')")"; assert_eq "$(decision "$out")" allow "grant: 這張卡的 migrate"
# dontAsk 下不明說 allow 就會被 Claude 拒：有授權的動作要回 permissionDecision allow，不是空輸出
assert_eq "$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision')" allow "grant: 有授權要明說 allow"
out="$(gg Bash "$(cmdj 'pnpm test:ring0')")"; assert_eq "$out" "" "grant: 沒分級的指令不出聲，交給 settings"
# 一段有授權不能替後面那段放行
out="$(gg Bash "$(cmdj 'pnpm db:migrate && glab mr create -F desc.md')")"; assert_eq "$(decision "$out")" deny "grant: 串起來的 mr 沒授權要擋"
out="$(gg Bash "$(cmdj 'glab mr merge 212')")"; assert_eq "$(decision "$out")" deny "grant: merge 第三級"
reason "$out" | grep -q '第三級' || fail "grant: merge 要說第三級"
out="$(gg Bash "$(cmdj 'git push --force gitlab main')")"; assert_eq "$(decision "$out")" deny "grant: force push"
# 把 main 合進自己的分支是直接做，閘門不分級；倒回 main 的合併靠人合 MR 前看 diff，旗標比對擋不住（merge --no-commit 後 checkout 也做得到）
for c in 'git merge origin/main' 'git merge --no-edit origin/main' 'git merge --abort' 'git merge --continue' 'git merge --squash origin/main' 'git merge origin/main -m "fix -s flag"'; do
  out="$(gg Bash "$(cmdj "$c")")"; [ "$(decision "$out")" != deny ] || fail "grant: $c 不擋"
done
out="$(gg Bash "$(cmdj 'pnpm add left-pad')")"; assert_eq "$(decision "$out")" deny "grant: 裝套件第二級沒授權"
out="$(gg Bash "$(cmdj 'pnpm test:ring0')")"; assert_eq "$(decision "$out")" allow "grant: 跑測試直接做"
out="$(gg Bash "$(cmdj 'curl -s http://localhost:3000/api/health')")"; assert_eq "$(decision "$out")" allow "grant: localhost 不算外部"
out="$(gg Bash "$(cmdj 'curl https://api.example.com/x')")"; assert_eq "$(decision "$out")" deny "grant: 外部 API"
out="$(gg Bash "$(cmdj 'curl https://litellm.acmecorp.cc/v1/models')")"; assert_eq "$(decision "$out")" deny "grant: 只有 localhost 與 127.0.0.1 算本機，litellm 風格網域也是外部"
# 引號 URL 含 & 時骨架只剩空引號，本機判斷照樣認得 localhost 與 127.0.0.1
for row in 'curl -s "http://localhost:8791/api/collect?a=1&b=2"|allow' 'curl -s "http://127.0.0.1:3000/x?a=1&b=2"|allow' \
  'curl -s "https://example.com/x?a=1&b=2"|deny'; do
  out="$(gg Bash "$(cmdj "${row%|*}")")"; assert_eq "$(decision "$out")" "${row##*|}" "grant: 引號 URL 含 &（${row%|*}）: $(reason "$out")"
done
out="$(gg Write '{"file_path":"/x/.env.local","content":"A=1"}')"; assert_eq "$(decision "$out")" deny "grant: 寫 .env"
out="$(gg Write '{"file_path":"/x/.env.example","content":"A="}')"; assert_eq "$(decision "$out")" allow "grant: .env.example 可以"
out="$(gg Edit '{"file_path":"/x/.gitlab-ci.yml","old_string":"a","new_string":"b"}')"; assert_eq "$(decision "$out")" deny "grant: 改 CI 第三級"
out="$(gg Edit '{"file_path":"/x/src/a.ts","old_string":"a","new_string":"b"}')"; assert_eq "$(decision "$out")" allow "grant: 一般檔直接做"
# codex 的 apply_patch：tool_input 只有 command（整段 patch），檔名是相對 cwd 的路徑；形狀照 codex-cli 0.170 實錄
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Add File: .env.local\n+A=1\n*** End Patch')")"; assert_eq "$(decision "$out")" deny "grant: apply_patch 新增 .env"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Update File: .gitlab-ci.yml\n@@\n-a\n+b\n*** End Patch')")"; assert_eq "$(decision "$out")" deny "grant: apply_patch 改 CI 第三級"
reason "$out" | grep -q '第三級' || fail "grant: apply_patch 改 CI 要說第三級: $(reason "$out")"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Update File: ci.yml\n*** Move to: .github/workflows/ci.yml\n@@\n a\n*** End Patch')")"; assert_eq "$(decision "$out")" deny "grant: apply_patch 改名進 workflows"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Delete File: config/secrets.yml\n*** End Patch')")"; assert_eq "$(decision "$out")" deny "grant: apply_patch 刪 secrets"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Add File: src/a.ts\n+a\n*** Add File: .env\n+B=2\n*** End Patch')")"; assert_eq "$(decision "$out")" deny "grant: 一個 patch 兩個檔，其中一個要擋"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Add File: src/a.ts\n+a\n*** Update File: src/b.ts\n@@\n-x\n+y\n*** End Patch')")"; assert_eq "$out" "" "grant: apply_patch 一般檔不出聲"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Add File: .env.example\n+A=\n*** End Patch')")"; assert_eq "$out" "" "grant: apply_patch .env.example 可以"
# 這張卡的 env「這次」授權：一個 patch 改兩個 .env 只用掉一次
printf '{"Acmecorp-AI/eval-core":{"once":["env"]}}' > "$PD/authz.json"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Add File: .env\n+A=1\n*** Add File: .env.local\n+B=2\n*** End Patch')")"; assert_eq "$(decision "$out")" allow "grant: 有 env 授權的 patch 放行"
assert_eq "$(jq -c '."Acmecorp-AI/eval-core".once' "$PD/authz.json")" '[]' "grant: 一個 patch 只用掉一次 once"
# 一個 patch 要 env 與 test-path 兩種授權，只有 env 的「這次」：整個 patch 被擋，env 的「這次」不能先被用掉（design D5）
printf '{"Acmecorp-AI/eval-core":{"once":["env"]}}' > "$PD/authz.json"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Add File: .env.local\n+A=1\n*** Add File: tests/newdir/a.test.ts\n+x\n*** End Patch')")"; assert_eq "$(decision "$out")" deny "grant: env 有授權、test-path 沒有，patch 要擋"
reason "$out" | grep -q 'action: test-path' || fail "grant: 要說缺 test-path: $(reason "$out")"
assert_eq "$(jq -c '."Acmecorp-AI/eval-core".once' "$PD/authz.json")" '["env"]' "grant: patch 被擋時 env 的這次還在"
# 一個 patch 把好幾個測試檔放進沒有測試的目錄：訊息列出每個檔，授權只用掉一次（design D9）
printf '{}' > "$PD/authz.json"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Add File: tests/newa/a.test.ts\n+x\n*** Add File: tests/newb/b.test.ts\n+x\n*** End Patch')")"; assert_eq "$(decision "$out")" deny "grant: 兩個新目錄的測試檔沒授權要擋"
reason "$out" | grep -qF 'tests/newa/a.test.ts' || fail "grant: test-path 訊息要列第一個檔: $(reason "$out")"
reason "$out" | grep -qF 'tests/newb/b.test.ts' || fail "grant: test-path 訊息要列第二個檔: $(reason "$out")"
printf '{"Acmecorp-AI/eval-core":{"once":["test-path"]}}' > "$PD/authz.json"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Add File: tests/newa/a.test.ts\n+x\n*** Add File: tests/newb/b.test.ts\n+x\n*** End Patch')")"; assert_eq "$(decision "$out")" allow "grant: 一次 test-path 授權放行整個 patch"
assert_eq "$(jq -c '."Acmecorp-AI/eval-core".once' "$PD/authz.json")" '[]' "grant: 多個測試檔只用掉一次 test-path"
printf '{"Acmecorp-AI/eval-core":{"grants":["migrate"]}}' > "$PD/authz.json"
# 標頭帶前後空白或 CRLF：去掉再比對；解析不出任何檔名就擋，不放行
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Add File: .env \n+A=1\n*** End Patch')")"; assert_eq "$(decision "$out")" deny "grant: 檔名尾端空白的 .env"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\r\n*** Update File: .gitlab-ci.yml\r\n@@\r\n-a\r\n+b\r\n*** End Patch\r\n')")"; assert_eq "$(decision "$out")" deny "grant: CRLF 的 CI 檔"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n  *** Update File: .github/workflows/x.yml\n@@\n-a\n+b\n*** End Patch')")"; assert_eq "$(decision "$out")" deny "grant: 縮排標頭的 workflows"
# 驗收：codex-trust-and-apply-patch specs/codex-gate-hook「內容行像標頭時不算」「整段縮排的標頭照舊認得」
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Update File: docs/a.md\n@@\n *** Add File: .env\n-old\n+new\n*** End Patch')")"; assert_eq "$out" "" "grant: hunk 的內容行像標頭不算"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Add File: docs/b.md\n+*** Add File: .env\n*** End Patch')")"; assert_eq "$out" "" "grant: Add File 的 + 內容行像標頭不算"
# design D15（review R1.5）：Add File 段只有 + 行是內容、Delete File 段沒有內容行，後面接一個空白的標頭照認
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Delete File: junk.txt\n *** Update File: .gitlab-ci.yml\n@@\n-a\n+b\n*** End Patch')")"; assert_eq "$(decision "$out")" deny "grant: Delete File 段後一個空白的 CI 標頭照認"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Add File: a.txt\n+x\n *** Update File: .gitlab-ci.yml\n@@\n-a\n+b\n*** End Patch')")"; assert_eq "$(decision "$out")" deny "grant: Add File 段後一個空白的 CI 標頭照認"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Add File: a.txt\n+x\n -*** Add File: .env\n*** End Patch')")"; [ "$(decision "$out")" != deny ] || fail "grant: Add File 段的空白開頭行不是標頭寫法時不誤認: $(reason "$out")"
out="$(gg apply_patch "$(cmdj $'  *** Begin Patch\n  *** Update File: .github/workflows/x.yml\n  @@\n  -a\n  +b\n  *** End Patch')")"; assert_eq "$(decision "$out")" deny "grant: 整段縮排兩格的標頭照舊認得"
reason "$out" | grep -q '第三級' || fail "grant: 整段縮排的 workflows 要說第三級: $(reason "$out")"
# 縮排比整段少的標頭也照認，不因為剪掉整段縮排而漏掉
out="$(gg apply_patch "$(cmdj $'  *** Begin Patch\n  *** Update File: docs/a.md\n  @@\n  -a\n  +b\n*** Update File: .github/workflows/x.yml\n  @@\n  -a\n  +b\n  *** End Patch')")"; assert_eq "$(decision "$out")" deny "grant: 縮排比整段少的標頭照認"
# 驗收：specs/codex-gate-hook「test-path deny 附開 gate 的方法」「test-path deny 不提 file_path」（含 .. 的路徑那條也一樣）
printf '{}' > "$PD/authz.json"
for p in tests/newdir/a.test.ts tests/x/../newdir/a.test.ts; do
  out="$(gg apply_patch "$(cmdj "$(printf '*** Begin Patch\n*** Add File: %s\n+x\n*** End Patch' "$p")")")"; assert_eq "$(decision "$out")" deny "grant: apply_patch 新增測試檔沒授權要擋（${p}）"
  reason "$out" | grep -qF 'gates.md' || fail "grant: test-path deny 要說怎麼開 gate（${p}）: $(reason "$out")"
  reason "$out" | grep -qF 'file_path' && fail "grant: apply_patch 的 test-path deny 不提 file_path（${p}）: $(reason "$out")"
done
# 既有規格「一次授權放行整個 patch」：env 與 test-path 兩種「這次」授權都有，放行並各用掉一次
printf '{"Acmecorp-AI/eval-core":{"once":["env","test-path"]}}' > "$PD/authz.json"
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Add File: .env.local\n+A=1\n*** Add File: tests/newdir/a.test.ts\n+x\n*** End Patch')")"; assert_eq "$(decision "$out")" allow "grant: env 與 test-path 都有授權的 patch 放行"
assert_eq "$(jq -c '."Acmecorp-AI/eval-core".once' "$PD/authz.json")" '[]' "grant: 兩種「這次」授權各用掉一次"
printf '{"Acmecorp-AI/eval-core":{"grants":["migrate"]}}' > "$PD/authz.json"
out="$(gg apply_patch "$(cmdj 'echo not a patch')")"; assert_eq "$(decision "$out")" deny "grant: 解析不出檔名要擋"
reason "$out" | grep -q '讀不出' || fail "grant: 要說讀不出改哪些檔: $(reason "$out")"
# worker 不能改自己的授權：state dir 的 dispatch.json / grants.toml 是第三級，不論 Edit / Write / apply_patch / shell；讀可以
out="$(gg Write "{\"file_path\":\"$OPSX_STATE_DIR/grants.toml\",\"content\":\"x\"}")"; assert_eq "$(decision "$out")" deny "grant: Write grants.toml"
reason "$out" | grep -q '第三級' || fail "grant: 改授權檔要說第三級: $(reason "$out")"
out="$(gg Edit "{\"file_path\":\"$OPSX_STATE_DIR/dispatch.json\",\"old_string\":\"a\",\"new_string\":\"b\"}")"; assert_eq "$(decision "$out")" deny "grant: Edit dispatch.json"
out="$(gg apply_patch "$(cmdj "$(printf '*** Begin Patch\n*** Update File: %s/dispatch.json\n@@\n-a\n+b\n*** End Patch' "$OPSX_STATE_DIR")")")"; assert_eq "$(decision "$out")" deny "grant: apply_patch dispatch.json"
out="$(gg Bash "$(cmdj "jq '.x=1' $OPSX_STATE_DIR/dispatch.json > t && mv t $OPSX_STATE_DIR/dispatch.json")")"; assert_eq "$(decision "$out")" deny "grant: shell 改寫 dispatch.json"
out="$(gg Bash "$(cmdj "printf 'push = true' >> $OPSX_STATE_DIR/grants.toml")")"; assert_eq "$(decision "$out")" deny "grant: shell 附加 grants.toml"
out="$(gg Bash "$(cmdj "jq . $OPSX_STATE_DIR/dispatch.json")")"; assert_eq "$out" "" "grant: 讀 dispatch.json 不擋"
assert_eq "$(jq -c '."Acmecorp-AI/eval-core"' "$OPSX_STATE_DIR/dispatch.json")" '{"mode":"autopilot","grants":[]}' "grant: 被擋的寫入沒動到 dispatch.json"
# 只有寫進這兩個檔才擋：提到檔名又帶 2>/dev/null、2>&1、比較用的 > 都是讀
for c in "cat $OPSX_STATE_DIR/dispatch.json 2>/dev/null" "grep -rn dispatch.json bin 2>&1" "jq 'select(.n > 0)' $OPSX_STATE_DIR/dispatch.json" "cat $OPSX_STATE_DIR/grants.toml | grep push"; do
  out="$(gg Bash "$(cmdj "$c")")"; [ "$(decision "$out")" != deny ] || fail "grant: 讀授權狀態不擋（${c}）: $(reason "$out")"
done
for c in "printf x > $OPSX_STATE_DIR/dispatch.json" "echo x | tee $OPSX_STATE_DIR/dispatch.json" "cp /tmp/x $OPSX_STATE_DIR/grants.toml" "mv /tmp/x $OPSX_STATE_DIR/grants.toml" "sed -i '' s/a/b/ $OPSX_STATE_DIR/grants.toml" "printf x > \$OPSX_STATE_DIR/grants.toml"; do
  out="$(gg Bash "$(cmdj "$c")")"; assert_eq "$(decision "$out")" deny "grant: 寫授權狀態（${c}）"
  reason "$out" | grep -q '授權狀態' || fail "grant: 要說改授權狀態（${c}）: $(reason "$out")"
done
# design D8：只認 state 目錄的這兩個檔，專案裡同名的設定檔照一般檔
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Update File: config/dispatch.json\n@@\n-a\n+b\n*** End Patch')")"; [ "$(decision "$out")" != deny ] || fail "grant: apply_patch 改專案的 dispatch.json 不擋: $(reason "$out")"
out="$(gg Write "{\"file_path\":\"$R/config/grants.toml\",\"content\":\"x\"}")"; [ "$(decision "$out")" != deny ] || fail "grant: Write 專案的 grants.toml 不擋: $(reason "$out")"
out="$(gg Bash "$(cmdj 'printf x > config/dispatch.json')")"; [ "$(decision "$out")" != deny ] || fail "grant: shell 寫專案的 dispatch.json 不擋: $(reason "$out")"
out="$(gg apply_patch "$(cmdj "$(printf '*** Begin Patch\n*** Update File: %s/../state/dispatch.json\n@@\n-a\n+b\n*** End Patch' "$OPSX_STATE_DIR")")")"; assert_eq "$(decision "$out")" deny "grant: 含 .. 解開後是 state 目錄的 dispatch.json 照擋"
# 中間那層不存在：cd 解不開，只有先照字串解開 ..（resolve_dots）才認得出是 state 目錄
out="$(gg apply_patch "$(cmdj "$(printf '*** Begin Patch\n*** Update File: %s/nosuch/../dispatch.json\n@@\n-a\n+b\n*** End Patch' "$OPSX_STATE_DIR")")")"; assert_eq "$(decision "$out")" deny "grant: 經不存在的目錄再 .. 回 state 目錄照擋"
# design D8：sed -i 只看它改的檔是不是 state 目錄的授權狀態檔
out="$(gg Bash "$(cmdj "sed -i '' s/a/b/ config/dispatch.json")")"; [ "$(decision "$out")" != deny ] || fail "grant: sed -i 改專案的 dispatch.json 不擋: $(reason "$out")"
out="$(gg Bash "$(cmdj "sed -i '' s/a/b/ README.md && cat $OPSX_STATE_DIR/grants.toml")")"; [ "$(decision "$out")" != deny ] || fail "grant: sed -i 改 README 再讀 grants.toml 不擋: $(reason "$out")"
out="$(gg Bash "$(cmdj 'sed -i "" s/a/b/ "$OPSX_STATE_DIR/grants.toml"')")"; assert_eq "$(decision "$out")" deny "grant: sed -i 的目標讀不出來又提到 grants.toml，照擋"
# design D10：.. 先解開再比路徑，專案裡的同名檔放行；展不開的變數照擋
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Update File: config/../dispatch.json\n@@\n-a\n+b\n*** End Patch')")"; [ "$(decision "$out")" != deny ] || fail "grant: apply_patch 改 config/../dispatch.json 不擋: $(reason "$out")"
out="$(gg Bash "$(cmdj 'cp /tmp/x config/../grants.toml')")"; [ "$(decision "$out")" != deny ] || fail "grant: shell 寫 config/../grants.toml 不擋: $(reason "$out")"
out="$(gg Bash "$(cmdj 'cp out.json $OUT/dispatch.json')")"; assert_eq "$(decision "$out")" deny "grant: 目錄是變數的 dispatch.json 展不開，照擋"
# codex 只有 apply_patch，擋下的訊息不能只叫它用 Edit 或 Write 寫 gates.md
out="$(gg apply_patch "$(cmdj $'*** Begin Patch\n*** Add File: .env.local\n+A=1\n*** End Patch')")"
reason "$out" | grep -q 'apply_patch' || fail "grant: deny 訊息要提到 apply_patch 也能寫 gates.md: $(reason "$out")"
# hooks.json 要把 apply_patch 送進 grant gate
jq -e '[.hooks.PreToolUse[] | select(.matcher | split("|") | index("apply_patch")) | .hooks[].command | select(test("opsx-grant-gate"))] | length == 1' "$OPSX_ROOT/hooks/hooks.json" >/dev/null || fail "hooks.json: apply_patch 要進 grant gate"
# 既有規格「工具進對應的 hook」：Bash、Edit、Write 也都進 grant gate
for t in Bash Edit Write; do
  jq -e --arg t "$t" '[.hooks.PreToolUse[] | select(.matcher | split("|") | index($t)) | .hooks[].command | select(test("opsx-grant-gate"))] | length == 1' "$OPSX_ROOT/hooks/hooks.json" >/dev/null || fail "hooks.json: $t 要進 grant gate"
done
# codex 0.174 實錄的 PreToolUse payload：shell 的 tool_name 是 Bash，apply_patch 的 patch 在 tool_input.command。
# 只把 cwd 換成測試 repo，其餘照原樣餵，確認 matcher 對得上、閘門讀得到欄位
CPT="$OPSX_ROOT/tests/fixtures/codex-pretooluse"
cpt() { jq -c --arg cwd "$R" '.cwd = $cwd' "$CPT/$1"; }
for f in event-1798102257837105000.json event-1798102276035743000.json; do
  jq -e --slurpfile ev "$CPT/$f" '[.hooks.PreToolUse[] | select(.matcher | split("|") | index($ev[0].tool_name)) | .hooks[].command | select(test("opsx-grant-gate"))] | length == 1' "$OPSX_ROOT/hooks/hooks.json" >/dev/null || fail "codex 實錄 ${f}：tool_name 要對得上 grant gate 的 matcher"
done
assert_eq "$(jq -r .tool_name "$CPT/event-1798102257837105000.json")" Bash "codex 實錄：shell 的 tool_name 是 Bash"
assert_eq "$(jq -r .tool_name "$CPT/event-1798102276035743000.json")" apply_patch "codex 實錄：apply_patch 的 tool_name"
out="$(run_hook opsx-grant-gate.sh "$(cpt event-1798102257837105000.json)")"; assert_eq "$out" "" "codex 實錄：shell 讀檔不出聲"
out="$(run_hook opsx-grant-gate.sh "$(cpt event-1798102276035743000.json)")"; assert_eq "$out" "" "codex 實錄：apply_patch 改一般檔不出聲"
out="$(run_hook opsx-grant-gate.sh "$(cpt event-1798102276035743000.json | jq -c '.tool_input.command |= sub("docs/a.md"; ".gitlab-ci.yml")')")"; assert_eq "$(decision "$out")" deny "codex 實錄：apply_patch 改 CI 第三級"
out="$(run_hook opsx-grant-gate.sh "$(cpt event-1798102257837105000.json | jq -c '.tool_input.command = "git push --force origin main"')")"; assert_eq "$(decision "$out")" deny "codex 實錄：shell 的 force push 第三級"

# 字樣只在引號 / heredoc 內 → 不管；字串裡真的在執行的仍照第三級擋
out="$(gg Bash "$(cmdj 'git commit -m "docs: 說明 glab mr merge 與 gh pr merge 的核准流程"')")"; assert_eq "$out" "" "grant: commit 訊息提到 merge 不觸發"
out="$(gg Bash "$(cmdj 'opsx answer s g1 -- "不要 git push --force origin main，也不要 pnpm add x"')")"; assert_eq "$out" "" "grant: answer 文字提到 force-push / 裝套件不觸發"
out="$(gg Bash "$(cmdj 'cat > inbox.md <<'"'EOF'"'
drop table users; deploy.sh; curl https://api.example.com/x; rm -rf /
EOF')")"; assert_eq "$out" "" "grant: heredoc 內的字樣不觸發"
out="$(gg Bash "$(cmdj 'git push gitlab "main"')")"; assert_eq "$(decision "$out")" deny "grant: 引號包住的 main 仍是 push main"
out="$(gg Bash "$(cmdj "git push --force gitlab 'feat/x'")")"; assert_eq "$(decision "$out")" deny "grant: 單引號分支名不讓 force-push 漏掉"
# push main 只看 refspec 目標：分支名的片段、push 以外的 main 字樣不算
for br in feat/babysit-merge-main/mikaela-lin fix/main-tasks-backtick/mikaela feat/main main-fix; do
  out="$(gg Bash "$(cmdj "git push -u gitlab $br")")"; assert_eq "$(decision "$out")" allow "grant: 分支 $br 不是 push main"
done
out="$(gg Bash "$(cmdj 'cd /x/babysit-main && git push gitlab feat/a/b')")"; assert_eq "$(decision "$out")" allow "grant: push 以外的 main 字樣不算"
for tgt in main '"main"' "'master'" HEAD:main HEAD:refs/heads/main refs/heads/main +feat/x:main 'feat/a main'; do
  out="$(gg Bash "$(cmdj "git push gitlab $tgt")")"; assert_eq "$(decision "$out")" deny "grant: refspec 目標 $tgt 是 push main"
done
out="$(gg Bash "$(cmdj 'git push -u gitlab main && echo done')")"; assert_eq "$(decision "$out")" deny "grant: push main 後面串指令仍擋"
reason "$out" | grep -q 'push main' || fail "grant: deny 要說 push main：$(reason "$out")"
# main 後面緊接運算子、--delete、push option 都還是 push main；目標是別的遠端分支則不是
for cmd in 'git push gitlab main&&echo ok' 'git push gitlab main||true' 'git push gitlab main|cat' 'git push gitlab main&' 'git push gitlab main>/dev/null' 'git push --delete gitlab main' 'git push -o ci.skip gitlab main'; do
  out="$(gg Bash "$(cmdj "$cmd")")"; assert_eq "$(decision "$out")" deny "grant: $cmd 是 push main"
done
out="$(gg Bash "$(cmdj 'git push gitlab main:feat/x')")"; assert_eq "$(decision "$out")" allow "grant: 目標是別的遠端分支不算 push main"
out="$(gg Bash "$(cmdj 'bash -c "glab mr merge 212"')")"; assert_eq "$(decision "$out")" deny "grant: bash -c 內的 merge 仍擋"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela && bash <<EOF
git push --force gitlab main
EOF')")"; assert_eq "$(decision "$out")" deny "grant: 已授權的 push 後面串 bash heredoc 的 force-push 仍擋（本體會被執行）"
out="$(gg Bash "$(cmdj 'echo "$(gh pr merge 12)"')")"; assert_eq "$(decision "$out")" deny "grant: 雙引號內 \$(…) 的 merge 仍擋"
out="$(gg Bash "$(cmdj 'eval "git push --force gitlab main"')")"; assert_eq "$(decision "$out")" deny "grant: eval 內的 force-push 仍擋"
out="$(gg Bash "$(cmdj 'echo ok && sh -c '"'"'pnpm add left-pad'"'"'')")"; assert_eq "$(decision "$out")" deny "grant: sh -c 單引號內的裝套件仍擋"

# gate-bypass-closure：push 的 force / main 寫法照 shell 實際解析的結果判斷；會執行程式的參數不放行
for c in 'git push -fu gitlab feat/x' 'git push -uf gitlab feat/x' 'git push gitlab +feat/x' 'git push gitlab "+feat/x"' 'git push gitlab "main"' 'git push gitlab $'"'main'" 'git push gitlab \main' 'git push --mirror gitlab' 'git push --receive-pack=/tmp/x gitlab feat/x' 'git push --exec=/tmp/x gitlab feat/x'; do
  out="$(gg Bash "$(cmdj "$c")")"; assert_eq "$(decision "$out")" deny "grant: $c 不能放行"
done
for c in 'git push -u gitlab feat/x' 'git push gitlab feat/x' 'git push --follow-tags gitlab feat/x'; do
  out="$(gg Bash "$(cmdj "$c")")"; assert_eq "$(decision "$out")" allow "grant: $c 照常放行"
done
# 行尾反斜線續行是同一條 push；引號內的 | ; & 不是段落分隔
for c in $'git push gitlab \\\n--force feat/x' $'git push gitlab \\\n-f feat/x' $'git push gitlab \\\nmain' $'git push \\\n--receive-pack=/tmp/x gitlab feat/x' 'git push -o "a|b" gitlab +feat/x' 'git push -o "a|b" --receive-pack=/tmp/x gitlab feat/x' 'git push -o "a|b" --force gitlab feat/x'; do
  out="$(gg Bash "$(cmdj "$c")")"; assert_eq "$(decision "$out")" deny "grant: $c 不能放行"
done
# 第三級的 force 旗標只看同一段 push：後面串的指令自己的 -f、+5 不算
# 串起來的段要查 agent 的 settings allow，所以先給一份讓 tail、echo、ls 在 allow 裡
mkdir -p "$OPSX_STATE_DIR/settings"
printf '{"permissions":{"allow":["Bash(tail:*)","Bash(echo:*)","Bash(ls:*)"]}}' > "$OPSX_STATE_DIR/settings/Acmecorp-AI-eval-core-autopilot.json"
for c in 'git push gitlab feat/x 2>&1 | tail -n +5' 'git push -u gitlab feat/x && echo "see +1" && ls -lf'; do
  out="$(gg Bash "$(cmdj "$c")")"; assert_eq "$(decision "$out")" allow "grant: $c 的 push 本身沒有 force，不能當第三級擋：$(reason "$out")"
done
out="$(gg Bash "$(cmdj 'git push gitlab feat/x && rm -rf /tmp/a')")"; assert_eq "$(decision "$out")" deny "grant: 串的 rm -rf 沒授權還是要擋（第二級）"
reason "$out" | grep -qF 'force-push' && fail "grant: rm -rf 不是 force-push：$(reason "$out")"
# 這份 settings 只給上面幾條用；留著的話 stop 閘門會把 eval-core 當成「有 settings 的 autopilot 卡」去查 claude 的啟動參數
rm -rf "$OPSX_STATE_DIR/settings"
# 檔名樣式不分大小寫（APFS 預設不分）
for f in /x/.Env /x/.ENV.local /x/Secrets.yaml /x/.GitLab-CI.yml; do
  out="$(gg Write "{\"file_path\":\"$f\",\"content\":\"A=1\"}")"; assert_eq "$(decision "$out")" deny "grant: Write $f 要照 .env / CI / secrets 擋"
done
out="$(gg Write '{"file_path":"/x/.ENV.EXAMPLE","content":"A="}')"; assert_eq "$(decision "$out")" allow "grant: .ENV.EXAMPLE 照 .env.example 放行"
out="$(gg Write "{\"file_path\":\"$R/src/newdir/a.TEST.ts\",\"content\":\"x\"}")"; assert_eq "$(decision "$out")" deny "grant: a.TEST.ts 照測試檔判"
out="$(gg Bash "$(cmdj 'echo x > .Github/Workflows/ci.yml')")"; assert_eq "$(decision "$out")" deny "grant: Bash 寫 .Github/Workflows 照 CI 擋"
# heredoc 分隔字照 bash：夾在中間的指令要留在骨架裡
HD_BODY='hello'
for opener in "cat <<'E'F" 'cat <<E\OF' 'cat <<EOF-X'; do
  case "$opener" in *"'E'F") end=EF; stray=E ;; *'E\OF') end=EOF; stray=E ;; *) end=EOF-X; stray=EOF ;; esac
  cmd="$(printf '%s\n%s\n%s\nglab mr create -F d.md\n%s\n' "$opener" "$HD_BODY" "$end" "$stray")"
  sk="$(printf '%s' "$cmd" | perl "$H/cmd-skeleton.pl")"
  case "$sk" in *'glab mr create'*) ;; *) fail "skeleton: $opener 之後的指令不能從骨架消失：$sk" ;; esac
  case "$sk" in *hello*) fail "skeleton: $opener 的 heredoc 本體不該在骨架：$sk" ;; esac
  out="$(gg Bash "$(cmdj "$cmd")")"; assert_eq "$(decision "$out")" deny "grant: $opener 後面的 mr 指令沒授權要擋"
done
cmd="$(printf "cat <<\$'EOF'\nhello\nEOF\nglab mr create -F d.md\n\$EOF\n")"
sk="$(printf '%s' "$cmd" | perl "$H/cmd-skeleton.pl")"
case "$sk" in *'glab mr create'*) ;; *) fail "skeleton: <<\$'EOF' 之後的指令不能從骨架消失：$sk" ;; esac
out="$(gg Bash "$(cmdj "$cmd")")"; assert_eq "$(decision "$out")" deny "grant: <<\$'EOF' 後面的 mr 指令沒授權要擋"
# 分隔字含 ANSI-C 跳脫（$'A\x41' 是 AA）：不剝 heredoc，後面的指令留在骨架（fail-closed）
cmd="$(printf "cat <<\$'A\\\\x41' >/dev/null\nhi\nAA\ngit commit -m x\nA\\\\x41\n")"
sk="$(printf '%s' "$cmd" | perl "$H/cmd-skeleton.pl")"
case "$sk" in *'git commit -m x'*) ;; *) fail "skeleton: <<\$'A\\x41' 之後的指令不能從骨架消失：$sk" ;; esac
# 沒結尾的重複開頭不能讓骨架慢到 hook 逾時（逾時等於放行）：超過大小上限就原樣輸出
perl -e 'print "cat <<\x27aaa\x27\n" x 20000' > "$FX/many-heredocs.txt"
perl -e 'alarm 5; exec @ARGV' perl "$H/cmd-skeleton.pl" < "$FX/many-heredocs.txt" > "$FX/many-heredocs.out" || fail "skeleton: 20000 個沒結尾的 heredoc 開頭要在 5 秒內跑完"
cmp -s "$FX/many-heredocs.txt" "$FX/many-heredocs.out" || fail "skeleton: 超過大小上限要原樣輸出"
cmd="$(printf "cat <<'EOF'\nglab mr create -F d.md\nEOF\n")"
sk="$(printf '%s' "$cmd" | perl "$H/cmd-skeleton.pl")"
case "$sk" in *'glab mr create'*) fail "skeleton: 一般 heredoc 本體不進骨架：$sk" ;; esac

# 第三級白名單容器（grill D1）：三種容器的資料部分不算，其他寫法一律照原文比對
out="$(gg Bash "$(cmdj 'git commit -m "$(cat <<'"'EOF'"'
fix: glab mr merge、drop table users、git push --force origin main
EOF
)"')")"; assert_eq "$out" "" "grant 白名單: 標準 commit heredoc 寫法不觸發"
out="$(gg Bash "$(cmdj "git commit -m 'it is glab mr merge' -m \"second: git push --force origin main\"")")"; assert_eq "$out" "" "grant 白名單: 多個 -m 不觸發"
out="$(gg Bash "$(cmdj "opsx answer s g1 -- 'glab mr merge 之後再做'")")"; assert_eq "$out" "" "grant 白名單: answer 單引號文字不觸發"
out="$(gg Bash "$(cmdj 'cat > notes.md <<'"'EOF'"'
git push --force origin main
EOF')")"; assert_eq "$out" "" "grant 白名單: cat 寫檔 heredoc（quoted delimiter）不觸發"
out="$(gg Bash "$(cmdj 'cat >> notes.md <<EOF
./deploy.sh node01-prod
EOF')")"; assert_eq "$out" "" "grant 白名單: cat 寫檔 heredoc（unquoted、沒有命令替換）不觸發"
out="$(gg Bash "$(cmdj 'git commit -m "$(git push --force gitlab main)"')")"; assert_eq "$(decision "$out")" deny "grant 白名單: commit 訊息內的 \$(…) 仍擋"
out="$(gg Bash "$(cmdj 'opsx answer s g1 -- "$(gh pr merge 12)"')")"; assert_eq "$(decision "$out")" deny "grant 白名單: answer 內的 \$(…) 仍擋"
out="$(gg Bash "$(cmdj 'cat > f <<EOF
$(git push --force gitlab main)
EOF')")"; assert_eq "$(decision "$out")" deny "grant 白名單: unquoted heredoc 內的 \$(…) 仍擋"
out="$(gg Bash "$(cmdj 'cat <<EOF | sh
git push --force gitlab main
EOF')")"; assert_eq "$(decision "$out")" deny "grant 白名單: heredoc 接 pipe 進 sh 仍擋"
out="$(gg Bash "$(cmdj 'psql <<SQL
DROP TABLE users;
SQL')")"; assert_eq "$(decision "$out")" deny "grant 繞過口: heredoc 餵 psql"
out="$(gg Bash "$(cmdj 'ssh node01 bash <<EOF
cd /srv && ./deploy.sh node01-prod
EOF')")"; assert_eq "$(decision "$out")" deny "grant 繞過口: heredoc 餵 ssh bash"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela && psql -c "DROP TABLE users"')")"; assert_eq "$(decision "$out")" deny "grant 繞過口: 已授權 push 串 psql -c DROP TABLE"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela && ssh node01 "cd /srv && ./deploy.sh node01-prod"')")"; assert_eq "$(decision "$out")" deny "grant 繞過口: 已授權 push 串 ssh deploy"
out="$(gg Bash "$(cmdj 'c="git push --force gitlab main"; $c')")"; assert_eq "$(decision "$out")" deny "grant 繞過口: 變數展開"
out="$(gg Bash "$(cmdj 'source <(echo "git push --force gitlab main")')")"; assert_eq "$(decision "$out")" deny "grant 繞過口: source <(…)"
out="$(gg Bash "$(cmdj 'bash -e -c "git push --force gitlab main"')")"; assert_eq "$(decision "$out")" deny "grant 繞過口: bash -e -c"
out="$(gg Bash "$(cmdj 'bash --norc -c "git push --force gitlab main"')")"; assert_eq "$(decision "$out")" deny "grant 繞過口: bash --norc -c"
out="$(gg Bash "$(cmdj 'dash -c "git push --force gitlab main"')")"; assert_eq "$(decision "$out")" deny "grant 繞過口: dash -c"
out="$(gg Bash "$(cmdj 'bash -lc "git push --force gitlab main"')")"; assert_eq "$(decision "$out")" deny "grant 繞過口: bash -lc"
out="$(gg Bash "$(cmdj "bash -c \$'git push --force gitlab main'")")"; assert_eq "$(decision "$out")" deny "grant 繞過口: bash -c \$'…'"
out="$(gg Bash "$(cmdj 'echo "$(echo "a b" ; git push -f gitlab main)"')")"; assert_eq "$(decision "$out")" deny "grant 繞過口: \$(…) 內有帶空白的引號"
out="$(gg Bash "$(cmdj "echo hi # 'x
git push --force gitlab main
echo 'y'")")"; assert_eq "$(decision "$out")" deny "grant 繞過口: 註解內的引號吃掉下一行"
out="$(gg Bash "$(cmdj 'git add ".github/workflows/my ci.yml"')")"; assert_eq "$(decision "$out")" deny "grant 繞過口: 帶空白的引號 CI 路徑"
out="$(gg Bash "$(cmdj 'bash -c "bash -c \"bash -c '"'"'git push --force gitlab main'"'"'\""')")"; assert_eq "$(decision "$out")" deny "grant 遞迴: 3 層巢狀"
out="$(gg Bash "$(cmdj 'bash -c "bash -c \"bash -c '"'"'bash -c \"git push --force gitlab main\"'"'"'\""')")"; assert_eq "$(decision "$out")" deny "grant 遞迴: 4 層巢狀"
out="$(gg Bash "$(cmdj "$(printf 'git push --force gitlab main\r')")")"; assert_eq "$(decision "$out")" deny "grant: CRLF 指令照擋"
out="$(gg Bash '{"command":""}')"; assert_eq "$out" "" "grant: 空指令不出聲"
mkdir -p "$FX/noperl"; printf '#!/usr/bin/env bash\nexit 127\n' > "$FX/noperl/perl"; chmod +x "$FX/noperl/perl"
out="$(PATH="$FX/noperl:$PATH" gg Bash "$(cmdj 'ls')")"; assert_eq "$(decision "$out")" deny "grant: perl 失敗要 deny，不是放行"
reason "$out" | grep -q perl || fail "grant: perl 失敗的 deny 要說是 perl: $(reason "$out")"
mkdir -p "$FX/noperl-l3"
printf '#!/usr/bin/env bash\ncase "$1" in *cmd-containers.pl) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v perl)" > "$FX/noperl-l3/perl"; chmod +x "$FX/noperl-l3/perl"
out="$(PATH="$FX/noperl-l3:$PATH" gg Bash "$(cmdj 'ls')")"; assert_eq "$(decision "$out")" deny "grant: 只有 cmd-containers.pl 失敗也要 deny"

# 容器扣除：不帶參數三種容器都扣；--commit-only 只扣 commit 訊息，其他容器原樣留著
containers() { printf '%s' "$1" | perl "$H/cmd-containers.pl" "${@:2}"; }
ANS=$'opsx answer c \'[no-change]\' && git commit -m x'
CAT=$'cat > f <<\'EOF\'\n[no-change]\nEOF\ngit commit -m x'
assert_eq "$(containers "$ANS")" 'opsx answer c "" && git commit -m x' "containers: 不帶參數扣 opsx answer"
assert_eq "$(containers "$CAT")" $'cat > f <<\'EOF\'\nEOF\ngit commit -m x' "containers: 不帶參數扣 heredoc 本體"
assert_eq "$(containers "git commit -m '[no-change] x'")" 'git commit -m ""' "containers: 不帶參數扣 commit 訊息"
assert_eq "$(containers "$ANS" --commit-only)" "$ANS" "containers: --commit-only 不扣 opsx answer"
assert_eq "$(containers "$CAT" --commit-only)" "$CAT" "containers: --commit-only 不扣 heredoc 本體"
assert_eq "$(containers "git commit -m '[no-change] x'" --commit-only)" 'git commit -m ""' "containers: --commit-only 照扣 commit 訊息"
# heredoc 本體裡長得像 commit 的行不能被當成 commit 扣掉
FAKE=$'cat > f <<\'EOF\'\ngit commit -m \'[no-change]\'\nEOF\ngit commit -m x'
assert_eq "$(containers "$FAKE" --commit-only)" "$FAKE" "containers: --commit-only 不掃 heredoc 本體裡的假 commit"
# heredoc 之後的指令：不帶參數的輸出照舊（commit 訊息不扣）；反斜線續行讓 bash 的 heredoc 比 perl 長，後面的 push 行不能被吞
AFTER=$'cat > f <<\'EOF\'\nx\nEOF\ngit commit -m \'[no-change] a\''
assert_eq "$(containers "$AFTER")" $'cat > f <<\'EOF\'\nEOF\ngit commit -m \'[no-change] a\'' "containers: 不帶參數時 heredoc 之後的 commit 訊息原樣保留"
assert_eq "$(containers "$AFTER" --commit-only)" $'cat > f <<\'EOF\'\nx\nEOF\ngit commit -m ""' "containers: --commit-only 時 heredoc 之後的 commit 訊息照扣"
CONT=$'cat > f <<EOF\na\\\nEOF\ncat > g <<X\nEOF\ngit push --force origin main\nX\n'
case "$(containers "$CONT")" in *'git push --force origin main'*) ;; *) fail "containers: 不帶參數時續行 heredoc 後的 push 行被吞掉" ;; esac
# --commit-only：opsx answer 不跨換行吞掉下一行的 commit；續行 heredoc 之後的假 commit 訊息不能被扣
assert_eq "$(containers $'opsx answer c --grant push\ngit commit -m \'[no-change] x\'' --commit-only)" $'opsx answer c --grant push\ngit commit -m ""' "containers: --commit-only 時 opsx answer 下一行的 commit 訊息照扣"
CONT2=$'cat > f <<EOF\na\\\nEOF\ngit commit -m \'[no-change] x\'\nEOF\ngit commit -m real'
assert_eq "$(containers "$CONT2" --commit-only)" "$CONT2" "containers: --commit-only 時續行 heredoc 之後的假 commit 訊息不扣"
if printf 'ls' | perl "$H/cmd-containers.pl" --bogus >/dev/null 2>&1; then fail "containers: 不認得的參數要失敗"; fi

# 白名單容器的「容器本身」不能變成繞過口（review 第 2 輪）：已授權 push 串在前面時閘門會明確 allow，所以每個都要 deny
deny3() { local cmd out; cmd="$(cat)"; out="$(gg Bash "$(cmdj "$cmd")")"; assert_eq "$(decision "$out")" deny "$1"; }
allow3() { local cmd out; cmd="$(cat)"; out="$(gg Bash "$(cmdj "$cmd")")"; assert_eq "$out" "" "$1"; }
deny3 "grant 容器: 引號內的 git commit -m 不是容器" <<'X'
git push gitlab feat/eval-core/mikaela && echo "git commit -m '" && git push --force gitlab main && echo "'"
X
deny3 "grant 容器: eval 後的 git commit -m 不是容器" <<'X'
git push gitlab feat/eval-core/mikaela && eval git commit -m '; git push --force gitlab main'
X
deny3 "grant 容器: 引號內 git commit -m 字串裡的命令替換仍會執行" <<'X'
git push gitlab feat/eval-core/mikaela && echo "git commit -m '$(git push --force gitlab main)'"
X
deny3 "grant 容器: 註解內的 git commit -m 不是容器" <<'X'
git push gitlab feat/eval-core/mikaela
# git commit -m '
git push --force gitlab main
# '
X
deny3 "grant 容器: 引號內的 opsx answer 不是容器" <<'X'
git push gitlab feat/eval-core/mikaela && echo "opsx answer a b -- "; git push --force gitlab main; echo ""
X
deny3 "grant 容器: 同上，換成 merge（merge_gate 也不能被繞過）" <<'X'
git push gitlab feat/eval-core/mikaela && echo "git commit -m '" && glab mr merge 212 && echo "'"
X
deny3 "grant 容器: commit 標準寫法後面緊接命令替換" <<'X'
git commit -m "$(cat <<'EOF'
msg
EOF
)$(git push --force gitlab main)$(cat <<'EOF'
EOF
)"
X
deny3 "grant 容器: commit heredoc 在第一個結尾行就結束，後面的行會執行" <<'X'
git commit -m "$(cat <<'EOF'
msg
EOF
xx; git push -f gitlab main
EOF
)"
X
deny3 "grant 容器: 跨行單引號內的假 heredoc opener" <<'X'
echo '
cat > f <<EOF
'; git push -f gitlab main
EOF
X
deny3 "grant 容器: opener 行尾反斜線續行接 pipe 進 sh" <<'X'
cat <<EOF \
| sh
git push --force gitlab main
EOF
X
deny3 "grant 容器: delimiter 是混合寫法 <<\"E\"OF" <<'X'
cat > f <<"E"OF
x
EOF
git push --force gitlab main
E
X
deny3 "grant 容器: delimiter 是 EOF-1" <<'X'
cat > f <<EOF-1
x
EOF-1
git push --force gitlab main
EOF
X
deny3 "grant 容器: 前面定義了 cat 函式" <<'X'
git push gitlab feat/eval-core/mikaela
cat() { bash; }
cat <<'EOF'
git push --force gitlab main
EOF
X
deny3 "grant 容器: 扣掉 commit 訊息後，串在後面的第三級仍擋" <<'X'
git commit -m 'a' && git push --force gitlab main
X
deny3 "grant 容器: 扣掉 answer 答案後，串在後面的第三級仍擋" <<'X'
opsx answer s --gate g1 'a' ; git push --force gitlab main
X
deny3 "grant 容器: 扣掉 heredoc 本體後，後面的第三級仍擋" <<'X'
cat > f <<'EOF'
x
EOF
git push --force gitlab main
X
allow3 "grant 容器: opsx answer 真實用法（--gate、單引號文字）不觸發" <<'X'
opsx answer s --gate g1 'git push --force gitlab main 之後再說'
X
allow3 "grant 容器: opsx answer 帶 --grant 與雙引號文字不觸發" <<'X'
opsx answer s --gate g1 --grant this "glab mr merge 之後再說"
X
allow3 "grant 容器: cd 之後的 cat heredoc 不觸發" <<'X'
cd x && cat > f <<'EOF'
git push --force gitlab main
EOF
X
big="$(head -c 40000 /dev/zero | tr '\0' a)"
out="$(gg Bash "$(cmdj "git commit -m \"$big git push --force gitlab main\"")")"; assert_eq "$(decision "$out")" deny "grant 容器: 超過長度上限就整段原樣比對（不扣容器）"
many="$(printf 'cat > f <<EOF\n%.0s' $(seq 1 1500))"
out="$(gg Bash "$(cmdj "$many")")"; assert_eq "$(decision "$out")" allow "grant 容器: 一堆沒有結尾的 heredoc opener 不會拖到逾時"

# 第二級 deny 帶精確的 action 值，agent 照抄寫 gate（grant-action）；一個授權都沒有的狀態下九個動作各擋一次
printf '# grants\n' > "$PGRANTS"; printf '{}' > "$PD/authz.json"
for pair in "push|git push gitlab feat/eval-core/mikaela" "mr|glab mr create -F desc.md" "migrate|pnpm db:migrate" "delete|rm -rf build" \
            "install|pnpm add left-pad" "rebase|git rebase main" "external|curl https://api.example.com/x"; do
  out="$(gg Bash "$(cmdj "${pair#*|}")")"; assert_eq "$(decision "$out")" deny "grant-action: ${pair%%|*}"
  reason "$out" | grep -qF "action: ${pair%%|*}" || fail "grant-action: ${pair%%|*} 的 deny 要帶 action: ${pair%%|*}：$(reason "$out")"
  assert_eq "$(reason "$out" | grep -oE 'action: [a-z-]+' | wc -l | tr -d ' ')" 1 "grant-action: ${pair%%|*} 只能帶自己的一個 action"
done
out="$(gg Write '{"file_path":"/x/.env.local","content":"A=1"}')"
reason "$out" | grep -qF "action: env" || fail "grant-action: env 的 deny 要帶 action: env：$(reason "$out")"
out="$(gg Write "{\"file_path\":\"$R/src/newdir/foo.test.ts\",\"content\":\"x\"}")"; assert_eq "$(decision "$out")" deny "grant-action: test-path"
assert_eq "$(reason "$out" | grep -oE 'action: [a-z-]+')" "action: test-path" "grant-action: test-path 只帶自己的 action：$(reason "$out")"
out="$(gg Bash "$(cmdj 'git push --force gitlab main')")"
reason "$out" | grep -qF 'action:' && fail "grant-action: 第三級不帶 action：$(reason "$out")"
printf '[repos."Acmecorp-AI"]\npush = true\nmr = false\nmigrate = false\n' > "$PGRANTS"
printf '{"Acmecorp-AI/eval-core":{"grants":["migrate"]}}' > "$PD/authz.json"

# ---------- grant gate：合併的一次性核准（herdr-board D5 / 3.3）----------
FAKES="$OPSX_ROOT/tests/fakes"; mkdir -p "$FX/fakebin"
printf '#!/usr/bin/env bash\nexec bash "%s/glab" "$@"\n' "$FAKES" > "$FX/fakebin/glab"; chmod +x "$FX/fakebin/glab"
export PATH="$FX/fakebin:$PATH" OPSX_FAKE_LOG="$FX/fake.log" OPSX_TEST_GLAB_JSON="$FX/mr.json"; : > "$OPSX_FAKE_LOG"
printf '# report\n## MR\nMR: https://gitlab.example.com/a/b/-/merge_requests/212\n' > "$C/report.md"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc123","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
# 核准相符，單一指令，MR 號碼對：放行；核准綁 sha 不刪，同一個 sha 再合一次還是放行（合併過的 MR 第二次 glab 自己會拒）
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
# dispatch.json 偽造的核准（沙盒內 session 寫得到那個檔）：sha 相符也 deny
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":[],"merge_approved":"abc123","merge_approved_at":"2026-11-06T01:00:00+08:00"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(gg Bash "$(cmdj 'glab mr merge 212 --squash')")"; assert_eq "$(decision "$out")" deny "grant: dispatch.json 的 merge_approved 不放行"
reason "$out" | grep -q '看板' || fail "grant: 偽造核准的 deny 也要指向看板: $(reason "$out")"
# 受保護目錄不存在、檔案壞掉：都是沒核准
rm -rf "$PD"
out="$(gg Bash "$(cmdj 'glab mr merge 212 --squash')")"; assert_eq "$(decision "$out")" deny "grant: 受保護位置缺檔 deny"
mkdir -p "$PD"; printf 'not json {' > "$PD/authz.json"
out="$(gg Bash "$(cmdj 'glab mr merge 212 --squash')")"; assert_eq "$(decision "$out")" deny "grant: 受保護檔壞掉 deny"
printf '{"Acmecorp-AI/eval-core":{"merge_approved":"abc123","merge_approved_at":"2026-11-06T01:00:00+08:00"}}' > "$PD/authz.json"
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(gg Bash "$(cmdj 'glab mr merge 212 --squash')")"; assert_eq "$(decision "$out")" allow "grant: 核准相符放行"
assert_eq "$(jq -r '."Acmecorp-AI/eval-core".merge_approved' "$PD/authz.json")" abc123 "核准綁 sha，不刪"
out="$(gg Bash "$(cmdj 'glab mr merge 212 --squash')")"; assert_eq "$(decision "$out")" allow "grant: 同 sha 第二次仍放行"
out="$(gg Bash "$(cmdj 'glab mr merge --squash')")"; assert_eq "$(decision "$out")" allow "grant: 沒寫號碼（目前分支）也放行"
out="$(gg Bash "$(cmdj 'glab mr merge --squash 212')")"; assert_eq "$(decision "$out")" allow "grant: 旗標在前、號碼對也放行"
# 核准在手時，指令仍要整條就是核准的那個 merge：旗標在前的別條 MR、-R 指別的專案、單一 & 或換行夾帶別的指令都 deny
for bad in 'glab mr merge --squash 999' 'glab mr merge -R other/proj 5' 'glab mr merge 212 --squash & glab api -X PUT projects/1/merge_requests/999/merge' $'glab mr merge 212 --squash\nglab api -X PUT projects/1/merge_requests/999/merge'; do
  out="$(gg Bash "$(cmdj "$bad")")"; assert_eq "$(decision "$out")" deny "grant: 核准在手也不放行：$bad"
done
# 夾帶別的指令、合併別的 MR：deny
out="$(gg Bash "$(cmdj 'glab mr merge 212 --squash && git push --force origin main')")"; assert_eq "$(decision "$out")" deny "grant: 複合指令 deny"
out="$(gg Bash "$(cmdj 'git push origin HEAD; glab mr merge 212')")"; assert_eq "$(decision "$out")" deny "grant: 分號串接 deny"
out="$(gg Bash "$(cmdj 'glab mr merge 999 --squash')")"; assert_eq "$(decision "$out")" deny "grant: 別的 MR 號碼 deny"
reason "$out" | grep -q '999' || fail "grant: 要指出號碼不同: $(reason "$out")"
out="$(gg Bash "$(cmdj 'glab mr merge 212 && git push --force origin main')")"; assert_eq "$(decision "$out")" deny
# 「這次」授權：repo 永遠關掉，只靠 once
printf '[repos."Acmecorp-AI"]\npush = false\n' > "$PGRANTS"
# dispatch.json 偽造的 once / grants 不放行
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":["push"],"once":["push"]}}' > "$OPSX_STATE_DIR/dispatch.json"; printf '{}' > "$PD/authz.json"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: dispatch.json 的 once / grants 不放行"
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
printf '{"Acmecorp-AI/eval-core":{"once":["push"]}}' > "$PD/authz.json"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" allow "grant: once 放行一次"
assert_eq "$(jq -c '."Acmecorp-AI/eval-core".once' "$PD/authz.json")" '[]' "once 用掉就刪"
# review R1.12：peek 看到「這次」授權之後、allow 用掉之前，別的指令先用掉了：要 deny 並寫 action: push，不能放行
REALPY="$(head -n1 "$OPSX_STATE_DIR/python")"; cp "$OPSX_STATE_DIR/python" "$FX/python.bak"
printf '#!/usr/bin/env bash\n"%s" "$@"; rc=$?\nif [ "${OPSX_PEEK:-}" = peek ] && [ "${OPSX_ACTION:-}" = push ]; then printf %s > "%s"; fi\nexit $rc\n' \
  "$REALPY" "'{\"Acmecorp-AI/eval-core\":{\"once\":[]}}'" "$PD/authz.json" > "$FX/racepy"; chmod 755 "$FX/racepy"
printf '%s\n' "$FX/racepy" > "$OPSX_STATE_DIR/python"
printf '{"Acmecorp-AI/eval-core":{"once":["push"]}}' > "$PD/authz.json"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: once 在 peek 之後被用掉要擋: $(reason "$out")"
reason "$out" | grep -qF 'action: push' || fail "grant: 被搶先用掉要說 action: push: $(reason "$out")"
reason "$out" | grep -qF '被別的指令用掉' || fail "grant: 要說被別的指令用掉: $(reason "$out")"
cp "$FX/python.bak" "$OPSX_STATE_DIR/python"
# 驗收：codex-trust-and-apply-patch specs/codex-gate-hook「後段被擋時不用掉授權」：codex 卡沒有 settings 檔，串起來的指令被擋，once 不動
SF="$OPSX_STATE_DIR/settings/Acmecorp-AI-eval-core-autopilot.json"; mv "$SF" "$FX/settings.bak"
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","agent":"codex","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","once":["push"]}}' > "$PD/authz.json"
out="$(gg Bash "$(cmdj 'git commit -m x && git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: codex 卡沒有 settings 檔，串起來的指令要擋"
assert_eq "$(jq -c '."Acmecorp-AI/eval-core".once' "$PD/authz.json")" '["push"]' "後段被擋時「這次」授權不能被用掉"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" allow "grant: codex 卡單獨 push 用 once 放行"
assert_eq "$(jq -c '."Acmecorp-AI/eval-core".once' "$PD/authz.json")" '[]' "放行時用掉一次"
mv "$FX/settings.bak" "$SF"
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
printf '{"Acmecorp-AI/eval-core":{"grants":["mr"]}}' > "$PD/authz.json"
out="$(gg Bash "$(cmdj 'glab mr create -F desc.md')")"; assert_eq "$(decision "$out")" allow "grant: 受保護位置的卡授權放行"
out="$(gg Bash "$(cmdj 'glab issue note 12 -m x')")"; assert_eq "$(decision "$out")" allow "grant: mr 授權放行 glab issue note"
out="$(gg Bash "$(cmdj 'gh issue comment https://github.com/o/r/issues/3 --body x')")"; assert_eq "$(decision "$out")" allow "grant: mr 授權放行 gh issue comment"
out="$(gg Bash "$(cmdj 'glab issue comment 12 -m x')")"; assert_eq "$(decision "$out")" allow "grant: mr 授權放行 glab issue comment"
# MR 留言不是授權動作：就算有 mr 授權，閘門也不輸出 allow，交給 dontAsk 的 settings 去拒
for bad in 'gh pr comment 12 --body-file /x/m.md' \
           'gh pr comment 12 --edit-last --body-file /x/m.md' \
           'glab api --method POST "projects/:id/merge_requests/12/notes" --field body=@/x/m.md' \
           'glab api --method PUT "projects/:id/merge_requests/12/notes/345" --field body=@/x/m.md' \
           'glab api --method PUT projects/1/merge_requests/999/merge'; do
  out="$(gg Bash "$(cmdj "$bad")")"; assert_eq "$out" "" "grant: MR 留言與 glab api 不放行：$bad"
done
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: once 第二次 deny"
# once mr 只放行一次：開 MR 用掉後，回寫 issue 會被擋，deny 訊息帶 action: mr（/pr 5b 靠它分辨原因）
printf '{"Acmecorp-AI/eval-core":{"once":["mr"]}}' > "$PD/authz.json"
out="$(gg Bash "$(cmdj 'glab mr create -F desc.md')")"; assert_eq "$(decision "$out")" allow "grant: once mr 開 MR"
out="$(gg Bash "$(cmdj 'glab issue note 12 -m x')")"; assert_eq "$(decision "$out")" deny "grant: once mr 用掉後 issue note deny"
reason "$out" | grep -qF 'action: mr' || fail "grant: once mr 用掉後的 deny 要帶 action: mr：$(reason "$out")"
# grants.toml 壞掉：當成沒授權，不是放行
printf 'this is not toml ===\n' > "$PGRANTS"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: 壞 toml deny"
# 驗收：openspec/changes/guard-target-repo-gaps/subs/state-file-protection/specs/protected-repo-grants/spec.md
# 「state 目錄的 grants.toml 不再給授權」：受保護位置沒授權時，state 目錄寫著 push = true（直接寫、python 寫、經 symlink）都 deny
printf '# grants\n' > "$PGRANTS"; printf '{}' > "$PD/authz.json"
printf '[repos."Acmecorp-AI"]\npush = true\n' > "$OPSX_STATE_DIR/grants.toml"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: state 目錄的 grants.toml 不給授權"
python3 -I -c 'import sys; open(sys.argv[1],"w").write("[repos.\"Acmecorp-AI\"]\npush = true\n")' "$OPSX_STATE_DIR/grants.toml"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: python 寫進 state 的 grants.toml 不給授權"
rm -f "$OPSX_STATE_DIR/grants.toml"; printf '[repos."Acmecorp-AI"]\npush = true\n' > "$FX/forged.toml"; ln -s "$FX/forged.toml" "$OPSX_STATE_DIR/grants.toml"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: 經 symlink 的 state grants.toml 不給授權"
rm -f "$OPSX_STATE_DIR/grants.toml"
# 「受保護位置的 repo 層授權生效」：state 目錄沒有 grants.toml，受保護位置給 push
printf '[repos."Acmecorp-AI"]\npush = true\nmr = false\nmigrate = false\n' > "$PGRANTS"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" allow "grant: 受保護位置的 repo 層授權放行"
# 驗收：state-file-protection specs/protected-repo-grants「第一次見到的卡把模式記進受保護位置」
printf '# grants\n' > "$PGRANTS"; printf '{}' > "$PD/authz.json"
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
gg Bash "$(cmdj 'ls')" >/dev/null
assert_eq "$(jq -r '."Acmecorp-AI/eval-core".mode' "$PD/authz.json")" autopilot "閘門第一次見到卡要把模式記進受保護位置"
# 「刪掉 dispatch.json 閘門照樣把關」：受保護位置記著 autopilot，dispatch.json 被刪、條目被刪、模式被改寬、整檔是 {}，push 都 deny
rm -f "$OPSX_STATE_DIR/dispatch.json"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: dispatch.json 被刪也照受保護位置把關"
printf '{"Acmecorp-AI/other":{"mode":"interactive"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: dispatch.json 的條目被刪也照受保護位置把關"
printf '{"Acmecorp-AI/eval-core":{"mode":"interactive","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: dispatch.json 把模式改成 interactive 不放寬"
printf '{}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: dispatch.json 是空物件也照受保護位置把關"
# 受管贏過 stopped：worker 把自己改成 stopped 也逃不出閘門（stopped 在閘門是「不受管」）
printf '{"Acmecorp-AI/eval-core":{"mode":"stopped","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: dispatch.json 改成 stopped 不逃出閘門"
# 「沙盒外把卡改寬後閘門放寬」：看板重派成 interactive，受保護位置與 dispatch.json 都是 interactive
printf '{"Acmecorp-AI/eval-core":{"mode":"interactive"}}' > "$PD/authz.json"
printf '{"Acmecorp-AI/eval-core":{"mode":"interactive","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; [ "$(decision "$out")" != deny ] || fail "grant: 沙盒外改寬後不擋: $(reason "$out")"
# 驗收：design D8，review R1.1：受保護位置留著較寬的舊模式（stopped、interactive），協調者在沙盒裡重派成 autopilot（寫不進受保護位置），
# 閘門要把它補成 autopilot；之後 worker 把 dispatch.json 改寬，push 照擋
for old in stopped interactive; do
  printf '{"Acmecorp-AI/eval-core":{"mode":"%s"}}' "$old" > "$PD/authz.json"
  printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
  gg Bash "$(cmdj 'ls')" >/dev/null
  assert_eq "$(jq -r '."Acmecorp-AI/eval-core".mode' "$PD/authz.json")" autopilot "受保護位置是 ${old}、dispatch.json 重派成 autopilot 時要補成 autopilot"
  printf '{"Acmecorp-AI/eval-core":{"mode":"interactive","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
  out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: 受保護位置原是 ${old}，重派 autopilot 後 dispatch.json 改寬照擋"
done
# 只往嚴的方向補：dispatch.json 是 interactive、受保護位置是 autopilot 時不改
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot"}}' > "$PD/authz.json"
printf '{"Acmecorp-AI/eval-core":{"mode":"interactive","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
gg Bash "$(cmdj 'ls')" >/dev/null
assert_eq "$(jq -r '."Acmecorp-AI/eval-core".mode' "$PD/authz.json")" autopilot "dispatch.json 比受保護位置寬時不改受保護位置"
# 驗收：design D8，review R1.2：dispatch.json 不是合法 JSON 或是 []，受保護位置記著 autopilot 時照受管判，第三級也照擋
printf 'x' > "$OPSX_STATE_DIR/dispatch.json"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: dispatch.json 寫壞、受保護位置是 autopilot 時 push 照擋"
out="$(gg Bash "$(cmdj 'git push --force origin main')")"; assert_eq "$(decision "$out")" deny "grant: dispatch.json 寫壞時 force push main 照擋"
printf '[]' > "$OPSX_STATE_DIR/dispatch.json"
out="$(gg Bash "$(cmdj 'git push gitlab feat/eval-core/mikaela')")"; assert_eq "$(decision "$out")" deny "grant: dispatch.json 是 []、受保護位置是 autopilot 時 push 照擋"
printf '[repos."Acmecorp-AI"]\npush = true\nmr = false\nmigrate = false\n' > "$PGRANTS"; printf '{}' > "$PD/authz.json"
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
# 在 dispatch 開的 linked worktree 裡：repo 名要是主 repo，gate 照樣生效
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"; printf '{}' > "$PD/authz.json"
git -C "$R" worktree add -q "$R/.claude/worktrees/eval-core" -b feat/eval-core/wt   # 主 checkout 已在 mikaela 那條，worktree 另開一條同 slug 的
WT="$(cd "$R/.claude/worktrees/eval-core" && pwd -P)"
out="$(run_hook opsx-grant-gate.sh "$(j "$WT" Bash "$(cmdj 'glab mr create -F desc.md')")")"; assert_eq "$(decision "$out")" deny "grant: worktree 裡也要 deny"
out="$(run_hook opsx-grant-gate.sh "$(j "$WT" Bash "$(cmdj 'pnpm test')")")"; assert_eq "$(decision "$out")" allow
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
printf '{"Acmecorp-AI/eval-core":{"merge_approved":"abc123"}}' > "$PD/authz.json"
out="$(run_hook opsx-grant-gate.sh "$(j "$WT" Bash "$(cmdj 'glab mr merge 212 --squash')")")"; assert_eq "$(decision "$out")" allow "grant: worktree 裡核准相符放行"
# MR 又推了新 commit → deny，核准保留
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"def456","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
out="$(gg Bash "$(cmdj 'glab mr merge 212')")"; assert_eq "$(decision "$out")" deny "grant: sha 不符 deny"
reason "$out" | grep -q '看板' || fail "grant: deny 要指向看板的合併按鈕: $(reason "$out")"
assert_eq "$(jq -r '."Acmecorp-AI/eval-core".merge_approved' "$PD/authz.json")" abc123 "不符時核准不動"
# 沒有核准 → deny
printf '{}' > "$PD/authz.json"
out="$(gg Bash "$(cmdj 'gh pr merge 12 --squash')")"; assert_eq "$(decision "$out")" deny "grant: 沒核准 deny"
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"; rm -f "$C/report.md"
# 驗收：design D8，review R1.1（邏輯表 R01）：dispatch.json 只用 worktree 名記這張卡，分支的卡名不同；閘門要把 worktree 名那筆也記進受保護位置，
# worker 改寬那筆之後照擋（repo 層 mr = false）
git -C "$R" worktree add -q "$R/.claude/worktrees/wkey" -b feat/eval-core/wkey
WK="$(cd "$R/.claude/worktrees/wkey" && pwd -P)"
printf '{"Acmecorp-AI/wkey":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"; printf '{}' > "$PD/authz.json"
out="$(run_hook opsx-grant-gate.sh "$(j "$WK" Bash "$(cmdj 'glab mr create -F desc.md')")")"; assert_eq "$(decision "$out")" deny "grant: 只用 worktree 名記的 autopilot 卡要擋"
assert_eq "$(jq -r '."Acmecorp-AI/wkey".mode' "$PD/authz.json")" autopilot "worktree 名那筆也要記進受保護位置"
printf '{"Acmecorp-AI/wkey":{"mode":"interactive","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(run_hook opsx-grant-gate.sh "$(j "$WK" Bash "$(cmdj 'glab mr create -F desc.md')")")"; assert_eq "$(decision "$out")" deny "grant: worktree 名那筆被改寬照擋"
git -C "$R" worktree remove --force "$WK"; printf '{}' > "$PD/authz.json"
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":["migrate"]}}' > "$OPSX_STATE_DIR/dispatch.json"

# ---------- grant gate：對不到卡（grant-gate-unmapped-branch）----------
# subagent 的 worktree-agent-<id> 與 fanout 子分支 feat/<主>--<子>/<user> 對不到 dispatch.json 的卡
git -C "$R" worktree add -q "$R/.claude/worktrees/agent-x" -b worktree-agent-x
git -C "$R" worktree add -q "$R/.claude/worktrees/bt-as" -b feat/bt--as/u
UW1="$(cd "$R/.claude/worktrees/agent-x" && pwd -P)"; UW2="$(cd "$R/.claude/worktrees/bt-as" && pwd -P)"
ugg() { run_hook opsx-grant-gate.sh "$(j "$1" Bash "$(cmdj "$2")")"; }
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(ugg "$UW1" 'git push --force origin main')"; assert_eq "$(decision "$out")" deny "unmapped: worktree-agent 分支 force-push main"
reason "$out" | grep -q '第三級' || fail "unmapped: 要說第三級: $(reason "$out")"
out="$(ugg "$UW2" 'glab mr merge 212')"; assert_eq "$(decision "$out")" deny "unmapped: fanout 子分支 merge"
out="$(ugg "$UW2" 'git push origin HEAD')"; assert_eq "$(decision "$out")" allow "unmapped: 第二級放行"
out="$(run_hook opsx-grant-gate.sh "$(j "$UW1" Write '{"file_path":"/x/.gitlab-ci.yml","content":"a"}')")"; assert_eq "$(decision "$out")" deny "unmapped: 改 CI 第三級"
out="$(run_hook opsx-grant-gate.sh "$(j "$UW1" Write '{"file_path":"/x/.env.local","content":"A=1"}')")"; assert_eq "$(decision "$out")" allow "unmapped: 寫 .env 屬第二級放行"
# 既有規格「一次授權放行整個 patch」的 UNMAPPED 列：apply_patch 也只擋第三級，第二級（env、test-path）不判
out="$(run_hook opsx-grant-gate.sh "$(j "$UW1" apply_patch "$(cmdj $'*** Begin Patch\n*** Update File: .gitlab-ci.yml\n@@\n-a\n+b\n*** End Patch')")")"; assert_eq "$(decision "$out")" deny "unmapped: apply_patch 改 CI 第三級"
out="$(run_hook opsx-grant-gate.sh "$(j "$UW1" apply_patch "$(cmdj $'*** Begin Patch\n*** Add File: .env.local\n+A=1\n*** Add File: tests/newdir/a.test.ts\n+x\n*** End Patch')")")"; assert_eq "$out" "" "unmapped: apply_patch 寫 .env 與新目錄的測試檔不判"
printf '{"Acmecorp-AI/eval-core":{"mode":"stopped"},"Acmecorp-AI/x":{"mode":"interactive"},"Other/y":{"mode":"autopilot"}}' > "$OPSX_STATE_DIR/dispatch.json"
# 人按停止時 opsx stop 也把受保護位置的模式寫成 stopped（bin/lib/stop.sh）；只改 dispatch.json 的話閘門照受保護位置把關
printf '{"Acmecorp-AI/eval-core":{"mode":"stopped"}}' > "$PD/authz.json"
out="$(ugg "$UW1" 'git push --force origin main')"; assert_eq "$(decision "$out")" allow "unmapped: repo 沒有在跑的卡就放行"
printf '{"Acmecorp-AI/@g":{"mode":"autopilot"},"Acmecorp-AI/m1":{"mode":"stopped","feature":"g","via":"@g"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(ugg "$UW1" 'git push --force origin main')"; assert_eq "$(decision "$out")" allow "unmapped: session 條目不是卡，成員都停了就放行"
printf '{"Acmecorp-AI/@g":{"mode":"autopilot"},"Acmecorp-AI/m1":{"mode":"autopilot","feature":"g","via":"@g"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(ugg "$UW1" 'git push --force origin main')"; assert_eq "$(decision "$out")" deny "unmapped: session 的成員還在跑就照擋"
printf '{}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(ugg "$UW1" 'git push --force origin main')"; assert_eq "$(decision "$out")" allow "unmapped: 空 dispatch.json 放行"
rm -f "$OPSX_STATE_DIR/dispatch.json"
out="$(ugg "$UW1" 'git push --force origin main')"; assert_eq "$(decision "$out")" allow "unmapped: 沒有 dispatch.json 放行"
printf 'not json' > "$OPSX_STATE_DIR/dispatch.json"
out="$(ugg "$UW1" 'git push --force origin main')"; assert_eq "$(decision "$out")" allow "unmapped: dispatch.json 壞掉且沒有這個 repo 的卡，放行"
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot"' > "$OPSX_STATE_DIR/dispatch.json"
out="$(ugg "$UW1" 'git push --force origin main')"; assert_eq "$(decision "$out")" deny "unmapped: dispatch.json 壞掉且有這個 repo 的卡，先擋"
printf '{"Acmecorp-AI/bt":{"mode":"autopilot"' > "$OPSX_STATE_DIR/dispatch.json"
out="$(ugg "$UW2" 'git push --force origin main')"; assert_eq "$(decision "$out")" deny "unmapped: 有 slug 的分支，壞掉的 dispatch.json 裡有這張卡的 key 就擋"
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":["migrate"]}}' > "$OPSX_STATE_DIR/dispatch.json"

# ---------- grant gate：測試檔放非慣例位置（grant-test-path）----------
# R 的分支追蹤 tests/a.test.sh 與 src/sub/d.test.ts；WT、UW1 的分支在這之前開出來，沒有這兩個檔
tw() { run_hook opsx-grant-gate.sh "$(j "${2:-$R}" Write "{\"file_path\":\"$1\",\"content\":\"x\"}")"; }
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"; printf '{}' > "$PD/authz.json"
mkdir -p "$R/tests" "$R/src/sub" "$R/src/newdir" "$R/lib"
printf 'x\n' > "$R/tests/a.test.sh"; printf 'x\n' > "$R/src/sub/d.test.ts"; printf 'x\n' > "$R/lib/u.test.ts"
git -C "$R" add tests/a.test.sh src/sub/d.test.ts; git -C "$R" commit -q -m "fixture: tests"
out="$(tw "$R/src/newdir/foo.test.ts")"; assert_eq "$(decision "$out")" deny "test-path: 沒有測試的目錄寫測試檔"
reason "$out" | grep -qF 'action: test-path' || fail "test-path: deny 要帶 action: test-path：$(reason "$out")"
reason "$out" | grep -qF 'src/newdir/foo.test.ts' || fail "test-path: deny 要帶檔案路徑：$(reason "$out")"
reason "$out" | grep -qF 'gates.md' || fail "test-path: deny 要叫它寫 gate：$(reason "$out")"
for f in src/newdir/x.spec.ts src/newdir/test_x.py src/newdir/x_test.go; do
  out="$(tw "$R/$f")"; assert_eq "$(decision "$out")" deny "test-path: ${f} 檔名像測試"
done
out="$(tw "$R/nope/deeper/x.test.ts")"; assert_eq "$(decision "$out")" deny "test-path: 目錄還不存在也算沒有測試"
reason "$out" | grep -qF 'action: test-path' || fail "test-path: 不存在的目錄也帶 action: test-path：$(reason "$out")"
out="$(tw "$R/tests/b.test.sh")"; assert_eq "$out" "" "test-path: 有測試的目錄不出聲"
out="$(tw "$R/src/c.test.ts")"; assert_eq "$(decision "$out")" deny "test-path: 只有子目錄有測試不算"
out="$(tw "$R/lib/v.test.ts")"; assert_eq "$(decision "$out")" deny "test-path: 沒被追蹤的測試檔不算慣例"
out="$(tw "$R/src/newdir/helper.ts")"; assert_eq "$out" "" "test-path: 檔名不像測試不管"
out="$(tw "$R/src/newdir/contest.py")"; assert_eq "$out" "" "test-path: contest.py 不是 test_*.py"
ln -s "$R" "$FX/rlink"
out="$(tw "$FX/rlink/src/newdir/foo.test.ts")"; assert_eq "$(decision "$out")" deny "test-path: 經 symlink 寫進 worktree 也要判"
out="$(tw "$FX/rlink/tests/b.test.sh")"; assert_eq "$out" "" "test-path: 經 symlink 寫進有測試的目錄不出聲"
# 相對路徑：hook 不能卡住到逾時（逾時等於放行），要 deny 並點名原值。alarm 讓卡住的 hook 在 10 秒被砍，輸出空字串就算放行
twt() { printf '%s' "$(j "$R" Write "{\"file_path\":\"$1\",\"content\":\"x\"}")" | perl -e 'alarm 10; exec @ARGV' bash "$H/opsx-grant-gate.sh" 2>/dev/null; true; }
for f in x.test.ts src/nope/x.test.ts; do
  out="$(twt "$f")"; assert_eq "$(decision "$out")" deny "test-path: 相對路徑 ${f} 要 deny，不能逾時放行"
  reason "$out" | grep -qF "$f" || fail "test-path: 相對路徑的 deny 要點名 ${f}：$(reason "$out")"
done
# 經 `..` 繞到 worktree 外再繞回來：檔案實際落在 worktree 裡沒有測試的目錄，不能因為往上找存在目錄時爬到外面就放行
dotdot="$(dirname "$R")/nope/../$(basename "$R")/src/newdir/x.test.ts"
out="$(tw "$dotdot")"; assert_eq "$(decision "$out")" deny "test-path: 含 .. 的路徑要 deny"
reason "$out" | grep -qF "$dotdot" || fail "test-path: 含 .. 的 deny 要點名原值：$(reason "$out")"
# 目標目錄還不存在時，上層有被追蹤的測試也不算這一層有
out="$(tw "$R/tests/newsub/x.test.ts")"; assert_eq "$(decision "$out")" deny "test-path: 新子目錄的上層有測試也不算"
# 這一層的被追蹤測試檔排在大量子目錄檔案前面（清單超過 pipe buffer）時仍要放行
mkdir -p "$R/big/sub"; printf 'x\n' > "$R/big/a.test.sh"
( cd "$R/big/sub" && seq -f 'padding-padding-padding-%06g.ts' 1 3000 | xargs touch )
git -C "$R" add big; git -C "$R" commit -q -m "fixture: big dir"
out="$(tw "$R/big/b.test.sh")"; assert_eq "$out" "" "test-path: 有測試的目錄、清單很大也不出聲"
out="$(tw "$R/big/sub/c.test.ts")"; assert_eq "$(decision "$out")" deny "test-path: 大目錄底下只有上層有測試，這一層仍算沒有"
# 進不去的目錄（cd 失敗）不能讓 hook 以非 0 結束而放行
mkdir -p "$R/locked"; chmod 000 "$R/locked"
out="$(tw "$R/locked/x.test.ts")"; chmod 755 "$R/locked"
assert_eq "$(decision "$out")" deny "test-path: 進不去的目錄要 deny"
# 有授權：repo 永遠、這張卡
printf '[repos."Acmecorp-AI"]\ntest-path = true\n' > "$PGRANTS"
out="$(tw "$R/src/newdir/foo.test.ts")"; assert_eq "$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision')" allow "test-path: grants.toml 有授權要明說 allow"
printf '# grants\n' > "$PGRANTS"; printf '{"Acmecorp-AI/eval-core":{"grants":["test-path"]}}' > "$PD/authz.json"
out="$(tw "$R/src/newdir/foo.test.ts")"; assert_eq "$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision')" allow "test-path: 這張卡的授權要明說 allow"
printf '{}' > "$PD/authz.json"
# 只看 hook cwd 所在的 worktree
mkdir -p "$FX/scratch"
out="$(tw "$FX/scratch/x.test.ts")"; assert_eq "$out" "" "test-path: worktree 外的檔不判"
out="$(tw "$WT/src/newdir/x.test.ts")"; assert_eq "$out" "" "test-path: 主 checkout 寫巢狀在底下的別的 worktree 不判"
out="$(tw "$WT/tests/b.test.sh" "$WT")"; assert_eq "$(decision "$out")" deny "test-path: 照 cwd 所在 worktree 的追蹤檔，不是主 repo 的"
out="$(tw "$R/src/newdir/x.test.ts" "$WT")"; assert_eq "$out" "" "test-path: worktree 裡寫主 checkout 的檔不判"
out="$(tw "$UW1/src/newdir/x.test.ts" "$UW1")"; assert_eq "$out" "" "test-path: 對不到卡放行"
printf '{"Acmecorp-AI/eval-core":{"mode":"interactive","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
printf '{"Acmecorp-AI/eval-core":{"mode":"interactive"}}' > "$PD/authz.json"   # 沙盒外重派成 interactive 兩處都改（bin/lib/dispatch.sh）
out="$(tw "$R/src/newdir/foo.test.ts")"; assert_eq "$out" "" "test-path: 互動模式不判"
# 對外發話（grant-outbound-speech）：閘門不判，沒被其他規則分級的發話類指令照舊不出聲
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(gg Bash "$(cmdj 'mail -s "進度" customer@example.com < note.txt')")"; assert_eq "$out" "" "outbound: 寄信的本機 CLI 判定不變"
printf '[repos."Acmecorp-AI"]\npush = true\nmr = false\nmigrate = false\n' > "$PGRANTS"
printf '{"Acmecorp-AI/eval-core":{"mode":"autopilot","grants":["migrate"]}}' > "$OPSX_STATE_DIR/dispatch.json"

# ---------- mr format gate ----------
mg() { run_hook mr-format-gate.sh "$(j "$R" Bash "$(cmdj "$1")")"; }
out="$(mg 'glab mr create --fill')"; assert_eq "$(decision "$out")" deny "mr: --fill 沒 description"
reason "$out" | grep -qF -- '-F <file>' && fail "mr: deny 不能叫人用 glab 沒有的 -F <file>: $(reason "$out")"
reason "$out" | grep -qF 'opsx mr-update' || fail "mr: deny 要指向 opsx mr-update: $(reason "$out")"
# update／edit 只在帶描述參數時檢查（Scenario Outline）
out="$(mg 'glab mr update 7 --label ready')"; assert_eq "$(decision "$out")" allow "mr: update 沒帶描述放行"
out="$(mg 'gh pr edit 12 --add-reviewer bob')"; assert_eq "$(decision "$out")" allow "mr: edit 沒帶描述放行"
out="$(mg 'glab mr update 7 --description "隨便寫"')"; assert_eq "$(decision "$out")" deny "mr: update 帶不合格描述"
reason "$out" | grep -qF '## Changes' || fail "mr: 不合格描述要說缺 ## Changes: $(reason "$out")"
out="$(mg 'glab mr create --title t')"; assert_eq "$(decision "$out")" deny "mr: create 一定檢查"
reason "$out" | grep -qF '沒看到 description' || fail "mr: create 沒描述要說沒看到 description: $(reason "$out")"
out="$(mg 'glab mr update 7 --title "新標題"')"; assert_eq "$(decision "$out")" allow "mr: 只改標題放行"
printf '# t\n\n## Summary\nx\n\n## Changes\n\n| 編號 | 程式碼改動 | 業務層邏輯 | 對應測試 |\n|---|---|---|---|\n| 1 | a | b | c |\n' > "$R/desc.md"
out="$(mg 'gh pr edit 12 --body-file desc.md')"; assert_eq "$(decision "$out")" allow "mr: edit 帶合格描述檔"
out="$(mg 'gh pr edit 12 --body-file missing.md')"; assert_eq "$(decision "$out")" deny "mr: edit 帶的描述檔讀不到"
reason "$out" | grep -qF '沒看到 description' || fail "mr: 讀不到描述檔要說沒看到 description: $(reason "$out")"
out="$(mg 'glab mr create -F desc.md --title "feat: x"')"; assert_eq "$(decision "$out")" allow "mr: 合格檔案"
printf '# t\n\n## Summary\nx\n' > "$R/bad.md"
out="$(mg 'glab mr create -F bad.md')"; assert_eq "$(decision "$out")" deny "mr: 缺 Changes"
out="$(mg 'gh pr create --title t --body "## Changes

| 編號 | 程式碼改動 | 業務層邏輯 | 對應測試 |
| 1 | a | b | c |"')"; assert_eq "$(decision "$out")" allow "mr: --body 內嵌"
out="$(mg 'gh pr create --title t --body "just text"')"; assert_eq "$(decision "$out")" deny "mr: body 不合格"
out="$(mg 'glab mr list')"; assert_eq "$out" "" "mr: 其他 glab 指令不出聲"
out="$(mg 'opsx answer s g1 -- "之後用 gh pr create 開 MR"')"; assert_eq "$out" "" "mr: 雙引號內的字樣不觸發"
out="$(mg "opsx answer s g1 -- 'glab mr create 之後再開'")"; assert_eq "$out" "" "mr: 單引號內的字樣不觸發"
out="$(mg 'echo "it'"'"'s gh pr create"')"; assert_eq "$out" "" "mr: 雙引號內含單引號的字樣不觸發"
out="$(mg 'cat > inbox.md <<'"'EOF'"'
用 glab mr create 開 MR
EOF')"; assert_eq "$out" "" "mr: heredoc 內的字樣不觸發"
out="$(mg 'git commit -m "docs: gh pr create 與 glab mr create 的格式"')"; assert_eq "$out" "" "mr: commit 訊息提到 create 不觸發"
out="$(mg 'cd x && glab mr create -F bad.md')"; assert_eq "$(decision "$out")" deny "mr: && 之後的 create 仍檢查"
out="$(mg 'gh pr create --title "it'"'"'s" --body "just text"')"; assert_eq "$(decision "$out")" deny "mr: 引號內含單引號不讓真的 create 漏掉"
out="$(mg "echo it's ok; if true; then gh pr create --fill --title 'x'; fi")"; assert_eq "$(decision "$out")" deny "mr: 未配對撇號與 then 之後的 create 不漏檢"
out="$(mg 'gh pr create --title t --body "$(cat <<'"'EOF'"'
## Changes

| 編號 | 程式碼改動 | 業務層邏輯 | 對應測試 |
| 1 | a | b | c |
EOF
)"')"; assert_eq "$(decision "$out")" allow "mr: --body \$(cat <<EOF) 合格仍放行"
out="$(mg 'gh pr create --title t --body "$(cat <<'"'EOF'"'
just text
EOF
)"')"; assert_eq "$(decision "$out")" deny "mr: --body \$(cat <<EOF) 不合格仍擋"
# 字串裡真的在執行的指令仍檢查（骨架遞迴）
out="$(mg 'bash -c "gh pr create --fill"')"; assert_eq "$(decision "$out")" deny "mr: bash -c 內的 create 仍擋"
out="$(mg "sh -c 'glab mr create --fill'")"; assert_eq "$(decision "$out")" deny "mr: sh -c 單引號內的 create 仍擋"
out="$(mg 'eval "gh pr create --fill"')"; assert_eq "$(decision "$out")" deny "mr: eval 內的 create 仍擋"
out="$(mg 'echo "$(gh pr create --fill)"')"; assert_eq "$(decision "$out")" deny "mr: 雙引號內 \$(…) 的 create 仍擋"
out="$(mg 'echo "`gh pr create --fill`"')"; assert_eq "$(decision "$out")" deny "mr: 雙引號內反引號的 create 仍擋"
out="$(mg 'echo "$(echo "$(echo "$(echo "$(gh pr create --fill)")")")"')"; assert_eq "$(decision "$out")" deny "mr: 超過 3 層的 create 原樣比對仍擋"
out="$(mg 'echo "$(echo hi) 之後用 gh pr create"')"; assert_eq "$out" "" "mr: 雙引號內 \$(…) 之外的字樣不觸發"
out="$(mg "echo 'gh pr create' | xargs -I{} echo {}")"; assert_eq "$out" "" "mr: 單引號字樣餵 xargs 不觸發"

# ---------- gate-timestamp ----------
# 有 open 的 gate 時 hook 會叫 $CLAUDE_PLUGIN_ROOT/bin/opsx coordinate --kick：換成假的 plugin 根，bin/opsx 是 fake，記到 kick.log
GP="$FX/gate-plugin"; mkdir -p "$GP/bin/lib"; cp "$OPSX_ROOT/bin/lib/common.sh" "$OPSX_ROOT/bin/lib/runtime.sh" "$OPSX_ROOT/bin/lib/python.sh" "$OPSX_ROOT/bin/lib/safefile.py" "$GP/bin/lib/"
printf '#!/usr/bin/env bash\nOPSX_FAKE_LOG="%s" exec bash "%s/tests/fakes/opsx" "$@"\n' "$FX/kick.log" "$OPSX_ROOT" > "$GP/bin/opsx"
KL="$FX/kick.log"; : > "$KL"
gt() { printf '{"cwd":"%s","tool_name":"%s","tool_input":{"file_path":"%s"},"hook_event_name":"PostToolUse"}' "$R" "${2:-Write}" "$1" | CLAUDE_PLUGIN_ROOT="$GP" OPSX_NOW=2026-11-06T14:05:00+08:00 bash "$H/gate-timestamp.sh" 2>/dev/null; echo "rc=$?"; }
# gt 但連 stderr 一起收：「沒有輸出」要連 stderr 都沒有
gt_all() { printf '{"tool_name":"%s","tool_input":{"file_path":"%s"}}' "${2:-Write}" "$1" | CLAUDE_PLUGIN_ROOT="$GP" OPSX_NOW=2026-11-06T14:05:00+08:00 bash "$H/gate-timestamp.sh" 2>&1; echo "rc=$?"; }
G="$C/gates.md"
assert_eq "$(jq -r '.hooks.PostToolUse[] | select(.matcher | split("|") | (index("Edit") and index("Write") and index("apply_patch"))) | .hooks[].command' "$OPSX_ROOT/hooks/hooks.json")" '"${CLAUDE_PLUGIN_ROOT}/hooks/gate-timestamp.sh"' "gate-ts: hooks.json 要把它註冊在 PostToolUse 的 Edit|Write|apply_patch（codex 只能用 apply_patch 寫 gates.md）"
[ -x "$OPSX_ROOT/hooks/gate-timestamp.sh" ] || fail "gate-ts: hook 要可執行"
printf 'intro\n\n## g1\ntype: decision\nstatus: open\n問題: 哪個？\n' > "$G"
out="$(gt "$G")"; assert_eq "$out" "rc=0" "gate-ts: 沒有輸出"
assert_eq "$(cat "$G")" "$(printf 'intro\n\n## g1\ntype: decision\nstatus: open\nopened_at: 2026-11-06T14:05:00+08:00\n問題: 哪個？')" "gate-ts: 補上缺的時間"
printf '## g1\nstatus: open\nopened_at: 2026-11-01T09:00:00+08:00\n\n## g2\ntype: approval\nstatus:\topen\n問題: push？\n\n## g3\nstatus: answered\nanswer: A\n' > "$G"
gt "$G" Edit >/dev/null
assert_eq "$(cat "$G")" "$(printf '## g1\nstatus: open\nopened_at: 2026-11-01T09:00:00+08:00\n\n## g2\ntype: approval\nstatus:\topen\nopened_at: 2026-11-06T14:05:00+08:00\n問題: push？\n\n## g3\nstatus: answered\nanswer: A')" "gate-ts: 已有時間與 answered 不動，只補 g2"
printf '## g3\nstatus: answered\n' > "$G"; touch -t 202601010000 "$G"; before="$(ls -lT "$G")"
gt "$G" >/dev/null; assert_eq "$(ls -lT "$G")" "$before" "gate-ts: 沒有要補的不寫回"
printf '## g1\nstatus: open (等 push 授權)\n' > "$G"; gt "$G" >/dev/null
assert_eq "$(cat "$G")" "$(printf '## g1\nstatus: open (等 push 授權)')" "gate-ts: status 帶註記不算 open（跟 stop-gate 一致）"
printf '## g1\nstatus: open\n' > "$C/tasks.md"; out="$(gt "$C/tasks.md")"
assert_eq "$out" "rc=0" "gate-ts: 不是 gates.md 沒輸出"
assert_eq "$(cat "$C/tasks.md")" "$(printf '## g1\nstatus: open')" "gate-ts: 不是 gates.md 不動"
# codex 的 apply_patch：沒有 file_path，檔名在 patch 標頭、相對 cwd；一個 patch 也可能順帶改別的檔
gtp() { jq -n --arg cwd "$R" --arg cmd "$1" '{cwd:$cwd,tool_name:"apply_patch",tool_input:{command:$cmd},hook_event_name:"PostToolUse"}' | CLAUDE_PLUGIN_ROOT="$GP" OPSX_NOW=2026-11-06T14:05:00+08:00 bash "$H/gate-timestamp.sh" 2>/dev/null; echo "rc=$?"; }
printf '## g1\ntype: decision\nstatus: open\n問題: 哪個？\n' > "$G"; : > "$KL"
out="$(gtp $'*** Begin Patch\n*** Update File: src/a.ts\n@@\n-a\n+b\n*** Update File: openspec/changes/eval-core/gates.md\n@@\n+x\n*** End Patch')"; assert_eq "$out" "rc=0" "gate-ts: apply_patch 沒有輸出"
assert_eq "$(cat "$G")" "$(printf '## g1\ntype: decision\nstatus: open\nopened_at: 2026-11-06T14:05:00+08:00\n問題: 哪個？')" "gate-ts: apply_patch 寫 gates.md 也補時間"
grep -q 'coordinate --kick' "$KL" || fail "gate-ts: apply_patch 寫 gates.md 也要 kick 協調者: $(cat "$KL")"
printf '## g1\nstatus: open\n' > "$C/tasks.md"; out="$(gtp $'*** Begin Patch\n*** Update File: openspec/changes/eval-core/tasks.md\n@@\n+x\n*** End Patch')"
assert_eq "$(cat "$C/tasks.md")" "$(printf '## g1\nstatus: open')" "gate-ts: apply_patch 不是 gates.md 不動"
rm -f "$G"; out="$(gt "$G")"; assert_eq "$out" "rc=0" "gate-ts: 檔案不存在不擋"
[ ! -e "$G" ] || fail "gate-ts: 不存在的檔不該被建出來"
printf '## g1\nstatus: open\n' > "$G"
printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$G" | CLAUDE_PLUGIN_ROOT="$GP" env -u OPSX_NOW bash "$H/gate-timestamp.sh" >/dev/null 2>&1
grep -Eq '^opened_at: [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-9]{2}$' "$G" || fail "gate-ts: 真時間要是帶冒號 offset 的 ISO：$(cat "$G")"
# symlink-safe-writes：暫存檔與 warn 檔名帶 pid（可猜）。exec 保留 pid，所以在同一個 pid 下先放好 symlink
printf '## g1\ntype: decision\nstatus: open\n' > "$G"; printf 'keep me\n' > "$FX/victim"
printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$G" | CLAUDE_PLUGIN_ROOT="$GP" OPSX_NOW=2026-11-06T14:05:00+08:00 bash -c 'ln -s "$1" "$2.tmp.$$"; ln -s "$1" "$2.warn.$$"; exec bash "$3"' _ "$FX/victim" "$G" "$H/gate-timestamp.sh" >/dev/null 2>&1
assert_eq "$(cat "$FX/victim")" "keep me" "gate-ts: 帶 pid 的舊檔名上的 symlink 不能被寫"
assert_grep '^opened_at: 2026-11-06T14:05:00+08:00$' "$G"
rm -f "$G".tmp.* "$G".warn.*
# gate-timestamp 改寫走 safefile replace：權限位元保留（0640 改寫後還是 0640）
printf '## g1\ntype: decision\nstatus: open\n' > "$G"; chmod 640 "$G"
gt "$G" >/dev/null
assert_grep '^opened_at: 2026-11-06T14:05:00+08:00$' "$G"
assert_eq "$(python3 -I -c 'import os,sys;print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$G")" "0o640" "gate-ts: 改寫後 gates.md 權限要保留 0640"
# gates.md 本身是 symlink：目標檔的內容不能被改
printf '## g1\ntype: decision\nstatus: open\n' > "$FX/victim"; victim_sum="$(shasum "$FX/victim")"
rm -f "$G"; ln -s "$FX/victim" "$G"
gt "$G" >/dev/null
assert_eq "$(shasum "$FX/victim")" "$victim_sum" "gate-ts: gates.md 是 symlink 時目標不能被寫"
rm -f "$G"

# gate type：同義詞改正、表外與沒寫只提醒（gate-type-normalize）。提醒走 PostToolUse 的 additionalContext，退出碼永遠 0
gts() { printf '{"cwd":"%s","tool_name":"Write","tool_input":{"file_path":"%s"},"hook_event_name":"PostToolUse"}' "$R" "$1" | CLAUDE_PLUGIN_ROOT="$GP" OPSX_NOW=2026-11-06T14:05:00+08:00 bash "$H/gate-timestamp.sh" 2>/dev/null; }
printf '## g1\ntype: authorization\nneeds: run\nstatus: answered\n\n## g2\ntype: 等待授權\nstatus: answered\n\n## g3\ntype:  Decision \nstatus: answered\n\n## g4\ntype: 決定\nstatus: answered\n\n## g5\ntype: approval\nstatus: answered\n' > "$G"
out="$(gts "$G")"; assert_eq "$out" "" "gate-type: 同義詞改正不出聲"
assert_eq "$(cat "$G")" "$(printf '## g1\ntype: approval\nneeds: run\nstatus: answered\n\n## g2\ntype: approval\nstatus: answered\n\n## g3\ntype: decision\nstatus: answered\n\n## g4\ntype: decision\nstatus: answered\n\n## g5\ntype: approval\nstatus: answered')" "gate-type: 同義詞改正，needs 與其他行不動"
: > "$KL"
printf '## g1\ntype: approval-ish\nstatus: open\n問題: x\n\n## g2\nstatus: open\n問題: 沒寫\n\n## g3\nstatus: answered\n\n## g4\ntype: decision\nstatus: open\n' > "$G"; cp "$G" "$FX/gt-before.md"
out="$(gts "$G")"; assert_eq "$(cmp -s "$G" "$FX/gt-before.md" && echo same)" "" "gate-type: 表外與沒寫的 type 要補 opened_at 但不改 type"
assert_eq "$(jq -r '.hookSpecificOutput.hookEventName' <<<"$out")" PostToolUse
ctx="$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")"
for want in g1 approval-ish 'approval | decision' g2 '沒寫 type' 'needs: run'; do case "$ctx" in *"$want"*) ;; *) fail "gate-type: 提醒要含「${want}」：$ctx" ;; esac; done
case "$ctx" in *g3*|*g4*) fail "gate-type: answered 與合法的 gate 不該被提醒：$ctx" ;; esac
assert_eq "$(grep -c '^type: approval-ish$' "$G")" 1 "gate-type: 表外的值原樣保留"
printf '## g1\ntype: approval-ish\nstatus: open\n' > "$G"; printf '{"tool_name":"Write","tool_input":{"file_path":"%s"}}' "$G" | CLAUDE_PLUGIN_ROOT="$GP" OPSX_NOW=2026-11-06T14:05:00+08:00 bash "$H/gate-timestamp.sh" >/dev/null 2>&1
assert_eq "$?" 0 "gate-type: 提醒時退出碼仍是 0"
assert_eq "$(cat "$KL")" "$(printf 'opsx coordinate --kick\nopsx coordinate --kick')" "gate-type: 有 open 的 gate 兩次寫入各 kick 一次，且只叫到假的 bin/opsx"
# gate 沒有 status 行：提醒補 status: open 並點名，不改檔；有 status 行的不提醒（agent-20261117-1437）
printf '## g1\ntype: decision\n問題: 選哪個\n\n## g2\ntype: decision\nstatus: answered\n' > "$G"; cp "$G" "$FX/gst-before.md"
out="$(gts "$G")"; ctx="$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")"
for want in g1 'status: open'; do case "$ctx" in *"$want"*) ;; *) fail "gate-status: 沒有 status 行的提醒要含「${want}」：$ctx" ;; esac; done
case "$ctx" in *g2*) fail "gate-status: 有 status 行的 gate 不該被點名：$ctx" ;; esac
assert_eq "$(cmp -s "$G" "$FX/gst-before.md" && echo same)" same "gate-status: 只提醒不改檔"
printf '## g2\ntype: decision\nstatus: answered\n' > "$G"
out="$(gts "$G")"; assert_eq "$out" "" "gate-status: 有 status 行的 gate 不提醒"
# status 值不是剛好 open 或 answered 的也提醒（D6）
printf '## g3\ntype: decision\nstatus: Open\n\n## g4\ntype: decision\nstatus: open（等授權）\n\n## g5\ntype: decision\nstatus: open\n' > "$G"
out="$(gts "$G")"; ctx="$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")"
for want in g3 g4; do case "$ctx" in *"gate $want"*) ;; *) fail "gate-status: status 值不合法的 ${want} 要提醒：$ctx" ;; esac; done
case "$ctx" in *"gate g5"*) fail "gate-status: status: open 的 g5 不該被點名：$ctx" ;; esac
# gate 標題只放 slug：open 的「slug 加其餘文字」被縮成 slug，其餘進 問題:；第一個詞不是 slug 只提醒（gate-id-slug）
printf '## G1 瀏覽器確認精靈畫出來了\ntype: decision\nstatus: open\n\n## g2 測試跑不起來\ntype: decision\nstatus: open\n問題: 需要你在終端機跑\n' > "$G"
out="$(gts "$G")"; assert_eq "$out" "" "gate-slug: 縮標題不出聲"
assert_eq "$(sed -n '1,2p' "$G")" "$(printf '## G1\n問題: 瀏覽器確認精靈畫出來了')" "gate-slug: 沒有問題欄時標題縮成 slug、其餘成為 問題:"
assert_eq "$(grep -c '^## g2$' "$G")" 1 "gate-slug: 有問題欄的 gate 標題也縮成 slug"
assert_eq "$(grep -c '^問題: 測試跑不起來：需要你在終端機跑$' "$G")" 1 "gate-slug: 既有問題欄時其餘接在前面、用「：」分開"
assert_eq "$(grep -c '^問題:' "$G")" 2 "gate-slug: 每個 gate 只有一行 問題:"
cp "$G" "$FX/gs-before.md"; out="$(gts "$G")"; assert_eq "$out" "" "gate-slug: 已是 slug 再跑不出聲"
assert_eq "$(cmp -s "$G" "$FX/gs-before.md" && echo same)" same "gate-slug: 冪等，第二次不改檔"
printf '## G1 舊的標題\ntype: decision\nstatus: answered\nanswer: A\n' > "$G"; cp "$G" "$FX/gs-before.md"
out="$(gts "$G")"; assert_eq "$out" "" "gate-slug: answered 的 gate 不提醒"
assert_eq "$(cmp -s "$G" "$FX/gs-before.md" && echo same)" same "gate-slug: answered 的標題不動"
printf '## 測試跑不起來，需要你在終端機跑\ntype: decision\nstatus: open\n' > "$G"
out="$(gts "$G")"; ctx="$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")"
for want in '測試跑不起來，需要你在終端機跑' slug; do case "$ctx" in *"$want"*) ;; *) fail "gate-slug: 第一個詞不是 slug 的提醒要含「${want}」：$ctx" ;; esac; done
assert_eq "$(sed -n 1p "$G")" '## 測試跑不起來，需要你在終端機跑' "gate-slug: 第一個詞不是 slug 不改標題"
# review R1.1：縮出來的 slug 撞到同檔另一個 gate 就都不縮，只提醒（不然 answer 會默默回第一個）
printf '## G1 甲\ntype: decision\nstatus: open\n\n## G1 乙\ntype: decision\nstatus: open\n' > "$G"
out="$(gts "$G")"; ctx="$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")"
assert_eq "$(grep -c '^## G1 [甲乙]$' "$G")" 2 "gate-slug: 縮出來會撞名的兩個標題都不縮"
case "$ctx" in *G1*) ;; *) fail "gate-slug: 撞名要提醒並點名 G1：$ctx" ;; esac
printf '## g1\ntype: decision\nstatus: answered\n\n## g1 新題\ntype: decision\nstatus: open\n' > "$G"
out="$(gts "$G")"; assert_eq "$(grep -c '^## g1 新題$' "$G")" 1 "gate-slug: 撞到已答的 gate 標題也不縮"
# review R1.2：stop-gate 自己寫的「卡在接」標題是它找 gate 的鑰匙，不提醒、不改
printf '## 卡在接 /review #1\ntype: decision\nstatus: open\n' > "$G"
out="$(gts "$G")"; assert_eq "$out" "" "gate-slug: 卡在接 的標題不提醒"
assert_eq "$(sed -n 1p "$G")" '## 卡在接 /review #1' "gate-slug: 卡在接 的標題不動"
# review R1.4：既有 問題: 是空的就不加尾端「：」；整個檔案內容照 spec 比對；續行不碰
printf '## g1 foo bar\ntype: decision\nstatus: open\n問題:\n  續行一\n' > "$G"
out="$(gts "$G")"; assert_eq "$(grep -c '^問題: foo bar$' "$G")" 1 "gate-slug: 空的 問題: 不留尾端「：」"
assert_eq "$(grep -c '^  續行一$' "$G")" 1 "gate-slug: 問題: 後面的續行原樣保留"
printf '## G1 瀏覽器確認精靈畫出來了\ntype: decision\nstatus: open\n\n## g2 測試跑不起來\ntype: decision\nstatus: open\n問題: 需要你在終端機跑\n' > "$G"; gts "$G" >/dev/null
assert_eq "$(cat "$G")" "$(printf '## G1\n問題: 瀏覽器確認精靈畫出來了\ntype: decision\nstatus: open\nopened_at: 2026-11-06T14:05:00+08:00\n\n## g2\ntype: decision\nstatus: open\nopened_at: 2026-11-06T14:05:00+08:00\n問題: 測試跑不起來：需要你在終端機跑')" "gate-slug: 縮標題只動標題與 問題: 兩處，其他行與順序不變"
# 兩份同義詞表一致：hook 的 SYN 與 bin/lib/gatetype.py 的 SYNONYMS
hook_tbl="$(sed -n "s/^SYN='\(.*\)'$/\1/p" "$H/gate-timestamp.sh" | tr ' ' '\n' | sort)"
py_tbl="$(OPSX_LIB="$OPSX_ROOT/bin/lib" python3 -I -c 'import os,sys;sys.path.insert(0,os.environ["OPSX_LIB"]);import gatetype;print("\n".join("%s=%s"%kv for kv in gatetype.SYNONYMS.items()))' | sort)"
[ -n "$hook_tbl" ] || fail "gate-type: 在 hook 裡找不到 SYN= 那一行"
assert_eq "$hook_tbl" "$py_tbl" "gate-type: hook 與 python 的同義詞表要一致"
rm -f "$G" "$C/tasks.md"

# gate 寫入觸發一輪
printf '## g1\ntype: decision\nstatus: open\n問題: 哪個？\n' > "$G"; : > "$KL"
out="$(gt_all "$G")"; assert_eq "$out" "rc=0" "gate-ts kick: 退出碼 0、沒有輸出"
assert_eq "$(cat "$KL")" "opsx coordinate --kick" "gate-ts kick: 有 open 的 gate 要 kick 一次"
# 已經補過 opened_at、檔案沒變，還有 open 的 gate 照樣 kick
: > "$KL"; out="$(gt_all "$G" Edit)"; assert_eq "$out" "rc=0"
assert_eq "$(cat "$KL")" "opsx coordinate --kick" "gate-ts kick: 沒補時間也要 kick"
# 都答完了不觸發
printf '## g1\nstatus: answered\nanswer: A\n' > "$G"; : > "$KL"
out="$(gt_all "$G" Edit)"; assert_eq "$out" "rc=0"
assert_not_grep coordinate "$KL"
# status 帶註記不算 open、不是 gates.md、檔案不存在都不觸發
printf '## g1\nstatus: open (等 push 授權)\n' > "$G"; gt "$G" >/dev/null
printf '## g1\nstatus: open\n' > "$C/tasks.md"; gt "$C/tasks.md" >/dev/null
rm -f "$G"; gt "$G" >/dev/null
assert_eq "$(cat "$KL")" "" "gate-ts kick: 沒有 open 的 gate 不叫 coordinate"
# kick 失敗不擋 agent
printf '## g1\ntype: decision\nstatus: open\n' > "$G"
out="$(OPSX_TEST_FAIL_coordinate="kick boom" gt_all "$G")"; assert_eq "$out" "rc=0" "gate-ts kick 失敗: 退出碼 0、沒有輸出"
assert_grep '^opsx coordinate --kick$' "$KL"
assert_grep '^opened_at: 2026-11-06T14:05:00+08:00$' "$G"
rm -f "$G" "$C/tasks.md"

# 開 needs: run gate 時建議的 pytest 帶 quiet 選項：提醒 agent 貼回的 -q 輸出不會算任何檔，gate 照開、指紋照記（design D7）
# test-record 交給真的 opsx 跑，coordinate 仍是假的。hook 會把 OPSX_ROOT 改成假的 plugin 根，真的 opsx 要把它改回來，不然會載到假根底下的 lib
GQ="$FX/gate-plugin-q"; mkdir -p "$GQ/bin"; cp -R "$GP/bin/lib" "$GQ/bin/"
printf '#!/usr/bin/env bash\ncase "$1" in test-record) OPSX_ROOT="%s" exec bash "%s/bin/opsx" "$@" ;; esac\nOPSX_FAKE_LOG="%s" exec bash "%s/tests/fakes/opsx" "$@"\n' "$OPSX_ROOT" "$OPSX_ROOT" "$KL" "$OPSX_ROOT" > "$GQ/bin/opsx"
GJ="$OPSX_STATE_DIR-protected/test-runs/Acmecorp-AI/eval-core.gates.jsonl"
gtq() { printf '{"cwd":"%s","tool_name":"Write","tool_input":{"file_path":"%s"},"hook_event_name":"PostToolUse"}' "$R" "$G" | CLAUDE_PLUGIN_ROOT="$GQ" OPSX_NOW=2026-11-06T14:05:00+08:00 bash "$H/gate-timestamp.sh" 2>/dev/null; }
qn=0
while IFS='|' read -r warn suggestion; do
  qn=$((qn + 1))
  printf '## q%s\ntype: decision\nstatus: open\nneeds: run\n問題: 跑測試\n建議: %s\n' "$qn" "$suggestion" > "$G"; : > "$KL"
  out="$(gtq)"
  if [ "$warn" = warn ]; then
    printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext' | grep -q '不會算任何檔' || fail "gate-q: 建議帶 quiet 要提醒：$suggestion → $out"
    grep -q "\"gate\": \"q$qn\"" "$GJ" || fail "gate-q: 提醒時指紋也要記下：$suggestion → $(cat "$GJ" 2>/dev/null)"
    # 提醒講輸出的樣子，不點名 -q（design D8）
    printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext' | grep -q '沒有每檔一行' || fail "gate-q: 提醒要說輸出沒有每檔一行：$suggestion → $out"
    ! printf '%s' "$out" | grep -q 'pytest -q' || fail "gate-q: 提醒不點名 pytest -q：$suggestion → $out"
  else
    ! printf '%s' "$out" | grep -q '不會算任何檔' || fail "gate-q: 建議不帶 quiet 不提醒：$suggestion → $out"
  fi
  assert_grep '^status: open$' "$G"
  assert_grep '^opsx coordinate --kick$' "$KL"
done <<'EOF'
warn|跑 `pytest -q tests/test_a.py` 把輸出貼回
warn|跑 `uv run pytest --quiet tests/test_a.py` 把輸出貼回
warn|跑 `pytest -sq tests/test_a.py` 把輸出貼回
warn|跑 `pytest -qq tests/test_a.py` 把輸出貼回
warn|跑 `pytest --cov -q tests/test_a.py` 把輸出貼回
warn|跑 `pytest -v tests/test_a.py` 把輸出貼回
warn|跑 `pytest --verbose tests/test_a.py` 把輸出貼回
warn|跑 `pytest --verbosity=2 tests/test_a.py` 把輸出貼回
warn|跑 `pytest --verbosity=-1 tests/test_a.py` 把輸出貼回
warn|跑 `pytest --verbosity 2 tests/test_a.py` 把輸出貼回
warn|跑 `pytest -vrA tests/test_a.py` 把輸出貼回
warn|跑 `pytest -qrf tests/test_a.py` 把輸出貼回
warn|跑 `pytest -vk foo tests/test_a.py` 把輸出貼回
-|跑 `pytest --verbosity=0 tests/test_a.py` 把輸出貼回
-|跑 `pytest -rA tests/test_a.py` 把輸出貼回
-|跑 `pytest tests/test_a.py` 把輸出貼回
-|跑 `pnpm vitest run a.test.ts` 把輸出貼回
-|請在沙盒外跑 ring3 測試，把輸出貼回
-|跑 `pytest -kquery tests/test_a.py` 把輸出貼回
-|跑 `pytest -mquick tests/test_a.py` 把輸出貼回
-|跑 `pytest -k quick tests/test_a.py` 把輸出貼回
EOF
# 同一個 gate 再寫一次 gates.md：指紋已記過，不重印提醒
printf '## q1\ntype: decision\nstatus: open\nneeds: run\n問題: 跑測試\n建議: 跑 `pytest -q tests/test_a.py` 把輸出貼回\n' > "$G"
gtq >/dev/null
out="$(gtq)"; ! printf '%s' "$out" | grep -q '不會算任何檔' || fail "gate-q: 指紋記過的 gate 不重印提醒：$out"
rm -f "$G"

# ---------- security guard：路徑不算 AI 署名 ----------
sd() { run_hook security-guard.sh "$(j "$R" Bash "$(cmdj "$1")")"; }
# 路徑含 claude、message 乾淨 → 放行
# cd 的目的地要是真的 repo，security-guard 才讀得到它的 staged diff
sdc() { run_hook security-guard.sh "$(j "$1" Bash "$(cmdj "$2")")"; }
CTMP="$(mk_repo claude-502/x)"; mk_repo .claude/worktrees/x >/dev/null
out="$(sd "cd $CTMP && git commit -m \"fix: clean\"")"; assert_eq "$(decision "$out")" allow "guard: 絕對路徑"
out="$(sdc "$FX" 'cd ./.claude/worktrees/x && git commit -m "fix: clean"')"; assert_eq "$(decision "$out")" allow "guard: cd 相對路徑"
CWT="$(mk_repo claude-wt)"
out="$(sdc "$FX" 'cd ./claude-wt && git commit -m "fix: clean"')"; assert_eq "$(decision "$out")" allow "guard: cd 後的目錄名"
out="$(sd "git -C $CWT commit -m \"fix: clean\"")"; assert_eq "$(decision "$out")" allow "guard: -C 後的目錄名"
out="$(sd 'git commit -m "fix: clean" -- skills/claude-x.md')"; assert_eq "$(decision "$out")" allow "guard: 檔名含 claude"
out="$(sd 'git commit -F /private/tmp/claude-502/msg.txt')"; assert_eq "$(decision "$out")" allow "guard: -F 路徑含 claude"
# 署名寫法 → 擋（舊版擋得到的都要擋得到）
out="$(sd 'git commit -m "feat: x" -m "Co-Authored-By: Claude <noreply@anthropic.com>"')"; assert_eq "$(decision "$out")" deny "guard: -m 含署名"
reason "$out" | grep -q Claude || fail "guard: 理由要提到 Claude"
out="$(sd 'cd /private/tmp/claude-502/x && git commit -m "Generated with Claude"')"; assert_eq "$(decision "$out")" deny "guard: 路徑含 claude 且 message 含署名"
out="$(sd 'git commit -m x --trailer "Co-authored-by: Claude"')"; assert_eq "$(decision "$out")" deny "guard: --trailer"
out="$(sd 'git commit -m x --author="Claude <a@b.c>"')"; assert_eq "$(decision "$out")" deny "guard: --author"
out="$(sd 'GIT_AUTHOR_NAME=Claude git commit -m x')"; assert_eq "$(decision "$out")" deny "guard: GIT_AUTHOR_NAME"
# 驗收：openspec/changes/opsx-runtime-fixes/specs/security-guard-gaps/spec.md「-c 設成 Claude」「-c 設成真人」
for c in 'git -c user.name=Claude commit -m x' 'git -c user.email=noreply@anthropic.com commit -m x' 'git -c user.name="Claude Bot" commit -m x' \
  'git -c User.Name=claude commit -m x' "git -C $R -c user.name=Claude commit -m x" 'git -c author.name=Claude commit -m x' \
  'git -c committer.email=x@anthropic.com commit -m x'; do
  out="$(sd "$c")"; assert_eq "$(decision "$out")" deny "guard: -c 的作者是 Claude 要擋（${c}）"
  reason "$out" | grep -qF 'AI attribution' || fail "guard: 理由要是署名（${c}）: $(reason "$out")"
done
for c in 'git -c user.name="Mikaela Lin" commit -m x' 'git -c user.email=mika@example.com commit -m x' 'git -c core.quotepath=off commit -m "fix: claude-x path"'; do
  out="$(sd "$c")"; assert_eq "$(decision "$out")" allow "guard: -c 的作者是真人要放行（${c}）: $(reason "$out")"
done
out="$(sd 'git commit --mes "Co-Authored-By: Claude"')"; assert_eq "$(decision "$out")" deny "guard: 長旗標縮寫"
out="$(sd 'git commit --author ";" -m "Co-Authored-By: Claude"')"; assert_eq "$(decision "$out")" deny "guard: 引號內的分隔字元"
out="$(sd 'bash -c "git add a && git commit -m '"'"'Co-Authored-By: Claude'"'"'"')"; assert_eq "$(decision "$out")" deny "guard: bash -c"
out="$(sd 'printf "Co-Authored-By: Claude" | git commit -F -')"; assert_eq "$(decision "$out")" deny "guard: -F - 加 pipe"
out="$(sd 'git commit -m "$(cat <<'"'"'EOF'"'"'
feat: x

Co-Authored-By: Claude
EOF
)"')"; assert_eq "$(decision "$out")" deny "guard: heredoc"
# 字樣只在引號 / heredoc 內 → 不擋
out="$(sd 'echo "git push origin main"')"; assert_eq "$(decision "$out")" allow "guard: 引號內的 push main"
out="$(sd 'opsx answer s g1 -- "git add .env 之後再說"')"; assert_eq "$(decision "$out")" allow "guard: 引號內的 git add .env"
out="$(sd 'bash -c "git push origin main"')"; assert_eq "$(decision "$out")" deny "guard: bash -c 內的 push main 仍擋"
out="$(sd 'git push origin "main"')"; assert_eq "$(decision "$out")" deny "guard: 引號包住的 main 仍擋"
out="$(sd 'git push gitlab feat/x-main')"; assert_eq "$(decision "$out")" allow "guard: 分支名含 main 片段不擋"
out="$(sd 'git push -u gitlab feat/babysit-merge-main/mikaela-lin')"; assert_eq "$(decision "$out")" allow "guard: -u 推含 main 片段的分支"
out="$(sd 'git push gitlab main')"; assert_eq "$(decision "$out")" deny "guard: refspec 目標 main 擋"
out="$(sd 'git push -u gitlab main')"; assert_eq "$(decision "$out")" deny "guard: -u 不讓 main 目標放行"
out="$(sd 'git push gitlab HEAD:refs/heads/master')"; assert_eq "$(decision "$out")" deny "guard: HEAD:refs/heads/master 擋"
out="$(sd 'git push gitlab main&&echo ok')"; assert_eq "$(decision "$out")" deny "guard: main 後面緊接 && 擋"
out="$(sd 'git push gitlab main|cat')"; assert_eq "$(decision "$out")" deny "guard: main 後面緊接 | 擋"
out="$(sd 'git push --delete gitlab main')"; assert_eq "$(decision "$out")" deny "guard: --delete main 擋"
out="$(sd 'git push gitlab \
  HEAD:main')"; assert_eq "$(decision "$out")" deny "guard: 續行後的 HEAD:main 擋"
out="$(sd 'git push gitlab main:feat/x')"; assert_eq "$(decision "$out")" allow "guard: 目標是別的遠端分支不擋"
# 三種容器（grill D2）：提到 push main、claude 不擋；真的署名寫在 heredoc 餵給 commit 的訊息裡仍擋
out="$(sd 'git commit -m "docs: git push origin main 與 git add .env 的說明"')"; assert_eq "$(decision "$out")" allow "guard: commit 訊息提到 push main / add .env"
out="$(sd 'opsx answer s g1 -- "git push origin main，Co-Authored-By: Claude 都只是文字"')"; assert_eq "$(decision "$out")" allow "guard: answer 答案文字提到 push main 與署名字樣"
out="$(sd 'cat > n.md <<'"'EOF'"'
git push origin main
Co-Authored-By: Claude
EOF')"; assert_eq "$(decision "$out")" allow "guard: 寫檔 heredoc 內的字樣"
out="$(sd 'git commit -F - <<'"'EOF'"'
feat: x

Co-Authored-By: Claude <noreply@anthropic.com>
EOF')"; assert_eq "$(decision "$out")" deny "guard: heredoc 餵給 git commit -F - 的署名仍擋"
out="$(PATH="$FX/noperl:$PATH" sd 'git commit -m x')"; assert_eq "$(decision "$out")" deny "guard: perl 失敗要 deny"
out="$(PATH="$FX/noperl:$PATH" mg 'ls')"; assert_eq "$(decision "$out")" deny "mr: perl 失敗要 deny"
out="$(PATH="$FX/noperl:$PATH" cg 'git commit -m x')"; assert_eq "$(decision "$out")" deny "commit: perl 失敗要 deny"
# 署名寫法的變體（spec 署名寫法的變體）
out="$(sd "git commit -m \$'x\nCo-Authored-By: Claude <a@b.c>'")"; assert_eq "$(decision "$out")" deny "guard: \$'…' 內的字面 \\n 後接署名"
out="$(sd 'printf "x\n\nCo-Authored-By: Claude <a@b.c>\n" | git commit -F -')"; assert_eq "$(decision "$out")" deny "guard: printf 的 \\n 後接署名"
out="$(sd 'echo -e "x\nCo-Authored-By: Claude" | git commit -F -')"; assert_eq "$(decision "$out")" deny "guard: echo -e 的 \\n 後接署名"
out="$(sd 'git commit -m "x
   Co-Authored-By: Claude <a@b.c>"')"; assert_eq "$(decision "$out")" deny "guard: 署名行前面有縮排空白"
out="$(sd 'GIT_AUTHOR_EMAIL=noreply@anthropic.com git commit -m x')"; assert_eq "$(decision "$out")" deny "guard: GIT_AUTHOR_EMAIL"
# 骨架的寫法（bash -e -c、bash -lc、$'…'、heredoc 餵 bash）由第二級、MR 閘門、commit 閘門用，各自要看得到
out="$(mg 'bash -e -c "gh pr create --fill"')"; assert_eq "$(decision "$out")" deny "mr: bash -e -c 內的 create 仍擋"
out="$(mg 'bash -lc "gh pr create --fill"')"; assert_eq "$(decision "$out")" deny "mr: bash -lc 內的 create 仍擋"
out="$(mg "bash -c \$'gh pr create --fill'")"; assert_eq "$(decision "$out")" deny "mr: bash -c \$'…' 內的 create 仍擋"
out="$(mg 'bash <<EOF
gh pr create --fill
EOF')"; assert_eq "$(decision "$out")" deny "mr: heredoc 餵給 bash 的 create 仍擋"
out="$(cg 'bash -e -c "git commit -m x"')"; assert_eq "$(decision "$out")" deny "commit: bash -e -c 內的 commit 仍擋"
out="$(cg 'bash <<EOF
git commit -m x
EOF')"; assert_eq "$(decision "$out")" deny "commit: heredoc 餵給 bash 的 commit 仍擋"
# 署名只抓署名形式：內文提到 claude / anthropic 放行
out="$(sd 'git commit -m "fix: claude 路徑處理"')"; assert_eq "$(decision "$out")" allow "guard: 內文提到 claude"
out="$(sd 'git commit -m "feat: x" -m "改用 Anthropic SDK 的 retry"')"; assert_eq "$(decision "$out")" allow "guard: 第二個 -m 提到 anthropic"
out="$(sd 'git commit -m "docs: 說明 Co-Authored-By 與 Generated with 的檢查規則"')"; assert_eq "$(decision "$out")" allow "guard: 提到署名字樣但不是署名行"
out="$(sd 'git commit -m "x" -m "Generated with [Claude Code](https://claude.com/claude-code)"')"; assert_eq "$(decision "$out")" deny "guard: Generated with 行"
out="$(sd 'GIT_COMMITTER_NAME=Claude git commit -m x')"; assert_eq "$(decision "$out")" deny "guard: GIT_COMMITTER_NAME"

# ---------- security guard：每個 push／commit 段看自己的目標 repo ----------
# 驗收：openspec/changes/guard-hook-parse-gaps/specs/guard-git-target-repo/spec.md
GR="$FX/gr"; MR="$(mk_repo gr/main-repo)"; FR="$(mk_repo gr/feat-repo)"; LK="$(mk_repo gr/leaky)"
git -C "$MR" checkout -q -B main; git -C "$FR" checkout -q -b feat
printf 'k=%s\n' "AKIA""ABCDEFGHIJKLMNOP" > "$LK/k.txt"; git -C "$LK" add k.txt
for c in "git -C $MR push origin HEAD" "cd $MR && git push origin HEAD" "echo git push ; git -C $MR push origin HEAD" \
  "git -C $FR push origin feat ; git -C $MR push origin HEAD" "cd $GR && git -C main-repo push origin HEAD" "cd $MR"$'\n'"git push origin HEAD"; do
  out="$(sdc "$FR" "$c")"; assert_eq "$(decision "$out")" deny "guard 目標 repo: ${c}"
  reason "$out" | grep -q 'main/master' || fail "guard 目標 repo 的理由要是 main/master（${c}）：$(reason "$out")"
done
out="$(sdc "$FR" "cd $MR && cd $FR && git push origin feat")"; assert_eq "$(decision "$out")" allow "guard 目標 repo: 最後 cd 到 feature repo 放行：$(reason "$out")"
for c in "git -C $LK commit -m \"subject"$'\n\n'"body\"" "cd $LK && git commit -m x" "git -C $LK commit -m \"a 'b"$'\n'"c\""; do
  out="$(sdc "$FR" "$c")"; assert_eq "$(decision "$out")" deny "guard 目標 repo commit: ${c}"
  reason "$out" | grep -q 'CREDENTIAL LEAK' || fail "guard 目標 repo commit 的理由要是 CREDENTIAL LEAK（${c}）：$(reason "$out")"
done
out="$(sdc "$FR" "git commit -m \"subject"$'\n\n'"body\"")"; assert_eq "$(decision "$out")" allow "guard 目標 repo: 乾淨的多行 commit 放行：$(reason "$out")"
for c in "git -C 'my dir' push origin feat" 'cd "$TARGET" && git push origin feat' 'cd - && git commit -m x' "( cd $MR ) ; git push origin feat"; do
  out="$(sdc "$FR" "$c")"; assert_eq "$(decision "$out")" deny "guard 算不出目標: ${c}"
  reason "$out" | grep -q 'which repo' || fail "guard 算不出目標的理由要說算不出哪個 repo（${c}）：$(reason "$out")"
done
out="$(sdc "$FR" 'cd "$TARGET" && git status')"; assert_eq "$(decision "$out")" allow "guard 算不出目標: 沒有 push／commit 不受影響"
out="$(sdc "$FR" "git -C $FX/no-such-dir push origin feat")"; assert_eq "$(decision "$out")" deny "guard: -C 指到不是 repo 的目錄要擋"
# R1.4：算不出目錄的訊息寫出改法
out="$(sdc "$FR" "git -C 'my dir' push origin feat")"
reason "$out" | grep -q 'without spaces' || fail "算不出目錄的理由要說換成不含空白的路徑：$(reason "$out")"
reason "$out" | grep -q 'split' || fail "算不出目錄的理由要說拆成兩條指令：$(reason "$out")"

# R1.1：不一定生效的 cd 不能把目標移走；關鍵字之後的 cd 也要認得
for c in "false && cd $FR; git push origin HEAD" "cd $FR & git push origin HEAD" "cd $FR | true; git push origin HEAD" \
  "bash <<EOF"$'\n'"cd $FR"$'\n'"EOF"$'\n'"git push origin HEAD" "cd $FR || echo no; git push origin HEAD"; do
  out="$(sdc "$MR" "$c")"; assert_eq "$(decision "$out")" deny "guard 不一定生效的 cd（cwd 在 main）：${c}"
done
for c in "if cd $MR; then git push origin HEAD; fi" "{ cd $MR; git push origin HEAD; }" "builtin cd $MR && git push origin HEAD" \
  "while cd $MR; do git push origin HEAD; break; done"; do
  out="$(sdc "$FR" "$c")"; assert_eq "$(decision "$out")" deny "guard 關鍵字之後的 cd：${c}"
done
out="$(sdc "$LK" "false && cd $FR; git commit -m x")"; assert_eq "$(decision "$out")" deny "guard 不一定生效的 cd 不能躲過 cwd 的憑證掃描"
out="$(sdc "$FR" "if cd $LK; then git commit -m x; fi")"; assert_eq "$(decision "$out")" deny "guard if 之後的 cd 要掃那個 repo 的憑證"
# 一定生效的寫法照舊放行
for c in "cd $FR && git commit -m \"\$(cat <<'EOF'"$'\n'"x"$'\n'"EOF"$'\n'")\"" "cd $FR; git push origin feat" \
  "cd $FR && cd ./ && git push origin feat"; do
  out="$(sdc "$MR" "$c")"; assert_eq "$(decision "$out")" allow "guard 一定生效的 cd 照舊放行：${c}：$(reason "$out")"
done
out="$(sdc "$FR" "git push origin feat 2>&1 | tail -1")"; assert_eq "$(decision "$out")" allow "guard: 沒有 cd 的管線照舊放行：$(reason "$out")"
# R2.1：cd 只在 &&、;、換行串起來的簡單指令裡追；其餘有 cd 就算不準
for c in "if false; then cd $FR; fi; git push origin HEAD" "true || cd $FR && git push origin HEAD" \
  "for d in x; do cd $FR; done; git push origin HEAD" ">/dev/null cd $FR && git push origin HEAD" "eval cd $FR; git push origin HEAD" \
  "env -C $FR git push origin HEAD" "cd $FR || exit 1; git push origin HEAD" "if false; then"$'\n'"cd $FR"$'\n'"fi"$'\n'"git push origin HEAD"; do
  out="$(sdc "$MR" "$c")"; assert_eq "$(decision "$out")" deny "guard 模擬不到的 cd（cwd 在 main）：${c}"
done
out="$(sdc "$FR" "true | cd $MR; git push origin HEAD")"; assert_eq "$(decision "$out")" deny "guard: 管線最後一段的 cd 在 zsh 會生效"
# R2.2：命令替換與 bash -c 的 cd 在子 shell 跑，不移外層目標
for c in "echo \"\$(cd $FR)\"; git push origin HEAD" "bash -c \"cd $FR\"; git push origin HEAD"; do
  out="$(sdc "$MR" "$c")"; assert_eq "$(decision "$out")" deny "guard 子 shell 的 cd（cwd 在 main）：${c}"
  reason "$out" | grep -q 'main/master' || fail "guard 子 shell 的 cd 要照 cwd 檢查 main/master（${c}）：$(reason "$out")"
done
# R3.1：骨架整段保留本體的 heredoc（ssh、python 等），本體裡的 cd 不是外層的 cd
for c in "ssh h <<EOF"$'\n'"cd $FR"$'\n'"EOF"$'\n'"git push origin HEAD" "python3 <<EOF"$'\n'"cd $FR"$'\n'"EOF"$'\n'"git push origin HEAD"; do
  out="$(sdc "$MR" "$c")"; assert_eq "$(decision "$out")" deny "guard 直譯器 heredoc 裡的 cd（cwd 在 main）：${c}"
done
out="$(sdc "$FR" "cat <<EOF"$'\n'"cd $MR"$'\n'"EOF"$'\n'"git push origin feat")"; assert_eq "$(decision "$out")" deny "guard: cat heredoc 在前面是別的段，push 要單獨一條：$(reason "$out")"
reason "$out" | grep -q 'own command' || fail "guard: cat heredoc 在前面的理由要說 push 單獨一條：$(reason "$out")"
# 分支檢查在 after_other 之前：本體裡的 cd $MR 若被當成換目錄，理由會是 main/master
reason "$out" | grep -q 'main/master' && fail "guard: cat heredoc 本體裡的 cd 不能改 push 的目標：$(reason "$out")"
# R3.2（D7）：只有整個字是 cd 的才算換目錄；/cd 若被當成 cd，這段的目標算不出來會被擋
mkdir -p "$FR/docs"; echo a > "$FR/docs/cd"; git -C "$FR" add docs/cd; git -C "$FR" commit -q -m docs; echo b > "$FR/docs/cd"
out="$(sdc "$FR" "git commit -m x -- docs/cd")"; assert_eq "$(decision "$out")" allow "guard: 以 /cd 結尾的參數不算換目錄：$(reason "$out")"
git -C "$FR" checkout -q -- docs/cd
out="$(sdc "$MR" "noglob cd $FR && git push origin HEAD")"; assert_eq "$(decision "$out")" deny "guard: noglob cd 是不在段首的 cd，要擋"
# R2.3：-C 的絕對路徑不靠前面的目錄
out="$(sdc "$MR" 'cd "$X" && git -C '"$FR"' push origin feat')"; assert_eq "$(decision "$out")" allow "guard: cd 算不準之後 -C 絕對路徑照讀：$(reason "$out")"
out="$(sdc "$MR" 'cd "$X" && git -C '"$MR"' push origin HEAD')"
reason "$out" | grep -q 'main/master' || fail "guard: cd 算不準之後 -C 指到 main repo 要以 main/master 擋：$(reason "$out")"
# R1.2：-C 的 .. 照實體路徑走
mkdir -p "$MR/sub"; ln -s "$MR/sub" "$FR/x"
out="$(sdc "$FR" "git -C x/.. push origin HEAD")"; assert_eq "$(decision "$out")" deny "guard: symlink 的 x/.. 落在 main repo 要擋"
rm "$FR/x"
# R1.3：誘餌的 git 字不能讓真的 push 段漏報
out="$(sdc "$MR" "git -C $FR push origin feat ; exec -a git git push origin HEAD")"; assert_eq "$(decision "$out")" deny "guard: exec -a git 後的真 push 段要檢查"

# ---------- security guard：cd 的同義寫法照 cd 追，目標看 shell 狀態的 cd 擋下 ----------
# 驗收：openspec/changes/guard-cd-synonyms/specs/guard-git-target-repo/spec.md
for c in "chdir $MR && git push origin HEAD" "cd -q $MR && git push origin HEAD" \
  "chdir -P $MR && git push origin HEAD" "pushd -q $MR && git push origin HEAD" "cd -s $MR && git push origin HEAD"; do
  out="$(sdc "$FR" "$c")"; assert_eq "$(decision "$out")" deny "guard cd 同義寫法: ${c}"
  reason "$out" | grep -q 'main/master' || fail "guard cd 同義寫法的理由要是 main/master（${c}）：$(reason "$out")"
done
out="$(sdc "$MR" "chdir $FR && git push origin feat")"; assert_eq "$(decision "$out")" allow "guard: chdir 換到 feature repo 放行：$(reason "$out")"
# bash 不認得 chdir、cd -q，也不認 -- 之後的 -q 當旗標：切換失敗時 ; 之後的 push 從 main 推
for c in "chdir $FR; git push origin HEAD" "cd -q $FR; git push origin HEAD" "cd -- -q $FR; git push origin HEAD" \
  "chdir $FR; chdir $FR; git push origin HEAD"; do
  out="$(sdc "$MR" "$c")"; assert_eq "$(decision "$out")" deny "guard 會在 bash 下切換失敗的 cd（cwd 在 main）: ${c}"
  reason "$out" | grep -q 'which repo' || fail "guard 會在 bash 下切換失敗的 cd 的理由要說算不出哪個 repo（${c}）：$(reason "$out")"
done
out="$(sdc "$MR" "chdir $FR; git push origin HEAD")"
reason "$out" | grep -q 'chdir' || fail "guard: ; 之後的 chdir 被擋的理由要提到 chdir：$(reason "$out")"
for c in "chdir $MR; git push origin HEAD" "cd -q $MR; git push origin HEAD"; do
  out="$(sdc "$FR" "$c")"; assert_eq "$(decision "$out")" deny "guard: ; 之後只有一種 shell 認得的 cd: ${c}"
  reason "$out" | grep -q 'which repo' || fail "guard: ; 之後只有一種 shell 認得的 cd 的理由要說算不出哪個 repo（${c}）：$(reason "$out")"
done
mkdir -p "$FR/sub"
for c in 'cd sub && git commit -m x' 'chdir sub && git push origin feat' 'cd feat main && git push origin feat' 'pushd +1 && git push origin feat' \
  'pushd -1 && git commit -m x' 'chdir feat main && git commit -m x' 'pushd sub && git commit -m x' 'cd -q sub && git commit -m x'; do
  out="$(sdc "$FR" "$c")"; assert_eq "$(decision "$out")" deny "guard 看 shell 狀態的 cd: ${c}"
  reason "$out" | grep -q 'which repo' || fail "guard 看 shell 狀態的 cd 的理由要說算不出哪個 repo（${c}）：$(reason "$out")"
  reason "$out" | grep -qF './' || fail "guard 看 shell 狀態的 cd 的理由要請改寫成 ./ 開頭的路徑（${c}）：$(reason "$out")"
done
for c in 'cd ./sub && git commit -m x' 'cd ../feat-repo && git commit -m x' 'cd ./sub && cd ../ && git commit -m x' 'cd sub && git status'; do
  out="$(sdc "$FR" "$c")"; assert_eq "$(decision "$out")" allow "guard ./ 或 ../ 開頭的 cd 照舊算: ${c}：$(reason "$out")"
done

# ---------- stop gate ----------
STOP_STATE="$OPSX_STATE_DIR/stop-chain"
# 每次呼叫先清擋的次數；要測次數的 case 用 KEEP=1 sg 保留
sg() { [ -n "${KEEP:-}" ] || rm -rf "$STOP_STATE"; printf '{"cwd":"%s","stop_hook_active":%s}' "$R" "${1:-false}" | bash "$H/openspec-stop-gate.sh" 2>/dev/null; true; }
EVAL_MAP='openspec/changes/eval-core/logic-map.md · abc1234'
EVAL_MR='https://gitlab.example.com/a/b/-/merge_requests/212'
mr_report() { # <MR 網址> <邏輯表那一行> [## MR 底下的其他行…]
  { printf '# report\n\n## MR\n%s · opened 2026-11-10 · auto-merge: no\n' "$1"; [ $# -lt 3 ] || printf '%s\n' "${@:3}"; printf '\n## 邏輯表\n%s\n\n## 給使用者審\n看這支\n' "$2"; } > "$C/report.md"
}
approved_line() { printf '審過：%s 2026-12-16T12:00:00+08:00' "$(git -C "$R" rev-parse HEAD)"; }
# 使用者審過、還沒跑 babysit；MR head 是 abc1234def，所以另有一行審後
approved_report() { mr_report "${1:-$EVAL_MR}" "$EVAL_MAP" "$(approved_line)" '審後：abc1234def · 沒變'; }
done_report() { mr_report "${1:-$EVAL_MR}" "$EVAL_MAP" "$(approved_line)" '審後：abc1234def · 沒變' 'babysit: 2026-11-10T14:00:00+08:00'; }
logic_report() { done_report; printf '# PR Review｜x\n\n### Review Findings\n\n沒有待改的項目\n' > "$C/logic-map.md"; }   # 卡目錄也放 logic-map.md
# 放行時回報協調者：fake herdr（桌面通知）只在這個 PATH 前綴下才有；sgc 時協調者的 channel 在，連線檔指向 fake channel，
# fake channel 收到的行記成 `channel t1 <一行>` 進 $CL。$FX/chan-mode 決定它回什麼（tests/fake_channel.py）
CL="$FX/coord.log"; mkdir -p "$FX/cbin"
printf '#!/usr/bin/env bash\nexec bash "%s/tests/fakes/herdr" "$@"\n' "$OPSX_ROOT" > "$FX/cbin/herdr"; chmod +x "$FX/cbin/herdr"
CHAN="$OPSX_STATE_DIR/coordinator-channel.json"
fake_channel "$FX/chan.json" "$CL" "$FX/chan-mode"
sgc() { : > "$CL"; [ -n "${KEEP_SAID:-}" ] || rm -rf "$OPSX_STATE_DIR/stop-said"; cp "$FX/chan.json" "$CHAN"; PATH="$FX/cbin:$PATH" OPSX_FAKE_LOG="$CL" OPSX_TEST_COORDINATOR_UP=1 sg; rm -f "$CHAN"; }
# 停住紀錄（看板讀）：第一行原因、第二行放行時間；推給協調者的去重另記在 .sent
SAID="$OPSX_STATE_DIR/stop-said/Acmecorp-AI-eval-core"
said() { sed -n "${1}p" "$SAID"; }
said_fresh() { python3 -I -c 'import datetime, sys, time; sys.exit(0 if abs(time.time() - datetime.datetime.fromisoformat(sys.argv[1]).timestamp()) < 30 else 1)' "$(said 2)" || fail "停住紀錄的時間要是這次放行的時間：$(said 2)"; }
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n- [ ] 1.2 b\n' > "$C/tasks.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 有未勾"; reason "$out" | grep -q '1 個 task 沒勾' || fail "stop: 沒 gates.md 要說幾個 task 沒勾"
out="$(sgc)"; assert_eq "$(decision "$out")" block "stop: 擋住時不回報協調者"; assert_eq "$(cat "$CL")" "" "stop: 擋住時不回報協調者"
assert_no_file "$SAID"
out="$(sg true)"; assert_eq "$(decision "$out")" block "stop: stop_hook_active 不再是放行條件"
printf '## real-herdr\nstatus: open\n' > "$C/gates.md"
out="$(sg)"; assert_eq "$out" "" "stop: 有未勾但有 open gate 放行"
# 等人答 gate：coordinate 另送 gate 事件，這裡只記不推
out="$(sgc)"; assert_eq "$out" "" "stop: open gate 放行（回報版）"
assert_not_grep '^channel' "$CL"
assert_eq "$(said 1)" "等人答 gate（apply 站）" "stop: open gate 放行記下原因"; said_fresh
printf '## real-herdr\nstatus: answered\n' > "$C/gates.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: gate 都 answered 仍擋未勾"; reason "$out" | grep -q '1 個 task 沒勾' || fail "stop: answered gate 要說幾個 task 沒勾"
printf '## real-herdr\nstatus: open (等 push 授權)\n' > "$C/gates.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: status 帶註記不算 open"; reason "$out" | grep -q '1 個 task 沒勾' || fail "stop: 帶註記的 gate 要說幾個 task 沒勾"
printf '## real-herdr\nstatus:\topen\n' > "$C/gates.md"
out="$(sg)"; assert_eq "$out" "" "stop: status 冒號後 tab 也算 open"
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：tests/stop-red.test.sh\n- [x] 1.2 b\n  - 測試：無 · fixture\n' > "$C/tasks.md"
printf '{"phase":"apply","step":8,"total":8,"label":"x","tests":"red","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json"
rm -f "$C/gates.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: tests red"; reason "$out" | grep -q 'tests/stop-red.test.sh missing' || fail "stop: 要寫出沒紀錄的檔"
# 剩下的紅在等人（例如等使用者跑指令）：open gate 放行 tests red
printf '## real-herdr\nstatus: open\n' > "$C/gates.md"
out="$(sg)"; assert_eq "$out" "" "stop: open gate 放行 tests red"
rm -f "$C/gates.md"
printf '{"phase":"apply","step":8,"total":8,"label":"x","tests":"green","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json"
green_records "$R" eval-core
rm -f "$C/report.md"; out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 沒 report"; reason "$out" | grep -q '/opsx-workflow:review' || fail "stop: 要叫跑 review"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
logic_report; sleep 1
out="$(sg)"; assert_eq "$out" "" "stop: 全齊放行"
out="$(sgc)"; assert_eq "$out" "" "stop: 全齊放行（回報版）"
# babysit 做完：coordinate 另送「可以合併」，這裡只記不推
assert_not_grep '^channel' "$CL"
assert_eq "$(said 1)" "babysit 一輪做完，等 MR 合併" "stop: babysit 做完記下原因"; said_fresh
# 停住紀錄寫不進去（symlink 指向不存在的位置）：hook 仍以 0 放行，沒有擋停理由
rm -rf "$OPSX_STATE_DIR/stop-said"; mkdir -p "$OPSX_STATE_DIR/stop-said"; ln -s "$FX/nowhere" "$SAID"
out="$(printf '{"cwd":"%s"}' "$R" | PATH="$FX/cbin:$PATH" OPSX_FAKE_LOG="$CL" OPSX_TEST_COORDINATOR_UP=1 bash "$H/openspec-stop-gate.sh" 2>/dev/null)"
assert_eq "$?" 0 "stop: 停住紀錄寫不進去不能讓 hook 以非 0 結束"; assert_eq "$out" "" "stop: 停住紀錄寫不進去照樣放行"
assert_no_file "$FX/nowhere"
rm -rf "$OPSX_STATE_DIR/stop-said"
git -C "$R" commit -q --allow-empty -m "feat: later"   # report 之後又 commit
# 有 MR 的卡不再要求重審：整支 PR 只 review 一次
out="$(sg)"; assert_eq "$out" "" "stop: 有 MR 時 report 後的新 commit 不叫 /review"
printf '# report\n' > "$C/report.md"; sleep 1; git -C "$R" commit -q --allow-empty -m "feat: later 2"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: report 後有新 commit"
# report 在、卡的階段是 pr，但 hook 要的是 /review：擋滿後的 gate 要指 /review，不指 /pr
rm -f "$C/gates.md"; rm -rf "$STOP_STATE"
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
out="$(KEEP=1 sg)"; assert_eq "$out" "" "stop: report 後有新 commit 擋滿後放行"
# 擋滿放行也回報（經 sgc，KEEP=1 保留擋的次數）
rm -f "$C/gates.md"; rm -rf "$STOP_STATE"
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
out="$(KEEP=1 sgc)"; assert_eq "$out" "" "stop: 擋滿放行（回報版）"
assert_grep '^channel t1 \[eval-core\] 停住：連續 3 次沒接 review' "$CL"
assert_eq "$(said 1)" "連續 3 次沒接 review，已開「卡在接」gate" "stop: 擋滿放行記下原因"; said_fresh
assert_grep '^## 卡在接 /review' "$C/gates.md"; assert_not_grep '卡在接 /pr' "$C/gates.md"
rm -f "$C/gates.md"; rm -rf "$STOP_STATE"
# 擋滿要開「卡在接」時 gates.md 的鎖被占：不在鎖外寫，照擋；鎖放掉後下次停住再開。
# 用預設的鎖時限（不設 OPSX_GATES_LOCK_SECONDS）：hook 自己的時限是 10 秒（hooks.json），被砍就等於放行
unset OPSX_GATES_LOCK_SECONDS
hold_gates_lock "$C/gates.md" 60
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
t0=$(date +%s)
out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: 鎖被占沒開成「卡在接」就照擋"
took=$(( $(date +%s) - t0 ))
[ "$took" -lt 8 ] || fail "stop: 鎖被占時 hook 花了 ${took} 秒，要留在 hooks.json 的 10 秒時限內"
assert_eq "$([ -e "$C/gates.md" ] && grep -c '卡在接' "$C/gates.md" || echo 0)" 0 "stop: 鎖被占不在鎖外寫「卡在接」"
release_gates_lock
out="$(KEEP=1 sg)"; assert_eq "$out" "" "stop: 鎖放掉後開「卡在接」放行"
assert_grep '^## 卡在接 /review' "$C/gates.md"
rm -f "$C/gates.md" "$C/gates.md.lock"; rm -rf "$STOP_STATE"
# 鎖一直被占：擋滿之後因鎖再擋 3 次（MAX_BLOCKS），下一次放行並推協調者一行；鎖放掉後下次停住照樣開題（design D16）
hold_gates_lock "$C/gates.md" 120
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: 鎖被占第 1 次照擋"
out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: 鎖被占第 2 次照擋"
out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: 鎖被占第 3 次照擋"
: > "$CL"
out="$(KEEP=1 sgc)"; assert_eq "$out" "" "stop: 鎖被占擋滿 3 次就放行"
assert_grep '^channel t1 \[eval-core\] 停住：連續 .* 次沒接 review，「卡在接」gate 的鎖一直被占著' "$CL"
release_gates_lock
out="$(KEEP=1 sg)"; assert_eq "$out" "" "stop: 鎖放掉後開「卡在接」放行"
assert_grep '^## 卡在接 /review' "$C/gates.md"
rm -f "$C/gates.md" "$C/gates.md.lock"; rm -rf "$STOP_STATE"
# 「卡在接」不是因為鎖而寫不進去（gates.md 是 symlink）：不無限擋，放行並記下寫不進去，回報協調者（design D13）
ln -s "$FX/nowhere-gates" "$C/gates.md"
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
: > "$CL"
out="$(KEEP=1 sgc)"; assert_eq "$out" "" "stop: 「卡在接」寫不進去（不是鎖）就放行，不無限擋"
assert_grep '^channel t1 \[eval-core\] 停住：連續 3 次沒接 review，「卡在接」gate 寫不進 gates.md' "$CL"
out="$(KEEP=1 sg)"; assert_eq "$out" "" "stop: 寫不進去之後下一次停住也不擋"
assert_no_file "$FX/nowhere-gates"
rm -f "$C/gates.md" "$C/gates.md.lock"; rm -rf "$STOP_STATE"
# reviewer 在背景跑（status.json 是 review 且步數未到最後一步）：主 agent 結束 turn 不是沒接下一站，不計次、不寫 gate
printf '{"phase":"review","step":2,"total":7,"label":"三個 reviewer 已派出","tests":"green","at":"2026-11-10T14:28:10+08:00"}' > "$C/status.json"
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
assert_eq "$out" "" "stop: reviewer 在跑連停五次都放行"
# 還沒有 report.md 時卡在 review 站
mv "$C/report.md" "$C/report.md.keep"
out="$(sgc)"; assert_eq "$out" "" "stop: reviewer 在跑放行（回報版）"
assert_not_grep '^channel' "$CL"
assert_eq "$(said 1)" "等 reviewer（review 站）" "stop: reviewer 在跑記下原因"; said_fresh
assert_eq "$([ -e "$C/gates.md" ] && echo y || echo n)" n "stop: reviewer 在跑不寫「卡在接 /review」gate"
assert_eq "$([ -e "$STOP_STATE/Acmecorp-AI-eval-core" ] && echo y || echo n)" n "stop: reviewer 在跑不留擋的次數"
# 原因相同再放行：時間換成這次的
printf '等 reviewer（review 站）\n2026-11-16T10:00:00+08:00\n' > "$SAID"
out="$(KEEP_SAID=1 sgc)"; assert_eq "$out" "" "stop: reviewer 在跑再放行"
assert_eq "$(said 1)" "等 reviewer（review 站）" "stop: 同一原因再放行原因不變"; said_fresh
mv "$C/report.md.keep" "$C/report.md"
# review 走到最後一步仍沒有 report.md：不再是「在等 reviewer」，照擋，停住紀錄清掉
printf '{"phase":"review","step":7,"total":7,"label":"report.md 寫好","tests":"green","at":"2026-11-10T14:40:00+08:00"}' > "$C/status.json"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: review 最後一步 report 後有新 commit 照擋"
assert_no_file "$SAID"
printf '{"phase":"apply","step":8,"total":8,"label":"x","tests":"green","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json"
rm -f "$C/gates.md"; rm -rf "$STOP_STATE"
# 子 change 的 subagent 在背景做：主殼未勾但只能等通知，不計次、不寫 gate
iso_shift() { python3 -I -c 'import datetime, sys; h, z = int(sys.argv[1]), int(sys.argv[2]); print((datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=h)).astimezone(datetime.timezone(datetime.timedelta(hours=z))).isoformat(timespec="seconds"))' "$1" "$2"; }
mk_sub() { # <子> <worker> <at> [step]
  local s="$C/subs/$1"; mkdir -p "$s/specs/x"
  printf 'schema: opsx\nparent: eval-core\n' > "$s/.openspec.yaml"
  printf '## Why\n' > "$s/proposal.md"; printf '## Context\n' > "$s/design.md"
  printf '## 1. a\n\n- [ ] 1.1 t\n  - 驗收：a\n  - 測試：b\n' > "$s/tasks.md"
  printf '### Requirement: r\n\n#### Scenario: s\n' > "$s/specs/x/spec.md"
  printf '{"phase":"apply","step":%s,"total":4,"label":"x","tests":"unknown","at":"%s","worker":"%s"}' "${4:-0}" "$3" "$2" > "$s/status.json"
}
FRESH="$( source "$OPSX_ROOT/bin/lib/common.sh"; now_iso )"
printf 'spec_format: when-then\n' >> "$C/.openspec.yaml"   # 子殼 spec 是 WHEN/THEN 舊寫法：這段驗 subagent 等待，不驗 Gherkin
printf '## 1. x\n\n- [ ] 1.1 `attach-cli`：a\n- [x] 1.2 `attach-board`：b\n' > "$C/tasks.md"
mk_sub attach-cli subagent-attach-cli "$FRESH"
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
assert_eq "$out" "" "stop: subagent 在做未疊的子 change，連停五次都放行"
out="$(sgc)"; assert_eq "$out" "" "stop: subagent 在做放行（回報版）"
assert_not_grep '^channel' "$CL"
case "$(said 1)" in 等背景\ subagent（*站）) ;; *) fail "stop: subagent 在做要記下等背景 subagent：$(said 1)" ;; esac
assert_eq "$([ -e "$C/gates.md" ] && echo y || echo n)" n "stop: subagent 在做不寫「卡在接 /apply」gate"
assert_eq "$([ -e "$STOP_STATE/Acmecorp-AI-eval-core" ] && echo y || echo n)" n "stop: subagent 在做不留擋的次數"
printf '## 1. x\n\n- [x] 1.1 `attach-cli`：a\n- [ ] 1.2 `attach-board`：b\n' > "$C/tasks.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 子 change 已疊（主殼已勾）、沒有別的 subagent 在跑"; reason "$out" | grep -q '1 個 task 沒勾' || fail "stop: 已疊要說幾個 task 沒勾"
mk_sub attach-board subagent-attach-board "$FRESH"
out="$(sg)"; assert_eq "$out" "" "stop: 另一個子 change 的 subagent 還在做"
printf '## 1. x\n\n- [ ] 1.1 `attach-cli`：a\n- [x] 1.2 `attach-board`：b\n' > "$C/tasks.md"
mk_sub attach-cli subagent-attach-cli "2020-01-01T00:00:00+08:00"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: subagent status 超過 120 分鐘"
mk_sub attach-cli session "$FRESH"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 子殼 worker 是 session"
mk_sub attach-cli subagent-attach-cli "not-a-time"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: at 解析不了照擋"
mk_sub attach-cli subagent-attach-cli "$(iso_shift -3 8)"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: at 是 3 小時前（換算時區後）"
mk_sub attach-cli subagent-attach-cli "$(iso_shift 3 8)"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: at 是未來照擋"
mk_sub attach-cli subagent-attach-cli "$(iso_shift 0 -5)"
out="$(sg)"; assert_eq "$out" "" "stop: 負時區的新 at 放行"
mk_sub attach-cli subagent-attach-cli "$FRESH" 4
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 子 change 已回報 DONE（step=total）但還沒疊，照擋"
printf '## 1. x\n\n- [x] 1.1 `attach-cli`：a\n- [ ] R1.1 疊完後檢查 `attach-cli` 的 new.sh\n' > "$C/tasks.md"
mk_sub attach-cli subagent-attach-cli "$FRESH"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 子殼名只出現在後面的 R task 行，照擋"
printf '## 1. x\n\n- [x] 1.1 `attach-cli`：a\n- [ ] R1.1 `attach-cli`：疊完後檢查 new.sh\n' > "$C/tasks.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: R task 行以子殼名開頭（編號不是 [0-9.]+），照擋"
printf '## 1. x\n\n- [ ] 1.1 `attach-cli`：a\n- [x] 1.2 `attach-board`：b\n' > "$C/tasks.md"
mk_sub attach-cli subagent-attach-cli "$(iso_shift 0 8)"
out="$(sg)"; assert_eq "$out" "" "stop: 正時區的新 at 放行"
printf '{"phase":"apply","total":4,"label":"x","tests":"unknown","at":"%s","worker":"subagent-attach-cli"}' "$FRESH" > "$C/subs/attach-cli/status.json"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: status 缺 step 照擋"
printf '{"phase":"apply","step":"0","total":4,"label":"x","tests":"unknown","at":"%s","worker":"subagent-attach-cli"}' "$FRESH" > "$C/subs/attach-cli/status.json"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: step 不是數字照擋"
mk_sub attach-cli subagent-attach-cli "$FRESH"
printf '## 1. x\n\n- [ ] 1.1 `attach-cli`：a\n- [x] 1.2 `attach-board`：b\n' > "$C/tasks.md"
printf '## 1. x\n\n- [ ] 1.1 `attach-cli`：a\n- [x] 1.2 `attach-board`：b\n' > "$C/tasks.md"
# propose 寫的主殼（references/work-split.md 的格式、驗收與測試子行）：兩項都未勾、只有 1.1 有 subagent，仍放行
printf '## 1. attach-cli\n\n- [ ] 1.1 `attach-cli`：a\n  - 驗收：specs/x/spec.md · Requirement: r / Scenario: s\n  - 測試：tests/x.test.sh\n\n## 2. attach-board\n\n- [ ] 1.2 `attach-board`：b\n  - 驗收：specs/x/spec.md · Requirement: r / Scenario: s\n  - 測試：tests/x.test.sh\n' > "$C/tasks.md"
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
assert_eq "$out" "" "stop: propose 寫的主殼、1.1 有 subagent、1.2 沒有，連停五次都放行"
assert_eq "$([ -e "$C/gates.md" ] && echo y || echo n)" n "stop: propose 寫的主殼放行不寫「卡在接 /apply」gate"
# hook 與 opsx stack 認同一行：反引號項目兩邊都找得到，裸名兩邊都找不到
assert_eq "$( source "$OPSX_ROOT/bin/lib/stack.sh"; task_line "$C/tasks.md" attach-cli '\[ \]' && echo y || echo n )" y "stack: 反引號項目 task_line 找得到"
printf '## 1. x\n\n- [ ] 1.1 attach-cli：a\n- [ ] 1.2 attach-board：b\n' > "$C/tasks.md"
assert_eq "$( source "$OPSX_ROOT/bin/lib/stack.sh"; task_line "$C/tasks.md" attach-cli '\[ \]' && echo y || echo n )" n "stack: 裸名項目 task_line 找不到"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 裸名項目 hook 也認不到，照擋（與 stack 一致）"
# 子殼的 open gate 與主殼的一樣放行；answered 與只問「要不要接」的照擋
rm -rf "$C/subs"; rm -f "$C/gates.md"
mk_sub s1 session "$FRESH"
printf '## eval-run\ntype: decision\nstatus: open\n問題: 要跑 eval 嗎\n' > "$C/subs/s1/gates.md"
out="$(sg)"; assert_eq "$out" "" "stop: 子殼有 open gate 放行"
assert_no_file "$C/gates.md"
printf '## eval-run\ntype: decision\nstatus: answered\n問題: 要跑 eval 嗎\n' > "$C/subs/s1/gates.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 子殼 gate 已答照擋"; reason "$out" | grep -q '個 task 沒勾' || fail "stop: 子殼 gate 已答要說 task 沒勾: $(reason "$out")"
printf '## ask\ntype: decision\nstatus: open\n問題: 要不要接 /apply\n' > "$C/subs/s1/gates.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 子殼 gate 只問要不要接照擋"
printf '## main-q\ntype: decision\nstatus: open\n問題: 選哪個\n' > "$C/gates.md"
printf '## sub-q\ntype: decision\nstatus: open\n問題: 選哪個\n' > "$C/subs/s1/gates.md"
assert_eq "$( source "$OPSX_ROOT/bin/lib/stage.sh"; st_open_gates "$C" )" 2 "stop: st_open_gates 加總主殼與子殼"
assert_eq "$( source "$OPSX_ROOT/bin/lib/stage.sh"; st_open_gates_blocking "$C" )" 2 "stop: st_open_gates_blocking 加總主殼與子殼"
rm -rf "$C/subs"; rm -f "$C/gates.md"; rm -rf "$STOP_STATE"
assert_eq "$( source "$OPSX_ROOT/bin/lib/stage.sh"; st_open_gates "$C" )" 0 "stop: 沒有 subs 也沒有 gates.md 是 0"
# hook 自己寫的「卡在接」gate：建議是選項之一，不是 hook 內部說明
printf '## 1. x\n\n- [ ] 1.1 a\n' > "$C/tasks.md"
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
out="$(KEEP=1 sgc)"; assert_eq "$out" "" "stop: apply 擋滿放行"
assert_grep '^channel t1 \[eval-core\] 停住：連續 3 次沒接 apply' "$CL"
assert_eq "$(said 1)" "連續 3 次沒接 apply，已開「卡在接」gate" "stop: apply 擋滿放行記下原因"
assert_grep '^建議: 重做 /opsx-workflow:apply 一次，做不完就把卡在哪寫進 gates.md$' "$C/gates.md"
assert_grep '^選項: 重做 /opsx-workflow:apply 一次' "$C/gates.md"
assert_not_grep '先看 pane' "$C/gates.md"
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n- [x] 1.2 b\n  - 測試：無 · fixture\n' > "$C/tasks.md"
rm -f "$C/gates.md"; rm -rf "$STOP_STATE"
# 卡在 linked worktree：只算卡自己 branch 的 commit，主 checkout 是別的 session 在用
sgw() { [ -n "${KEEP:-}" ] || rm -rf "$STOP_STATE"; printf '{"cwd":"%s","stop_hook_active":false}' "$WT" | bash "$H/openspec-stop-gate.sh" 2>/dev/null; true; }
printf '# report\n' > "$C/report.md"; sleep 1
git -C "$WT" commit -q --allow-empty -m "feat: card later"
out="$(sgw)"; assert_eq "$(decision "$out")" block "stop: worktree 卡 report 後自己有新 commit"; reason "$out" | grep -q '/opsx-workflow:review' || fail "stop: worktree 卡要叫重跑 review"
printf '# report\n' > "$C/report.md"; sleep 1
git -C "$R" commit -q --allow-empty -m "feat: other session"
out="$(sgw)"; reason "$out" | grep -q '下一站是 /opsx-workflow:pr。' || fail "stop: worktree 卡不看主 checkout 的新 commit，照接 pr：$out"

# ---------- stop gate：下一站 ----------
rm -f "$C/tasks.md" "$C/report.md" "$C/status.json" "$C/gates.md" "$C/grill.md"
# bug-fix 卡 explore.md 寫好、待決空、沒有 tasks.md → /propose
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: explore 完待決空 → 擋"; reason "$out" | grep -q '/opsx-workflow:propose' || fail "stop: 要叫 /propose"
# dev 卡待決空也一樣 → /grill
printf 'schema: opsx\ncreated: 2026-11-05\nkind: dev\n' > "$C/.openspec.yaml"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: dev 待決空 → 擋"; reason "$out" | grep -q '/opsx-workflow:grill' || fail "stop: dev 待決空要叫 /grill: $(reason "$out")"
# dev 卡待決非空 → /grill
printf '## 已知\n- x\n\n## 待決\n- 選 A 還是 B\n\n## 不做\n' > "$C/explore.md"
printf 'schema: opsx\ncreated: 2026-11-05\nkind: dev\n' > "$C/.openspec.yaml"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: dev 待決非空 → 擋"; reason "$out" | grep -q '/opsx-workflow:grill' || fail "stop: 要叫 /grill"
# bug-fix 同一張 explore.md → 跳過 grill 直接 /propose
printf 'schema: opsx\ncreated: 2026-11-05\nkind: bug-fix\n' > "$C/.openspec.yaml"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: bug-fix 待決非空 → 擋"
reason "$out" | grep -q '/opsx-workflow:propose' || fail "stop: bug-fix 要叫 /propose"
reason "$out" | grep -q '/opsx-workflow:grill' && fail "stop: bug-fix 不提 /grill"
# 沒有 explore.md → 不擋
mv "$C/explore.md" "$C/explore.md.bak"; out="$(sg)"; assert_eq "$out" "" "stop: 沒 explore.md 不擋"
# 站放行、沒有要擋的條件：沒有別的通知蓋得到，推給協調者
out="$(sgc)"; assert_eq "$out" "" "stop: explore 站放行（回報版）"
assert_grep '^channel t1 \[eval-core\] 停住：explore 站放行，沒有要擋的條件' "$CL"
assert_eq "$(said 1)" "explore 站放行，沒有要擋的條件" "stop: explore 站放行記下原因"; said_fresh
# 同一行不重送
out="$(KEEP_SAID=1 sgc)"; assert_eq "$out" "" "stop: 同一行放行（去重）"; assert_eq "$(cat "$CL")" "" "stop: 同一行不重送"
# 中間有一次不推的放行就不算連續：之後再停成同一行要再推
printf '## real-herdr\nstatus: open\n' > "$C/gates.md"
out="$(KEEP_SAID=1 sgc)"; assert_eq "$out" "" "stop: 開 gate 放行"; assert_not_grep '^channel' "$CL"
rm -f "$C/gates.md"
out="$(KEEP_SAID=1 sgc)"; assert_eq "$out" "" "stop: gate 答覆後再放行"
assert_grep '^channel t1 \[eval-core\] 停住：explore 站放行，沒有要擋的條件' "$CL"
# 協調者對不到（state 目錄沒有連線檔）：照常放行，發一次桌面錯誤、coordinator.log 記一行；發出就算送過，下次放行同一行不再發
rm -rf "$OPSX_STATE_DIR/stop-said"; : > "$OPSX_STATE_DIR/coordinator.log"; : > "$CL"; rm -f "$CHAN"
out="$(PATH="$FX/cbin:$PATH" OPSX_FAKE_LOG="$CL" sg)"; assert_eq "$out" "" "stop: 協調者不在照常放行"
assert_grep 'opsx-coordinator' "$OPSX_STATE_DIR/coordinator.log"
assert_not_grep '^channel' "$CL"
assert_grep '^notification show \[opsx\] 協調者 opsx-coordinator 對不到活著的 pane（.*） --body \[eval-core\] 停住：explore 站放行' "$CL"
assert_file "$SAID.sent"
assert_eq "$(said 1)" "explore 站放行，沒有要擋的條件" "stop: 送不出去照樣記下原因"
: > "$CL"; out="$(KEEP_SAID=1 PATH="$FX/cbin:$PATH" OPSX_FAKE_LOG="$CL" sg)"; assert_eq "$out" "" "stop: 協調者還是對不到，第二次放行"
assert_eq "$(grep -c '^notification show' "$CL" || true)" 0 "stop: 同一行桌面錯誤只發一次"
# 協調者的 channel 不在時不寫佇列（opsx-coordinate REMOVED「不再寫出佇列檔」）
assert_no_file "$OPSX_STATE_DIR/coordinator-queue"
assert_eq "$(ls "$OPSX_STATE_DIR" | grep -c 'coordinator-queue' || true)" 0 "stop: 不寫佇列也不寫補送批次"
# channel 連上但逾時沒回：不發桌面通知、不算送過，下一次放行 channel 回 ok 時再送
rm -rf "$OPSX_STATE_DIR/stop-said"; : > "$OPSX_STATE_DIR/coordinator.log"; printf 'silent\n' > "$FX/chan-mode"
out="$(KEEP_SAID=1 sgc)"; assert_eq "$out" "" "stop: channel 逾時照常放行"
assert_not_grep '^notification show' "$CL"
assert_grep '^channel t1 \[eval-core\] 停住：explore 站放行' "$CL"
assert_grep '逾時' "$OPSX_STATE_DIR/coordinator.log"
assert_no_file "$SAID.sent"
out="$(KEEP_SAID=1 sgc)"; assert_eq "$out" "" "stop: channel 回來後放行"
assert_grep '^channel t1 \[eval-core\] 停住：explore 站放行' "$CL"
assert_file "$SAID.sent"
mv "$C/explore.md.bak" "$C/explore.md"
# 被擋：停住紀錄與推送去重都清掉
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: explore.md 寫好後擋"
assert_no_file "$SAID"; assert_no_file "$SAID.sent"
# 缺步的新卡（created 2026-11-11 之後）擋在 explore：router 注入 explore，Stop 列出缺的步驟
printf 'schema: opsx\ncreated: 2026-11-12\nkind: bug-fix\n' > "$C/.openspec.yaml"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 新卡缺步要擋"
reason "$out" | grep -q '1 讀卡' || fail "stop: 要列出缺的步驟: $(reason "$out")"
reason "$out" | grep -q '/opsx-workflow:propose' && fail "stop: 缺步的新卡不叫 /propose: $(reason "$out")"
out="$(run_hook openspec-router.sh "$(j "$R" "" '{}' "下一步")")"; reason "$out" | grep -q '^opsx：explore · eval-core' || fail "router: 新卡缺步仍是 explore: $(reason "$out")"
cp "$C/explore.md" "$C/explore.md.keep"
{ cat "$C/explore.md"; printf '\n## 步驟\n\n- 1 讀卡：已知\n- 2 how：已知\n- 3 影響範圍：已知\n- 4 why：已知\n- 5 prototype：已知\n- 6 查資料：已知\n- 7 對照 code：已知\n- 8 待決：已知\n- 9 unslop：已知\n'; } > "$C/explore.md.full"
mv "$C/explore.md.full" "$C/explore.md"
out="$(sg)"; reason "$out" | grep -q '/opsx-workflow:propose' || fail "stop: 九步補齊後回到 /propose: $(reason "$out")"
mv "$C/explore.md.keep" "$C/explore.md"
printf 'schema: opsx\nkind: bug-fix\n' > "$C/.openspec.yaml"
out="$(sg)"; reason "$out" | grep -q '/opsx-workflow:propose' || fail "stop: 沒有 created 的卡不回頭補: $(reason "$out")"
printf 'schema: opsx\ncreated: 2026-11-10\nkind: bug-fix\n' > "$C/.openspec.yaml"
out="$(sg)"; reason "$out" | grep -q '/opsx-workflow:propose' || fail "stop: 門檻當天建的卡不回頭補: $(reason "$out")"
printf 'schema: opsx\ncreated: 2026-11-11\nkind: bug-fix\n' > "$C/.openspec.yaml"
out="$(sg)"; reason "$out" | grep -q '1 讀卡' || fail "stop: 門檻隔天建的卡缺步要擋: $(reason "$out")"
printf '## 要選 A 還是 B\nstatus: open\n' > "$C/gates.md"
out="$(sg)"; assert_eq "$out" "" "stop: 新卡缺步但有會擋的 open gate 放行"
rm "$C/gates.md"
printf 'schema: opsx\ncreated: 2026-11-05\nkind: bug-fix\n' > "$C/.openspec.yaml"
out="$(sg)"; reason "$out" | grep -q '/opsx-workflow:propose' || fail "stop: 舊卡不回頭補: $(reason "$out")"
# 一般 open gate 放行；問「要不要接」的 gate 不算
printf '## 要選 A 還是 B\nstatus: open\n' > "$C/gates.md"
out="$(sg)"; assert_eq "$out" "" "stop: chain 站有一般 open gate 放行"
printf '## 要不要接 /propose\nstatus: open\n' > "$C/gates.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 「要不要接」的 gate 不算 open"; reason "$out" | grep -q '/opsx-workflow:propose' || fail "stop: 要不要接的 gate 下仍要叫 /propose"
printf '## propose-done\ntype: decision\nstatus: open\n問題: 要不要接 /apply？\n選項: 接 (Recommended) | 不接\n' > "$C/gates.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 真實 gate 格式（問題:）問要不要接也不算 open"
printf '## g1\ntype: decision\nstatus: open\n問題: 要不要接受舊版 API 不相容？\n' > "$C/gates.md"
out="$(sg)"; assert_eq "$out" "" "stop: 要不要接受 X 是真的產品問題，算 open"
printf '## merge-head-moved\ntype: approval\naction: merge\nstatus: open\n問題: MR head 變了，要不要繼續？\n' > "$C/gates.md"
out="$(sg)"; assert_eq "$out" "" "stop: approval gate 只有人能答，問要不要繼續也算 open"
# apply 站（tasks.md 一個都沒勾）：「要不要接 /apply」的 gate 不放行，reason 叫 /apply
printf '## 1. x\n\n- [ ] 1.1 a\n- [ ] 1.2 b\n' > "$C/tasks.md"
printf '## 要不要接 /apply\nstatus: open\n' > "$C/gates.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: apply 站「要不要接」gate 不放行"; reason "$out" | grep -q 'invoke /opsx-workflow:apply' || fail "stop: apply 站 reason 要叫 invoke /apply"
# approval 旗標只管自己那個 gate：前一個 approval 不能把後面沒有 type 的「要不要接」gate 變成會擋的
printf '## 核准 push\ntype: approval\nstatus: answered\n\n## 要不要接 /apply\nstatus: open\n' > "$C/gates.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: approval 旗標不帶到下一個 gate"; reason "$out" | grep -q 'invoke /opsx-workflow:apply' || fail "stop: approval 後接「要不要接」gate，reason 要叫 invoke /apply"
# review R1.3：gate-timestamp 把標題縮成 slug 併進既有 問題: 之後，「要不要繼續」仍然不擋 Stop（縮標題前後結果一樣）
printf '## g1 要不要繼續\ntype: decision\nstatus: open\n問題: 跑完了\n' > "$C/gates.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 縮標題前「要不要繼續」不算 open"
gts "$C/gates.md" >/dev/null
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 縮標題後「要不要繼續：…」仍不算 open"
rm -f "$C/gates.md" "$C/tasks.md"

# 擋的次數：同一站 3 次，第 4 次 hook 寫 gate 放行；第 5 次不寫第二個
rm -rf "$STOP_STATE"
# symlink-safe-writes：擋次數的狀態檔是 symlink → 換成一般檔，目標不變（內容是合法的舊狀態，讀它不出錯）
mkdir -p "$STOP_STATE"; printf 'none 0 - x\n' > "$FX/victim"; ln -s "$FX/victim" "$STOP_STATE/Acmecorp-AI-$(basename "$C")"
out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: 第 1 次擋"
assert_eq "$(cat "$FX/victim")" "none 0 - x" "stop: 狀態檔上的 symlink 不能被寫到目標"
out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: 第 2 次擋"
out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: 第 3 次擋"
assert_no_file "$C/gates.md"
# gates.md 是 symlink 時，第 4 次要寫的自動 gate 不能附加到目標；次數沒推進，下面的真第 4 次照常寫
printf 'keep me\n' > "$FX/victim"; ln -s "$FX/victim" "$C/gates.md"
out="$(KEEP=1 sg)"
assert_eq "$(cat "$FX/victim")" "keep me" "stop: 自動 gate 不能附加到 symlink 的目標"
rm -f "$C/gates.md"
out="$(KEEP=1 sg)"; assert_eq "$out" "" "stop: 第 4 次放行"
assert_grep '^## 卡在接 /propose' "$C/gates.md"; assert_grep '^status: open$' "$C/gates.md"; assert_grep '^opened_at: ' "$C/gates.md"
assert_grep '^type: decision$' "$C/gates.md"; assert_grep '^問題: ' "$C/gates.md"; assert_grep '^選項: ' "$C/gates.md"
assert_eq "$( source "$OPSX_ROOT/bin/lib/stage.sh"; st_open_gates "$C" )" 1 "stop: 自動 gate 被 st_open_gates 數到"
out="$(KEEP=1 sg)"; assert_eq "$out" "" "stop: 第 5 次放行"
assert_eq "$(grep -c '^## 卡在接 /propose' "$C/gates.md")" 1 "stop: 不寫第二個 gate"
# gate 被回答後：回應答覆的那一輪照擋但不計次，之後次數從 1 算起：再擋，不再寫新 gate
sed -i.bak 's/^status: open$/status: answered/' "$C/gates.md"; rm -f "$C/gates.md.bak"
out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: gate 答完的第一輪照擋"
assert_eq "$(cut -d' ' -f1,2 "$STOP_STATE/Acmecorp-AI-eval-core")" "propose 0" "stop: 答完的第一輪不計次"
out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: gate 答完後重新擋"
assert_eq "$(grep -c '^## 卡在接 /propose' "$C/gates.md")" 1 "stop: 答完後第一次擋不寫新 gate"
# 第二輪擋滿：新 gate 的標題要跟答完的不同，opsx answer 才找得到
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
out="$(KEEP=1 sg)"; assert_eq "$out" "" "stop: 第二輪擋滿放行"
assert_grep '^## 卡在接 /propose #1$' "$C/gates.md"; assert_grep '^## 卡在接 /propose #2$' "$C/gates.md"
# 流水號取最大值加一：較早的 gate 不在了（Write 覆寫、人手刪），數量小於最大號
printf '## 卡在接 /propose #2\ntype: decision\nstatus: answered\n' > "$C/gates.md"; rm -rf "$STOP_STATE"
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
assert_grep '^## 卡在接 /propose #3$' "$C/gates.md"
assert_eq "$(grep -c '^## 卡在接 /propose #2$' "$C/gates.md")" 1 "stop: 缺較早 gate 時新 gate 不與 #2 同名"
# 舊格式標題尾端多一個空白也要算進去
printf '## 卡在接 /propose \ntype: decision\nstatus: answered\n' > "$C/gates.md"; rm -rf "$STOP_STATE"
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
assert_grep '^## 卡在接 /propose #2$' "$C/gates.md"
rm -f "$C/gates.md"
# stop_hook_active 為 true 次數未滿仍擋
out="$(sg true)"; assert_eq "$(decision "$out")" block "stop: stop_hook_active 為 true 仍擋"
# propose 站 commit 不算進度：中間 commit 不能讓次數歸零
rm -rf "$STOP_STATE"
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
git -C "$R" commit -q --allow-empty -m "chore: between stops"
out="$(KEEP=1 sg)"
assert_eq "$(cut -d' ' -f1,2 "$STOP_STATE/Acmecorp-AI-eval-core")" "propose 3" "stop: propose 站 commit 不算進度"
# 站換了從 1 起算
rm -rf "$STOP_STATE"
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
assert_eq "$(cut -d' ' -f1,2 "$STOP_STATE/Acmecorp-AI-eval-core")" "propose 2" "stop: propose 站記 2 次"
printf '## 1. x\n\n- [ ] 1.1 a\n' > "$C/tasks.md"
out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: 換站後擋"
assert_eq "$(cut -d' ' -f1,2 "$STOP_STATE/Acmecorp-AI-eval-core")" "apply 1" "stop: 換站從 1 起算"
# 同一站有進度（勾了 task）次數重算，不把有在做事算成「連續卡住」
printf '## 1. x\n\n- [ ] 1.1 a\n- [ ] 1.2 b\n- [ ] 1.3 c\n' > "$C/tasks.md"; rm -rf "$STOP_STATE"
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
assert_eq "$(cut -d' ' -f1,2 "$STOP_STATE/Acmecorp-AI-eval-core")" "apply 2" "stop: 進度前 apply 記 2 次"
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n- [ ] 1.2 b\n- [ ] 1.3 c\n' > "$C/tasks.md"
out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: 勾了 task 後仍擋"
assert_eq "$(cut -d' ' -f1,2 "$STOP_STATE/Acmecorp-AI-eval-core")" "apply 1" "stop: 有進度次數重算"
# apply 站 HEAD 算進度：同一組未勾 task，中間多一個 commit，次數歸零
out="$(KEEP=1 sg)"
assert_eq "$(cut -d' ' -f1,2 "$STOP_STATE/Acmecorp-AI-eval-core")" "apply 2" "stop: HEAD 不變次數累計"
git -C "$R" commit -q --allow-empty -m "chore: between apply stops"
out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: apply 站 commit 後仍擋"
assert_eq "$(cut -d' ' -f1,2 "$STOP_STATE/Acmecorp-AI-eval-core")" "apply 1" "stop: apply 站 commit 算進度，次數歸零"
# 現有檢查共用次數：tests red 擋 3 次，第 4 次寫「卡在接 /apply」
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：tests/stop-red2.test.sh\n' > "$C/tasks.md"
printf '{"phase":"apply","step":8,"total":8,"label":"x","tests":"red","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json"
rm -rf "$STOP_STATE"
out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: tests red 第 1 次"; reason "$out" | grep -q '全綠' || fail "stop: tests red 要說全綠"
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: tests red 第 3 次"
out="$(KEEP=1 sg)"; assert_eq "$out" "" "stop: tests red 第 4 次放行"
assert_grep '^## 卡在接 /apply' "$C/gates.md"
# 狀態檔被清掉但 gate 還開著（tests 綠過又紅）：擋滿後不寫第二個
rm -rf "$STOP_STATE"
out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"; out="$(KEEP=1 sg)"
out="$(KEEP=1 sg)"; assert_eq "$out" "" "stop: gate 還開著，狀態檔清掉後擋滿也放行"
assert_eq "$(grep -c '^## 卡在接 /apply' "$C/gates.md")" 1 "stop: 狀態檔清掉後不寫第二個 gate"
# gate 開著時再停（gated 路徑）：放行、不寫第二個、狀態不變
out="$(KEEP=1 sg)"; assert_eq "$out" "" "stop: gated 後 gate 還開著放行"
assert_eq "$(cut -d' ' -f1,2,3 "$STOP_STATE/Acmecorp-AI-eval-core")" "apply 3 gated" "stop: gated 狀態保留"
# 人答完：回應答覆的那一輪照擋但不計次，之後從 1 算起，不寫新 gate
sed -i.bak 's/^status: open$/status: answered/' "$C/gates.md"; rm -f "$C/gates.md.bak"
out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: gate 答完的第一輪照擋"
assert_eq "$(cut -d' ' -f1,2 "$STOP_STATE/Acmecorp-AI-eval-core")" "apply 0" "stop: 答完的第一輪不計次"
out="$(KEEP=1 sg)"; assert_eq "$(decision "$out")" block "stop: gate 答完後 apply 站重新擋"
assert_eq "$(cut -d' ' -f1,2 "$STOP_STATE/Acmecorp-AI-eval-core")" "apply 1" "stop: 答完後次數從 1 起算"
assert_eq "$(grep -c '^## 卡在接 /apply' "$C/gates.md")" 1 "stop: 答完後不寫新 gate"
rm -f "$C/gates.md"

# pr 站：report.md 在、沒有 ## MR
printf '{"phase":"apply","step":8,"total":8,"label":"x","tests":"green","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json"
green_records "$R" eval-core
printf '# report\n四桶…\n' > "$C/report.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: report 沒 MR → 擋"; reason "$out" | grep -q '/opsx-workflow:pr' || fail "stop: 要叫 /pr"
printf '# report\n### 待修（範圍內）\n- a.sh:1 task 沒做 · 回 `/apply eval-core` 做完\n### Consider\n' > "$C/report.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 待修（範圍內）有項目 → 擋"; reason "$out" | grep -q '/opsx-workflow:review' || fail "stop: R task 全勾、待修有項目要叫 /review 確認: $(reason "$out")"
reason "$out" | grep -q '待修（範圍內）' || fail "stop: 送確認 pass 的理由要提待修（範圍內）"
reason "$out" | grep -q '/opsx-workflow:apply' && fail "stop: R task 全勾時待修不叫 /apply"; reason "$out" | grep -q '/opsx-workflow:pr' && fail "stop: 待修不叫 /pr"
# R task 還沒勾：tasks.md 那一關先擋下，叫 /apply
cp "$C/tasks.md" "$FX/tasks.keep"
printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：tests/stop-red2.test.sh\n\n## R1. review 退回\n\n- [ ] R1.1 a.sh:1 task 沒做\n' > "$C/tasks.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: R task 沒勾、待修有項目 → 擋"; reason "$out" | grep -q '/opsx-workflow:apply' || fail "stop: R task 沒勾要叫 /apply: $(reason "$out")"
cp "$FX/tasks.keep" "$C/tasks.md"
printf '# report\n### 待修（範圍內）\n### Consider\n- a.sh:1 設計疑問\n' > "$C/report.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 待修空了 → 照一般 pr 站"; reason "$out" | grep -q '/opsx-workflow:pr' || fail "stop: 待修空了要叫 /pr"
# 確認: <sha>：HEAD 等於該 sha 時 report 之後的新 commit 不要求重審
printf '# report\n### 待修（範圍內）\n' > "$C/report.md"; sleep 1
git -C "$R" commit -q --allow-empty -m "fix: review items"
out="$(sg)"; reason "$out" | grep -q '再跑一次 /opsx-workflow:review' || fail "stop: 沒有確認行，report 後新 commit 要求重審"
printf '# report\n### 待修（範圍內）\n確認: %s\n' "$(git -C "$R" rev-parse HEAD)" > "$C/report.md"; touch -t 200001010000 "$C/report.md"
out="$(sg)"; reason "$out" | grep -q '/opsx-workflow:review' && fail "stop: 確認 sha 等於 HEAD 不再要求重審"
git -C "$R" commit -q --allow-empty -m "fix: after confirm"
out="$(sg)"; reason "$out" | grep -q '再跑一次 /opsx-workflow:review' || fail "stop: 確認後又有新 commit 要重審"
printf '# report\n' > "$C/report.md"
# babysit 站查 forge：MR 狀態來自假 glab
use_fakes glab; export OPSX_FAKE_LOG="$FX/glab.log" OPSX_TEST_GLAB_JSON="$FX/mr.json" OPSX_MR_CACHE_TTL=0; : > "$OPSX_FAKE_LOG"
OPEN_MR='{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc123","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}'
MERGED_MR='{"state":"merged","draft":false,"has_conflicts":false,"sha":"abc123","merged_at":"2026-11-10T03:00:00.000Z"}'
printf '%s' "$OPEN_MR" > "$OPSX_TEST_GLAB_JSON"
# 開了 MR 還沒產表：要接 /pr
printf '# report\n\n## MR\nhttps://gitlab.example.com/a/b/-/merge_requests/212 · opened 2026-11-10 · auto-merge: no\n' > "$C/report.md"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: MR 已開還沒產表 → 擋"; reason "$out" | grep -q '/opsx-workflow:pr' || fail "stop: 沒產表要叫 /pr: $(reason "$out")"
# 等你審：不擋、不寫「卡在接」gate、不查 forge，告訴協調者輪到使用者審；status.json 不是 green 也一樣
rm -f "$C/gates.md"; cp "$C/status.json" "$FX/status.keep"; printf '{"phase":"pr","step":1,"total":1,"label":"x","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json"
mr_report "$EVAL_MR" "$EVAL_MAP"; printf '# map\n' > "$C/logic-map.md"
KEEP=1 sg >/dev/null; KEEP=1 sg >/dev/null; KEEP=1 sg >/dev/null; KEEP=1 sg >/dev/null
out="$(sgc)"; assert_eq "$out" "" "stop: 等你審放行"; assert_no_file "$C/gates.md"
assert_grep '^channel t1 \[eval-core\] 停住：等你審，看完跑 opsx approve eval-core --sha <審的版本>$' "$CL"; assert_not_grep '^mr view' "$CL"
assert_eq "$(said 1)" "等你審" "stop: 等你審記下原因"; said_fresh; rm "$C/logic-map.md"
cp "$FX/status.keep" "$C/status.json"
# babysit 站：使用者審過，還沒有 babysit: 行
approved_report
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 審過沒 babysit → 擋"; reason "$out" | grep -q '/opsx-workflow:babysit' || fail "stop: 要叫 /babysit"
done_report
out="$(sg)"; assert_eq "$out" "" "stop: 有 babysit: 行放行"
# MR 已合併、workplan 沒標 merged、沒有 babysit: 行 → 要 /archive，不要 babysit 記號
printf '%s' "$MERGED_MR" > "$OPSX_TEST_GLAB_JSON"
approved_report
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: MR 已合併 → 擋"
reason "$out" | grep -q '/opsx-workflow:archive' || fail "stop: 已合併要叫 /archive: $(reason "$out")"
reason "$out" | grep -q 'babysit' && fail "stop: 已合併不該提 babysit: $(reason "$out")"
# 已合併也勝過舊的 babysit: 記號
done_report
out="$(sg)"; reason "$out" | grep -q '/opsx-workflow:archive' || fail "stop: 已合併且有 babysit: 行仍要 /archive: $(reason "$out")"
# 擋滿 3 次：第 4 次寫「卡在接 /archive #1」並放行
rm -f "$C/gates.md"; rm -rf "$STOP_STATE"
KEEP=1 sg >/dev/null; KEEP=1 sg >/dev/null; KEEP=1 sg >/dev/null
out="$(KEEP=1 sg)"; assert_eq "$out" "" "stop: 已合併擋 3 次後放行"
assert_grep '^## 卡在接 /archive #1$' "$C/gates.md"; assert_not_grep '卡在接 /babysit' "$C/gates.md"
rm -f "$C/gates.md"
# 查不到 MR 狀態：維持 /babysit，reason 帶查詢的錯誤文字
approved_report
printf '' > "$OPSX_TEST_GLAB_JSON"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: 查不到 MR → 維持擋"
reason "$out" | grep -q '/opsx-workflow:babysit' || fail "stop: 查不到要叫 /babysit: $(reason "$out")"
reason "$out" | grep -q 'glab mr view 212' || fail "stop: 要帶查詢的錯誤文字: $(reason "$out")"
# 已關閉但沒合併（merged_at 是 null）：不是 /archive
printf '{"state":"closed","draft":false,"has_conflicts":false,"sha":"abc123","merged_at":null}' > "$OPSX_TEST_GLAB_JSON"
out="$(sg)"; assert_eq "$(decision "$out")" block "stop: MR 已關閉未合併 → 擋"
reason "$out" | grep -q '/opsx-workflow:babysit' || fail "stop: 已關閉未合併要叫 /babysit: $(reason "$out")"
reason "$out" | grep -q '/opsx-workflow:archive' && fail "stop: 已關閉未合併不能叫 /archive: $(reason "$out")"
# forge 查詢掛住：在 hook 的 10 秒之內放棄，仍 block 並帶錯誤文字。看 reason 寫的時限，不看牆鐘
printf '%s' "$MERGED_MR" > "$OPSX_TEST_GLAB_JSON"
out="$(OPSX_TEST_GLAB_SLEEP=6 OPSX_MR_TIMEOUT=1 sg)"
reason "$out" | grep -qF '逾時（1 秒）' || fail "stop: 查詢要在設的 1 秒時限放棄，reason 要寫逾時（1 秒）: $(reason "$out")"
assert_eq "$(decision "$out")" block "stop: 查詢逾時 → 擋"
reason "$out" | grep -q '/opsx-workflow:babysit' || fail "stop: 逾時要叫 /babysit: $(reason "$out")"
reason "$out" | grep -q 'glab mr view 212' || fail "stop: 逾時要帶錯誤文字: $(reason "$out")"
# 不設 OPSX_MR_TIMEOUT：hook 自己的預設要在 10 秒內放棄。假 glab 睡 30 秒：時限失效時它睡完沒輸出，reason 會是沒回東西、不是逾時
out="$(unset OPSX_MR_TIMEOUT; OPSX_TEST_GLAB_SLEEP=30 sg)"
assert_eq "$(decision "$out")" block "stop: 預設時限逾時 → 擋"
reason "$out" | grep -q '逾時' || fail "stop: 要說逾時: $(reason "$out")"
secs="$(reason "$out" | sed -nE 's/.*逾時（([0-9]+) 秒）.*/\1/p' | head -n 1)"
[ -n "$secs" ] && [ "$secs" -lt 10 ] || fail "stop: 預設時限要小於 hook 的 10 秒: $(reason "$out")"
assert_eq "$secs" 5 "stop: 沒設 OPSX_MR_TIMEOUT 用 hook 的預算 5 秒"
# 呼叫端設的值比預算大、或不是正整數：一律用 hook 的預算（specs/stop-gate-forge-cap「forge 上限取較小值」）
cap_row() { # <呼叫端的值> <實際上限>
  local o; o="$(OPSX_TEST_GLAB_SLEEP=30 OPSX_MR_TIMEOUT="$1" sg)"
  reason "$o" | grep -qF "逾時（$2 秒）" || fail "stop: OPSX_MR_TIMEOUT=$1 要在 $2 秒放棄: $(reason "$o")"
}
cap_row 60 5; cap_row 5 5; cap_row 0 5; cap_row abc 5
printf '%s' "$OPEN_MR" > "$OPSX_TEST_GLAB_JSON"; done_report
# babysit 做完、MR 卡住：MR 卡住由 coordinate 推，這裡只記停住紀錄
printf '%s' "${OPEN_MR/\"has_conflicts\":false/\"has_conflicts\":true}" > "$OPSX_TEST_GLAB_JSON"
out="$(sgc)"; assert_eq "$out" "" "stop: babysit 做完 MR 衝突放行"
assert_not_grep '^channel' "$CL"
assert_eq "$(said 1)" "babysit 做完，MR 卡在衝突" "stop: MR 衝突記下原因"
printf '%s' "${OPEN_MR/\"success\"/\"failed\"}" > "$OPSX_TEST_GLAB_JSON"
out="$(sgc)"; assert_eq "$out" "" "stop: babysit 做完 CI 紅放行"
assert_not_grep '^channel' "$CL"
assert_eq "$(said 1)" "babysit 做完，MR 卡在 CI 紅" "stop: CI 紅記下原因"
# 快取目錄寫不進去：mkdir、mktemp 的錯誤印到 stderr，不能混進 MR 狀態
printf '%s' "${OPEN_MR/\"has_conflicts\":false/\"has_conflicts\":true}" > "$OPSX_TEST_GLAB_JSON"
rm -rf "$OPSX_STATE_DIR/cache"; : > "$OPSX_STATE_DIR/cache"
out="$(OPSX_MR_CACHE_TTL=60 sgc)"; assert_eq "$out" "" "stop: 快取寫不進去 MR 衝突放行"
assert_eq "$(said 1)" "babysit 做完，MR 卡在衝突" "stop: 快取寫不進去仍讀得到 MR 衝突"
rm -f "$OPSX_STATE_DIR/cache"
# CI 還在跑、MR ready、查不到：都不推
printf '%s' "${OPEN_MR/\"success\"/\"running\"}" > "$OPSX_TEST_GLAB_JSON"
out="$(sgc)"; assert_not_grep '^channel' "$CL"; assert_eq "$(said 1)" "babysit 一輪做完，等 MR 合併" "stop: CI 在跑不推"
# MR ready 而且卡也過了：不推（coordinate 送「可以合併」）
printf '%s' "${OPEN_MR/abc123/abc1234def}" > "$OPSX_TEST_GLAB_JSON"
logic_report
out="$(sgc)"; assert_not_grep '^channel' "$CL"; assert_eq "$(said 1)" "babysit 一輪做完，等 MR 合併" "stop: MR ready 不推"
assert_eq "$(grep -c '^mr view' "$CL")" 1 "stop: 同一次 Stop 只查一次 forge"
# MR ready 但審過之後有新 commit、沒有對到 head 的「審後：」：推，不然卡停在進行中沒人知道（specs/opsx-coordinate「babysit 做完還不能合併時推」）
mr_report "$EVAL_MR" "$EVAL_MAP" "$(approved_line)" 'babysit: 2026-11-10T14:00:00+08:00'
out="$(sgc)"; assert_eq "$out" "" "stop: 審過之後有新 commit 照樣放行"
assert_grep '^channel t1 \[eval-core\] 停住：babysit 做完，審過之後的改動還沒判斷$' "$CL"
# 卡目錄的表不見了
done_report; rm "$C/logic-map.md"
out="$(sgc)"; assert_grep '^channel t1 \[eval-core\] 停住：babysit 做完，邏輯表還沒產好$' "$CL"
# 審過了，但 report.md 有 review 留給人決定、沒處理的項：推
logic_report
printf '\n## 四桶\n### Consider\n- a.ts:3 測試沒蓋到空字串\n' >> "$C/report.md"
out="$(sgc)"; assert_grep '^channel t1 \[eval-core\] 停住：babysit 做完，report.md 有留給人決定的項目$' "$CL"
logic_report
printf '\n## 四桶\n### Consider\n- x.py:3 使用者可能不接受 2 秒延遲\n' >> "$C/report.md"
out="$(sgc)"; assert_grep '^channel t1 \[eval-core\] 停住：babysit 做完，report.md 有留給人決定的項目$' "$CL"
# 待修有項目、R task 全勾：既有的檢查先擋下、叫 /review 確認，輪不到這裡推
printf '\n## 四桶\n### 待修（範圍內）\n- a.ts:9 漏判 null · task R1.1\n' >> "$C/report.md"
out="$(sgc)"; assert_eq "$(decision "$out")" block "stop: 待修有項目擋"; reason "$out" | grep -q '/opsx-workflow:review' || fail "stop: 待修有項目、R task 全勾要叫 /review: $(reason "$out")"
# Consider 每項行尾都標了接受或開卡：不推
logic_report
printf '\n## 四桶\n### Consider\n- a.ts:3 測試沒蓋到空字串 · 接受\n- b.ts:1 不接受空 sha · 開卡 me-20261117-1500\n' >> "$C/report.md"
out="$(sgc)"; assert_not_grep '^channel' "$CL"; assert_eq "$(said 1)" "babysit 一輪做完，等 MR 合併" "stop: Consider 都處理過不推"
rm -f "$C/logic-map.md"
printf '' > "$OPSX_TEST_GLAB_JSON"
out="$(sgc)"; assert_eq "$out" "" "stop: 查不到 MR 時有 babysit: 行照樣放行"
assert_not_grep '^channel' "$CL"; assert_eq "$(said 1)" "babysit 一輪做完，查不到 MR 狀態" "stop: 查不到 MR 不推，紀錄寫查不到"
# 升級前寫的快取沒有 stuck：分不出卡住沒有，當查不到
OLD_CACHE="$OPSX_STATE_DIR/cache/mr-$(printf '%s' 'https://gitlab.example.com/a/b/-/merge_requests/212' | shasum | cut -c1-12).json"
mkdir -p "$OPSX_STATE_DIR/cache"
printf '{"url": "https://gitlab.example.com/a/b/-/merge_requests/212", "state": "pipeline:running", "head_sha": "abc123", "conditions": {"opened": true, "not_draft": true, "no_conflicts": true, "pipeline": false, "threads": true}, "blocked_on": "pipeline", "error": null, "created_at": null, "merged_at": null}\n' > "$OLD_CACHE"
out="$(OPSX_MR_CACHE_TTL=600 sgc)"; assert_eq "$out" "" "stop: 舊快取放行"
assert_not_grep '^channel' "$CL"; assert_eq "$(said 1)" "babysit 一輪做完，查不到 MR 狀態" "stop: 舊快取沒有 stuck 當查不到"
printf '{"url": "https://gitlab.example.com/a/b/-/merge_requests/212", "state": "conflicts", "head_sha": "abc123", "conditions": {"opened": true, "not_draft": true, "no_conflicts": false, "pipeline": true, "threads": true}, "blocked_on": "no_conflicts", "error": null, "created_at": null, "merged_at": null}\n' > "$OLD_CACHE"
out="$(OPSX_MR_CACHE_TTL=600 sgc)"; assert_eq "$out" "" "stop: 舊快取有衝突放行"
assert_not_grep '^channel' "$CL"; assert_eq "$(said 1)" "babysit 一輪做完，查不到 MR 狀態" "stop: 舊快取有衝突沒有 stuck 當查不到"
rm -f "$OLD_CACHE"
# 合不了的一律只記不推：MR 卡住由 coordinate 送
bs_push() { # <MR JSON> <原因> <說明>
  printf '%s' "$1" > "$OPSX_TEST_GLAB_JSON"; out="$(sgc)"; assert_eq "$out" "" "stop: $3 放行"
  assert_not_grep '^channel' "$CL"
  assert_eq "$(said 1)" "babysit 做完，MR 卡在$2" "stop: $3 記下原因"
}
bs_push "${OPEN_MR/\"success\"/\"canceled\"}" " canceled" "pipeline canceled"
bs_push "${OPEN_MR/\"unresolved_discussions_count\":0/\"unresolved_discussions_count\":2}" 要求修改 "有沒解的討論"
bs_push "${OPEN_MR/\"state\":\"opened\"/\"state\":\"closed\"}" 已關閉 "MR 關掉沒合併"
bs_push "${OPEN_MR/\"draft\":false/\"draft\":true}" " draft" "draft"
DRAFT_RED="${OPEN_MR/\"draft\":false/\"draft\":true}"
bs_push "${DRAFT_RED/\"success\"/\"failed\"}" " CI 紅" "draft 且 CI 紅"
# forge 掛住：只等一次，放行在 hook 的 10 秒內完成，停住紀錄照寫
printf '%s' "$OPEN_MR" > "$OPSX_TEST_GLAB_JSON"; rm -rf "$OPSX_STATE_DIR/stop-said"
t0="$(date +%s)"; out="$(unset OPSX_MR_TIMEOUT; OPSX_TEST_GLAB_SLEEP=9 sgc)"; elapsed=$(( $(date +%s) - t0 ))
[ "$elapsed" -lt 8 ] || fail "stop: babysit 放行時 forge 掛住要在 8 秒內放棄，花了 ${elapsed} 秒"
assert_eq "$out" "" "stop: forge 掛住照樣放行"; assert_eq "$(said 1)" "babysit 一輪做完，查不到 MR 狀態" "stop: forge 掛住照寫停住紀錄"
assert_not_grep '^channel' "$CL"
assert_eq "$(grep -c '^mr view' "$CL")" 1 "stop: forge 掛住也只查一次"
# GitHub：check 還在跑不算 CI 紅，跑完失敗才算
use_fakes gh; export OPSX_TEST_GH_JSON="$FX/pr.json"
done_report https://github.com/a/b/pull/33
GH_PR='{"state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","headRefOid":"9c1f3a","reviewDecision":"","statusCheckRollup":[{"__typename":"CheckRun","status":"IN_PROGRESS","conclusion":null}]}'
printf '%s' "$GH_PR" > "$OPSX_TEST_GH_JSON"
out="$(sgc)"; assert_eq "$out" "" "stop: GitHub check 在跑放行"
assert_not_grep '^channel' "$CL"; assert_eq "$(said 1)" "babysit 一輪做完，等 MR 合併" "stop: GitHub check 在跑不推"
GH_RED="${GH_PR/\"IN_PROGRESS\",\"conclusion\":null/\"COMPLETED\",\"conclusion\":\"FAILURE\"}"
printf '%s' "$GH_RED" > "$OPSX_TEST_GH_JSON"
out="$(sgc)"; assert_not_grep '^channel' "$CL"; assert_eq "$(said 1)" "babysit 做完，MR 卡在 CI 紅" "stop: GitHub check 跑完 FAILURE 記 CI 紅"
printf '%s' "${GH_PR/\"IN_PROGRESS\",\"conclusion\":null/\"COMPLETED\",\"conclusion\":\"CANCELLED\"}" > "$OPSX_TEST_GH_JSON"
out="$(sgc)"; assert_not_grep '^channel' "$CL"; assert_eq "$(said 1)" "babysit 做完，MR 卡在 canceled" "stop: GitHub check 被取消記 canceled"
printf '%s' "$OPEN_MR" > "$OPSX_TEST_GLAB_JSON"; done_report
# 沒有卡的 branch 不擋
git -C "$R" checkout -q -b scratch-x; out="$(sg)"; assert_eq "$out" "" "stop: branch 對不到卡不擋"
git -C "$R" checkout -q "feat/eval-core/mikaela"

# ---------- herdr 佇列（auto-dispatch D5）：PostToolUse 看到 opsx chain 才執行，依序、失敗就停 ----------
use_fakes herdr; export OPSX_FAKE_LOG="$FX/herdr.log"
QD="$OPSX_STATE_DIR/herdr-queue"; mkdir -p "$QD"; CD="$R/openspec/changes/qc"; mkdir -p "$CD"
mkq() { printf 'rename\tp\tqc\nprompt\tqc\t/apply qc\n' > "$QD/Acmecorp-AI-qc.tsv"; }
post() { printf '{"cwd":"%s","tool_name":"Bash","tool_input":{"command":"%s"},"hook_event_name":"PostToolUse"}' "$R" "$1" | bash "$H/opsx-herdr-queue.sh" 2>/dev/null; true; }
# 別的指令不碰佇列
mkq; : > "$OPSX_FAKE_LOG"; out="$(post "git status")"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "別的指令不叫 herdr"; assert_file "$QD/Acmecorp-AI-qc.tsv"
# opsx chain 之後：依序 rename、prompt，佇列清掉
out="$(post "opsx chain p")"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "$(printf 'agent rename p qc\nagent prompt qc /apply qc')" "依序執行佇列"
assert_no_file "$QD/Acmecorp-AI-qc.tsv"
# 送話的對象是佇列裡寫的名字，不讀 dispatch.json（D2）：條目的 herdr_name 是 other 也照樣送給 qc
cp "$OPSX_STATE_DIR/dispatch.json" "$FX/dispatch.qc.bak"
printf '{"Acmecorp-AI/qc":{"herdr_name":"other","pane":"w1:pZ"}}' > "$OPSX_STATE_DIR/dispatch.json"
mkq; : > "$OPSX_FAKE_LOG"; out="$(post "opsx chain p")"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "$(printf 'agent rename p qc\nagent prompt qc /apply qc')" "佇列送話不看 dispatch.json 的 herdr_name"
assert_not_grep '^agent prompt other' "$OPSX_FAKE_LOG"
cp "$FX/dispatch.qc.bak" "$OPSX_STATE_DIR/dispatch.json"
# herdr 失敗：停在那一步，佇列留成 .failed，decisions 記一行，additionalContext 說失敗
mkq; : > "$OPSX_FAKE_LOG"; out="$(OPSX_TEST_RENAME_FAIL=agent_not_found post "opsx chain p")"
assert_not_grep '^agent prompt' "$OPSX_FAKE_LOG"
assert_no_file "$QD/Acmecorp-AI-qc.tsv"; assert_file "$QD/Acmecorp-AI-qc.tsv.failed"
assert_grep 'rename' "$CD/decisions.tsv"; assert_grep 'agent_not_found' "$CD/decisions.tsv"
printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext' | grep -q '失敗' || fail "要用 additionalContext 說失敗: $out"
# symlink-safe-writes：drive 的 log 是 symlink → 這一步失敗（佇列留 .failed），目標不變
rm -f "$QD/Acmecorp-AI-qc.tsv.failed"; printf 'drive\tqc\t%s\n' "$R" > "$QD/Acmecorp-AI-qc.tsv"; : > "$OPSX_FAKE_LOG"
DL="$OPSX_STATE_DIR/drive-Acmecorp-AI-qc.log"; rm -f "$DL"; printf 'keep me\n' > "$FX/victim"; ln -s "$FX/victim" "$DL"
out="$(post "opsx chain p")"
sleep 1
assert_eq "$(cat "$FX/victim")" "keep me" "queue: drive log 不能附加到 symlink 的目標"
assert_file "$QD/Acmecorp-AI-qc.tsv.failed"
rm -f "$DL" "$QD/Acmecorp-AI-qc.tsv.failed"
# drive 成功起來：dispatch.json 的 drive_pid 是被起的那支程序本身（假 opsx drive 把自己的 $$ 寫進檔），不是等它的子 shell
mkdir -p "$FX/fake-root/bin"; ln -s "$OPSX_ROOT/hooks" "$FX/fake-root/hooks"; ln -s "$OPSX_ROOT/bin/lib" "$FX/fake-root/bin/lib"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$$" > "%s/drive-self.pid"\nsleep 2\n' "$FX" > "$FX/fake-root/bin/opsx"
printf '{"Acmecorp-AI/qc":{"mode":"autopilot","drive_pid":null}}\n' > "$OPSX_STATE_DIR/dispatch.json"
printf 'drive\tqc\t%s\n' "$R" > "$QD/Acmecorp-AI-qc.tsv"
out="$(CLAUDE_PLUGIN_ROOT="$FX/fake-root" post "opsx chain p")"
n=0; until [ -s "$FX/drive-self.pid" ]; do n=$((n+1)); [ $n -lt 30 ] || fail "假 drive 沒在背景起來"; sleep 0.1; done
assert_eq "$(jq -r '."Acmecorp-AI/qc".drive_pid' "$OPSX_STATE_DIR/dispatch.json")" "$(cat "$FX/drive-self.pid")" "queue: drive_pid 要是起出來的程序本身"
# pane 關掉時 process group 收到 SIGHUP：背景起的 drive 要活著
kill -HUP "$(cat "$FX/drive-self.pid")"; sleep 0.3
kill -0 "$(cat "$FX/drive-self.pid")" 2>/dev/null || fail "queue: drive 收到 SIGHUP 死了"
assert_no_file "$QD/Acmecorp-AI-qc.tsv.failed"

# ---------- 當前卡：dispatch worktree 根優先，否則 branch 第二段 ----------
K="$(mk_repo Cards)"
mk_change "$K" eval-core; mk_change "$K" other-card; mkdir -p "$K/openspec/changes/eval-core/subs/api"
printf '## 派工指示\n\n- 子殼的指示\n' > "$K/openspec/changes/eval-core/subs/api/inbox.md"
SUBNOTE="派工指示 1 條 · Read $K/openspec/changes/eval-core/subs/api/inbox.md"
git -C "$K" checkout -q -b trunk
git -C "$K" worktree add -q "$K/.claude/worktrees/eval-core" -b feat/core-pr/mikaela
KW="$K/.claude/worktrees/eval-core"
rt() { reason "$(run_hook openspec-router.sh "$(j "$1" "" '{}' "下一步")")"; }
kg() { decision "$(run_hook opsx-grant-gate.sh "$(j "$1" Bash "$(cmdj 'glab mr create -F desc.md')")")"; }
r="$(rt "$KW")"
case "$r" in "opsx："*"· eval-core"*) ;; *) fail "card: worktree 名是卡、branch 第二段不是 → 對到 worktree 的卡: $r" ;; esac
case "$r" in *core-pr*) fail "card: 不該用 branch 第二段 core-pr: $r" ;; esac
case "$r" in *分支推出*) fail "router: 分支卡不是卡時不警告: $r" ;; esac
mkdir -p "$KW/hooks"
r="$(rt "$KW/hooks")"; case "$r" in "opsx："*"· eval-core"*) ;; *) fail "card: cwd 在 worktree 子目錄: $r" ;; esac
printf '{"Cards/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
assert_eq "$(kg "$KW")" deny "card: authz 閘門在 PR 名不同的 worktree 裡仍生效"
git -C "$KW" checkout -q feat/other-card/mikaela
printf '{"Cards/eval-core":{"mode":"autopilot","grants":[]},"Cards/other-card":{"mode":"interactive","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
# feature session 的形狀：worktree 名是一張卡，branch 已切到另一張卡
r="$(rt "$KW")"; case "$r" in "opsx："*"· other-card"*) ;; *) fail "card: worktree 與 branch 指向不同卡 → 聽 branch: $r" ;; esac
# status-router-check：router 在那一行加警告；commit 閘門擋下並寫兩個卡名
case "$r" in *"分支推出 other-card"*"pane 的卡是 eval-core"*) ;; *) fail "router: 分支與 pane 的卡不同要警告: $r" ;; esac
printf 'prs: []\n' > "$K/openspec/workplan.yaml"; printf '## 1. x\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$K/openspec/changes/other-card/tasks.md"
out="$(run_hook openspec-commit-gate.sh "$(j "$KW" Bash "$(cmdj 'git commit -m "feat: x"')")")"
assert_eq "$(decision "$out")" deny "commit: 分支卡與 pane 卡不同要擋"
reason "$out" | grep -q '分支推出 other-card，pane 的卡是 eval-core' || fail "commit: deny 要寫兩個卡名: $(reason "$out")"
# 子 change 分支在主卡的 worktree 裡不算錯卡；主卡名只是前綴相同、別張卡的子 change 照擋
mkdir -p "$K/openspec/changes/eval-core2/subs/s1" "$K/openspec/changes/other-card/subs/s1"
printf '## 1. x\n\n- [ ] 1.1 a\n  - 測試：無 · fixture\n' | tee "$K/openspec/changes/eval-core/subs/api/tasks.md" "$K/openspec/changes/eval-core2/subs/s1/tasks.md" > "$K/openspec/changes/other-card/subs/s1/tasks.md"
for row in eval-core--api:allow other-card:deny eval-core2--s1:deny other-card--s1:deny; do
  c="${row%:*}"
  git -C "$KW" checkout -q -B "feat/$c/in-main-card"
  out="$(run_hook openspec-commit-gate.sh "$(j "$KW" Bash "$(cmdj 'git commit -m "feat: x"')")")"
  assert_eq "$(decision "$out")" "${row#*:}" "commit: worktree eval-core、分支的卡 ${c}: $(reason "$out")"
  [ "${row#*:}" = allow ] || reason "$out" | grep -q "分支推出 ${c}，pane 的卡是 eval-core" || fail "commit: deny 要寫兩個卡名（${c}）: $(reason "$out")"
done
git -C "$KW" checkout -q feat/other-card/mikaela
rm -r "$K/openspec/changes/eval-core2" "$K/openspec/changes/other-card/subs" "$K/openspec/changes/eval-core/subs/api/tasks.md"
rm "$K/openspec/workplan.yaml" "$K/openspec/changes/other-card/tasks.md"
assert_eq "$(kg "$KW")" deny "card: 授權閘門取兩張卡裡受管的那個（worktree autopilot、branch interactive）"
printf '{"Cards/eval-core":{"mode":"interactive","grants":[]},"Cards/other-card":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
assert_eq "$(kg "$KW")" deny "card: 授權閘門取兩張卡裡受管的那個（worktree interactive、branch autopilot）"
git -C "$KW" checkout -q feat/core-pr/mikaela
# 不在 dispatch worktree：主 checkout、名稱對不到卡的 worktree、巢狀在卡 worktree 底下的 subagent worktree
printf '{"Cards/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
git -C "$K" checkout -q feat/eval-core/mikaela
r="$(rt "$K")"; case "$r" in "opsx："*"· eval-core"*) ;; *) fail "card: 主 checkout 照舊用 branch: $r" ;; esac
git -C "$K" checkout -q trunk
git -C "$K" worktree add -q "$K/.claude/worktrees/agent-x" -b feat/eval-core--api/mikaela
r="$(rt "$K/.claude/worktrees/agent-x")"; case "$r" in *"$SUBNOTE"*) ;; *) fail "card: worktree 名對不到卡時用 branch，子殼照舊: $r" ;; esac
assert_eq "$(kg "$K/.claude/worktrees/agent-x")" deny "card: 子殼照主殼的 autopilot"
# sub-branch-autopilot-mode：router 查派工模式用主卡名，當前卡照舊是子殼
case "$r" in *"eval-core--api"*"autopilot："*) ;; *) fail "router: 子殼分支要帶當前卡 eval-core--api 與主卡的 autopilot 規則: $r" ;; esac
mv "$OPSX_STATE_DIR/python" "$OPSX_STATE_DIR/python.off"
r="$(rt "$K/.claude/worktrees/agent-x")"
mv "$OPSX_STATE_DIR/python.off" "$OPSX_STATE_DIR/python"
case "$r" in *"autopilot："*) ;; *) fail "router: python 沒載入時仍要注入模式規則: $r" ;; esac
printf '{"Cards/other-card":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
r="$(rt "$K/.claude/worktrees/agent-x")"
case "$r" in *"eval-core--api"*) ;; *) fail "router: 主卡沒派過時子殼分支照舊是 eval-core--api: $r" ;; esac
case "$r" in *"autopilot："*) fail "router: 主卡沒派過時子殼分支不帶模式規則: $r" ;; esac
printf '{"Cards/eval-core":{"mode":"autopilot","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
git -C "$K" worktree add -q "$KW/.claude/worktrees/agent-y" -b feat/eval-core--api/nested
r="$(rt "$KW/.claude/worktrees/agent-y")"; case "$r" in *"$SUBNOTE"*) ;; *) fail "card: 巢狀 subagent worktree 是子殼不是主殼: $r" ;; esac
rm -f "$OPSX_STATE_DIR/dispatch.json"

# --- vitest 排隊：OPSX_VITEST_QUEUE=1 的 session，allow 清單本來就放行的 vitest 指令改寫成 opsx vitest-queue ---
vq() { printf '%s' "$(j "$R" Bash "{\"command\":$(printf '%s' "$2" | jq -Rs .),\"description\":\"d\",\"timeout\":5000}")" | OPSX_VITEST_QUEUE="$1" bash "$H/vitest-queue.sh"; }
for c in 'pnpm vitest run' 'TEST_DATABASE_URL=x pnpm test' 'npx vitest run src/a.test.ts' 'pnpm test -- -t "name x"' 'pnpm test:ring0' 'pnpm test:merge-gate --x' 'TEST_DATABASE_URL=x pnpm test:ring3'; do
  out="$(vq 1 "$c")" || fail "vitest-queue.sh 退出非零（${c}）"
  assert_eq "$(printf '%s' "$out" | jq -r .hookSpecificOutput.permissionDecision)" allow "改寫要放行（${c}）"
  new="$(printf '%s' "$out" | jq -r .hookSpecificOutput.updatedInput.command)"
  case "$new" in "opsx vitest-queue "*) ;; *) fail "要包進 opsx vitest-queue（${c}）：$new" ;; esac
  eval "set -- $new"; assert_eq "$#|$3" "3|$c" "包進去的指令要原樣、是一個參數（${c}）"
  # 排隊等鎖加上跑測試常超過 Bash 預設的 2 分鐘：timeout 設到上限
  assert_eq "$(printf '%s' "$out" | jq -r '.hookSpecificOutput.updatedInput | "\(.description) \(.timeout)"')" "d 600000" "description 留著、timeout 設成 600000（${c}）"
done
# 不是 vitest、或 allow 清單本來不放行的形狀（串接、其他前綴、--filter）照原樣跑；沒帶 env 的 session 一律不改
for row in '1|pnpm typecheck' '1|pnpm test && curl x' '1|FOO=1 pnpm test' '1|pnpm --filter web test' '1|pnpm test; rm x' "1|pnpm test"$'\n'"rm x" '1|opsx vitest-queue x' '1|pnpm test:ring0 && rm x' '1|pnpm testfoo' '1|pnpm test:' '|pnpm vitest run' '0|pnpm vitest run'; do
  out="$(vq "${row%%|*}" "${row#*|}")" || fail "vitest-queue.sh 退出非零（${row}）"
  assert_eq "$out" "" "不改寫（${row}）"
done
# 第二支等第一支結束才跑，輸出說在等誰
VQ="$FX/vq"; mkdir -p "$VQ"
( OPSX_CARD=first-card opsx vitest-queue "touch $VQ/first.start; while [ ! -e $VQ/first.go ]; do sleep 0.1; done; touch $VQ/first.end" > /dev/null 2>&1 & )
n=0; until [ -e "$VQ/first.start" ]; do n=$((n+1)); [ $n -lt 300 ] || fail "第一支 vitest 沒開始"; sleep 0.1; done
( OPSX_CARD=second-card opsx vitest-queue "[ -e $VQ/first.end ] && touch $VQ/second.after || touch $VQ/second.before" > "$VQ/second.out" 2>&1 & )
n=0; until grep -q '排隊等' "$VQ/second.out" 2>/dev/null; do n=$((n+1)); [ $n -lt 300 ] || fail "第二支要說在排隊：$(cat "$VQ/second.out")"; sleep 0.1; done
assert_grep 'first-card' "$VQ/second.out"
assert_no_file "$VQ/second.before"; assert_no_file "$VQ/second.after"
touch "$VQ/first.go"
n=0; until [ -e "$VQ/second.after" ] || [ -e "$VQ/second.before" ]; do n=$((n+1)); [ $n -lt 300 ] || fail "第二支沒跑"; sleep 0.1; done
assert_file "$VQ/second.after"
OPSX_CARD=q opsx vitest-queue 'exit 3'; assert_eq "$?" 3 "退出碼照被包的指令"

# --- hook 起 python 的次數跟卡數無關：python 換成計數 shim，1／10／60 張卡（dispatch.json 同數 autopilot 條目）各量一次 ---
HC="$(mk_repo Hcount)"; mk_change "$HC" hc; printf -- '- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$HC/openspec/changes/hc/tasks.md"
PY_REAL="$(cat "$OPSX_STATE_DIR/python")"; mkdir -p "$FX/countbin"
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s"\nexec %s "$@"\n' "$FX/py-count.log" "$PY_REAL" > "$FX/countbin/python3"; chmod +x "$FX/countbin/python3"
hc_cards() { # <張數>：hc 之外再建 <張數 - 1> 張卡，dispatch.json 每張一筆 autopilot
  local i entries='"Hcount/hc":{"mode":"autopilot","grants":[]}'
  rm -rf "$HC/openspec/changes"/n*
  for i in $(seq 2 "$1"); do
    mkdir -p "$HC/openspec/changes/n$i"; printf 'schema: opsx\ncreated: 2026-11-05\n' > "$HC/openspec/changes/n$i/.openspec.yaml"
    printf -- '- [ ] 1.1 a\n' > "$HC/openspec/changes/n$i/tasks.md"
    entries="$entries,\"Hcount/n$i\":{\"mode\":\"autopilot\",\"grants\":[],\"pane\":\"w1:p$i\"}"
  done
  printf '{%s}' "$entries" > "$OPSX_STATE_DIR/dispatch.json"
}
hc_count() { # <hook…> 跟著 stdin 的輸入：印這幾支 hook 各處理一次起了幾次 python
  local in h; in="$(cat)"; : > "$FX/py-count.log"
  printf '%s\n' "$FX/countbin/python3" > "$OPSX_STATE_DIR/python"
  for h in "$@"; do printf '%s' "$in" | PATH="$FX/countbin:$PATH" bash "$H/$h" > /dev/null 2>&1; done
  printf '%s\n' "$PY_REAL" > "$OPSX_STATE_DIR/python"
  wc -l < "$FX/py-count.log" | tr -d ' '
}
BASH_HOOKS=(security-guard.sh openspec-commit-gate.sh mr-format-gate.sh opsx-grant-gate.sh vitest-queue.sh)
hc_all() { # 印 router、Bash 閘門、Stop gate 三個數字；Stop gate 連續停住的計數每次歸零，量的才是同一個情況
  rm -rf "$OPSX_STATE_DIR/stop-chain" "$OPSX_STATE_DIR/stop-said" "$HC/openspec/changes/hc/gates.md"
  printf '%s %s %s' "$(j "$HC" "" '{}' "hi" | hc_count openspec-router.sh)" \
    "$(j "$HC" Bash "$(cmdj 'git status')" "" PreToolUse | hc_count "${BASH_HOOKS[@]}")" \
    "$(printf '{"cwd":"%s","stop_hook_active":false}' "$HC" | hc_count openspec-stop-gate.sh)"
}
# 授權閘門第一次見到 hc 時起一次 python 把模式抄進受保護位置（hooks/_lib.sh record_card_mode），之後不再起：先跑一輪再量
hc_cards 10; hc_all > /dev/null; base="$(hc_all)"
hc_cards 60; assert_eq "$(hc_all)" "$base" "60 張卡時 router／Bash 閘門／Stop gate 起 python 的次數要跟 10 張相同；Stop gate 最後一次起的：$(cut -c1-200 "$FX/py-count.log")"
hc_cards 1; assert_eq "$(hc_all | cut -d' ' -f2)" "$(printf '%s' "$base" | cut -d' ' -f2)" "1 張卡時 Bash 閘門起 python 的次數要跟 10 張相同"
hc_cards 60
out="$(run_hook opsx-grant-gate.sh "$(j "$HC" Bash "$(cmdj 'glab mr merge 12')")")"
assert_eq "$(decision "$out")" deny "60 張卡時 merge 照樣 deny"; reason "$out" | grep -qF '第三級' || fail "60 張卡時 merge 的原因要含第三級: $(reason "$out")"
rm -f "$OPSX_STATE_DIR/dispatch.json"
echo ok
