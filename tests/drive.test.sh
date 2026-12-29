#!/usr/bin/env bash
# opsx drive：假 herdr 的 agent prompt 會推進 fixture，看迴圈走的順序和停的地方。要求檔 §3.6 自主程度表。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
FAKES="$OPSX_ROOT/tests/fakes"; mkdir -p "$FX/fakebin"
for f in herdr glab ps; do printf '#!/usr/bin/env bash\nexec bash "%s/%s" "$@"\n' "$FAKES" "$f" > "$FX/fakebin/$f"; chmod +x "$FX/fakebin/$f"; done
export PATH="$FX/fakebin:$PATH"
export OPSX_FAKE_LOG="$FX/herdr.log"; : > "$OPSX_FAKE_LOG"
export OPSX_DRIVE_POLL=0 OPSX_DRIVE_MAX=20

R="$(mk_repo Acmecorp-CS)"; C="$R/openspec/changes/retry-backoff"; mkdir -p "$C" "$OPSX_STATE_DIR"
# opsx coordinate 走 fake（記到 kick.log，連同當下 gates.md 有幾個 drive gate），其他子命令照常跑真的
KL="$FX/kick.log"; : > "$KL"
cat > "$FX/fakebin/opsx" <<EOF
#!/usr/bin/env bash
if [ "\$1" = coordinate ]; then
  printf 'drive gates=%s\n' "\$(grep -c '^## drive-' "$C/gates.md" 2>/dev/null || true)" >> "$KL"
  OPSX_FAKE_LOG="$KL" exec bash "$FAKES/opsx" "\$@"
fi
exec bash "$OPSX_ROOT/bin/opsx" "\$@"
EOF
chmod +x "$FX/fakebin/opsx"
printf 'schema: opsx\nkind: bug-fix\n' > "$C/.openspec.yaml"
printf '## 1\n\n- [ ] 1.1 a\n  - 驗收：R1\n  - 測試：t.py\n' > "$C/tasks.md"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
export OPSX_TEST_GLAB_JSON="$FX/mr.json"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"failed"},"unresolved_discussions_count":1}' > "$OPSX_TEST_GLAB_JSON"
# 使用者審過的 commit 要在卡的分支上；MR head 是它後面的 abc1234def，已經判斷過沒變
git -C "$R" branch feat/retry-backoff/mikaela; OK_SHA="$(git -C "$R" rev-parse HEAD)"
MR_URL=https://gitlab.example.com/acmecorp/Acmecorp-CS/-/merge_requests/431
mr_report() { # [審過與審後兩行，預設審過了]：有 MR 與邏輯表的 report.md，印到 stdout
  printf '# report\n\n## MR\n%s\n%b\n## 邏輯表\nopenspec/changes/retry-backoff/logic-map.md · 9f8e7d6\n\n## 給使用者審\n看這支\n' "$MR_URL" "${1-審過：$OK_SHA 2026-11-05T15:00:00+08:00\n審後：abc1234def · 沒變\n}"
}

# 假 agent：收到 /apply → 勾完 tasks + tests green；/review → report.md；/pr → report 加 MR URL；/babysit → 把 pipeline 修綠、threads 清掉
cat > "$FX/on_prompt.sh" <<EOF
case "\$1" in
  "/opsx-workflow:apply retry-backoff") printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$C/tasks.md"; printf '{"phase":"apply","step":8,"total":8,"label":"x","tests":"green","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json" ;;
  "/opsx-workflow:review retry-backoff") printf '# report\n' > "$C/report.md" ;;
  "/opsx-workflow:pr retry-backoff") cp "$FX/pr-report.md" "$C/report.md"; printf '# PR Review｜x\n\n### Review Findings\n\n沒有待改的項目\n' > "$C/logic-map.md" ;;
  "/opsx-workflow:babysit retry-backoff") printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON" ;;
esac
EOF
export OPSX_TEST_ON_PROMPT="$FX/on_prompt.sh"

# --- MR 開了、邏輯表產好、使用者還沒審：停在等你審，CI 紅也不送 babysit ---
mr_report '' > "$FX/pr-report.md"
cd "$R"; out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "等你審 drive rc: $out"
assert_eq "$(grep '^agent prompt' "$OPSX_FAKE_LOG" | sed 's/ --wait$//' | cut -d' ' -f4- | tr '\n' '|')" "/opsx-workflow:apply retry-backoff|/opsx-workflow:review retry-backoff|/opsx-workflow:pr retry-backoff|" "等使用者審不送 babysit"
echo "$out" | grep -q "等使用者審" || fail "要說在等使用者審: $out"
assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff".drive_ended' "$OPSX_STATE_DIR/dispatch.json")" "等你審" "drive_ended 記等你審"
assert_eq "$(grep -c '^opsx coordinate --kick$' "$KL")" 1 "等你審要 kick 一次: $(cat "$KL")"

# --- 使用者審過的卡：一路做到可以合併 ---
mr_report > "$FX/pr-report.md"
: > "$OPSX_FAKE_LOG"; : > "$KL"; rm -f "$C/status.json" "$C/report.md" "$C/logic-map.md"
printf '## 1\n\n- [ ] 1.1 a\n' > "$C/tasks.md"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx drive retry-backoff 2>&1)"; rc=$?
assert_eq "$rc" 0 "drive rc: $out"
seq="$(grep '^agent prompt' "$OPSX_FAKE_LOG" | sed 's/ --wait$//' | cut -d' ' -f4- | tr '\n' '|')"
assert_eq "$seq" "/opsx-workflow:apply retry-backoff|/opsx-workflow:review retry-backoff|/opsx-workflow:pr retry-backoff|/opsx-workflow:babysit retry-backoff|" "prompt 順序"
echo "$out" | grep -q "可以合併" || fail "要停在可以合併: $out"
assert_grep '"phase": "pr"' "$C/status.json"
# 起來先等 agent 把 dispatch 送的第一句做完，之後沒 gate 就不再 wait
assert_eq "$(head -1 "$OPSX_FAKE_LOG")" "agent wait retry-backoff" "第一個呼叫要等 agent settle"
assert_eq "$(grep -c '^agent wait' "$OPSX_FAKE_LOG")" 2 "沒 gate：起來那次 wait，加上 /babysit 睡完後重等的那次"

# --- 可以合併時觸發一輪 coordinate，沒有任何 merge 指令 ---
assert_eq "$(grep -c '^opsx coordinate --kick$' "$KL")" 1 "可以合併要 kick 一次: $(cat "$KL")"
assert_not_grep merge "$OPSX_FAKE_LOG"; assert_not_grep merge "$KL"

# --- kick 失敗照常走：還是以 0 結束，log 有一行 kick 失敗 ---
: > "$KL"; : > "$OPSX_FAKE_LOG"
out="$(OPSX_TEST_FAIL_coordinate="kick boom" opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "kick 失敗 drive 仍要 0: $out"
assert_grep '^opsx coordinate --kick$' "$KL"
echo "$out" | grep 'coordinate --kick' | grep -q 'kick boom' || fail "kick 失敗要記一行: $out"
echo "$out" | grep -q "可以合併" || fail "kick 失敗照常停在可以合併: $out"

# --- gate 開著 → 不丟 prompt，agent wait --until working；人回了（gate 關）才繼續 ---
: > "$OPSX_FAKE_LOG"
printf '## 1\n\n- [ ] 1.1 a\n' > "$C/tasks.md"; rm -f "$C/status.json" "$C/report.md"
printf '## gate 1\nstatus: open\ntype: approval\n' > "$C/gates.md"
cat > "$FX/on_wait.sh" <<EOF
case "\$*" in *"--until working"*) printf '## gate 1\nstatus: answered\n' > "$C/gates.md" ;; esac
EOF
export OPSX_TEST_ON_WAIT="$FX/on_wait.sh"
out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive w/ gate: $out"
assert_eq "$(sed -n 2p "$OPSX_FAKE_LOG")" "agent wait retry-backoff --until working --timeout 0" "gate 時先 wait working，不 prompt"
assert_grep '^agent prompt retry-backoff /opsx-workflow:apply retry-backoff --wait$' "$OPSX_FAKE_LOG"
# 回完 gate 時 opsx answer 已經 prompt 過 agent：drive 要等它做完（不帶 --until 的 wait）才送下一句
assert_eq "$(sed -n 3p "$OPSX_FAKE_LOG")" "agent wait retry-backoff" "gate 回完要先等 agent settle 再送 prompt"
unset OPSX_TEST_ON_WAIT

# --- 引述使用者裁示的 gate（holds: no、沒有建議、ruling: 的原文在問題行與 inbox.md 的裁示行）：不等人，直接送下一站；gate 留著給人看 ---
: > "$OPSX_FAKE_LOG"
printf '## 1\n\n- [ ] 1.1 a\n' > "$C/tasks.md"; rm -f "$C/status.json" "$C/report.md"
printf '\n使用者裁示：不改 X，這張卡維持原本的寫法\n' >> "$C/inbox.md"
printf '## ruling\ntype: decision\nstatus: open\nholds: no\nruling: 不改 X，這張卡維持原本的寫法\n問題: 使用者裁示「不改 X，這張卡維持原本的寫法」還要維持嗎？\n預設: 照裁示\n' > "$C/gates.md"
out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive w/ ruling gate: $out"
assert_eq "$(sed -n 2p "$OPSX_FAKE_LOG")" "agent prompt retry-backoff /opsx-workflow:apply retry-backoff --wait" "引述裁示的 gate 不讓 drive 停"
assert_not_grep '--until working' "$OPSX_FAKE_LOG"
assert_grep '^status: open$' "$C/gates.md"

# --- 同樣的 gate 帶了建議：是一般 gate，照舊等人 ---
: > "$OPSX_FAKE_LOG"
printf '## 1\n\n- [ ] 1.1 a\n' > "$C/tasks.md"; rm -f "$C/status.json" "$C/report.md"
printf '## ruling\ntype: decision\nstatus: open\nholds: no\n建議: 照做\n' > "$C/gates.md"
cat > "$FX/on_wait.sh" <<EOF
case "\$*" in *"--until working"*) printf '## ruling\nstatus: answered\n' > "$C/gates.md" ;; esac
EOF
export OPSX_TEST_ON_WAIT="$FX/on_wait.sh"
out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive w/ advised holds gate: $out"
assert_eq "$(sed -n 2p "$OPSX_FAKE_LOG")" "agent wait retry-backoff --until working --timeout 0" "有建議的 gate 照舊讓 drive 停"
unset OPSX_TEST_ON_WAIT
rm -f "$C/gates.md"

