#!/usr/bin/env bash
# opsx answer：回 gate → gates.md answered、decisions.tsv、grants 落到對的檔、herdr agent prompt。
# 驗收：specs/board-actions/spec.md「回 gate」「三種授權答案落到對的檔」（herdr-board 3.1）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes herdr glab
export OPSX_FAKE_LOG="$FX/fake.log"; : > "$OPSX_FAKE_LOG"

R="$(mk_repo Acmecorp-AI)"; C="$R/openspec/changes/x"; mk_change "$R" x; mkdir -p "$OPSX_STATE_DIR"
gates() { cat > "$C/gates.md" <<'EOF'
## g1
type: approval
action: push
status: open
問題: 要 push 分支
建議: 允許
證據: 綠
風險: 低
預設: 不 push

## g2
type: decision
status: open
問題: 快取放哪
選項: 記憶體 | 檔案 (Recommended) | redis
建議: 檔案

## g3
type: approval
action: merge
status: open
問題: 合併
EOF
}
gates
printf '{"Acmecorp-AI/x":{"mode":"autopilot","pane":"p4","agent":"x","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
printf '# grants\n' > "$PGRANTS"
cd "$R"

# symlink-safe-writes：舊的固定暫存檔名被換成 symlink，答 gate 不能寫到目標；gates.md 的權限換名後不變
printf 'keep me\n' > "$FX/victim"; ln -s "$FX/victim" "$C/gates.md.tmp"; ln -s "$FX/victim" "$PGRANTS.tmp"
chmod 644 "$C/gates.md"

# --- 決定類 ---
out="$(opsx answer x --gate g2 "選 檔案" 2>&1)"; assert_eq "$?" 0 "answer g2: $out"
assert_eq "$(cat "$FX/victim")" "keep me" "gates.md 的舊暫存檔名上的 symlink 不能被寫"
assert_eq "$(python3 -I -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$C/gates.md")" "0o644" "gates.md 換名後要保留權限"
awk '/^## g2/{f=1} /^## g3/{f=0} f' "$C/gates.md" > "$FX/g2.txt"
assert_grep '^status: answered' "$FX/g2.txt"; assert_grep '^answer: 選 檔案' "$FX/g2.txt"; assert_grep '^answered_at: 20' "$FX/g2.txt"
awk '/^## g1/{f=1} /^## g2/{f=0} f' "$C/gates.md" | grep -q '^status: open' || fail "g1 不該被動到"
assert_eq "$(tail -1 "$C/decisions.tsv" | cut -f2-5)" $'你\t已決定\t選 檔案\tg2'
assert_grep '^agent prompt x 選 檔案$' "$OPSX_FAKE_LOG"
case "$out" in *沒有送進*) fail "沒交接的卡不該說沒有送進 agent: $out" ;; esac
# 審過之後行為變了，使用者答「改回審過的樣子」：先多一個沒勾的 task 才算答過，答別的不加（map-once-at-mr design D39）
changed() {
  printf '## changed-1\ntype: decision\nstatus: open\n問題: 以前只有管理員看得到，現在同部門都看得到\n選項: 照現在的 | 改回審過的樣子\n' > "$C/gates.md"
  printf '## 1. 做\n\n- [x] 1.1 a\n\n## R1. review 退回\n\n- [x] R1.1 b\n' > "$C/tasks.md"
}
for a in 改回審過的樣子 "選 改回審過的樣子" "B. 改回審過的樣子，其他照舊"; do
  changed; opsx answer x --gate changed-1 "$a" >/dev/null 2>&1 || fail "答 $a"
  assert_grep '^## R2\. 使用者裁示$' "$C/tasks.md"; assert_grep '^- \[ \] R2\.1 .*改回審過的樣子（gate changed-1）$' "$C/tasks.md"
  assert_grep '^status: answered' "$C/gates.md"
