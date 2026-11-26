#!/usr/bin/env bash
# opsx mr-update：用卡的 mr.md 換掉 MR 描述或開新 MR，送出前檢查格式，送出後讀回比對，失敗不重試。
# 驗收：specs/mr-update/spec.md 全部 Scenario 與兩張 Examples 表（agent-20261126-1119-5 1.1、1.2）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes glab gh
export OPSX_FAKE_LOG="$FX/fake.log"
export OPSX_TEST_GLAB_JSON="$FX/mr.json" OPSX_TEST_GH_JSON="$FX/pr.json"

R="$(mk_repo app https://gitlab.example.com/acme/app.git)"; mk_change "$R" x; C="$R/openspec/changes/x"
cd "$R"
GOOD=$'# Summary\n\n## Changes\n\n| 編號 | 程式碼改動 | 業務層邏輯 | 對應測試 |\n|---|---|---|---|\n| 1.1 | a | b | c |\n'
GL_URL="https://gitlab.example.com/acme/app/-/merge_requests/431"
readback() { # <json 檔> <欄位> <內文>：讓假 forge 讀回時回這段內文
  python3 -I -c 'import json,sys; json.dump({sys.argv[1]: sys.argv[2]}, open(sys.argv[3], "w"))' "$2" "$3" "$1"
}
run() { : > "$OPSX_FAKE_LOG"; out="$("$OPSX_ROOT/bin/opsx" mr-update "$@" 2>&1)"; rc=$?; }
sent() { grep -cE '^(mr (update|create)|pr (edit|create))' "$OPSX_FAKE_LOG" || true; }

# --- GitLab MR 更新成功 ---
printf '%s' "$GOOD" > "$C/mr.md"; printf '# r\n\n## MR\n%s\n' "$GL_URL" > "$C/report.md"
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD"
run x; assert_eq "$rc" 0 "gitlab 更新：$out"
assert_eq "$out" "$GL_URL" "成功只印 MR 網址"
assert_grep '^mr update 431 -R gitlab.example.com/acme/app --description # Summary$' "$OPSX_FAKE_LOG"
assert_grep '^| 1.1 | a | b | c | --yes$' "$OPSX_FAKE_LOG"
assert_grep '^mr view 431 -R gitlab.example.com/acme/app -F json$' "$OPSX_FAKE_LOG"
assert_eq "$(sent)" 1

# --- 讀回的描述與 mr.md 不同 ---
readback "$OPSX_TEST_GLAB_JSON" description ""
run x; [ "$rc" -ne 0 ] || fail "讀回空字串要失敗"
printf '%s' "$out" | grep -q '讀回' || fail "訊息要說讀回不符：$out"
printf '%s' "$out" | grep -qF "$GL_URL" || fail "訊息要帶 MR 網址：$out"

# --- forge 指令失敗：不重試 ---
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD"
OPSX_TEST_FORGE_FAIL="401 Unauthorized" run x
[ "$rc" -ne 0 ] || fail "glab 失敗要非 0"
printf '%s' "$out" | grep -q 'glab mr update 431' || fail "訊息要帶失敗的指令：$out"
printf '%s' "$out" | grep -q '401 Unauthorized' || fail "訊息要帶 stderr：$out"
assert_eq "$(sent)" 1 "不重試"

# --- GitHub PR 更新成功 ---
printf '# r\n\n## MR\nhttps://github.com/acme/app/pull/12\n' > "$C/report.md"
readback "$OPSX_TEST_GH_JSON" body "$GOOD"
run x; assert_eq "$rc" 0 "github 更新：$out"
assert_grep "^pr edit 12 -R acme/app --body-file $C/mr.md$" "$OPSX_FAKE_LOG"
assert_grep '^pr view 12 -R acme/app --json body$' "$OPSX_FAKE_LOG"

# --- 開新 MR 成功：從目前分支到 main ---
rm "$C/report.md"
export OPSX_TEST_CREATE_URL="https://gitlab.example.com/acme/app/-/merge_requests/77"
readback "$OPSX_TEST_GLAB_JSON" description "$GOOD"
run x --title "feat(x): add y"; assert_eq "$rc" 0 "開新 MR：$out"
assert_eq "$out" "$OPSX_TEST_CREATE_URL"
assert_grep '^mr create -R gitlab.example.com/acme/app --source-branch feat/x/mikaela --target-branch main --title feat(x): add y --description # Summary$' "$OPSX_FAKE_LOG"
assert_grep '^mr view 77 -R gitlab.example.com/acme/app -F json$' "$OPSX_FAKE_LOG"

# --- 開新 MR 沒給標題 ---
run x; [ "$rc" -ne 0 ] || fail "沒給 --title 要失敗"
printf '%s' "$out" | grep -q -- '--title' || fail "訊息要說要 --title：$out"
assert_eq "$(sent)" 0 "沒送出任何 forge 指令"

# --- mr.md 不合格不送出（Examples：不合格的 mr.md、邊界）---
printf '# r\n\n## MR\n%s\n' "$GL_URL" > "$C/report.md"
bad() { # <說明> <訊息關鍵字>：mr.md 已寫好
  run x; [ "$rc" -ne 0 ] || fail "$1 要失敗"
  printf '%s' "$out" | grep -qF -- "$2" || fail "$1 的訊息要含 $2：$out"
  assert_eq "$(sent)" 0 "$1 不送出"
}
rm -f "$C/mr.md"; bad "檔案不存在" mr.md
: > "$C/mr.md"; bad "檔案是空的" 空
printf '# Summary\n\n| 編號 | a |\n' > "$C/mr.md"; bad "沒有 ## Changes" '## Changes'
printf '# Summary\n\n## Changes\n\n沒有表格\n' > "$C/mr.md"; bad "沒有表頭" 編號
printf '  \n\n\t\n' > "$C/mr.md"; bad "只有空白與換行" 空
printf '# Summary\n\n| 編號 | 程式碼改動 |\n|---|---|\n' > "$C/mr.md"; bad "有表頭沒有 ## Changes" '## Changes'

# --- 不認得的參數 ---
printf '%s' "$GOOD" > "$C/mr.md"
run x --description evil; [ "$rc" -ne 0 ] || fail "不認得的選項要拒絕"
assert_eq "$(sent)" 0
echo ok