# --- needs: run 的 gate 不經 hook 寫進來（codex、Bash）：drive 等答覆前記下內容指紋，opsx answer 才比得出內容變了沒；子殼沒有 worktree 只說一聲 ---
GJ="$OPSX_STATE_DIR-protected/test-runs/Acmecorp-CS/retry-backoff.gates.jsonl"
[ ! -e "$GJ" ] || fail "沒有 needs: run 的 gate 不記"
cp "$OPSX_STATE_DIR/dispatch.json" "$FX/dispatch.before"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[],"worktree":"%s"}}' "$R" > "$OPSX_STATE_DIR/dispatch.json"
printf '## 1\n\n- [ ] 1.1 a\n' > "$C/tasks.md"; rm -f "$C/status.json" "$C/report.md"; mkdir -p "$C/subs/api"
printf '## ring3\ntype: decision\nstatus: open\nneeds: run\nopened_at: 2026-12-16T12:00:00+08:00\n' | tee "$C/subs/api/gates.md" > "$C/gates.md"
export OPSX_TEST_ON_WAIT="$FX/on_wait.sh"
printf 'case "$*" in *"--until working"*) rm -f "%s/gates.md" "%s/subs/api/gates.md" ;; esac\n' "$C" "$C" > "$FX/on_wait.sh"
out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive w/ needs: run gate: $out"
unset OPSX_TEST_ON_WAIT
assert_eq "$(jq -r '"\(.gate) \(.opened_at)"' "$GJ")" "ring3 2026-12-16T12:00:00+08:00" "drive 要記一筆開 gate 時的內容: $out"
echo "$out" | grep -q 'subs/api/gates.md 開 gate 時的內容沒記下來' || fail "記不下來要說: $out"
rm -rf "$C/subs"; cp "$FX/dispatch.before" "$OPSX_STATE_DIR/dispatch.json"

reset_apply() { : > "$OPSX_FAKE_LOG"; printf '## 1\n\n- [ ] 1.1 a\n' > "$C/tasks.md"; rm -f "$C/status.json" "$C/report.md" "$C/gates.md" "$OPSX_STATE_DIR/babysit-attempts.json"; }

# --- herdr agent_blocked → 不再 prompt，改成等人在 pane 處理完 ---
reset_apply; printf 'agent_blocked\n' > "$FX/perr"; export OPSX_TEST_PROMPT_ERR="$FX/perr"
: > "$KL"
out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive blocked: $out"
assert_eq "$(grep -c '^opsx coordinate --kick$' "$KL")" 2 "blocked 時 kick 一次（另一次是最後可以合併）: $(cat "$KL")"
assert_eq "$(sed -n 3p "$OPSX_FAKE_LOG")" "agent wait retry-backoff --until working" "blocked 後要等 working: $(cat "$OPSX_FAKE_LOG")"
assert_eq "$(sed -n 4p "$OPSX_FAKE_LOG")" "agent wait retry-backoff" "blocked 後要等 settle"
echo "$out" | grep -q "終端機等待輸入" || fail "blocked 要說明在等人: $out"

# --- herdr agent_not_found → pane 沒了，結束，不再碰 herdr ---
reset_apply; printf 'agent_not_found\n' > "$FX/perr"
: > "$KL"
out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive not_found: $out"
assert_eq "$(grep -c '^opsx coordinate --kick$' "$KL")" 1 "pane 沒了要 kick 一次: $(cat "$KL")"
assert_eq "$(wc -l < "$OPSX_FAKE_LOG" | tr -d ' ')" 2 "not_found 後不該再呼叫 herdr: $(cat "$OPSX_FAKE_LOG")"
echo "$out" | grep -q "pane 沒了" || fail "not_found 要說 pane 沒了: $out"

# --- wait 回 agent_not_found 也結束 ---
reset_apply; printf '## gate 1\nstatus: open\ntype: approval\n' > "$C/gates.md"; : > "$FX/perr"
printf 'agent_not_found\n' > "$FX/werr"; export OPSX_TEST_WAIT_ERR="$FX/werr"
out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive wait not_found: $out"
assert_eq "$(wc -l < "$OPSX_FAKE_LOG" | tr -d ' ')" 1 "wait not_found 後不該再呼叫 herdr: $(cat "$OPSX_FAKE_LOG")"
unset OPSX_TEST_WAIT_ERR

# --- 其他錯誤 → 說出錯誤碼並退避 poll 秒（假 sleep 記進 log），之後照常推進 ---
reset_apply; printf 'boom\n' > "$FX/perr"
mkdir -p "$FX/sleepbin"; printf '#!/usr/bin/env bash\necho "sleep $*" >> "$OPSX_FAKE_LOG"\n' > "$FX/sleepbin/sleep"; chmod +x "$FX/sleepbin/sleep"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=1 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive generic err: $out"
echo "$out" | grep -q "回 boom，等 1 秒" || fail "一般錯誤要說碼與退避: $out"
assert_eq "$(sed -n '/^agent prompt/,$p' "$OPSX_FAKE_LOG" | sed -n 1,3p | tr '\n' '|')" "agent prompt retry-backoff /opsx-workflow:apply retry-backoff --wait|sleep 1|agent wait retry-backoff|" "失敗後先 sleep poll、重等 agent 才再送"
echo "$out" | grep -q "可以合併" || fail "退避後要照常推進到可以合併: $out"

# --- agent_prompt_stalled：herdr 收下了，算送過；階段沒動照樣寫 gate，不再送 ---
reset_apply; printf 'agent_prompt_stalled\n' > "$FX/perr"
printf '{}' > "$FX/empty.json"
cat > "$FX/on_wait_stop.sh" <<EOF
grep -q '^status: open' "$C/gates.md" 2>/dev/null && printf '{}' > "$OPSX_STATE_DIR/dispatch.json"
true
EOF
out="$(OPSX_TEST_ON_WAIT="$FX/on_wait_stop.sh" opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive stalled: $out"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 1 "stalled 一次就該寫 gate: $(cat "$OPSX_FAKE_LOG")"
assert_grep '^## drive-apply-1$' "$C/gates.md"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"

# --- gate 回了但 agent 沒開工（answer 的 prompt 沒送成）：wait 逾時就回頭重讀 gates.md，不永遠卡著 ---
reset_apply; : > "$FX/perr"
printf '## gate 1\nstatus: open\ntype: approval\n' > "$C/gates.md"
printf 'ok\ntimeout\n' > "$FX/werr"
cat > "$FX/on_wait_answer.sh" <<EOF
case "\$*" in *"--until working"*) printf '## gate 1\nstatus: answered\n' > "$C/gates.md" ;; esac
EOF
out="$(OPSX_TEST_WAIT_ERR="$FX/werr" OPSX_TEST_ON_WAIT="$FX/on_wait_answer.sh" opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive gate timeout: $out"
assert_eq "$(sed -n 2,3p "$OPSX_FAKE_LOG" | tr '\n' '|')" "agent wait retry-backoff --until working --timeout 0|agent wait retry-backoff --until working --timeout 0|" "逾時後重讀 gates.md 再等: $(cat "$OPSX_FAKE_LOG")"
assert_grep '^agent prompt retry-backoff /opsx-workflow:apply retry-backoff --wait$' "$OPSX_FAKE_LOG"
unset OPSX_TEST_PROMPT_ERR

# --- 送一次 /stage 階段沒動 → 寫 gate（附 pane 最後幾行），照 gate 等；不送第二次 ---
reset_apply
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
export OPSX_TEST_ON_PROMPT="$FX/noop.sh"; : > "$FX/noop.sh"
export OPSX_TEST_PANE_TEXT="pane 最後一行：卡住了"
cat > "$FX/on_wait.sh" <<EOF
case "\$*" in *"--until working"*) printf '{}' > "$OPSX_STATE_DIR/dispatch.json" ;; esac
EOF
export OPSX_TEST_ON_WAIT="$FX/on_wait.sh"
: > "$KL"
out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive stuck: $out"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 1 "卡住時只送一次: $(cat "$OPSX_FAKE_LOG")"
assert_grep '^## drive-apply-1$' "$C/gates.md"
assert_eq "$(cat "$KL")" "$(printf 'drive gates=1\nopsx coordinate --kick')" "寫完 stuck gate 之後才 kick"
assert_grep 'drive 卡在 /opsx-workflow:apply' "$C/gates.md"
assert_grep '可能跑到別的 skill' "$C/gates.md"
assert_grep '^選項: 重做 /opsx-workflow:apply 一次' "$C/gates.md"
assert_grep '不再送 /opsx-workflow:apply' "$C/gates.md"
assert_grep '^type: decision$' "$C/gates.md"
assert_grep '^status: open$' "$C/gates.md"
assert_grep '卡住了' "$C/gates.md"
assert_grep '^agent wait retry-backoff --until working --timeout 0$' "$OPSX_FAKE_LOG"
assert_not_grep 'opsx stop' "$C/gates.md"   # 選項會變成送給 agent 的按鈕，不能叫 agent 停自己
unset OPSX_TEST_ON_WAIT OPSX_TEST_PANE_TEXT
export OPSX_TEST_ON_PROMPT="$FX/on_prompt.sh"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"

# --- drive 自己開的 gate 被回答：「重做」才繼續（不再送階段指令，做完後驗一次），其他答案結束並 kick ---
export OPSX_TEST_ON_PROMPT="$FX/noop.sh"; export OPSX_TEST_PANE_TEXT="pane 尾巴"
cat > "$FX/answer_on_wait.sh" <<EOF
case "\$*" in *"--until working"*)
  if grep -q '^## drive-apply-2' "$C/gates.md"; then printf '{}' > "$OPSX_STATE_DIR/dispatch.json"
  else printf '## drive-apply-1\ntype: decision\nstatus: answered\nanswer: %s\n' "\$(cat "$FX/answer.txt")" > "$C/gates.md"; fi ;;