done
for a in 照現在的 "照現在的，不要改回審過的樣子"; do changed; opsx answer x --gate changed-1 "$a" >/dev/null 2>&1 || fail "答 $a"; assert_not_grep '使用者裁示' "$C/tasks.md"; done
# task 寫不進去：gate 留著 open，不會變成可以合併
changed; chmod 000 "$C/tasks.md"; opsx answer x --gate changed-1 改回審過的樣子 >/dev/null 2>&1 && fail "tasks.md 讀不了要退出非零"
chmod 644 "$C/tasks.md"; assert_grep '^status: open' "$C/gates.md"; rm "$C/tasks.md"; : > "$OPSX_FAKE_LOG"
# 協調者代答：decisions.tsv 記協調者、自動採用；--by 不收「你」「系統」（open-tasks-hidden-by-mr D12，其他名字見 answer-by.test.sh）
gates
out="$(opsx answer x --gate g2 --by 你 "選 檔案" 2>&1)"; rc=$?; [ $rc -ne 0 ] || fail "--by 你 要退出非零"
awk '/^## g2/{f=1} /^## g3/{f=0} f' "$C/gates.md" | grep -q '^status: open' || fail "--by 不合法時 g2 不該被動到"
out="$(opsx answer x --gate g2 --by coordinator "選 檔案" 2>&1)"; assert_eq "$?" 0 "answer --by coordinator: $out"
assert_eq "$(tail -1 "$C/decisions.tsv" | cut -f2-5)" $'協調者\t已決定\t自動採用：選 檔案\tg2'
# 舊式照建議代答（design D30）：只有 --by coordinator 能重答，新答案蓋掉 answer／answered_at，舊答案留成 previous_answer，照常送 agent、記 decisions.tsv
cp "$C/gates.md" "$FX/pre-redo.md"
printf '## r1\ntype: decision\nstatus: answered\n問題: 選哪個\nanswer: 協調者代決，照建議：1A\nanswered_at: 2026-12-08T17:00:00+08:00\n寫回: 2026-12-08 · D1\n\n## u1\ntype: decision\nstatus: answered\nanswer: 我選 B\nanswered_at: 2026-12-08T17:00:00+08:00\n\n## j1\ntype: decision\nstatus: answered\nanswer: 協調者判斷：A。依據：ponytail——x\nanswered_at: 2026-12-08T17:00:00+08:00\n' > "$C/gates.md"
: > "$OPSX_FAKE_LOG"
out="$(opsx answer x --gate r1 "選 檔案" 2>&1)"; rc=$?; [ $rc -ne 0 ] || fail "不帶 --by 不能重答舊代答: $out"
out="$(opsx answer x --gate r1 --by coordinator "協調者判斷：1B。依據：model-the-domain——y" 2>&1)"; assert_eq "$?" 0 "重答舊代答: $out"
awk '/^## r1/{f=1} /^## u1/{f=0} f' "$C/gates.md" > "$FX/r1.txt"
assert_grep '^status: answered$' "$FX/r1.txt"
assert_grep '^answer: 協調者判斷：1B。依據：model-the-domain——y$' "$FX/r1.txt"
assert_grep '^previous_answer: 協調者代決，照建議：1A$' "$FX/r1.txt"
assert_not_grep '^answered_at: 2026-12-08T17:00:00' "$FX/r1.txt"
assert_grep '^寫回: 2026-12-08 · D1$' "$FX/r1.txt"
assert_eq "$(grep -c '^answer: ' "$FX/r1.txt")" 1 "只留一行 answer"
assert_eq "$(tail -1 "$C/decisions.tsv" | cut -f2-5)" $'協調者\t已決定\t自動採用：協調者判斷：1B。依據：model-the-domain——y\tr1'
assert_grep '^agent prompt x 協調者判斷：1B' "$OPSX_FAKE_LOG"
# 使用者親答的、已帶依據的協調者答案、已重答過的舊代答都拒收，gates.md 不變
cp "$C/gates.md" "$FX/before.md"
out="$(opsx answer x --gate u1 --by coordinator "協調者判斷：A。依據：ponytail——z" 2>&1)"; rc=$?; [ $rc -ne 0 ] || fail "使用者答案不能被協調者覆寫: $out"
echo "$out" | grep -q '不是 open' || fail "訊息要含「不是 open」: $out"
out="$(opsx answer x --gate j1 --by coordinator "協調者判斷：B。依據：ponytail——z" 2>&1)"; rc=$?; [ $rc -ne 0 ] || fail "帶依據的協調者答案不能重答: $out"
out="$(opsx answer x --gate r1 --by coordinator "協調者判斷：1C。依據：ponytail——z" 2>&1)"; rc=$?; [ $rc -ne 0 ] || fail "重答過的不能再重答: $out"
cmp -s "$C/gates.md" "$FX/before.md" || fail "拒收時 gates.md 不該變"
# 第一個詞對到兩題以上的舊代答：不猜、列出候選、gates.md 不變（design D31）
printf '## R1 甲\ntype: decision\nstatus: answered\nanswer: 協調者代決，照建議：A\n\n## R1 乙\ntype: decision\nstatus: answered\nanswer: 協調者代決，照建議：B\n' > "$C/gates.md"
cp "$C/gates.md" "$FX/before.md"
out="$(opsx answer x --gate R1 --by coordinator "協調者判斷：C。依據：ponytail——z" 2>&1)"; rc=$?; [ $rc -ne 0 ] || fail "對到兩題舊代答要退出非零: $out"
echo "$out" | grep -q 'R1 甲' && echo "$out" | grep -q 'R1 乙' || fail "訊息要列出兩個標題: $out"
cmp -s "$C/gates.md" "$FX/before.md" || fail "對到兩題時 gates.md 不該變"
out="$(opsx answer x --gate 'R1 乙' --by coordinator "協調者判斷：C。依據：ponytail——z" 2>&1)"; assert_eq "$?" 0 "完整標題可重答: $out"
awk '/^## /{n++} n==2' "$C/gates.md" | grep -q '^previous_answer: 協調者代決，照建議：B$' || fail "完整標題只重答乙: $(cat "$C/gates.md")"
awk '/^## /{n++} n==1' "$C/gates.md" | grep -q '^answer: 協調者代決，照建議：A$' || fail "甲不該被動到: $(cat "$C/gates.md")"
cp "$FX/pre-redo.md" "$C/gates.md"

# --- 不存在的 gate：退出非零，什麼都不動 ---
cp "$C/gates.md" "$FX/before.md"; cp "$C/decisions.tsv" "$FX/before.tsv"; : > "$OPSX_FAKE_LOG"
out="$(opsx answer x --gate g9 "x" 2>&1)"; rc=$?; [ $rc -ne 0 ] || fail "g9 要退出非零"
echo "$out" | grep -q g9 || fail "訊息要含 g9: $out"
cmp -s "$C/gates.md" "$FX/before.md" || fail "gates.md 不該變"; cmp -s "$C/decisions.tsv" "$FX/before.tsv" || fail "decisions 不該變"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "不該碰 herdr"