esac
EOF
export OPSX_TEST_ON_WAIT="$FX/answer_on_wait.sh"
answered_run() { # <答案>：卡住的 gate 一開就被答掉
  reset_apply; printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
  printf '%s' "$1" > "$FX/answer.txt"; : > "$KL"
  out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive gate 答「${1}」: $out"
  assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 1 "答「${1}」之後不該再送階段指令: $(cat "$OPSX_FAKE_LOG")"
}
answered_run "重做 /opsx-workflow:apply 一次，做不完就把卡在哪寫進 gates.md (Recommended)"
assert_grep '^## drive-apply-2$' "$C/gates.md"   # 答案已由 opsx answer 送進 agent；做完後指紋沒變，再開一個
assert_eq "$(grep -c '^opsx coordinate --kick$' "$KL")" 2 "兩個 stuck gate 各 kick 一次: $(cat "$KL")"
for a in "跳過這一步，在 decisions.tsv 寫下原因再往下走" "停在這裡，把卡在哪寫進 gates.md 等人" "先別動，我看一下"; do
  answered_run "$a"
  assert_not_grep '^## drive-apply-2$' "$C/gates.md"
  assert_eq "$(grep -c '^opsx coordinate --kick$' "$KL")" 2 "答「${a}」要再 kick 一次: $(cat "$KL")"
  echo "$out" | grep -q "不是重做" || fail "要說為什麼結束: $out"
  assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff".drive_ended' "$OPSX_STATE_DIR/dispatch.json")" 交回人 "交回人要記在 drive_ended，協調者才不補 drive: $(cat "$OPSX_STATE_DIR/dispatch.json")"
done
# 答「重做」之後 agent 動了（tasks 勾數變）：不寫 drive-apply-2，drive 往下走、再送階段指令
cat > "$FX/answer_and_tick.sh" <<EOF
case "\$*" in *"--until working"*)
  if grep -q '^## drive-apply-2' "$C/gates.md"; then printf '{}' > "$OPSX_STATE_DIR/dispatch.json"
  else printf '## drive-apply-1\ntype: decision\nstatus: answered\nanswer: 重做 /opsx-workflow:apply 一次\n' > "$C/gates.md"; printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$C/tasks.md"; fi ;;
esac
EOF
export OPSX_TEST_ON_WAIT="$FX/answer_and_tick.sh"
reset_apply; printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 重做有動: $out"
if echo "$out" | grep -q "重做 /opsx-workflow:apply 之後階段還是沒動"; then fail "重做後 tasks 動了，不該再寫 gate: $out"; fi
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 2 "重做有動之後 drive 繼續送階段指令: $(cat "$OPSX_FAKE_LOG")"

# --- Stop hook 開的「卡在接」gate 被回答：跟 drive 自己的 gate 一樣讀答案，不拿階段指令蓋掉 ---
cat > "$FX/answer_hook_gate.sh" <<EOF
case "\$*" in *"--until working"*)
  if grep -q '^## drive-apply-1' "$C/gates.md"; then printf '{}' > "$OPSX_STATE_DIR/dispatch.json"
  else printf '## 卡在接 /apply #1\ntype: decision\nstatus: answered\nanswer: %s\n' "\$(cat "$FX/answer.txt")" > "$C/gates.md"; [ ! -f "$FX/tick" ] || printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$C/tasks.md"; fi ;;
esac
EOF
export OPSX_TEST_ON_WAIT="$FX/answer_hook_gate.sh"
hook_gate_run() { # <答案>：Stop hook 的 gate 一開始就是 open，等 agent 開工時被答掉
  reset_apply; printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
  printf '## 卡在接 /apply #1\ntype: decision\nstatus: open\n' > "$C/gates.md"
  printf '%s' "$1" > "$FX/answer.txt"; : > "$KL"
  out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "卡在接 gate 答「${1}」: $out"
}
rm -f "$FX/tick"
hook_gate_run "停在這裡，把卡在哪寫進 gates.md 等人"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 0 "卡在接 gate 答停在這裡，不該送階段指令: $(cat "$OPSX_FAKE_LOG")"
echo "$out" | grep -q "不是重做" || fail "卡在接 gate 答停在這裡，要說為什麼結束: $out"
hook_gate_run "重做 /opsx-workflow:apply 一次，做不完就把卡在哪寫進 gates.md (Recommended)"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 0 "卡在接 gate 答重做但沒動，不該送階段指令: $(cat "$OPSX_FAKE_LOG")"
assert_grep '^## drive-apply-1$' "$C/gates.md"
: > "$FX/tick"
hook_gate_run "重做 /opsx-workflow:apply 一次，做不完就把卡在哪寫進 gates.md (Recommended)"
if echo "$out" | grep -q "重做 /opsx-workflow:apply 之後階段還是沒動"; then fail "卡在接 gate 重做後 tasks 動了，不該寫 gate 說沒動: $out"; fi
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 1 "卡在接 gate 重做有動之後 drive 繼續送階段指令: $(cat "$OPSX_FAKE_LOG")"
rm -f "$FX/tick"
unset OPSX_TEST_ON_WAIT OPSX_TEST_PANE_TEXT
export OPSX_TEST_ON_PROMPT="$FX/on_prompt.sh"

# --- agent 立刻失敗（送出後階段沒動，pane 尾巴有 API 錯誤）→ 不寫 gate、不立刻重送、退避 poll 秒；再失敗翻倍 ---
reset_apply; printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
export OPSX_TEST_ON_PROMPT="$FX/noop.sh" OPSX_TEST_PANE_TEXT="API Error: HTTP 429 rate_limit"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=7 OPSX_DRIVE_MAX=2 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 429: $out"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 1 "429 尾巴只送一次: $(cat "$OPSX_FAKE_LOG")"
assert_eq "$(sed -n '/^agent prompt/,$p' "$OPSX_FAKE_LOG" | grep -c '^sleep 7$')" 1 "退避的 sleep 要在送出之後: $(cat "$OPSX_FAKE_LOG")"
assert_grep '^pane read p42$' "$OPSX_FAKE_LOG"
if [ -f "$C/gates.md" ]; then assert_not_grep '^## drive-' "$C/gates.md"; fi
echo "$out" | grep -q "退避 7 秒" || fail "要說退避多久: $out"
reset_apply
out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=7 OPSX_DRIVE_MAX=5 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 429 兩輪: $out"
assert_grep '^sleep 14$' "$OPSX_FAKE_LOG"
if [ -f "$C/gates.md" ]; then assert_not_grep '^## drive-' "$C/gates.md"; fi
unset OPSX_TEST_PANE_TEXT
# --- 送出後階段沒動，但 pane 顯示背景工作或 subagent 在跑 → 不寫 gate、不重送、睡 poll 秒；輸入框與一般輸出照樣寫 gate ---
for t in "1 shell / 1 monitor still running" "general-purpose 8m"; do
  reset_apply; printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
  export OPSX_TEST_ON_PROMPT="$FX/noop.sh" OPSX_TEST_PANE_TEXT="$t"
  out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=7 OPSX_DRIVE_MAX=2 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 背景工作「${t}」: $out"
  assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 1 "「${t}」只送一次: $(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(sed -n '/^agent prompt/,$p' "$OPSX_FAKE_LOG" | grep -c '^sleep 7$')" 1 "「${t}」等 poll 秒的 sleep 要在送出之後: $(cat "$OPSX_FAKE_LOG")"
  if [ -f "$C/gates.md" ]; then assert_not_grep '^## drive-' "$C/gates.md"; fi
done
for t in "❯ " "● Bash(ls) Running…" "Plan 3 steps"; do
  reset_apply; printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
  export OPSX_TEST_ON_PROMPT="$FX/noop.sh" OPSX_TEST_PANE_TEXT="$t"
  out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=7 OPSX_DRIVE_MAX=2 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 沒有背景工作「${t}」: $out"
  assert_grep '^## drive-apply-1$' "$C/gates.md"
done
# 背景工作等過一輪之後仍在跑：不重送階段指令（間隔下限被 --wait 加 sleep 吃掉，只靠它擋不住）
reset_apply; printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
export OPSX_TEST_ON_PROMPT="$FX/noop.sh" OPSX_TEST_PANE_TEXT="1 shell / 1 monitor still running"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=7 OPSX_DRIVE_MAX=3 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 背景工作兩輪: $out"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 1 "背景工作還在跑時第二輪不重送: $(cat "$OPSX_FAKE_LOG")"
assert_eq "$(sed -n '/^agent prompt/,$p' "$OPSX_FAKE_LOG" | grep -c '^sleep 7$')" 2 "送出之後兩輪各等一次: $(cat "$OPSX_FAKE_LOG")"
if [ -f "$C/gates.md" ]; then assert_not_grep '^## drive-' "$C/gates.md"; fi
# 背景工作結束（第二次讀 pane 只剩輸入框）而指紋仍沒動：寫 gate，不重送
reset_apply; printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
printf '1 shell / 1 monitor still running\n' > "$FX/pane_once"
export OPSX_TEST_PANE_TEXT="❯ " OPSX_TEST_PANE_ONCE="$FX/pane_once"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=7 OPSX_DRIVE_MAX=3 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 背景工作結束: $out"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 1 "背景工作結束也不重送: $(cat "$OPSX_FAKE_LOG")"
assert_grep '^## drive-apply-1$' "$C/gates.md"
unset OPSX_TEST_PANE_ONCE
unset OPSX_TEST_PANE_TEXT
# --- 為了等而 sleep 之後先重等 agent：睡的時候 agent 可能自己起了新 turn（背景任務結束），不重等就把階段指令排在它後面 ---
# 每個後面還有呼叫的 sleep，下一行必須是 agent wait；最後一個 sleep 後面沒有行，不算
sleep_without_wait() { awk 's && NR == s + 1 && $0 != "agent wait retry-backoff" {b++} /^sleep [0-9]+$/ {s = NR} END {print b + 0}' "$OPSX_FAKE_LOG"; }
reset_apply; printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
export OPSX_TEST_ON_PROMPT="$FX/noop.sh" OPSX_TEST_PANE_TEXT="1 shell / 1 monitor still running"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=7 OPSX_DRIVE_MAX=3 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 背景工作睡完: $out"
assert_grep '^sleep 7$' "$OPSX_FAKE_LOG"
assert_eq "$(sleep_without_wait)" 0 "背景工作的 sleep 之後要先 agent wait: $(cat "$OPSX_FAKE_LOG")"
reset_apply; export OPSX_TEST_PANE_TEXT="API Error: HTTP 429 rate_limit"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=7 OPSX_DRIVE_MAX=3 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive error 退避睡完: $out"
assert_grep '^sleep 7$' "$OPSX_FAKE_LOG"
assert_eq "$(sleep_without_wait)" 0 "error 退避的 sleep 之後要先 agent wait: $(cat "$OPSX_FAKE_LOG")"
# babysit：MR 的 CI 還紅，送 /babysit 後睡 poll 秒
reset_apply; printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$C/tasks.md"
printf '{"phase":"apply","step":8,"total":8,"label":"x","tests":"green","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json"
mr_report > "$C/report.md"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"failed"},"unresolved_discussions_count":1}' > "$OPSX_TEST_GLAB_JSON"
unset OPSX_TEST_PANE_TEXT
out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=7 OPSX_DRIVE_MAX=3 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive babysit 睡完: $out"
assert_grep '^agent prompt retry-backoff /opsx-workflow:babysit retry-backoff --wait$' "$OPSX_FAKE_LOG"
assert_eq "$(sleep_without_wait)" 0 "babysit 的 sleep 之後要先 agent wait: $(cat "$OPSX_FAKE_LOG")"
# babysit 只在 prompt 送進 agent 時等 poll；herdr 錯誤已退避睡過就不再睡。數第一次與第二次送出 /babysit 之間的 sleep
# 每列：<prompt 錯誤碼，ok 是成功>:<blocked 後 --until working 的 wait 結果，- 是不呼叫>:<sleep 行數>
for row in ok:-:1 boom:-:1 agent_prompt_stalled:-:1 timeout:-:1 agent_blocked:boom:1 agent_blocked:ok:0; do
  IFS=: read -r pcode wcode want <<< "$row"
  reset_apply; printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$C/tasks.md"
  printf '{"phase":"apply","step":8,"total":8,"label":"x","tests":"green","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json"
  mr_report > "$C/report.md"
  printf '%s\n' "$pcode" > "$FX/perr"
  if [ "$wcode" = - ]; then : > "$FX/werr"; else printf 'ok\n%s\n' "$wcode" > "$FX/werr"; fi
  out="$(PATH="$FX/sleepbin:$PATH" OPSX_TEST_ON_PROMPT="$FX/noop.sh" OPSX_TEST_PROMPT_ERR="$FX/perr" OPSX_TEST_WAIT_ERR="$FX/werr" OPSX_DRIVE_POLL=7 OPSX_DRIVE_MAX=2 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive babysit $row: $out"
  assert_eq "$(grep -c '^agent prompt retry-backoff /opsx-workflow:babysit retry-backoff --wait$' "$OPSX_FAKE_LOG")" 2 "babysit $row 要送兩次: $(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(awk '/^agent prompt retry-backoff \/opsx-workflow:babysit/ {n++} n == 1 && /^sleep 7$/ {c++} END {print c + 0}' "$OPSX_FAKE_LOG")" "$want" "babysit $row 兩次送出之間的 sleep 數: $(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(sleep_without_wait)" 0 "babysit $row 的 sleep 之後要先 agent wait: $(cat "$OPSX_FAKE_LOG")"
done

# --- 叫 babysit 的次數（Scenario Outline「要不要叫 babysit」）：同一個 head 的同一個原因最多 2 次 ---
ATT="$OPSX_STATE_DIR/babysit-attempts.json"
bs_row() { # <說明> <pipeline> <threads 數> <叫過幾次，0 是沒有紀錄> <紀錄的 head> <紀錄的原因> <pane 畫面> <預期送幾次> <預期 gate 數>
  reset_apply; printf '## 1\n\n- [x] 1.1 a\n' > "$C/tasks.md"; mr_report > "$C/report.md"
  printf '{"phase":"apply","step":8,"total":8,"label":"x","tests":"green","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json"
  printf '{"state":"%s","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"%s"},"unresolved_discussions_count":%s}' "${BS_STATE:-opened}" "$2" "$3" > "$OPSX_TEST_GLAB_JSON"
  [ "$4" = 0 ] || printf '{"Acmecorp-CS/retry-backoff":{"head":"%s","reasons":{"%s":{"n":%s,"at":"2026-11-05T15:00:00+08:00"}}}}' "$5" "$6" "$4" > "$ATT"
  printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
  out="$(PATH="$FX/sleepbin:$PATH" OPSX_TEST_ON_PROMPT="$FX/noop.sh" OPSX_TEST_PANE_TEXT="$7" OPSX_DRIVE_MAX=1 opsx drive retry-backoff 2>&1)" || fail "$1 rc: $out"
  assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" "$8" "$1 的送出次數: $out"
  assert_eq "$(cat "$C/gates.md" 2>/dev/null | grep -c '^## babysit-stuck-')" "$9" "$1 的 gate 數: $out"
}
: > "$FX/perr"; : > "$FX/werr"
bs_row "CI 紅、沒叫過" failed 0 0 - - "" 1 0
assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff" | .head + " " + (.reasons["CI 紅"].n | tostring)' "$ATT")" "abc1234def 1" "叫一次記 1: $(cat "$ATT")"
bs_row "CI 紅、叫過 1 次" failed 0 1 abc1234def "CI 紅" "" 1 0
bs_row "CI 紅、叫過 2 次" failed 0 2 abc1234def "CI 紅" "" 0 1
bs_row "換了 head 從 0 算" failed 0 2 9f8e7d6 "CI 紅" "" 1 0
bs_row "換了原因從 0 算" success 2 2 abc1234def "CI 紅" "" 1 0
bs_row "CI 還在跑" running 0 0 - - "" 0 0
bs_row "pane 顯示用量上限" failed 0 0 - - "API Error: HTTP 429 rate_limit" 0 0
[ ! -f "$ATT" ] || fail "用量上限那次不記次數: $(cat "$ATT")"
BS_STATE=closed bs_row "MR 已關閉" failed 0 0 - - "" 0 0
# 叫滿兩次要開 babysit-stuck 但 gates.md 的鎖被占（attempts busy）：不送 /babysit、不在鎖外寫，記等下一次輪詢
export OPSX_GATES_LOCK_SECONDS=1
hold_gates_lock "$C/gates.md" 60
bs_row "CI 紅、叫過 2 次、鎖被占" failed 0 2 abc1234def "CI 紅" "" 0 0
printf '%s' "$out" | grep -q 'gates.md 的鎖被占著' || fail "babysit-stuck 撞鎖要說等下一次輪詢: $out"
assert_not_grep '^notification show' "$OPSX_FAKE_LOG"
# 鎖一直被占：同一題撞鎖試滿 3 次就停下 drive、通知人、記 drive_ended，不無聲每 poll 再試（design D14）
reset_apply; printf '## 1\n\n- [x] 1.1 a\n' > "$C/tasks.md"; mr_report > "$C/report.md"
printf '{"phase":"apply","step":8,"total":8,"label":"x","tests":"green","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json"
printf '{"Acmecorp-CS/retry-backoff":{"head":"abc1234def","reasons":{"CI 紅":{"n":2,"at":"2026-11-05T15:00:00+08:00"}}}}' > "$ATT"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_TEST_ON_PROMPT="$FX/noop.sh" OPSX_DRIVE_MAX=10 opsx drive retry-backoff 2>&1)" || fail "babysit-stuck 撞鎖到上限 rc: $out"
printf '%s' "$out" | grep -q '試了 3 次' || fail "babysit-stuck 撞鎖到上限要說試了幾次: $out"
assert_eq "$(printf '%s' "$out" | grep -c '要開 gate 但 gates.md 的鎖被占著，等')" 2 "上限前只等兩次: $out"
assert_grep '^notification show .*retry-backoff' "$OPSX_FAKE_LOG"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 0 "撞鎖期間不送 /babysit: $(cat "$OPSX_FAKE_LOG")"
python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["Acmecorp-CS/retry-backoff"].get("drive_ended") or "")' "$OPSX_STATE_DIR/dispatch.json" | grep -q '鎖' || fail "drive_ended 要記撞鎖停下: $(cat "$OPSX_STATE_DIR/dispatch.json")"
release_gates_lock; unset OPSX_GATES_LOCK_SECONDS
rm -f "$C/gates.md.lock"
printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"failed"},"unresolved_discussions_count":1}' > "$OPSX_TEST_GLAB_JSON"

# herdr 回錯誤時 herdr_step 退避睡 poll 秒，睡完也要先重等；迴圈頂端的 wait 失敗不算 settled
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
reset_apply; printf 'boom\n' > "$FX/perr"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_TEST_ON_PROMPT="$FX/noop.sh" OPSX_TEST_PROMPT_ERR="$FX/perr" OPSX_DRIVE_POLL=7 OPSX_DRIVE_MAX=3 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive prompt boom: $out"
echo "$out" | grep -q "回 boom，等 7 秒" || fail "prompt boom 要退避: $out"
assert_eq "$(sleep_without_wait)" 0 "prompt 回 boom 的退避 sleep 之後要先 agent wait: $(cat "$OPSX_FAKE_LOG")"
[ "$(grep -c '^agent prompt retry-backoff /opsx-workflow:apply retry-backoff --wait$' "$OPSX_FAKE_LOG")" -ge 2 ] || fail "prompt boom 退避重等之後仍要再送 /apply: $(cat "$OPSX_FAKE_LOG")"
# agent_blocked 之後的 wait 失敗才退避：top wait、間隔下限睡完的 wait 都 ok，第三次（--until working）回 boom
reset_apply; printf 'agent_blocked\n' > "$FX/perr"; printf 'ok\nok\nboom\n' > "$FX/werr"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_TEST_ON_PROMPT="$FX/noop.sh" OPSX_TEST_PROMPT_ERR="$FX/perr" OPSX_TEST_WAIT_ERR="$FX/werr" OPSX_DRIVE_POLL=7 OPSX_DRIVE_MAX=3 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive blocked 後 wait boom: $out"
assert_eq "$(grep -A1 '^agent wait retry-backoff --until working$' "$OPSX_FAKE_LOG" | sed -n 2p)" "sleep 7" "blocked 後 wait 失敗要退避: $(cat "$OPSX_FAKE_LOG")"
assert_eq "$(sleep_without_wait)" 0 "blocked 後 wait 失敗的 sleep 之後要先 agent wait: $(cat "$OPSX_FAKE_LOG")"
[ "$(sed -n '/^agent wait retry-backoff --until working$/,$p' "$OPSX_FAKE_LOG" | grep -c '^agent prompt retry-backoff /opsx-workflow:apply')" -ge 1 ] || fail "blocked 後退避重等之後仍要再送 /apply: $(cat "$OPSX_FAKE_LOG")"
for code in agent_not_running boom; do
  reset_apply; : > "$FX/perr"; printf '%s\n' "$code" > "$FX/werr"
  out="$(PATH="$FX/sleepbin:$PATH" OPSX_TEST_ON_PROMPT="$FX/noop.sh" OPSX_TEST_WAIT_ERR="$FX/werr" OPSX_DRIVE_POLL=7 OPSX_DRIVE_MAX=3 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 首輪 wait $code: $out"
  assert_eq "$(sed -n 2p "$OPSX_FAKE_LOG")" "sleep 7" "首輪 wait $code 要退避: $(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(sleep_without_wait)" 0 "首輪 wait $code 不算 settled，sleep 之後要先 agent wait: $(cat "$OPSX_FAKE_LOG")"
  assert_grep '^agent prompt retry-backoff /opsx-workflow:apply retry-backoff --wait$' "$OPSX_FAKE_LOG"