# --- 已回過的 gate 也拒絕 ---
out="$(opsx answer x --gate g2 "再答一次" 2>&1)"; [ $? -ne 0 ] || fail "answered 的 gate 要拒絕"

# --- 授權：這個 repo 永遠 ---
: > "$OPSX_FAKE_LOG"
out="$(opsx answer x --gate g1 --grant repo "允許" 2>&1)"; assert_eq "$?" 0 "answer g1 repo: $out"
python3 -I -c 'import tomllib,sys;g=tomllib.load(open(sys.argv[1],"rb"));assert g["repos"]["Acmecorp-AI"]["push"] is True, g' "$PGRANTS" || fail "grants.toml 要有 push = true：$(cat "$PGRANTS")"
assert_eq "$(jq -c '."Acmecorp-AI/x".grants' "$OPSX_STATE_DIR/dispatch.json")" '[]' "repo 永遠不該寫進 dispatch.json"
assert_grep '^# grants' "$PGRANTS"   # 原有的註解留著
# 驗收：state-file-protection specs/protected-repo-grants「授權寫進受保護位置」「不寫 state 目錄」
assert_no_file "$OPSX_STATE_DIR/grants.toml"
awk '/^## g1/{f=1} /^## g2/{f=0} f' "$C/gates.md" | grep -q '^status: answered' || fail "g1 要 answered"
assert_grep '^agent prompt x 允許$' "$OPSX_FAKE_LOG"
assert_eq "$(tail -1 "$C/decisions.tsv" | cut -f2-5)" $'你\t已允許\t允許\tg1 · repo'
assert_eq "$(cat "$FX/victim")" "keep me" "grants.toml 與 gates.md 的舊暫存檔名上的 symlink 不能被寫"
rm -f "$C/gates.md.tmp" "$PGRANTS.tmp"

# --- 授權：這個 repo 永遠，帶連字號的 action（grant-test-path）：寫出合法 TOML，閘門用同樣的讀法讀得到 ---
gates; sed -i.bak 's/^action: push$/action: test-path/' "$C/gates.md"; rm -f "$C/gates.md.bak"
out="$(opsx answer x --gate g1 --grant repo "允許" 2>&1)"; assert_eq "$?" 0 "answer test-path repo: $out"
assert_grep '^test-path = true$' "$PGRANTS"
python3 -I -c 'import tomllib,sys;g=tomllib.load(open(sys.argv[1],"rb"));r=g["repos"]["Acmecorp-AI"];assert r.get("test-path") is True and r.get("push") is True, g' "$PGRANTS" || fail "grants.toml 要有 test-path = true 且留著 push：$(cat "$PGRANTS")"

# --- 授權：這張卡 ---
gates; printf '# grants\n' > "$PGRANTS"
out="$(opsx answer x --gate g1 --grant card "允許" 2>&1)"; assert_eq "$?" 0 "answer g1 card: $out"
PD="${OPSX_STATE_DIR}-protected"   # 這張卡 / 這次的授權只落受保護位置，dispatch.json 不寫（protected-authorization）
assert_eq "$(jq -c '."Acmecorp-AI/x".grants' "$PD/authz.json")" '["push"]'
assert_eq "$(jq -c '."Acmecorp-AI/x".grants' "$OPSX_STATE_DIR/dispatch.json")" '[]' "card 授權不該寫進 dispatch.json"
assert_not_grep 'push' "$PGRANTS"

# --- 授權：這次 → 記進 once（閘門用掉就刪），grants 與 grants.toml 都不動 ---
gates; printf '{"Acmecorp-AI/x":{"mode":"autopilot","pane":"p4","agent":"x","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"; rm -f "$PD/authz.json"
out="$(opsx answer x --gate g1 --grant this "允許" 2>&1)"; assert_eq "$?" 0 "answer g1 this: $out"
assert_eq "$(jq -c '."Acmecorp-AI/x".grants' "$OPSX_STATE_DIR/dispatch.json")" '[]'; assert_not_grep 'push' "$PGRANTS"
assert_eq "$(jq -c '."Acmecorp-AI/x".once' "$PD/authz.json")" '["push"]'
assert_eq "$(jq -r '."Acmecorp-AI/x" | has("once")' "$OPSX_STATE_DIR/dispatch.json")" false "once 不該寫進 dispatch.json"

# --- 受保護位置寫不進去（沙盒內）：非零退出、訊息含路徑，gates.md / decisions / dispatch.json 都不動，不送 prompt ---
gates; rm -f "$PD/authz.json"; chmod 500 "$PD"; : > "$OPSX_FAKE_LOG"
cp "$C/gates.md" "$FX/before.md"; cp "$C/decisions.tsv" "$FX/before.tsv"; cp "$OPSX_STATE_DIR/dispatch.json" "$FX/dispatch.before"
for g in card this; do
  out="$(opsx answer x --gate g1 --grant "$g" "允許" 2>&1)"; [ $? -ne 0 ] || fail "${g}：受保護位置唯讀要非零退出"
  echo "$out" | grep -qF "$PD" || fail "${g}：訊息要含受保護路徑: $out"
  cmp -s "$C/gates.md" "$FX/before.md" || fail "${g}：gates.md 不該變"; cmp -s "$C/decisions.tsv" "$FX/before.tsv" || fail "${g}：decisions 不該變"
  cmp -s "$OPSX_STATE_DIR/dispatch.json" "$FX/dispatch.before" || fail "${g}：dispatch.json 不該變"