done
# agent_blocked 等到 working 又等到 settled：不退避（poll 0 時間隔下限不睡，log 裡的 sleep 只會來自退避）
reset_apply; printf 'agent_blocked\n' > "$FX/perr"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_TEST_ON_PROMPT="$FX/noop.sh" OPSX_TEST_PROMPT_ERR="$FX/perr" OPSX_DRIVE_POLL=0 OPSX_DRIVE_MAX=2 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive blocked 等到 settled: $out"
assert_grep '^agent wait retry-backoff --until working$' "$OPSX_FAKE_LOG"
assert_not_grep '^sleep' "$OPSX_FAKE_LOG"
# 退避睡的時候卡被歸檔、claude 也退出了：之後 wait 一直失敗，仍要在那一輪看到卡目錄不在就結束，不退避到跑滿
reset_apply; printf 'boom\n' > "$FX/perr"; printf 'ok\nagent_not_running\nagent_not_running\nagent_not_running\n' > "$FX/werr"
mkdir -p "$FX/sleeparchive" "$R/openspec/changes/archive"
printf '#!/usr/bin/env bash\necho "sleep $*" >> "$OPSX_FAKE_LOG"\n[ ! -d "%s" ] || mv "%s" "%s"\n' "$C" "$C" "$R/openspec/changes/archive/2026-11-12-retry-backoff" > "$FX/sleeparchive/sleep"; chmod +x "$FX/sleeparchive/sleep"
out="$(PATH="$FX/sleeparchive:$PATH" OPSX_TEST_ON_PROMPT="$FX/noop.sh" OPSX_TEST_PROMPT_ERR="$FX/perr" OPSX_TEST_WAIT_ERR="$FX/werr" OPSX_DRIVE_POLL=0 OPSX_DRIVE_MAX=4 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 退避時被歸檔: $out"
echo "$out" | grep -q "已歸檔" || fail "wait 失敗時卡已歸檔要說已歸檔並結束: $out"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 1 "歸檔後不該再送 prompt: $(cat "$OPSX_FAKE_LOG")"
rm -rf "$R/openspec/changes/archive/2026-11-12-retry-backoff"; mkdir -p "$C"
printf 'schema: opsx\nkind: bug-fix\n' > "$C/.openspec.yaml"; reset_apply
: > "$FX/perr"; : > "$FX/werr"
# --- 同階段相鄰兩次送出之間至少隔 poll 秒（扣掉已經過的時間） ---
reset_apply; printf '## 1\n\n- [ ] 1.1 a\n- [ ] 1.2 b\n- [ ] 1.3 c\n' > "$C/tasks.md"
cat > "$FX/tick.sh" <<EOF
awk '!d && /- \[ \]/ {sub(/\[ \]/, "[x]"); d = 1} {print}' "$C/tasks.md" > "$C/tasks.tmp" && mv "$C/tasks.tmp" "$C/tasks.md"
EOF
export OPSX_TEST_ON_PROMPT="$FX/tick.sh"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=1000 OPSX_DRIVE_MAX=4 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 間隔: $out"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 2 "兩輪各送一次: $(cat "$OPSX_FAKE_LOG")"
assert_eq "$(grep -c '^sleep' "$OPSX_FAKE_LOG")" 2 "起來先睡一次、第二次送出前再睡一次: $(cat "$OPSX_FAKE_LOG")"
gap="$(grep '^sleep' "$OPSX_FAKE_LOG" | tail -1 | cut -d' ' -f2)"
[ "$gap" -ge 990 ] && [ "$gap" -le 1000 ] || fail "間隔要接近 poll 秒，得到 $gap"
# --- 送出逾時（prompt 已送、agent 還沒 settle）也算一次送出：第二次送出前照樣受下限 ---
reset_apply; printf 'timeout\n' > "$FX/perr"; export OPSX_TEST_PROMPT_ERR="$FX/perr" OPSX_TEST_ON_PROMPT="$FX/noop.sh"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=1000 OPSX_DRIVE_MAX=4 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 逾時: $out"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 2 "逾時後再送一次: $(cat "$OPSX_FAKE_LOG")"
assert_eq "$(grep -c '^sleep' "$OPSX_FAKE_LOG")" 2 "起來先睡一次、兩次送出之間再睡一次: $(cat "$OPSX_FAKE_LOG")"
gap="$(sed -n '/^agent prompt/,$p' "$OPSX_FAKE_LOG" | grep '^sleep' | head -1 | cut -d' ' -f2)"
[ -n "$gap" ] && [ "$gap" -ge 990 ] && [ "$gap" -le 1000 ] || fail "逾時後的第二次送出前要 sleep 接近 poll 秒（在第一個 prompt 之後），得到「${gap}」: $(cat "$OPSX_FAKE_LOG")"
unset OPSX_TEST_PROMPT_ERR
# --- 退避有動歸零：失敗、有動、再失敗，第二次退避仍是 poll 秒，不是翻倍 ---
reset_apply; printf '0' > "$FX/cnt"
cat > "$FX/flaky.sh" <<EOF
n="\$(cat "$FX/cnt")"; printf '%s' \$((n + 1)) > "$FX/cnt"
[ "\$n" = 1 ] && printf '{"phase":"apply","step":1,"total":8,"label":"x","tests":"red","at":"2026-11-05T17:00:00+08:00"}' > "$C/status.json"
true
EOF
export OPSX_TEST_ON_PROMPT="$FX/flaky.sh" OPSX_TEST_PANE_TEXT="API Error: HTTP 429 rate_limit"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=7 OPSX_DRIVE_MAX=6 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 歸零: $out"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 3 "三輪各送一次: $(cat "$OPSX_FAKE_LOG")"
assert_eq "$(printf '%s\n' "$out" | grep -c '退避 7 秒')" 2 "有動之後退避要從 poll 秒重來: $out"
assert_not_grep '^sleep 14$' "$OPSX_FAKE_LOG"
unset OPSX_TEST_PANE_TEXT
export OPSX_TEST_ON_PROMPT="$FX/on_prompt.sh"
# --- 階段前進的那一輪不受限：apply → review → pr 之間不 sleep ---
reset_apply; export OPSX_TEST_ON_PROMPT="$FX/on_prompt.sh"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=1000 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 階段前進: $out"
sed -n '/opsx-workflow:apply /,/opsx-workflow:pr /p' "$OPSX_FAKE_LOG" > "$FX/upto_pr.log"
assert_grep 'opsx-workflow:review' "$FX/upto_pr.log"; assert_not_grep '^sleep' "$FX/upto_pr.log"

# --- 送一次後有動就不寫 gate：階段、tasks 勾數、status.json 的 at、gate 數各一案（只跑一輪，看送完那刻有沒有 drive gate） ---
run_once() { # <名稱>：fixture 與 $FX/moved.sh 已備好
  printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
  export OPSX_TEST_ON_PROMPT="$FX/moved.sh"
  out="$(OPSX_DRIVE_MAX=1 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 有動($1): $out"
  assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 1 "有動($1)只送一次: $(cat "$OPSX_FAKE_LOG")"
  if [ -f "$C/gates.md" ]; then assert_not_grep '^## drive-' "$C/gates.md"; fi
}
reset_apply   # 階段變：tasks 全勾且 tests green 是 review，agent 寫出 report.md 之後是 pr
printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$C/tasks.md"
printf '{"phase":"apply","step":8,"total":8,"label":"x","tests":"green","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json"
printf 'printf "# report\\n" > "%s/report.md"\n' "$C" > "$FX/moved.sh"; run_once 階段變
reset_apply   # 勾數變：階段仍是 apply
printf '## 1\n\n- [ ] 1.1 a\n- [ ] 1.2 b\n' > "$C/tasks.md"
printf 'printf "## 1\\n\\n- [x] 1.1 a\\n- [ ] 1.2 b\\n" > "%s/tasks.md"\n' "$C" > "$FX/moved.sh"; run_once 勾數變
reset_apply   # status.json 的 at 變，其他都沒動
printf '{"phase":"apply","step":1,"total":8,"label":"x","tests":"red","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json"
printf 'printf "{\\"phase\\":\\"apply\\",\\"step\\":2,\\"total\\":8,\\"label\\":\\"x\\",\\"tests\\":\\"red\\",\\"at\\":\\"2026-11-05T16:00:00+08:00\\"}" > "%s/status.json"\n' "$C" > "$FX/moved.sh"; run_once at變
reset_apply   # gate 數變：新增的 gate 已答，不擋迴圈
printf 'printf "## g1\\nstatus: answered\\n" >> "%s/gates.md"\n' "$C" > "$FX/moved.sh"; run_once gate數變
export OPSX_TEST_ON_PROMPT="$FX/on_prompt.sh"

# --- drive 自己登記 pid 並把 mode 正規化成 autopilot；結束時清掉自己的 pid ---
reset_apply
cat > "$FX/snap.sh" <<EOF
cp "$OPSX_STATE_DIR/dispatch.json" "$FX/snap.json"
bash "$FX/on_prompt.sh" "\$1"
EOF
export OPSX_TEST_ON_PROMPT="$FX/snap.sh"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[],"drive_ended":"交回人"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive register: $out"
assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff".drive_pid | type' "$FX/snap.json")" number "跑的時候 drive_pid 要是數字"
assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff".mode' "$FX/snap.json")" autopilot "drive 要正規化成 autopilot"
assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff".drive_ended' "$FX/snap.json")" null "新的 drive 起來清掉上一支的 drive_ended"
assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff".drive_pid' "$OPSX_STATE_DIR/dispatch.json")" null "結束後清掉自己的 pid"
assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff".drive_ended' "$OPSX_STATE_DIR/dispatch.json")" 可以合併 "停在可以合併記 drive_ended"
export OPSX_TEST_ON_PROMPT="$FX/on_prompt.sh"

# --- 已經有一支活著的 drive → 拒絕，不碰 herdr ---
reset_apply
printf '{"Acmecorp-CS/retry-backoff":{"mode":"autopilot","pane":"p42","grants":[],"drive_pid":%s}}' "$$" > "$OPSX_STATE_DIR/dispatch.json"
export OPSX_TEST_PS_CMD="bash /x/bin/opsx drive retry-backoff --repo $R"
out="$(opsx drive retry-backoff 2>&1)"; rc=$?
[ "$rc" -ne 0 ] || fail "活著的 drive_pid 要拒絕: $out"
echo "$out" | grep -q "$$" || fail "拒絕訊息要有那個 pid: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "拒絕時不該碰 herdr"

# --- 讀不到舊 pid 的命令列 → 分不出來，照舊拒絕 ---
reset_apply
printf '{"Acmecorp-CS/retry-backoff":{"mode":"autopilot","pane":"p42","grants":[],"drive_pid":%s}}' "$$" > "$OPSX_STATE_DIR/dispatch.json"
unset OPSX_TEST_PS_CMD
out="$(opsx drive retry-backoff 2>&1)"; rc=$?
[ "$rc" -ne 0 ] || fail "讀不到命令列要拒絕: $out"
echo "$out" | grep -q "$$" || fail "拒絕訊息要有那個 pid: $out"
echo "$out" | grep -q "kill" && fail "讀不到命令列時不叫人 kill: $out"
echo "$out" | grep -q "opsx stop" || fail "讀不到命令列時指 opsx stop: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "拒絕時不該碰 herdr"

# --- 舊 pid 被別的程序用了 → 覆寫成自己，照常跑；那個程序不碰 ---
reset_apply
sleep 30 & other=$!
printf '{"Acmecorp-CS/retry-backoff":{"mode":"autopilot","pane":"p42","grants":[],"drive_pid":%s}}' "$other" > "$OPSX_STATE_DIR/dispatch.json"
export OPSX_TEST_PS_CMD="/usr/bin/vim notes.md"
out="$(opsx drive retry-backoff 2>&1)"
echo "$out" | grep -q "已經有一支 drive" && fail "pid 被別的程序用了不該拒絕: $out"
[ -s "$OPSX_FAKE_LOG" ] || fail "覆寫後 drive 要照常跑、碰 herdr: $out"
kill -0 "$other" 2>/dev/null || fail "被重用的程序不能被殺"
assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff".drive_pid' "$OPSX_STATE_DIR/dispatch.json")" null "跑完清掉的是自己的 pid，不是那個程序的"
kill "$other"; unset OPSX_TEST_PS_CMD

# --- 舊 pid 被 root 程序拿走（signal 0 沒有權限）→ 一樣讀命令列、覆寫 ---
reset_apply
printf '{"Acmecorp-CS/retry-backoff":{"mode":"autopilot","pane":"p42","grants":[],"drive_pid":1}}' > "$OPSX_STATE_DIR/dispatch.json"
export OPSX_TEST_PS_CMD="/sbin/launchd"
out="$(opsx drive retry-backoff 2>&1)"
echo "$out" | grep -q "已經有一支 drive" && fail "pid 被 root 程序用了不該拒絕: $out"
[ -s "$OPSX_FAKE_LOG" ] || fail "覆寫後 drive 要照常跑、碰 herdr: $out"
unset OPSX_TEST_PS_CMD

# --- 不在 dispatch.json（被 stop）→ 立刻結束，不碰 herdr ---
: > "$OPSX_FAKE_LOG"; printf '{}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0; assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "stopped card 不該碰 herdr"
echo "$out" | grep -q "不在 dispatch.json" || fail "要說明為什麼結束: $out"
: > "$OPSX_FAKE_LOG"; printf '{"Acmecorp-CS/retry-backoff":{"mode":"stopped","pane":"p42","grants":[],"drive_pid":null}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0; assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "stopped 的卡不該碰 herdr"
assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff".drive_pid' "$OPSX_STATE_DIR/dispatch.json")" null "stopped 的卡不登記 pid"

# --- 跑到一半卡被 /archive 搬走（fixture 沒有 workplan）→ 結束，搬走之後不再送 prompt，不寫 gate ---
reset_apply
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
mkdir -p "$R/openspec/changes/archive"
cat > "$FX/archive_on_prompt.sh" <<EOF
mv "$C" "$R/openspec/changes/archive/2026-11-10-retry-backoff"
EOF
export OPSX_TEST_ON_PROMPT="$FX/archive_on_prompt.sh"
out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 卡被歸檔: $out"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 1 "歸檔後不該再送 prompt: $(cat "$OPSX_FAKE_LOG")"
echo "$out" | grep -q "已歸檔" || fail "要說已歸檔: $out"
[ ! -e "$R/openspec/changes/archive/2026-11-10-retry-backoff/gates.md" ] || fail "歸檔之後不該有人再寫 gate"

# --- 第一輪等 agent settle 的時候卡被搬走（手動掛 drive 時 agent 正在跑 /archive）→ 一個 prompt 都不送 ---
rm -rf "$R/openspec/changes/archive/2026-11-10-retry-backoff"; mkdir -p "$C"
printf 'schema: opsx\nkind: bug-fix\n' > "$C/.openspec.yaml"; reset_apply
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
cat > "$FX/archive_on_wait.sh" <<EOF
mv "$C" "$R/openspec/changes/archive/2026-11-10-retry-backoff"
EOF
export OPSX_TEST_ON_WAIT="$FX/archive_on_wait.sh"
out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 第一輪 settle 時卡被歸檔: $out"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 0 "settle 時被歸檔不該送任何 prompt: $(cat "$OPSX_FAKE_LOG")"
echo "$out" | grep -q "已歸檔" || fail "要說已歸檔: $out"
unset OPSX_TEST_ON_WAIT

# --- 卡目錄被直接刪掉（archive/ 底下也沒有）→ 同樣結束，訊息不同 ---
rm -rf "$R/openspec/changes/archive/2026-11-10-retry-backoff"; mkdir -p "$C"
printf 'schema: opsx\nkind: bug-fix\n' > "$C/.openspec.yaml"; reset_apply
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
printf 'rm -rf "%s"\n' "$C" > "$FX/delete_on_prompt.sh"
export OPSX_TEST_ON_PROMPT="$FX/delete_on_prompt.sh"
out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 卡被刪: $out"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 1 "刪掉後不該再送 prompt: $(cat "$OPSX_FAKE_LOG")"
echo "$out" | grep -q "卡目錄不見了" || fail "要說卡目錄不見了: $out"
[ ! -e "$C" ] || fail "不該重建卡目錄: $(ls -A "$C")"

# --- repo 路徑含 glob 字元，settle 時卡被歸檔 → 照字面找到歸檔，說已歸檔 ---
GR="$(mk_repo 'c[1]/Acmecorp-CS')"; GC="$GR/openspec/changes/retry-backoff"; mkdir -p "$GC" "$GR/openspec/changes/archive"
printf 'schema: opsx\nkind: bug-fix\n' > "$GC/.openspec.yaml"; printf '## 1\n\n- [ ] 1.1 a\n' > "$GC/tasks.md"; : > "$OPSX_FAKE_LOG"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
printf 'mv "%s" "%s/openspec/changes/archive/2026-11-10-retry-backoff"\n' "$GC" "$GR" > "$FX/archive_glob_on_wait.sh"
out="$(OPSX_TEST_ON_WAIT="$FX/archive_glob_on_wait.sh" opsx drive retry-backoff --repo "$GR" 2>&1)"; assert_eq "$?" 0 "drive repo 路徑含 glob: $out"
echo "$out" | grep -q "已歸檔" || fail "repo 路徑含 glob 時要說已歸檔: $out"
mkdir -p "$C"; printf 'schema: opsx\nkind: bug-fix\n' > "$C/.openspec.yaml"