done
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "寫不進去不該送 prompt"
chmod 700 "$PD"

# --- 答案含換行：壓成一行，不能變成新欄位把 gate 重開 ---
gates
out="$(opsx answer x --gate g2 $'選 檔案\nstatus: open\n## g9' 2>&1)"; assert_eq "$?" 0 "answer 多行: $out"
awk '/^## g2/{f=1} /^## g3/{f=0} f' "$C/gates.md" > "$FX/g2.txt"
assert_grep '^answer: 選 檔案 status: open ## g9$' "$FX/g2.txt"; assert_eq "$(grep -c '^status: open' "$FX/g2.txt" || true)" 0 "不該被重開"
assert_eq "$(grep -c '^## g9' "$C/gates.md" || true)" 0 "不該多出假 gate"

# --- action 不合格：不寫壞 TOML ---
gates; sed -i.bak 's/^action: push$/action: git push/' "$C/gates.md"; rm -f "$C/gates.md.bak"
out="$(opsx answer x --gate g1 --grant repo "允許" 2>&1)"; [ $? -ne 0 ] || fail "壞 action 要拒絕"; echo "$out" | grep -q 'git push' || fail "要印出 action: $out"
python3 -I -c 'import tomllib,sys;tomllib.load(open(sys.argv[1],"rb"))' "$PGRANTS" || fail "grants.toml 被寫壞了"

# --- 字元合法但不在九個動作內（grant-action）：拒絕、點名 gate / 原值 / 合法值，三個檔都不動 ---
gates; sed -i.bak 's/^action: push$/action: external-api/' "$C/gates.md"; rm -f "$C/gates.md.bak"
cp "$C/gates.md" "$FX/before-ext.md"; cp "$PGRANTS" "$FX/before-grants.toml"; cat "$PD/authz.json" > "$FX/before-authz.json" 2>/dev/null || : > "$FX/before-authz.json"
for g in card repo this; do
  out="$(opsx answer x --gate g1 --grant "$g" "允許" 2>&1)"; [ $? -ne 0 ] || fail "${g}: 不在九個內的 action 要拒絕"
  for want in g1 external-api push mr migrate delete install rebase external env test-path; do echo "$out" | grep -qF "$want" || fail "${g}: 訊息要含 ${want}: $out"; done
done
cmp -s "$C/gates.md" "$FX/before-ext.md" || fail "拒絕時 gates.md 不該變"
cmp -s "$PGRANTS" "$FX/before-grants.toml" || fail "拒絕時 grants.toml 不該變"
{ cat "$PD/authz.json" 2>/dev/null || :; } | cmp -s - "$FX/before-authz.json" || fail "拒絕時受保護授權不該變"

# --- 答案以 -- 開頭：用 -- 隔開 ---
gates
out="$(opsx answer x --gate g2 -- "--no-verify 可以嗎" 2>&1)"; assert_eq "$?" 0 "-- 文字: $out"
assert_grep '^answer: --no-verify 可以嗎$' "$C/gates.md"

# --- merge 不可永久授權 ---
cp "$C/gates.md" "$FX/before.md"
out="$(opsx answer x --gate g3 --grant repo "允許" 2>&1)"; [ $? -ne 0 ] || fail "merge + repo 要拒絕"
cmp -s "$C/gates.md" "$FX/before.md" || fail "拒絕時 gates.md 不該變"; assert_not_grep 'merge' "$PGRANTS"

# --- --grant 用在決定類 gate 上：拒絕 ---
gates
out="$(opsx answer x --gate g2 --grant repo "檔案" 2>&1)"; [ $? -ne 0 ] || fail "decision gate 不吃 --grant"

# --- 沒派出的卡：gates / decisions 照寫，不打 herdr ---
gates; printf '{}' > "$OPSX_STATE_DIR/dispatch.json"; : > "$OPSX_FAKE_LOG"
out="$(opsx answer x --gate g2 "檔案" 2>&1)"; assert_eq "$?" 0 "沒派出: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "沒 agent 就不 prompt"; echo "$out" | grep -q '沒派出' || fail "要說沒派出: $out"
# --- 代管卡（auto-dispatch）：送給 herdr_name，prompt 帶 [<slug>]；沒有 herdr_name 的舊條目照舊送 slug（上面幾段已驗）---
gates; : > "$OPSX_FAKE_LOG"
printf '{"Acmecorp-AI/x":{"mode":"autopilot","pane":"p4","agent":"claude","grants":[],"via":"p","herdr_name":"p"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx answer x --gate g2 "選 B" 2>&1)"; assert_eq "$?" 0 "代管卡 answer: $out"
assert_grep '^agent prompt p \[x\] 選 B$' "$OPSX_FAKE_LOG"
# 單一續接後的卡：herdr_name 就是自己，沒有 via，不加前綴
gates; : > "$OPSX_FAKE_LOG"
printf '{"Acmecorp-AI/x":{"mode":"autopilot","pane":"p4","agent":"claude","grants":[],"herdr_name":"x"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx answer x --gate g2 "選 B" 2>&1)"; assert_eq "$?" 0 "續接卡 answer: $out"
assert_grep '^agent prompt x 選 B$' "$OPSX_FAKE_LOG"
# feature session 代管的主 change（opsx dispatch --feature 寫的形狀）：送到 feature 名的 session，前綴 [<主>]
gates; : > "$OPSX_FAKE_LOG"
printf '{"Acmecorp-AI/x":{"mode":"autopilot","pane":"p4","agent":"claude","grants":[],"herdr_name":"fs","via":"fs","feature":"fs"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx answer x --gate g2 "選 B" 2>&1)"; assert_eq "$?" 0 "session 代管卡 answer: $out"
assert_grep '^agent prompt fs \[x\] 選 B$' "$OPSX_FAKE_LOG"

# --- 舊寫法的授權 gate 可以 --grant；type 不明不行（gate-type-normalize） ---
printf '{"Acmecorp-AI/x":{"mode":"autopilot","pane":"p4","agent":"x","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
printf '# grants\n' > "$PGRANTS"; rm -f "$PD/authz.json"
printf '## g1\ntype: authorization\naction: push\nstatus: open\n問題: push？\n\n## g2\ntype: approval-ish\naction: push\nstatus: open\n問題: ？\n\n## g3\naction: push\nstatus: open\n問題: 沒寫 type\n\n## g4\ntype: 等待授權\naction: push\nstatus: open\n問題: push？\n' > "$C/gates.md"
cp "$C/gates.md" "$FX/before.md"
out="$(opsx answer x --gate g2 --grant card "允許" 2>&1)"; [ $? -ne 0 ] || fail "表外的 type 不能 --grant"
echo "$out" | grep -q 'approval-ish' || fail "訊息要印原始值：$out"
out="$(opsx answer x --gate g3 --grant card "允許" 2>&1)"; [ $? -ne 0 ] || fail "沒寫 type 不能 --grant"
echo "$out" | grep -q '沒寫 type' || fail "訊息要說沒寫 type：$out"
cmp -s "$C/gates.md" "$FX/before.md" || fail "拒絕時 gates.md 不該變"
assert_no_file "$PD/authz.json"   # 拒絕時不該有授權寫入（受保護位置連檔都不該出現）
out="$(opsx answer x --gate g1 --grant card "允許" 2>&1)"; assert_eq "$?" 0 "authorization 要能授權：$out"
assert_eq "$(jq -c '."Acmecorp-AI/x".grants' "$PD/authz.json")" '["push"]' "authorization 的授權要落在受保護位置"
rm -rf "$PD"   # g1 的授權已留下 push，不清掉的話下面的斷言就算 g4 什麼都沒寫也會過
out="$(opsx answer x --gate g4 --grant card "允許" 2>&1)"; assert_eq "$?" 0 "等待授權 要能授權：$out"
assert_eq "$(jq -c '."Acmecorp-AI/x".grants' "$PD/authz.json")" '["push"]' "等待授權 的授權要自己落在受保護位置"
awk '/^## g4/{f=1} f' "$C/gates.md" | grep -q '^status: answered' || fail "g4 要 answered"

# --- 子 change：--sub 回 subs/<子>/gates.md，decisions 記子殼，主 change 的檔不動（board-tree answer-sub）---
mk_change "$R" bt; B="$R/openspec/changes/bt"; S="$B/subs/as"; mkdir -p "$S"
printf '## g1\ntype: decision\nstatus: open\n問題: 主的\n' > "$B/gates.md"; cp "$B/gates.md" "$FX/main-before.md"
subgates() { printf '## g1\ntype: decision\nstatus: open\n問題: 選哪個\n\n## g2\ntype: approval\naction: push\nstatus: open\n問題: 要 push\n' > "$S/gates.md"; }
subgates; printf '{}' > "$OPSX_STATE_DIR/dispatch.json"; : > "$OPSX_FAKE_LOG"
out="$(opsx answer bt --sub as --gate g1 第一項 2>&1)"; assert_eq "$?" 0 "answer --sub: $out"
awk '/^## g1/{f=1} /^## g2/{f=0} f' "$S/gates.md" > "$FX/sg1.txt"
assert_grep '^status: answered' "$FX/sg1.txt"; assert_grep '^answer: 第一項$' "$FX/sg1.txt"
assert_eq "$(tail -1 "$S/decisions.tsv" | cut -f2-5)" $'你\t已決定\t第一項\tg1'
cmp -s "$B/gates.md" "$FX/main-before.md" || fail "主 change 的 gates.md 不該變"; assert_no_file "$B/decisions.tsv"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "主 change 沒派出就不 prompt"

# 子殼不存在：退出非 0，訊息含 subs/nope，什麼都不動
cp "$S/gates.md" "$FX/sub-before.md"; cp "$S/decisions.tsv" "$FX/sub-before.tsv"; cp "$OPSX_STATE_DIR/dispatch.json" "$FX/disp-before.json"
out="$(opsx answer bt --sub nope --gate g1 ok 2>&1)"; [ $? -ne 0 ] || fail "子殼不存在要退出非零"
echo "$out" | grep -q 'subs/nope' || fail "訊息要含 subs/nope: $out"
assert_no_file "$B/subs/nope"; assert_no_file "$B/decisions.tsv"
cmp -s "$B/gates.md" "$FX/main-before.md" || fail "主 gates.md 不該變"
cmp -s "$S/gates.md" "$FX/sub-before.md" || fail "子 gates.md 不該變"; cmp -s "$S/decisions.tsv" "$FX/sub-before.tsv" || fail "子 decisions 不該變"
cmp -s "$OPSX_STATE_DIR/dispatch.json" "$FX/disp-before.json" || fail "dispatch.json 不該變"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "不該碰 herdr"