# --- 送出的站是送出前一刻算的：起來第一次也受間隔下限，等待期間階段前進就送新站，不送等待前算的站 ---
mkdir -p "$C" "$FX/sleepbin2"; printf 'schema: opsx\nkind: bug-fix\n' > "$C/.openspec.yaml"
printf '#!/usr/bin/env bash\necho "sleep $*" >> "$OPSX_FAKE_LOG"\n[ -z "${OPSX_TEST_ON_SLEEP:-}" ] || bash "$OPSX_TEST_ON_SLEEP"\n' > "$FX/sleepbin2/sleep"; chmod +x "$FX/sleepbin2/sleep"
export OPSX_TEST_ON_PROMPT="$FX/on_prompt.sh"
DISP_JSON='{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[]}}'
printf '#!/usr/bin/env bash\nprintf "## 1\\n\\n- [x] 1.1 a\\n  - 測試：無 · fixture\\n" > "%s/tasks.md"\nprintf "{\\"phase\\":\\"apply\\",\\"step\\":8,\\"total\\":8,\\"label\\":\\"x\\",\\"tests\\":\\"green\\",\\"at\\":\\"2026-11-05T15:00:00+08:00\\"}" > "%s/status.json"\n' "$C" "$C" > "$FX/advance_on_sleep.sh"
reset_apply; printf '%s' "$DISP_JSON" > "$OPSX_STATE_DIR/dispatch.json"
out="$(PATH="$FX/sleepbin2:$PATH" OPSX_TEST_ON_SLEEP="$FX/advance_on_sleep.sh" OPSX_DRIVE_POLL=1000 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 等待期間階段前進: $out"
gap="$(sed -n 2p "$OPSX_FAKE_LOG" | sed -n 's/^sleep //p')"
[ -n "$gap" ] && [ "$gap" -ge 990 ] && [ "$gap" -le 1000 ] || fail "起來第一次送出前要先睡接近 poll 秒，得到「${gap}」: $(cat "$OPSX_FAKE_LOG")"
assert_eq "$(grep '^agent prompt' "$OPSX_FAKE_LOG" | head -1 | sed 's/ --wait$//' | cut -d' ' -f4-)" "/opsx-workflow:review retry-backoff" "睡醒階段已前進，第一個 prompt 要是新站: $(cat "$OPSX_FAKE_LOG")"
assert_not_grep 'opsx-workflow:apply' "$OPSX_FAKE_LOG"
reset_apply; printf '%s' "$DISP_JSON" > "$OPSX_STATE_DIR/dispatch.json"
out="$(PATH="$FX/sleepbin2:$PATH" OPSX_DRIVE_POLL=1000 OPSX_DRIVE_MAX=2 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 階段沒動: $out"
assert_eq "$(sed -n 2p "$OPSX_FAKE_LOG" | cut -d' ' -f1)" sleep "階段沒動也先睡下限: $(cat "$OPSX_FAKE_LOG")"
assert_eq "$(sed -n 3p "$OPSX_FAKE_LOG")" "agent wait retry-backoff" "睡完要先等 agent 閒下來（它的 turn 可能還在跑）: $(cat "$OPSX_FAKE_LOG")"
assert_eq "$(sed -n 4p "$OPSX_FAKE_LOG" | sed 's/ --wait$//' | cut -d' ' -f1-3)" "agent prompt retry-backoff" "等完照常送一次: $(cat "$OPSX_FAKE_LOG")"
assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 1 "睡完只送一次: $(cat "$OPSX_FAKE_LOG")"
# 睡眠期間出現 open gate：回迴圈頂端走 gate 分支，不送階段指令
printf '#!/usr/bin/env bash\nprintf "## g\\nstatus: open\\ntype: decision\\n" > "%s/gates.md"\n' "$C" > "$FX/gate_on_sleep.sh"
reset_apply; printf '%s' "$DISP_JSON" > "$OPSX_STATE_DIR/dispatch.json"
out="$(PATH="$FX/sleepbin2:$PATH" OPSX_TEST_ON_SLEEP="$FX/gate_on_sleep.sh" OPSX_DRIVE_POLL=1000 OPSX_DRIVE_MAX=2 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 睡眠期間出現 gate: $out"
assert_not_grep '^agent prompt' "$OPSX_FAKE_LOG"; assert_grep 'agent wait retry-backoff --until working' "$OPSX_FAKE_LOG"
rm -f "$C/gates.md"

# --- relaunch 標記期間 wait 回 agent_not_running：結束，不送階段指令；沒標記或標記過期照舊（記一行、睡 poll、照送） ---
rl_at() { python3 -I -c 'import datetime, sys; print((datetime.datetime.now(datetime.timezone(datetime.timedelta(hours=8))) - datetime.timedelta(minutes=int(sys.argv[1]))).isoformat(timespec="seconds"))' "$1"; }
printf 'agent_not_running\n' > "$FX/werr"
reset_apply; printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[],"relaunching_at":"%s"}}' "$(rl_at 2)" > "$OPSX_STATE_DIR/dispatch.json"
out="$(PATH="$FX/sleepbin2:$PATH" OPSX_TEST_WAIT_ERR="$FX/werr" OPSX_DRIVE_POLL=1 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "標記期間 agent_not_running: $out"
echo "$out" | grep -q "relaunch" || fail "要說 relaunch 進行中: $out"
assert_not_grep '^agent prompt' "$OPSX_FAKE_LOG"; assert_not_grep '^sleep' "$OPSX_FAKE_LOG"
for ago in none 11; do
  printf 'agent_not_running\n' > "$FX/werr"
  reset_apply
  if [ "$ago" = none ]; then printf '%s' "$DISP_JSON" > "$OPSX_STATE_DIR/dispatch.json"
  else printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[],"relaunching_at":"%s"}}' "$(rl_at "$ago")" > "$OPSX_STATE_DIR/dispatch.json"; fi
  out="$(PATH="$FX/sleepbin2:$PATH" OPSX_TEST_WAIT_ERR="$FX/werr" OPSX_DRIVE_POLL=1 OPSX_DRIVE_MAX=3 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "agent_not_running（標記 ${ago}）: $out"
  echo "$out" | grep -q "回 agent_not_running，等 1 秒" || fail "標記 ${ago} 要照舊記錯誤碼與退避: $out"
  [ "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" -ge 1 ] || fail "標記 ${ago} 要照舊送階段指令: $(cat "$OPSX_FAKE_LOG")"
  assert_grep '^sleep 1$' "$OPSX_FAKE_LOG"
done
# 標記晚於現在 5 分鐘（超出 1 分鐘時鐘差）：不算在 relaunch，走一般路徑
printf 'agent_not_running\n' > "$FX/werr"; reset_apply
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[],"relaunching_at":"%s"}}' "$(python3 -I -c 'import datetime; print((datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(minutes=5)).isoformat(timespec="seconds"))')" > "$OPSX_STATE_DIR/dispatch.json"
out="$(PATH="$FX/sleepbin2:$PATH" OPSX_TEST_WAIT_ERR="$FX/werr" OPSX_DRIVE_POLL=1 OPSX_DRIVE_MAX=3 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "標記晚 5 分鐘: $out"
echo "$out" | grep -q "回 agent_not_running，等 1 秒" || fail "晚 5 分鐘的標記不算 relaunch，要照舊記錯誤碼與退避: $out"
[ "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" -ge 1 ] || fail "晚 5 分鐘的標記要照舊送階段指令: $(cat "$OPSX_FAKE_LOG")"
# 標記格式不合（沒時區）：大聲說出欄位名與原值，仍照沒標記處理
printf 'agent_not_running\n' > "$FX/werr"; reset_apply
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[],"relaunching_at":"2026-11-12T13:00:00"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(PATH="$FX/sleepbin2:$PATH" OPSX_TEST_WAIT_ERR="$FX/werr" OPSX_DRIVE_POLL=1 OPSX_DRIVE_MAX=3 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "標記沒時區: $out"
echo "$out" | grep -q "relaunching_at.*2026-11-12T13:00:00" || fail "要說出欄位名與原值: $out"
[ "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" -ge 1 ] || fail "格式不合照沒標記處理: $(cat "$OPSX_FAKE_LOG")"
# 標記晚於現在 30 秒（時鐘差，coordinate 容許 1 分鐘）：算在 relaunch
printf 'agent_not_running\n' > "$FX/werr"; reset_apply
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"p42","grants":[],"relaunching_at":"%s"}}' "$(python3 -I -c 'import datetime; print((datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(seconds=30)).isoformat(timespec="seconds"))')" > "$OPSX_STATE_DIR/dispatch.json"
out="$(PATH="$FX/sleepbin2:$PATH" OPSX_TEST_WAIT_ERR="$FX/werr" OPSX_DRIVE_POLL=1 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "標記晚 30 秒: $out"
echo "$out" | grep -q "relaunch" || fail "晚 30 秒的標記要算在 relaunch: $out"
assert_not_grep '^agent prompt' "$OPSX_FAKE_LOG"

# 代管卡（via）與已交接的父卡（handed_to）沒有自己的 agent：herdr_name 指向 session 或子卡，drive 不能對它們送話
rm -f "$FX/werr"; reset_apply; : > "$KL"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"autopilot","pane":"p42","grants":[],"herdr_name":"fs","feature":"fs","via":"@fs"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=0 OPSX_DRIVE_MAX=3 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "代管卡: $out"
echo "$out" | grep -q "代管" || fail "代管卡要說明為什麼結束: $out"
assert_not_grep '^agent prompt' "$OPSX_FAKE_LOG"; assert_not_grep '^agent wait' "$OPSX_FAKE_LOG"
assert_eq "$(grep -c '^opsx coordinate --kick$' "$KL")" 0 "代管卡不 kick coordinate: $(cat "$KL")"
reset_apply; : > "$KL"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"autopilot","pane":"p42","grants":[],"herdr_name":"c","handed_to":["c"]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_POLL=0 OPSX_DRIVE_MAX=3 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "已交接: $out"
echo "$out" | grep -q "交接" || fail "已交接要說明為什麼結束: $out"
assert_not_grep '^agent prompt' "$OPSX_FAKE_LOG"; assert_not_grep '^agent wait' "$OPSX_FAKE_LOG"
assert_eq "$(grep -c '^opsx coordinate --kick$' "$KL")" 0 "已交接不 kick coordinate: $(cat "$KL")"

# --bg：在背景起 drive 就回傳（coordinate 補 drive 用），drive 的輸出附加寫進 drive-<repo>-<slug>.log
mkdir -p "$R/openspec/changes/bg-card"
BGLOG="$OPSX_STATE_DIR/drive-Acmecorp-CS-bg-card.log"; rm -f "$BGLOG"
out="$(opsx drive bg-card --repo "$R" --bg 2>&1)"; assert_eq "$?" 0 "--bg rc: $out"
echo "$out" | grep -q "在背景跑起來了" || fail "--bg 要說在背景跑起來了: $out"
echo "$out" | grep -qF "$BGLOG" || fail "--bg 要印 log 路徑: $out"
# bg-card 不在 dispatch.json，背景的 drive 第一輪就結束並寫進 log
for _ in $(seq 1 50); do grep -q '不在 dispatch.json' "$BGLOG" 2>/dev/null && break; sleep 0.1; done
assert_grep '不在 dispatch.json' "$BGLOG"
# 沒有這張卡：前景就報錯，不起背景 drive
out="$(opsx drive no-such-card --repo "$R" --bg 2>&1)"; [ $? -ne 0 ] || fail "沒有這張卡要失敗: $out"
echo "$out" | grep -q "沒有這張卡" || fail "要說沒有這張卡: $out"

# --- 人用 kill 停掉 drive：drive_pid 清掉、drive_ended 記「人手動停」，協調者就不補 drive ---
reset_apply; : > "$FX/perr"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"autopilot","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
printf 'kill -TERM "$(jq -r %s %s)"\n' "'.\"Acmecorp-CS/retry-backoff\".drive_pid'" "$OPSX_STATE_DIR/dispatch.json" > "$FX/on_wait_kill.sh"
out="$(OPSX_TEST_ON_WAIT="$FX/on_wait_kill.sh" opsx drive retry-backoff 2>&1)"; rc=$?
assert_eq "$rc" 143 "被 TERM 的 drive 以 143 結束: $out"
assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff" | [(.drive_pid | tostring), .drive_ended] | join(" ")' "$OPSX_STATE_DIR/dispatch.json")" "null 人手動停" "kill 後的條目: $(cat "$OPSX_STATE_DIR/dispatch.json")"
# 睡在等待裡被 kill 也要馬上結束：不等 sleep 睡完，drive_pid 清掉，新的 drive 起得來（R6.2）
reset_apply; printf 'boom\n' > "$FX/perr"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"autopilot","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
# 假 sleep 記下自己進了等待再換成真的 sleep，測試知道 drive 睡著了才 kill
mkdir -p "$FX/realsleep"; rm -f "$FX/sleeping.mark"
printf '#!/usr/bin/env bash\n: > "%s"\nexec /bin/sleep "$@"\n' "$FX/sleeping.mark" > "$FX/realsleep/sleep"; chmod +x "$FX/realsleep/sleep"
PATH="$FX/realsleep:$PATH" OPSX_DRIVE_POLL=60 opsx drive retry-backoff > "$FX/sleeping.out" 2>&1 &
for _ in $(seq 1 100); do [ -f "$FX/sleeping.mark" ] && break; sleep 0.1; done
[ -f "$FX/sleeping.mark" ] || fail "drive 沒睡進等待: $(cat "$FX/sleeping.out")"
dpid="$(jq -r '."Acmecorp-CS/retry-backoff".drive_pid' "$OPSX_STATE_DIR/dispatch.json")"
kill -TERM "$dpid"
for _ in $(seq 1 50); do kill -0 "$dpid" 2>/dev/null || break; sleep 0.1; done
kill -0 "$dpid" 2>/dev/null && { kill -KILL "$dpid"; fail "睡在等待裡的 drive 被 TERM 後 5 秒內要結束"; }
assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff" | [(.drive_pid | tostring), .drive_ended] | join(" ")' "$OPSX_STATE_DIR/dispatch.json")" "null 人手動停" "睡著時被 kill 的條目: $(cat "$OPSX_STATE_DIR/dispatch.json")"
# relaunch 停 drive（USR1）不是人停（specs/coordinate-runtime-edges「relaunch 停 drive 不算人停」）：不記 drive_ended，
# relaunch 失敗時協調者下一輪照補（restart_drive 只跳過有 drive_ended 的卡）
reset_apply; : > "$FX/perr"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"autopilot","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
printf 'kill -USR1 "$(jq -r %s %s)"\n' "'.\"Acmecorp-CS/retry-backoff\".drive_pid'" "$OPSX_STATE_DIR/dispatch.json" > "$FX/on_wait_usr1.sh"
out="$(OPSX_TEST_ON_WAIT="$FX/on_wait_usr1.sh" opsx drive retry-backoff 2>&1)"; rc=$?
assert_eq "$rc" 0 "relaunch 停的 drive 以 0 結束: $out"
assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff" | [(.drive_pid | tostring), (has("drive_ended") | tostring)] | join(" ")' "$OPSX_STATE_DIR/dispatch.json")" "null false" "relaunch 停的條目不記收工原因: $(cat "$OPSX_STATE_DIR/dispatch.json")"
# 跑滿輪數結束不是刻意收工：不記 drive_ended，協調者照補
reset_apply; printf 'boom\n' > "$FX/perr"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"autopilot","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(PATH="$FX/sleepbin:$PATH" OPSX_DRIVE_MAX=1 opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "drive 跑滿一輪: $out"
assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff" | [(.drive_pid | tostring), (has("drive_ended") | tostring)] | join(" ")' "$OPSX_STATE_DIR/dispatch.json")" "null false" "跑滿輪數不記收工原因: $(cat "$OPSX_STATE_DIR/dispatch.json")"
: > "$FX/perr"

# --- MR 全綠時寫的 label 照看板「可以合併」的判斷（Scenario Outline）---
label_row() { # <說明> <期望 label> <審後行的 sha> [report.md 附加段]：logic-map.md 由呼叫端備好
  reset_apply; printf '## 1\n\n- [x] 1.1 a\n  - 測試：無 · fixture\n' > "$C/tasks.md"
  printf '{"phase":"babysit","step":1,"total":1,"label":"x","tests":"green","at":"2026-11-05T15:00:00+08:00"}' > "$C/status.json"
  mr_report "審過：$OK_SHA 2026-11-05T15:00:00+08:00\n審後：$3 · 沒變\n" > "$C/report.md"; printf '%b' "${4:-}" >> "$C/report.md"
  printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$OPSX_TEST_GLAB_JSON"
  printf '{"Acmecorp-CS/retry-backoff":{"mode":"autopilot","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
  out="$(opsx drive retry-backoff 2>&1)"; assert_eq "$?" 0 "$1 drive rc: $out"
  assert_eq "$(jq -r .label "$C/status.json")" "$2" "$1 的 label: $out"
  assert_eq "$(grep -c '^agent prompt' "$OPSX_FAKE_LOG")" 0 "$1：drive 結束，不送指令: $(cat "$OPSX_FAKE_LOG")"
}
EMPTY_MAP='# PR Review｜x\n\n### Review Findings\n\n沒有待改的項目\n'
printf "$EMPTY_MAP" > "$C/logic-map.md"
label_row "改動判斷過、邏輯表是舊 commit 產的" 可以合併 abc1234
label_row "審過之後的改動沒判斷" "審過之後的改動還沒判斷" 9f8e7d6
rm -f "$C/logic-map.md"
label_row "沒有 logic-map.md" "邏輯表還沒產好" abc1234
printf "$EMPTY_MAP" > "$C/logic-map.md"
label_row "Consider 有一項沒標記" "report.md 有留給人決定的項目" abc1234 '\n### Consider\n- 要不要改名\n'
assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff".drive_ended' "$OPSX_STATE_DIR/dispatch.json")" "report.md 有留給人決定的項目" "有擋的條件時 drive_ended 記第一個擋的條件"
# 查擋的條件本身失敗（report.md 不是 UTF-8，mr_card_blocker 非 0 結束）：說查不到，不寫可以合併
printf '\xff\n' >> "$C/report.md"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"autopilot","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx drive retry-backoff 2>&1)"; rc=$?
assert_eq "$rc" 0 "查不到擋的條件 drive rc: $out"
assert_eq "$(jq -r .label "$C/status.json")" "查不到擋的條件" "查不到擋的條件時的 label: $out"
case "$out" in *可以合併*) fail "查不到擋的條件時 log 不出現可以合併: $out" ;; esac
assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff".drive_ended' "$OPSX_STATE_DIR/dispatch.json")" "查不到擋的條件" "查不到時 drive_ended 不記可以合併"
printf '# PR Review｜x\n\n### Review Findings\n\n| ID | 功能 | 問題 | 影響 | 決定 |\n|---|---|---|---|---|\n| R01 | F01 D4 | 以後都照這個判斷。 | 管理員看不到。 | 待決定 |\n' > "$C/logic-map.md"
label_row "Review Findings 有待決定的列" "邏輯表有沒經過決定的項目沒處理" abc1234
printf '# 邏輯表\n\n### ⚠ 要看的地方\n- 沒經過決定。D4：以後都 判斷 · 開卡 a-1\n' > "$C/logic-map.md"
label_row "舊格式邏輯表" "邏輯表格式不對，要重產" abc1234
rm -f "$C/logic-map.md"

# --- 放掉的卡 drive 收工：卡已有 tasks.md，放掉後不送 /apply，drive_ended 記已放掉 ---
rm -f "$C/report.md" "$C/status.json" "$C/gates.md"
printf '## 1\n\n- [ ] 1.1 a\n  - 驗收：R1\n  - 測試：t.py\n' > "$C/tasks.md"
cat > "$FX/on_wait_release.sh" <<EOF
python3 -I -c 'import json,sys;p=sys.argv[1];d=json.load(open(p));d["Acmecorp-CS/retry-backoff"]["released_at"]="2026-12-18T10:00:00+08:00";json.dump(d,open(p,"w"))' "$OPSX_STATE_DIR/dispatch.json"
EOF
# release_row <放掉的時機：turn 或 before>
release_row() {
  : > "$OPSX_FAKE_LOG"
  if [ "$1" = before ]; then
    printf '{"Acmecorp-CS/retry-backoff":{"mode":"autopilot","pane":"p42","grants":[],"released_at":"2026-12-18T10:00:00+08:00"}}' > "$OPSX_STATE_DIR/dispatch.json"
    out="$(opsx drive retry-backoff 2>&1)"; rc=$?
  else
    printf '{"Acmecorp-CS/retry-backoff":{"mode":"autopilot","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
    out="$(OPSX_TEST_ON_WAIT="$FX/on_wait_release.sh" opsx drive retry-backoff 2>&1)"; rc=$?
  fi
  assert_eq "$rc" 0 "放掉（$1）drive rc: $out"
  assert_eq "$(grep -c '^agent prompt.*/opsx-workflow:apply retry-backoff' "$OPSX_FAKE_LOG")" 0 "放掉（$1）不送 /apply: $(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(jq -r '."Acmecorp-CS/retry-backoff".drive_ended' "$OPSX_STATE_DIR/dispatch.json")" 已放掉 "放掉（$1）drive_ended: $out"
}
release_row turn
release_row before
# 反例：沒放掉照常送 /apply
: > "$OPSX_FAKE_LOG"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"autopilot","pane":"p42","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(OPSX_DRIVE_MAX=1 opsx drive retry-backoff 2>&1)"
assert_eq "$(grep '^agent prompt' "$OPSX_FAKE_LOG" | sed 's/ --wait$//' | cut -d' ' -f4- | head -1)" "/opsx-workflow:apply retry-backoff" "沒放掉照送 /apply: $out"
echo ok