# 主 change 有派出：送給主的 herdr_name，前綴一律 [主/子]，有沒有 via 都一樣
subgates; : > "$OPSX_FAKE_LOG"
printf '{"Acmecorp-AI/bt":{"mode":"autopilot","pane":"p5","agent":"claude","grants":[],"herdr_name":"fb"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx answer bt --sub as --gate g1 選 A 2>&1)"; assert_eq "$?" 0 "sub 派出: $out"
assert_grep '^agent prompt fb \[bt/as\] 選 A$' "$OPSX_FAKE_LOG"
subgates; : > "$OPSX_FAKE_LOG"
printf '{"Acmecorp-AI/bt":{"mode":"autopilot","pane":"p5","agent":"claude","grants":[],"via":"p","herdr_name":"p"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx answer bt --sub as --gate g1 選 A 2>&1)"; assert_eq "$?" 0 "sub 代管: $out"
assert_grep '^agent prompt p \[bt/as\] 選 A$' "$OPSX_FAKE_LOG"

# 卡級 / 這次的授權記在主 change 的條目（受保護位置）；子 change 沒有自己的條目，dispatch.json 不寫授權
# （codex 的卡：push 授權不 relaunch，這段只看授權記在哪；relaunch 見 relaunch.test.sh）
chmod -R u+w "$PD" 2>/dev/null; rm -rf "$PD"
subgates; printf '{"Acmecorp-AI/bt":{"mode":"autopilot","pane":"p5","agent":"codex","grants":[],"herdr_name":"fb"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx answer bt --sub as --gate g2 --grant card 允許 2>&1)"; assert_eq "$?" 0 "sub card: $out"
assert_eq "$(jq -c '."Acmecorp-AI/bt".grants' "$PD/authz.json")" '["push"]'
assert_eq "$(jq -c '."Acmecorp-AI/bt".once // []' "$PD/authz.json")" '[]' "card 不該寫進 once"
assert_eq "$(jq -c '."Acmecorp-AI/bt".grants' "$OPSX_STATE_DIR/dispatch.json")" '[]' "card 授權不該寫進 dispatch.json"
assert_eq "$(tail -1 "$S/decisions.tsv" | cut -f2-5)" $'你\t已允許\t允許\tg2 · card'
subgates; rm -rf "$PD"
out="$(opsx answer bt --sub as --gate g2 --grant this 允許 2>&1)"; assert_eq "$?" 0 "sub this: $out"
assert_eq "$(jq -c '."Acmecorp-AI/bt".once' "$PD/authz.json")" '["push"]'
assert_eq "$(jq -c '."Acmecorp-AI/bt".grants // []' "$PD/authz.json")" '[]' "這次不該變成卡級授權"
assert_eq "$(jq -c 'keys' "$PD/authz.json")" '["Acmecorp-AI/bt"]' "子 change 沒有自己的授權條目"
assert_eq "$(jq -c 'keys' "$OPSX_STATE_DIR/dispatch.json")" '["Acmecorp-AI/bt"]' "子 change 不進 dispatch.json"
assert_no_file "$B/decisions.tsv"

# --- 同名 gate：回 open 的那個，其他段原樣不動（驗收：board-actions「同名 gate 回 open 的」）---
dupgates() { printf '## 卡在接 /review\ntype: decision\nstatus: answered\nanswer: 先前的答案\n\n## 卡在接 /review\ntype: decision\nstatus: open\n問題: 卡在哪\n' > "$C/gates.md"; }
dupgates; cd "$R"
out="$(opsx answer x --gate '卡在接 /review' 重做 2>&1)"; assert_eq "$?" 0 "同名 gate 回 open 的: $out"
assert_eq "$(grep -c '^status: answered' "$C/gates.md")" 2 "兩段都 answered"
assert_eq "$(grep -c '^answer: ' "$C/gates.md")" 2
assert_eq "$(sed -n '1,4p' "$C/gates.md" | grep -c '先前的答案')" 1 "第一段原樣"
awk '/^## /{n++} n==2' "$C/gates.md" | grep -q '^answer: 重做$' || fail "第二段才該拿到答案: $(cat "$C/gates.md")"

# --- 同名 gate 全都不是 open：非 0 退出、列出每段 status、gates.md 不變 ---
cp "$C/gates.md" "$FX/before.md"
out="$(opsx answer x --gate '卡在接 /review' 再答 2>&1)"; rc=$?; [ $rc -ne 0 ] || fail "同名 gate 全 answered 要退出非零"
echo "$out" | grep -q '不是 open' || fail "訊息要含「不是 open」: $out"
assert_eq "$(printf '%s' "$out" | grep -o 'answered' | wc -l | tr -d ' ')" 2 "兩段各自的 status: $out"
cmp -s "$C/gates.md" "$FX/before.md" || fail "gates.md 不該變"

# --- 標題是「id 加中文」的舊 gate：--gate 用第一個詞、不分大小寫回得到（驗收：board-actions「用第一個詞回得到、不分大小寫」）---
printf '## G1 瀏覽器確認精靈畫出來了\ntype: decision\nstatus: open\n問題: x\n' > "$C/gates.md"
out="$(opsx answer x --gate g1 好 2>&1)"; assert_eq "$?" 0 "第一個詞 g1 對到 G1 標題: $out"
assert_grep '^## G1 瀏覽器確認精靈畫出來了$' "$C/gates.md"; assert_grep '^status: answered' "$C/gates.md"; assert_grep '^answer: 好$' "$C/gates.md"

# --- 第一個詞不唯一：不猜，列出候選，gates.md 不變（驗收：board-actions「第一個詞不唯一不猜」）---
printf '## G1 甲\ntype: decision\nstatus: open\n\n## G1 乙\ntype: decision\nstatus: open\n' > "$C/gates.md"
cp "$C/gates.md" "$FX/before.md"
out="$(opsx answer x --gate G1 好 2>&1)"; [ $? -ne 0 ] || fail "第一個詞不唯一要退出非零"
echo "$out" | grep -q 'G1 甲' && echo "$out" | grep -q 'G1 乙' || fail "訊息要列出兩個標題: $out"
cmp -s "$C/gates.md" "$FX/before.md" || fail "gates.md 不該變"

# --- 整串全等優先：標題剛好是 g1 的那個被回，另一個仍 open（驗收：board-actions「整串全等優先」）---
printf '## g1 另一題\ntype: decision\nstatus: open\n\n## g1\ntype: decision\nstatus: open\n' > "$C/gates.md"
out="$(opsx answer x --gate g1 好 2>&1)"; assert_eq "$?" 0 "整串全等: $out"
awk '/^## /{n++} n==1' "$C/gates.md" | grep -q '^status: open' || fail "g1 另一題 要還是 open: $(cat "$C/gates.md")"
awk '/^## /{n++} n==2' "$C/gates.md" | grep -q '^answer: 好$' || fail "標題剛好 g1 的才該拿到答案: $(cat "$C/gates.md")"

# --- 已交接母卡（handed-parent-answer）：gates.md 與 decisions.tsv 照寫、退出 0，不對任何 pane 送話，印一行說明 ---
mk_change "$R" p; P="$R/openspec/changes/p"
printf '## handed-done\ntype: decision\nstatus: open\n問題: 子卡都封存了，母卡要歸檔嗎\n' > "$P/gates.md"
printf '{"Acmecorp-AI/p":{"mode":"autopilot","pane":"w5:pQ","agent":"claude","grants":[],"herdr_name":"c","handed_to":["c"],"handed_at":"2026-11-06T15:00:00+08:00"}}' > "$OPSX_STATE_DIR/dispatch.json"
: > "$OPSX_FAKE_LOG"
out="$(opsx answer p --gate handed-done 母卡還有事要做，留著 2>&1)"; assert_eq "$?" 0 "已交接母卡 answer: $out"
assert_grep '^status: answered' "$P/gates.md"; assert_grep '^answer: 母卡還有事要做，留著$' "$P/gates.md"
assert_eq "$(tail -1 "$P/decisions.tsv" | cut -f2-5)" $'你\t已決定\t母卡還有事要做，留著\thanded-done'
echo "$out" | grep -qF '已寫入，p 的 pane 已歸 c，沒有送進 agent' || fail "要說 pane 已歸 c、沒有送進 agent: $out"
assert_not_grep '^agent prompt' "$OPSX_FAKE_LOG"
# fan-out 交接給多張子卡、回子 change 的 gate：照寫子殼，一樣不送話
S2="$P/subs/s"; mkdir -p "$S2"; printf '## g1\ntype: decision\nstatus: open\n問題: x\n' > "$S2/gates.md"
printf '{"Acmecorp-AI/p":{"mode":"autopilot","pane":"w5:pQ","agent":"claude","grants":[],"handed_to":["c1","c2"],"handed_at":"2026-11-06T15:00:00+08:00"}}' > "$OPSX_STATE_DIR/dispatch.json"
: > "$OPSX_FAKE_LOG"
out="$(opsx answer p --sub s --gate g1 照建議 2>&1)"; assert_eq "$?" 0 "已交接母卡 answer --sub: $out"
assert_grep '^answer: 照建議$' "$S2/gates.md"
echo "$out" | grep -qF '已寫入，p 的 pane 已歸 c1、c2，沒有送進 agent' || fail "要列出兩張子卡: $out"
assert_not_grep '^agent prompt' "$OPSX_FAKE_LOG"

# --- 舊 grants.toml 的搬遷：受保護位置已有授權時不覆蓋，只把舊檔改名（state-file-protection specs/protected-repo-grants）---
cd "$R"; gates
printf '{"Acmecorp-AI/x":{"mode":"autopilot","pane":"p4","agent":"x","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
mkdir -p "$PD"; printf '[repos."Acmecorp-AI"]\nmr = true\n' > "$PGRANTS"; cp "$PGRANTS" "$FX/before-migrate.toml"
printf '[repos."Acmecorp-AI"]\npush = true\n' > "$OPSX_STATE_DIR/grants.toml"
out="$(opsx answer x --gate g2 "選 B" 2>&1)"; assert_eq "$?" 0 "搬遷不擋作答: $out"
cmp -s "$PGRANTS" "$FX/before-migrate.toml" || fail "受保護位置已有授權時不覆蓋：$(cat "$PGRANTS")"
assert_no_file "$OPSX_STATE_DIR/grants.toml"; assert_file "$OPSX_STATE_DIR/grants.toml.migrated"
echo "$out" | grep -qF '沒有搬' || fail "要印出沒有搬：$out"
# review R3.7：舊檔改不了名（.migrated 已是非空目錄，跟沙盒拒寫一樣丟 OSError）時照常作答，說沒改名、不 traceback
cd "$R"; gates; rm -f "$OPSX_STATE_DIR/grants.toml.migrated"; mkdir -p "$OPSX_STATE_DIR/grants.toml.migrated/x"
printf '[repos."Acmecorp-AI"]\npush = true\n' > "$OPSX_STATE_DIR/grants.toml"
out="$(opsx answer x --gate g2 "選 B" 2>&1)"; assert_eq "$?" 0 "改名失敗不擋作答: $out"
assert_grep '^answer: 選 B$' "$R/openspec/changes/x/gates.md"
echo "$out" | grep -qF '沒改名' || fail "要說舊檔沒改名：$out"
[[ "$out" != *Traceback* ]] || fail "改名失敗不能 traceback：$out"
rm -rf "$OPSX_STATE_DIR/grants.toml.migrated" "$OPSX_STATE_DIR/grants.toml"
# --- 兩個角色同時答同一題只寫進一個（驗收：oneshot-load-limits specs/coordinator-one-shot「兩個角色同時答同一題只寫進一個」，反例）---
# 甲讀完 gates.md 停 2 秒才寫；乙在這段時間裡起。沒有鎖時乙一定也讀到 open、兩個都寫；有鎖時乙一定等甲寫完
mk_change "$R" race; Q="$R/openspec/changes/race"
printf '## g2\ntype: decision\nstatus: open\n問題: 用哪個\n選項: 甲 | 乙\n' > "$Q/gates.md"
OPSX_TEST_ANSWER_READ_DELAY=2 opsx answer race --gate g2 --by coordinator -- "協調者判斷：甲。依據：x" > "$FX/race-a.out" 2>&1 & pa=$!
sleep 0.5
opsx answer race --gate g2 --by coordinator -- "協調者判斷：乙。依據：y" > "$FX/race-b.out" 2>&1 & pb=$!
ra=0; rb=0; wait "$pa" || ra=$?; wait "$pb" || rb=$?
assert_eq "$ra" 0 "先讀的甲要寫進去: $(cat "$FX/race-a.out")"
[ "$rb" -ne 0 ] || fail "後到的乙要被拒: $(cat "$FX/race-b.out") $(cat "$Q/gates.md")"
grep -q '不是 open' "$FX/race-b.out" || fail "乙被拒要說不是 open: $(cat "$FX/race-b.out")"
assert_eq "$(grep -c '^answer: ' "$Q/gates.md")" 1 "g2 只能有一行 answer: $(cat "$Q/gates.md")"
assert_grep '^answer: 協調者判斷：甲。' "$Q/gates.md"
# 不同題同時作答都寫得進去（正例）
printf '## g2\ntype: decision\nstatus: open\n問題: 用哪個\n\n## g3\ntype: decision\nstatus: open\n問題: 放哪\n' > "$Q/gates.md"
opsx answer race --gate g2 --by coordinator -- "協調者判斷：甲。依據：x" > "$FX/race-a.out" 2>&1 & pa=$!
opsx answer race --gate g3 --by coordinator -- "協調者判斷：乙。依據：y" > "$FX/race-b.out" 2>&1 & pb=$!
wait "$pa" || fail "g2 要答得進去: $(cat "$FX/race-a.out")"
wait "$pb" || fail "g3 要答得進去: $(cat "$FX/race-b.out")"
awk '/^## g2/{f=1} /^## g3/{f=0} f' "$Q/gates.md" | grep -q '^answer: 協調者判斷：甲。' || fail "g2 的答案要在: $(cat "$Q/gates.md")"
awk '/^## g3/{f=1} f' "$Q/gates.md" | grep -q '^answer: 協調者判斷：乙。' || fail "g3 的答案要在: $(cat "$Q/gates.md")"
assert_eq "$(grep -c '^status: answered' "$Q/gates.md")" 2 "g2 與 g3 都要 answered: $(cat "$Q/gates.md")"

# --- gates.md 的鎖有時限（revive-relaunch-in-flight specs/gates-md-write-lock）---
# opsx answer 拿不到鎖就結束（反例）：另一個行程拿著鎖不放，時限 1 秒
printf '## g4\ntype: decision\nstatus: open\n問題: x\n' > "$Q/gates.md"; before="$(cat "$Q/gates.md")"
hold_gates_lock "$Q/gates.md" 30
out="$(OPSX_GATES_LOCK_SECONDS=1 opsx answer race --gate g4 --by coordinator -- "協調者判斷：甲。依據：x" 2>&1)"; rc=$?
[ "$rc" -ne 0 ] || fail "鎖被占著要非 0 結束: $out"
echo "$out" | grep -qF 'gates.md 的鎖被占著' || fail "要說 gates.md 的鎖被占著: $out"
assert_eq "$(cat "$Q/gates.md")" "$before" "拿不到鎖 gates.md 不變"
release_gates_lock
# 鎖在時限內放掉就照常寫（正例）：拿著 1 秒，時限 5 秒
hold_gates_lock "$Q/gates.md" 1
out="$(OPSX_GATES_LOCK_SECONDS=5 opsx answer race --gate g4 --by coordinator -- "協調者判斷：甲。依據：x" 2>&1)"; assert_eq "$?" 0 "鎖放掉後要寫得進去: $out"
assert_grep '^status: answered' "$Q/gates.md"
wait_gates_lock
echo ok
